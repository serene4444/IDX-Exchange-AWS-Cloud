#!/bin/bash
# Week 11 cleanup: alarm, dashboard, SNS topic (deleting the topic also deletes its subscriptions).
set -euo pipefail
export AWS_PROFILE=intern01 AWS_REGION=us-east-1 AWS_DEFAULT_REGION=us-east-1 AWS_PAGER=""

aws cloudwatch delete-alarms --alarm-names high-cpu-property-api
aws cloudwatch delete-dashboards --dashboard-names training-dashboard
TOPIC_ARN=$(aws sns list-topics --query "Topics[?ends_with(TopicArn, ':training-alerts')].TopicArn" --output text)
[ -n "$TOPIC_ARN" ] && aws sns delete-topic --topic-arn "$TOPIC_ARN"

echo "--- Leftover check (all should be empty) ---"
echo "Alarms:     $(aws cloudwatch describe-alarms --alarm-names high-cpu-property-api --query 'MetricAlarms[].AlarmName' --output text)"
echo "Dashboards: $(aws cloudwatch list-dashboards --dashboard-name-prefix training --query 'DashboardEntries[].DashboardName' --output text)"
echo "Topics:     $(aws sns list-topics --query "Topics[?ends_with(TopicArn, ':training-alerts')].TopicArn" --output text)"
