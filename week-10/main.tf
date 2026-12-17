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
      Project   = "week-10"
      ManagedBy = "terraform"
    }
  }
}

#   Your real repo, exactly as it appears in the token's "sub" claim. Case-sensitive.
# GitHub's OIDC token now includes the owner's and repo's numeric IDs ("owner@id/repo@id"),
# so a deleted-and-recreated repo with the same name can't take over this role.
# The plain "serene4444/IDX-Exchange-AWS-Cloud" form gave AccessDenied. To see the exact
# value, look up the failed AssumeRoleWithWebIdentity event in CloudTrail (userIdentity.userName).
variable "github_repo" {
  type    = string
  default = "serene4444@145931132/IDX-Exchange-AWS-Cloud@1384363457"
}

data "aws_caller_identity" "current" {}

locals {
  account_id  = data.aws_caller_identity.current.account_id
  ecr_repo    = "arn:aws:ecr:us-east-1:${local.account_id}:repository/property-api"
  ecs_service = "arn:aws:ecs:us-east-1:${local.account_id}:service/training-cluster/property-api-service"
}

# Step 66. If apply says it already exists, import it:
#   terraform import aws_iam_openid_connect_provider.github arn:aws:iam::<account-id>:oidc-provider/token.actions.githubusercontent.com
resource "aws_iam_openid_connect_provider" "github" {
  url             = "https://token.actions.githubusercontent.com"
  client_id_list  = ["sts.amazonaws.com"]
  thumbprint_list = ["6938fd4d98bab03faadb97b34396831e3780aea1", "1c58a3a8518e8759bf075b76b750d4f2df264fcd"]
}

# Step 67. Only the main branch of your repo can assume this role.
resource "aws_iam_role" "github_deploy" {
  name = "github-actions-deploy-role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRoleWithWebIdentity"
      Principal = { Federated = aws_iam_openid_connect_provider.github.arn }
      Condition = {
        StringEquals = {
          "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
          "token.actions.githubusercontent.com:sub" = "repo:${var.github_repo}:ref:refs/heads/main"
        }
      }
    }]
  })
}

#   Least privilege instead of AmazonECS_FullAccess + ECR PowerUser.
resource "aws_iam_role_policy" "github_deploy" {
  name = "push-property-api-and-redeploy"
  role = aws_iam_role.github_deploy.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = "ecr:GetAuthorizationToken" # account-level, can't be scoped to one repo
        Resource = "*"
      },
      {
        Effect = "Allow"
        Action = [
          "ecr:BatchCheckLayerAvailability",
          "ecr:InitiateLayerUpload",
          "ecr:UploadLayerPart",
          "ecr:CompleteLayerUpload",
          "ecr:PutImage",
          "ecr:BatchGetImage",
        ]
        Resource = local.ecr_repo
      },
      {
        Effect   = "Allow"
        Action   = ["ecs:UpdateService", "ecs:DescribeServices"]
        Resource = local.ecs_service
      },
    ]
  })
}

output "role_arn" {
  value = aws_iam_role.github_deploy.arn
}