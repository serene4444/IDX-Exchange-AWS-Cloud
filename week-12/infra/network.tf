# Week 5's VPC, through the Week 8 module: 2 AZs, public + private subnets, NAT.
module "vpc" {
  source  = "terraform-aws-modules/vpc/aws"
  version = "~> 6.0"

  name = "${local.name}-vpc"
  cidr = "10.20.0.0/16"
  azs  = local.azs

  public_subnets  = ["10.20.1.0/24", "10.20.2.0/24"]     # ALB, NAT
  private_subnets = ["10.20.101.0/24", "10.20.102.0/24"] # ECS tasks, RDS

  # Tasks in private subnets need outbound internet for ECR, Secrets Manager, logs.
  # One NAT (not one per AZ) to save $0.045/h; trade-off documented in architecture.md.
  enable_nat_gateway = true
  single_nat_gateway = true
}

# --- Security groups: each layer only accepts traffic from the layer in front of it ---

resource "aws_security_group" "alb" {
  name        = "${local.name}-alb"
  description = "ALB: 80 from anywhere (prod), 8080 from my IP only (blue/green test listener)"
  vpc_id      = module.vpc.vpc_id

  ingress {
    description = "Production listener"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description = "Test listener: preview the green version before cutover"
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

resource "aws_security_group" "tasks" {
  name        = "${local.name}-tasks"
  description = "ECS tasks: 8080 from the ALB only"
  vpc_id      = module.vpc.vpc_id

  ingress {
    description     = "App traffic from the ALB"
    from_port       = 8080
    to_port         = 8080
    protocol        = "tcp"
    security_groups = [aws_security_group.alb.id]
  }

  egress {
    description = "ECR, Secrets Manager, CloudWatch, S3 (via NAT) and RDS"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_security_group" "db" {
  name        = "${local.name}-db"
  description = "RDS: 3306 from the ECS tasks only (SG-to-SG, Week 4 pattern)"
  vpc_id      = module.vpc.vpc_id

  ingress {
    description     = "MySQL from app and seed tasks"
    from_port       = 3306
    to_port         = 3306
    protocol        = "tcp"
    security_groups = [aws_security_group.tasks.id]
  }
}
