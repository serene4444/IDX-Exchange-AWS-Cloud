#!/bin/bash
# Week 12: bring the whole capstone up from nothing, with no console clicks.
#   ./week-12/up.sh <alert-email>            (review each Terraform plan, type yes)
#   AUTO_APPROVE=1 ./week-12/up.sh <email>   (no prompts, for the timed rebuild)
# Prereqs: aws sso login --profile intern01; Docker Desktop running; week-12/data/properties.csv
# (python week-12/data/extract_properties.py rets_property.sql week-12/data/properties.csv)
set -euo pipefail
export AWS_PROFILE=intern01 AWS_REGION=us-east-1 AWS_DEFAULT_REGION=us-east-1 AWS_PAGER=""
HERE="$(cd "$(dirname "$0")" && pwd)"
EMAIL="${1:?usage: up.sh <alert-email>}"
APPROVE=${AUTO_APPROVE:+-auto-approve}
T0=$(date +%s)
step() { echo; echo "=== [$(( $(date +%s) - T0 ))s] $*"; }

[ -f "$HERE/data/properties.csv" ] || { echo "Missing week-12/data/properties.csv (see the header of this script)"; exit 1; }
MY_IP="$(curl -s https://checkip.amazonaws.com | tr -d '[:space:]')/32"
TFVARS=(-var "my_ip=$MY_IP" -var "alert_email=$EMAIL")

step "Remote state bucket (bootstrap, once)"
cd "$HERE/bootstrap"
terraform init -input=false >/dev/null
terraform apply -input=false $APPROVE

step "ECR first: the service needs an image to exist before it starts"
cd "$HERE/infra"
terraform init -input=false >/dev/null
terraform apply -input=false $APPROVE "${TFVARS[@]}" \
  -target=aws_ecr_repository.app -target=aws_ecr_lifecycle_policy.app
REPO=$(terraform output -raw ecr_repository_url)
REGISTRY=${REPO%%/*}

step "Build and push the image ($REPO:latest)"
# Windows: Docker Desktop's credential store rejects the ECR token ("The stub received bad
# data"), so use a throwaway Docker config that already holds it (see week-09/build.sh).
export DOCKER_HOST="npipe:////./pipe/dockerDesktopLinuxEngine"
export DOCKER_CONFIG="$(mktemp -d)"
trap 'rm -rf "$DOCKER_CONFIG"' EXIT
printf '{"auths":{"%s":{"auth":"%s"}}}' "$REGISTRY" \
  "$(printf 'AWS:%s' "$(aws ecr get-login-password)" | base64 -w0)" > "$DOCKER_CONFIG/config.json"
cd "$HERE/../propertylite"
docker build -t "$REPO:latest" .
docker push "$REPO:latest"

step "Everything else: VPC, NAT, RDS + secret, ALB, ECS, CI role, monitoring (RDS takes ~5-10 min)"
cd "$HERE/infra"
terraform apply -input=false $APPROVE "${TFVARS[@]}"

step "Seed RDS from S3 with a one-off task inside the VPC"
SEED_ARN=$(eval "$(terraform output -raw seed_run_task) --query 'tasks[0].taskArn' --output text")
aws ecs wait tasks-stopped --cluster propertylite --tasks "$SEED_ARN"
aws ecs describe-tasks --cluster propertylite --tasks "$SEED_ARN" \
  --query "tasks[0].{exitCode:containers[0].exitCode,stoppedReason:stoppedReason}" --output table
MSYS_NO_PATHCONV=1 aws logs tail /ecs/propertylite --log-stream-names "ecs/seed/${SEED_ARN##*/}" --format short

step "Wait for the service (2 tasks behind the ALB)"
aws ecs wait services-stable --cluster propertylite --services property-api

APP=$(terraform output -raw app_url)
step "Verify $APP"
curl -s "$APP/health"; echo
curl -s "$APP/properties/R100234"; echo
curl -s "$APP/properties?city=Irvine" | python -c "import sys,json; r=json.load(sys.stdin); print(len(r), 'Irvine listings, first:', r[0])"
echo; echo "Done in $(( $(date +%s) - T0 ))s. Confirm the SNS email if this is a new subscription."
