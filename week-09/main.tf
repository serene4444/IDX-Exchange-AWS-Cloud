terraform {
  required_version = ">= 1.5"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region  = "us-east-1"
  profile = "intern01"

  default_tags {
    tags = {
      Project   = "week-09"
      ManagedBy = "terraform"
    }
  }
}

#  Your IP, so only you can reach 8080. Pass it on apply: -var "my_ip=1.2.3.4/32"
variable "my_ip" {
  type = string
}

#   Look up the account ID instead of hardcoding it.
data "aws_caller_identity" "current" {}

locals {
  image = "${data.aws_caller_identity.current.account_id}.dkr.ecr.us-east-1.amazonaws.com/property-api:latest"
}

#   Week 8's VPC was destroyed, so this week needs its own.
module "vpc" {
  source  = "terraform-aws-modules/vpc/aws"
  version = "5.8.1"

  name = "training-vpc-ecs"
  cidr = "10.1.0.0/16"

  azs             = ["us-east-1a", "us-east-1b"]
  public_subnets  = ["10.1.1.0/24", "10.1.2.0/24"]
  private_subnets = ["10.1.101.0/24", "10.1.102.0/24"]

  # Task is in a public subnet with a public IP, so no NAT needed (saves ~$0.045/hr).
  enable_nat_gateway = false
}

#   Without this, the task gets the VPC's default SG, which only
# allows traffic from itself, so your curl would time out.
resource "aws_security_group" "property_api" {
  name        = "property-api-task-sg"
  description = "PropertyLite Fargate task: 8080 from my IP only"
  vpc_id      = module.vpc.vpc_id

  ingress {
    from_port   = 8080
    to_port     = 8080
    protocol    = "tcp"
    cidr_blocks = [var.my_ip]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_ecs_cluster" "training" {
  name = "training-cluster"

  # Week 11 (Debug Lab 11.3): per-task/container metrics in the ECS/ContainerInsights namespace.
  setting {
    name  = "containerInsights"
    value = "enabled"
  }
}

# Execution role = what ECS uses to START the task (pull the image, write logs).
resource "aws_iam_role" "ecs_execution" {
  name = "ecs-task-execution-role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action    = "sts:AssumeRole"
      Effect    = "Allow"
      Principal = { Service = "ecs-tasks.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy_attachment" "ecs_execution" {
  role       = aws_iam_role.ecs_execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

#   Debug Lab 9.2 says to read the container logs, but the handbook never sends them anywhere.
resource "aws_cloudwatch_log_group" "property_api" {
  name              = "/ecs/property-api"
  retention_in_days = 7
}

resource "aws_ecs_task_definition" "property_api" {
  family                   = "property-api"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = "256"
  memory                   = "512"
  execution_role_arn       = aws_iam_role.ecs_execution.arn

  container_definitions = jsonencode([{
    name         = "property-api"
    image        = local.image
    essential    = true
    portMappings = [{ containerPort = 8080, hostPort = 8080, protocol = "tcp" }]
    #  
    logConfiguration = {
      logDriver = "awslogs"
      options = {
        awslogs-group         = aws_cloudwatch_log_group.property_api.name
        awslogs-region        = "us-east-1"
        awslogs-stream-prefix = "property-api"
      }
    }
  }])
}

resource "aws_ecs_service" "property_api" {
  name            = "property-api-service"
  cluster         = aws_ecs_cluster.training.id
  task_definition = aws_ecs_task_definition.property_api.arn
  desired_count   = 1
  launch_type     = "FARGATE"

  network_configuration {
    subnets          = module.vpc.public_subnets
    security_groups  = [aws_security_group.property_api.id] #  
    assign_public_ip = true
  }

  #   Make sure the role can pull the image before the first task starts.
  depends_on = [aws_iam_role_policy_attachment.ecs_execution]
}

output "cluster_name" {
  value = aws_ecs_cluster.training.name
}

output "service_name" {
  value = aws_ecs_service.property_api.name
}