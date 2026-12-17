#!/bin/bash
# Week 09 cleanup. Don't run this until Weeks 10 and 11 are done: they deploy to and monitor this same service.
# Order: Terraform (service -> cluster -> roles -> VPC), then the ECR repo, which Terraform doesn't manage.
set -euo pipefail
export AWS_PROFILE=intern01 AWS_REGION=us-east-1 AWS_DEFAULT_REGION=us-east-1 AWS_PAGER=""
HERE="$(cd "$(dirname "$0")" && pwd)"

cd "$HERE"
terraform destroy -var "my_ip=0.0.0.0/32"   # my_ip has no default; any value works for destroy

aws ecr delete-repository --repository-name property-api --force >/dev/null \
  && echo "Deleted ECR repo property-api" || echo "ECR repo property-api already gone"

# Container Insights creates this log group itself, so Terraform doesn't know about it.
MSYS_NO_PATHCONV=1 aws logs delete-log-group \
  --log-group-name /aws/ecs/containerinsights/training-cluster/performance 2>/dev/null \
  && echo "Deleted Container Insights log group" || echo "Container Insights log group already gone"

echo "--- Leftover check (all should be empty) ---"
echo "ECS clusters:  $(aws ecs list-clusters --query 'clusterArns' --output text)"
echo "ECR repos:     $(aws ecr describe-repositories --query 'repositories[].repositoryName' --output text)"
echo "Week-09 VPCs:  $(aws ec2 describe-vpcs --filters Name=tag:Project,Values=week-09 --query 'Vpcs[].VpcId' --output text)"
