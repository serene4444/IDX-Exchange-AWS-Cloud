#!/bin/bash
# Prints the running task's public IP and curls /health.
# Re-run this after every deploy: each new task gets a NEW public IP (there's no ALB in front).
set -euo pipefail
export AWS_PROFILE=intern01 AWS_REGION=us-east-1 AWS_DEFAULT_REGION=us-east-1 AWS_PAGER=""

TASK_ARN=$(aws ecs list-tasks --cluster training-cluster --service-name property-api-service \
  --desired-status RUNNING --query "taskArns[0]" --output text)
if [ "$TASK_ARN" = "None" ]; then
  echo "No RUNNING task. Check ECS -> training-cluster -> Tasks -> Stopped -> 'Stopped reason'." >&2
  exit 1
fi
ENI_ID=$(aws ecs describe-tasks --cluster training-cluster --tasks "$TASK_ARN" \
  --query "tasks[0].attachments[0].details[?name=='networkInterfaceId'].value" --output text)
PUBLIC_IP=$(aws ec2 describe-network-interfaces --network-interface-ids "$ENI_ID" \
  --query "NetworkInterfaces[0].Association.PublicIp" --output text)

echo "Task:      $TASK_ARN"
echo "Public IP: $PUBLIC_IP"
echo "GET http://$PUBLIC_IP:8080/health"
curl -s --max-time 10 "http://$PUBLIC_IP:8080/health"; echo
