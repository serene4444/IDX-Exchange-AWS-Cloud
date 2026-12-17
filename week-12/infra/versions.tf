terraform {
  required_version = ">= 1.10"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0" # v6 has ECS built-in blue/green (deployment_configuration.strategy)
    }
  }

  # Remote state (Week 11 Well-Architected fix). The bucket comes from ../bootstrap.
  # use_lockfile = S3-native locking: a second apply waits instead of corrupting state.
  backend "s3" {
    bucket       = "propertylite-tfstate-604531678534"
    key          = "week-12/infra.tfstate"
    region       = "us-east-1"
    profile      = "intern01"
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region  = "us-east-1"
  profile = "intern01"

  default_tags {
    tags = {
      Project   = "week-12-capstone"
      ManagedBy = "terraform"
    }
  }
}

data "aws_caller_identity" "current" {}

locals {
  name       = "propertylite"
  account_id = data.aws_caller_identity.current.account_id
  azs        = ["us-east-1a", "us-east-1b"]
}
