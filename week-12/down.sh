#!/bin/bash
# Week 12: tear the capstone down at the end of a session (~$0.13/h while up).
# Keeps the state bucket (week-12/bootstrap), which costs cents and holds the state.
#   ./week-12/down.sh             (review the plan, type yes)
#   AUTO_APPROVE=1 ./week-12/down.sh
set -euo pipefail
export AWS_PROFILE=intern01 AWS_REGION=us-east-1 AWS_DEFAULT_REGION=us-east-1 AWS_PAGER=""
HERE="$(cd "$(dirname "$0")" && pwd)"
APPROVE=${AUTO_APPROVE:+-auto-approve}
T0=$(date +%s)

cd "$HERE/infra"
terraform init -input=false >/dev/null
# my_ip / alert_email have no defaults; any value works for destroy.
terraform destroy -input=false $APPROVE -var "my_ip=0.0.0.0/32" -var "alert_email=none@example.com"

# Created by AWS itself, so not in Terraform state.
MSYS_NO_PATHCONV=1 aws logs delete-log-group \
  --log-group-name /aws/ecs/containerinsights/propertylite/performance 2>/dev/null \
  && echo "Deleted Container Insights log group" || true

echo "--- Leftover check (all should be empty) ---"
echo "ECS clusters: $(aws ecs list-clusters --query 'clusterArns' --output text)"
echo "RDS:          $(aws rds describe-db-instances --query 'DBInstances[].DBInstanceIdentifier' --output text)"
echo "NAT gateways: $(aws ec2 describe-nat-gateways --filter Name=state,Values=available,pending --query 'NatGateways[].NatGatewayId' --output text)"
echo "Load bal.:    $(aws elbv2 describe-load-balancers --query 'LoadBalancers[].LoadBalancerName' --output text)"
echo "Elastic IPs:  $(aws ec2 describe-addresses --query 'Addresses[].PublicIp' --output text)"
echo "Done in $(( $(date +%s) - T0 ))s"
