# --- ECR ----------------------------------------------------------------------------

resource "aws_ecr_repository" "app" {
  name                 = local.name
  image_tag_mutability = "MUTABLE" # CI moves :latest; every push is also tagged :<commit-sha>
  force_delete         = true

  image_scanning_configuration {
    scan_on_push = true
  }
}

# Week 11 Well-Architected Cost fix: don't keep every image forever.
resource "aws_ecr_lifecycle_policy" "app" {
  repository = aws_ecr_repository.app.name
  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Keep the last 10 images"
      selection    = { tagStatus = "any", countType = "imageCountMoreThan", countNumber = 10 }
      action       = { type = "expire" }
    }]
  })
}

# --- Cluster + logs -----------------------------------------------------------------

resource "aws_ecs_cluster" "main" {
  name = local.name

  setting {
    name  = "containerInsights"
    value = "enabled"
  }
}

resource "aws_cloudwatch_log_group" "app" {
  name              = "/ecs/${local.name}"
  retention_in_days = 7
}

# --- IAM ----------------------------------------------------------------------------

data "aws_iam_policy_document" "ecs_tasks_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
  }
}

# Execution role: what ECS uses to START a task (pull image, write logs, fetch secrets).
resource "aws_iam_role" "execution" {
  name               = "${local.name}-execution"
  assume_role_policy = data.aws_iam_policy_document.ecs_tasks_assume.json
}

resource "aws_iam_role_policy_attachment" "execution" {
  role       = aws_iam_role.execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

# Depth item: Secrets Manager. Read exactly ONE secret, the RDS-managed password.
resource "aws_iam_role_policy" "execution_secret" {
  name = "read-db-secret"
  role = aws_iam_role.execution.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "secretsmanager:GetSecretValue"
      Resource = local.db_secret_arn
    }]
  })
}

# Task role for the one-off seed task: read the seed CSV, nothing else.
# (The app's own tasks have no task role: they don't call any AWS API.)
resource "aws_iam_role" "seed" {
  name               = "${local.name}-seed"
  assume_role_policy = data.aws_iam_policy_document.ecs_tasks_assume.json
}

resource "aws_iam_role_policy" "seed" {
  name = "read-seed-csv"
  role = aws_iam_role.seed.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "s3:GetObject"
      Resource = "${aws_s3_bucket.seed.arn}/${aws_s3_object.properties_csv.key}"
    }]
  })
}

# Infrastructure role: lets ECS itself move ALB traffic between blue and green.
resource "aws_iam_role" "ecs_infra" {
  name = "${local.name}-ecs-infra"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "ecs.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy_attachment" "ecs_infra" {
  role       = aws_iam_role.ecs_infra.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonECSInfrastructureRolePolicyForLoadBalancers"
}

# --- ALB with blue and green target groups ------------------------------------------

resource "aws_lb" "app" {
  name               = local.name
  load_balancer_type = "application"
  subnets            = module.vpc.public_subnets
  security_groups    = [aws_security_group.alb.id]
}

resource "aws_lb_target_group" "app" {
  for_each = toset(["blue", "green"])

  name                 = "${local.name}-${each.key}"
  port                 = 8080
  protocol             = "HTTP"
  target_type          = "ip" # Fargate (awsvpc): targets are task IPs
  vpc_id               = module.vpc.vpc_id
  deregistration_delay = 30 # default 300 s makes every deploy 5 min slower

  health_check {
    path                = "/health"
    matcher             = "200"
    interval            = 15
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }
}

# Listeners default to 404; a rule forwards to the target groups. ECS rewrites the rule
# weights during a blue/green deployment, so Terraform must ignore the action afterward.
resource "aws_lb_listener" "prod" {
  load_balancer_arn = aws_lb.app.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type = "fixed-response"
    fixed_response {
      content_type = "text/plain"
      status_code  = "404"
    }
  }
}

resource "aws_lb_listener" "test" {
  load_balancer_arn = aws_lb.app.arn
  port              = 8080
  protocol          = "HTTP"

  default_action {
    type = "fixed-response"
    fixed_response {
      content_type = "text/plain"
      status_code  = "404"
    }
  }
}

resource "aws_lb_listener_rule" "app" {
  for_each = {
    prod = aws_lb_listener.prod.arn
    test = aws_lb_listener.test.arn
  }

  listener_arn = each.value
  priority     = 1

  action {
    type = "forward"
    forward {
      target_group {
        arn    = aws_lb_target_group.app["blue"].arn
        weight = 100
      }
      target_group {
        arn    = aws_lb_target_group.app["green"].arn
        weight = 0
      }
    }
  }

  condition {
    path_pattern {
      values = ["/*"]
    }
  }

  lifecycle {
    ignore_changes = [action]
  }
}

# --- Task definitions -----------------------------------------------------------------

locals {
  image = "${aws_ecr_repository.app.repository_url}:latest"

  db_environment = [
    { name = "DB_HOST", value = aws_db_instance.db.address },
    { name = "DB_NAME", value = aws_db_instance.db.db_name },
    { name = "DB_USER", value = aws_db_instance.db.username },
  ]

  # Only the secret's ARN + JSON key is in the task definition. ECS fetches the value at
  # task start and sets DB_PASSWORD inside the container.
  db_secrets = [
    { name = "DB_PASSWORD", valueFrom = "${local.db_secret_arn}:password::" },
  ]

  log_config = {
    logDriver = "awslogs"
    options = {
      awslogs-group         = aws_cloudwatch_log_group.app.name
      awslogs-region        = "us-east-1"
      awslogs-stream-prefix = "ecs"
    }
  }
}

resource "aws_ecs_task_definition" "app" {
  family                   = "${local.name}-app"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = "256"
  memory                   = "512"
  execution_role_arn       = aws_iam_role.execution.arn

  container_definitions = jsonencode([{
    name             = "app"
    image            = local.image
    essential        = true
    portMappings     = [{ containerPort = 8080, protocol = "tcp" }]
    environment      = local.db_environment
    secrets          = local.db_secrets
    logConfiguration = local.log_config
  }])

  depends_on = [aws_iam_role_policy_attachment.execution, aws_iam_role_policy.execution_secret]
}

resource "aws_ecs_task_definition" "seed" {
  family                   = "${local.name}-seed"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = "256"
  memory                   = "512"
  execution_role_arn       = aws_iam_role.execution.arn
  task_role_arn            = aws_iam_role.seed.arn

  container_definitions = jsonencode([{
    name      = "seed"
    image     = local.image
    essential = true
    command   = ["python", "seed.py"]
    environment = concat(local.db_environment, [
      { name = "SEED_BUCKET", value = aws_s3_bucket.seed.id },
      { name = "SEED_KEY", value = aws_s3_object.properties_csv.key },
    ])
    secrets          = local.db_secrets
    logConfiguration = local.log_config
  }])
}

# --- Service: blue/green ------------------------------------------------------------

resource "aws_ecs_service" "app" {
  name            = "property-api"
  cluster         = aws_ecs_cluster.main.id
  task_definition = aws_ecs_task_definition.app.arn
  desired_count   = var.desired_count
  launch_type     = "FARGATE"

  network_configuration {
    subnets          = module.vpc.private_subnets
    security_groups  = [aws_security_group.tasks.id]
    assign_public_ip = false # private subnets: reachable only through the ALB
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.app["blue"].arn
    container_name   = "app"
    container_port   = 8080

    advanced_configuration {
      alternate_target_group_arn = aws_lb_target_group.app["green"].arn
      production_listener_rule   = aws_lb_listener_rule.app["prod"].arn
      test_listener_rule         = aws_lb_listener_rule.app["test"].arn
      role_arn                   = aws_iam_role.ecs_infra.arn
    }
  }

  # Depth item: blue/green. New tasks come up as "green" behind the test listener, production
  # traffic shifts all at once, then ECS waits bake_time with blue still running, ready to
  # roll back.
  deployment_configuration {
    strategy             = "BLUE_GREEN"
    bake_time_in_minutes = 5
  }

  # Roll back automatically if green can't start healthy tasks...
  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  # ...or if these alarms fire during the deployment (including the bake time).
  alarms {
    enable      = true
    rollback    = true
    alarm_names = [aws_cloudwatch_metric_alarm.alb_5xx.alarm_name]
  }

  health_check_grace_period_seconds = 30

  depends_on = [aws_lb_listener_rule.app, aws_iam_role_policy_attachment.ecs_infra]
}
