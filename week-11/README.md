# Week 11: Observability, Well-Architected & Cost

**Region:** us-east-1 · **Account:** `604531678534` (`intern01`) · **Date run:** _TODO_

Prerequisite: the Week 9 service is running (`week-09/build.sh`). Container Insights is enabled on the cluster in [week-09/main.tf](../week-09/main.tf).

| File | What it is |
| --- | --- |
| [dashboard.json](./dashboard.json) | Dashboard body: ECS CPU (with a line at the 70% threshold) + memory |
| [setup-monitoring.sh](./setup-monitoring.sh) | `put-dashboard`, SNS topic + email subscription, `put-metric-alarm` |
| [load.py](./load.py) | Load generator to push the task's CPU over the threshold |
| [teardown-monitoring.sh](./teardown-monitoring.sh) | Deletes the alarm, dashboard, and topic |
| [well-architected-review.md](./well-architected-review.md) | The deliverable: six pillars, one gap and one fix each |

## Lab 11.1: Dashboard and alarm

```bash
./week-11/setup-monitoring.sh <my-email>   # then confirm the SNS email
./week-09/task-ip.sh                       # get the task IP
python week-11/load.py <task-ip> 300       # 5 minutes of load
aws cloudwatch describe-alarms --alarm-names high-cpu-property-api --query "MetricAlarms[0].StateValue" --profile intern01
```

**Changed from the handbook:** Week 6's `stress` command doesn't work here, because there's no SSH or SSM into a Fargate task. [load.py](./load.py) generates load from outside instead. If 20 threads don't get past 70% CPU, raise the thread count. As a last resort, `aws cloudwatch set-alarm-state --alarm-name high-cpu-property-api --state-value ALARM --state-reason test` checks the email path, but not the metric.

| Check | Result |
| --- | --- |
| `describe-alarms` before load | _TODO, expect `OK` (or `INSUFFICIENT_DATA` in the first minutes)_ |
| Dashboard renders CPU | _TODO, screenshot `dashboard.png`_ |
| Peak CPU during load | _TODO_ |
| Alarm → `ALARM`, time from load start | _TODO_ |
| Alarm email received | _TODO, screenshot `alarm-email.png`_ |

## Lab 11.2: Cost Explorer + rightsizing

| My top 3 services (last 7 days) | Cost | Why |
| --- | --- | --- |
| _TODO_ | | |
| _TODO_ | | |
| _TODO_ | | |

Trusted Advisor "Low Utilization Amazon EC2 Instances": _TODO_ (no EC2 instances are running this week, and free-tier accounts see limited checks).

## Debug Lab 11.3: dashboard says "No data available"

_TODO._ The handbook blames Container Insights being off. ECS publishes service-level `AWS/ECS` `CPUUtilization` and `MemoryUtilization` for Fargate without Container Insights (Insights adds the separate `ECS/ContainerInsights` namespace). Check this: if the widget had data before Insights was turned on, the more likely causes are a name or case mismatch in the dimensions, the wrong region, or a time range from before the service existed. Reproduce one of those, for example change `property-api-service` to `Property-Api-Service` in a copy of the widget.

## Cleanup

`./week-11/teardown-monitoring.sh`, then `week-10` `terraform destroy`, then `./week-09/teardown.sh`. Screenshot billing as `billing-screenshot.png`.
