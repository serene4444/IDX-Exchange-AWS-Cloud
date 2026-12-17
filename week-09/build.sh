#!/bin/bash
# Week 09, Lab 9.1: build PropertyLite's image, push it to ECR, then deploy it to ECS Fargate with Terraform.
# Run from Git Bash, with Docker Desktop running, after: aws sso login --profile intern01
set -euo pipefail
export AWS_PROFILE=intern01 AWS_REGION=us-east-1 AWS_DEFAULT_REGION=us-east-1 AWS_PAGER=""
HERE="$(cd "$(dirname "$0")" && pwd)"
ACCOUNT=$(aws sts get-caller-identity --query Account --output text)
REGISTRY="$ACCOUNT.dkr.ecr.us-east-1.amazonaws.com"

# --- ECR: create the repo once (the image has to exist BEFORE the ECS service starts) ---
aws ecr describe-repositories --repository-names property-api >/dev/null 2>&1 \
  || aws ecr create-repository --repository-name property-api --tags Key=Project,Value=week-09 >/dev/null

# --- Docker: build from propertylite/ and push :latest ---------------------------------
# On Windows, `docker login` to ECR fails with "The stub received bad data": Docker Desktop
# saves the token in Windows Credential Manager, and ECR's token is too long for it.
# Workaround: a throwaway Docker config that already holds the ECR token, so Docker reads it
# from the file instead (it only falls back to Credential Manager when the file has no auths).
# The token lasts 12 hours. "no basic auth credentials" later means: run this again.
export DOCKER_HOST="npipe:////./pipe/dockerDesktopLinuxEngine"   # same engine as Docker Desktop
export DOCKER_CONFIG="$(mktemp -d)"
trap 'rm -rf "$DOCKER_CONFIG"' EXIT
ECR_AUTH=$(printf 'AWS:%s' "$(aws ecr get-login-password)" | base64 -w0)
printf '{"auths":{"%s":{"auth":"%s"}}}' "$REGISTRY" "$ECR_AUTH" > "$DOCKER_CONFIG/config.json"
cd "$HERE/../propertylite"          # cd instead of passing a /c/... path to docker.exe
docker build -t property-api .
docker tag property-api:latest "$REGISTRY/property-api:latest"
docker push "$REGISTRY/property-api:latest"

# --- Terraform: VPC + SG + cluster + task definition + service --------------------------
MY_IP=$(curl -s https://checkip.amazonaws.com | tr -d '[:space:]')
echo "Opening 8080 to $MY_IP/32 only"
cd "$HERE"
terraform init -input=false
terraform apply -var "my_ip=$MY_IP/32"     # review the plan, then type yes

# --- Verify -----------------------------------------------------------------------------
echo "Waiting for the service to become stable..."
aws ecs wait services-stable --cluster training-cluster --services property-api-service
echo "runningCount: $(aws ecs describe-services --cluster training-cluster --services property-api-service \
  --query 'services[0].runningCount' --output text)"

# Deliverable: the task definition exactly as AWS registered it.
aws ecs describe-task-definition --task-definition property-api --query taskDefinition > "$HERE/task-definition.json"
echo "Wrote task-definition.json"

"$HERE/task-ip.sh"
