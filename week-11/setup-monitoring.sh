#!/bin/bash
# Week 11, Lab 11.1: CloudWatch dashboard + SNS topic + CPU alarm on the Week 9 ECS service, all by CLI.
# Usage: ./week-11/setup-monitoring.sh you@example.com
set -euo pipefail
export AWS_PROFILE=intern01 AWS_REGION=us-east-1 AWS_DEFAULT_REGION=us-east-1 AWS_PAGER=""
HERE="$(cd "$(dirname "$0")" && pwd)"
EMAIL="${1:?usage: setup-monitoring.sh <email for alarm notifications>}"

# --- Dashboard: passed inline, so no file:// path conversion issues in Git Bash -------
aws cloudwatch put-dashboard --dashboard-name training-dashboard \
  --dashboard-body "$(cat "$HERE/dashboard.json")"
echo "Dashboard: training-dashboard"

# --- SNS: create-topic is idempotent, so re-running returns the same ARN -----------
TOPIC_ARN=$(aws sns create-topic --name training-alerts --tags Key=Project,Value=week-11 \
  --query TopicArn --output text)
aws sns subscribe --topic-arn "$TOPIC_ARN" --protocol email --notification-endpoint "$EMAIL" >/dev/null
echo "SNS topic: $TOPIC_ARN"
echo ">>> Confirm the subscription email in your inbox. Until then, alarms send nothing."

# --- Alarm: average CPU > 70% for 2 consecutive minutes -----------------------------
aws cloudwatch put-metric-alarm \
  --alarm-name high-cpu-property-api \
  --namespace AWS/ECS \
  --metric-name CPUUtilization \
  --dimensions Name=ServiceName,Value=property-api-service Name=ClusterName,Value=training-cluster \
  --statistic Average --period 60 --evaluation-periods 2 --threshold 70 \
  --comparison-operator GreaterThanThreshold \
  --alarm-actions "$TOPIC_ARN" \
  --ok-actions "$TOPIC_ARN"
echo "Alarm: high-cpu-property-api (also emails when it returns to OK)"

aws cloudwatch describe-alarms --alarm-names high-cpu-property-api \
  --query "MetricAlarms[0].{State:StateValue,Reason:StateReason}"
