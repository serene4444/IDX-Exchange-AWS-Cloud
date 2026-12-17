# Well-Architected Review: PropertyLite (capstone in progress)

**Reviewed:** _TODO date_ · **Scope:** what's deployed after Weeks 9–11: one Fargate task in a public subnet, no load balancer, data from the CSV baked into the image, GitHub Actions deploys through OIDC, CloudWatch dashboard + CPU alarm. Terraform state is local.

**Score:** 1 = not addressed, 3 = partly, 5 = production-ready.

| Pillar | Score | What's already good | Biggest gap | Fix (planned for Week 12) |
| --- | --- | --- | --- | --- |
| Operational Excellence | 3 | Infra in Terraform; push to `main` is the only deploy path; logs in CloudWatch | Terraform state is a local file: no locking, no history, and only my laptop can apply | Remote backend: S3 bucket (versioned) + state locking |
| Security | 3 | OIDC instead of access keys; deploy role scoped to one repo and one service; 8080 open to my IP only | The task has a public IP and sits directly on the internet; no HTTPS | Tasks in private subnets behind an ALB; only the ALB's SG can reach 8080; HTTPS listener with an ACM certificate |
| Reliability | 2 | ECS replaces a crashed task to keep `desired_count = 1` | One task in one AZ: an AZ outage or a bad deploy means downtime, and a new task gets a new IP | `desired_count = 2` across 2 AZs behind an ALB with health checks; deployment circuit breaker with rollback |
| Performance Efficiency | 2 | Small image; Fargate size can change with one line | Flask's development server is single-threaded and re-reads the CSV on every request | Run under gunicorn with several workers; read from RDS/DynamoDB (the capstone's required change) |
| Cost Optimization | 4 | Smallest Fargate size (0.25 vCPU / 0.5 GB); no NAT Gateway; logs kept 7 days; teardown scripts | Old images pile up in ECR (every deploy pushes a `:<sha>` tag) | ECR lifecycle policy: keep the last 10 images |
| Sustainability | 3 | Serverless containers, no idle instances; torn down between sessions | Always-on task even when nobody calls the API | Scale to 0 outside working hours with a scheduled scaling action; consider Graviton (ARM64) Fargate |

## Notes

- _TODO: in my own words, which gap I'd fix first and why._
- The capstone's "choose 2" items map onto these gaps: blue/green → Reliability, Secrets Manager → Security, backup/restore drill and DR runbook → Reliability.
