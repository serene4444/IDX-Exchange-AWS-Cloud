# Week 11: Observability, Well-Architected & Cost

**Region:** us-east-1 · **Account:** `604531678534` (`intern01`) · **Date run:** 2026-12-16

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
| `describe-alarms` before load | `INSUFFICIENT_DATA` at creation → `OK` at 22:07:29 |
| Dashboard renders CPU | ✅ idle ≈ 0.04%, graph below |
| Load | `load.py`, 20 threads, 480 s: 88,401 requests, 0 errors, ~184 req/s |
| Peak CPU during load | 76.6% average / 81.3% max per minute (0.25 vCPU task) |
| Alarm → `ALARM`, time from load start | `OK → ALARM` at **22:13:29**, about 6.5 min after the load began (22:07) |
| Alarm → `OK` after the load | `ALARM → OK` at 22:16:29 |
| SNS actions | All 3 state changes show `Successfully executed action ...:training-alerts` in alarm history |
| Alarm email received | The subscription was still `PendingConfirmation` during the load test, so those 3 notifications had nowhere to go. After confirming, `set-alarm-state ... ALARM` at 22:29:25 → `Successfully executed action`, both emails arrived from AWS Notifications: **"ALARM: high-cpu-property-api"** at 22:29:25 and **"OK"** at 22:30:36. See `alarm-email.png` below. |

![ECS CPU during the load test](./dashboard.png)

_Rendered by CloudWatch itself (`aws cloudwatch get-metric-widget-image`) from the same metric as the dashboard widget, with the 70% alarm threshold drawn in._

![Alarm email from SNS](./alarm-email.png)

_The ALARM email (Gmail, cropped to the message body)._

**Why it took 6.5 minutes, not 2:** the first load minute averaged 45% and the second 66% (the task warming up and the minute boundaries). The alarm needs **2 consecutive 1-minute averages > 70%**, which first happened at 22:09–22:10. ECS metrics also reach CloudWatch a couple of minutes late, and the alarm evaluates on its own schedule.

**Container Insights shows something `AWS/ECS` hides:** `ECS/ContainerInsights` `CpuUtilized` peaked at ~199 (CPU _units_, where 256 = the task's 0.25 vCPU), while `AWS/ECS` `CPUUtilization` reported the same load as ~77%.

## Lab 11.2: Cost Explorer + rightsizing

Pulled with `aws ce get-cost-and-usage` (each Cost Explorer API call costs $0.01) instead of the console.

| Period | Usage | Credits | Net | Where the usage came from |
| --- | --- | --- | --- | --- |
| Nov 2026 | $0.045375 | −$0.045375 | $0.00 | **EC2 – Other $0.045** (Week 8's NAT Gateway, ~1 h at $0.045/h) + **VPC $0.000375** (public IPv4 addresses) |
| Dec 1–16 | $0.00 so far | | $0.00 | Today's Fargate, ECR and CloudWatch use isn't posted yet: Cost Explorer can lag up to 24 h |

**Top cost drivers this week, expected once they post:**

1. **Fargate**: 0.25 vCPU + 0.5 GB for about 1 hour, about $0.012/h.
2. **VPC public IPv4**: the task's public IP at $0.005/h.
3. **CloudWatch**: the dashboard (3 free per account), 1 alarm (10 free), and Container Insights metrics, which are billed as custom metrics.

_TODO: re-run tomorrow, or check the console under Billing → Cost Explorer, Group by Service, last 7 days, and replace the estimate with real numbers._

**Trusted Advisor:** `aws support describe-trusted-advisor-checks` returns `SubscriptionRequiredException`: the API needs Business Support or higher. On Basic support the console only shows the core checks, and "Low Utilization Amazon EC2 Instances" isn't one of them. There are no EC2 instances this week anyway.

## Debug Lab 11.3: dashboard says "No data available"

**I tested the handbook's root cause, and it's wrong for this widget.** I turned Container Insights **off** on `training-cluster` at 04:14:23 UTC (22:14 CST) and let a deploy launch a new task. Then I compared which minutes each namespace had data:

| Minute (CST) | 22:14–16 | 22:17–22 | 22:23–24 |
| --- | --- | --- | --- |
| `AWS/ECS` `CPUUtilization` (the dashboard widget) | ✅ | ✅ **every minute** | ✅ |
| `ECS/ContainerInsights` `CpuUtilized` | ✅ | ❌ **nothing** | ✅ (re-enabled) |

`AWS/ECS` service metrics are published for Fargate with or without Container Insights. Insights only adds the separate `ECS/ContainerInsights` namespace (task- and container-level metrics), which costs extra. If this widget says "No data", check:

1. **Dimension names and case:** `property-api-service` ≠ `Property-Api-Service`.
2. **Region:** a widget without `"region"` uses the console's current region.
3. **Time range:** it must include a period when the service existed.

**Lesson:** "No data" means the exact metric+dimensions combination never arrived. List what actually exists with `aws cloudwatch list-metrics --namespace AWS/ECS` and compare it character by character.

I re-enabled Container Insights with `terraform apply`, which matches [week-09/main.tf](../week-09/main.tf).

## Cleanup

`./week-11/teardown-monitoring.sh`, then `week-10` `terraform destroy`, then `./week-09/teardown.sh`. Screenshot billing as `billing-screenshot.png`.
