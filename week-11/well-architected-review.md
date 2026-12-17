# Well-Architected Review: PropertyLite (capstone in progress)

**Reviewed:** 2026-12-16 · **Scope:** what was running at the end of Week 11. That's one Fargate task (0.25 vCPU / 0.5 GB) in a public subnet with a public IP and no load balancer. The data comes from a CSV baked into the image. GitHub Actions deploys through OIDC, and there's a CloudWatch dashboard plus a CPU alarm with email. Terraform state is a local file.

**Score:** 1 = not addressed, 3 = partly there, 5 = production-ready.

| Pillar | Score | What's already good | Biggest gap | Fix (Week 12) |
| --- | --- | --- | --- | --- |
| Operational Excellence | 3 | Everything is in Terraform. A push to `main` is the only way code ships, and the run only goes green if the new task actually becomes stable. Logs go to CloudWatch. | Terraform state lives only on my laptop. There's no locking or history, and nobody else could safely run `apply`. | Remote state in a versioned S3 bucket with state locking. |
| Security | 3 | No AWS keys anywhere: CI uses OIDC with a role limited to one repo branch, one ECR repo and one ECS service. Port 8080 only accepts my IP. | The task sits directly on the internet with a public IP, over plain HTTP. | Move tasks to private subnets behind an ALB, allow 8080 only from the ALB's security group, and add an HTTPS listener with an ACM certificate. |
| Reliability | 2 | ECS keeps `desired_count = 1`. In Debug Lab 9.2 the old task kept serving while the new one failed, so users saw no outage. | One task in one AZ. If that AZ or task goes down, so does the API. Every deploy also gave the app a **new IP**; I saw four different IPs tonight. A bad image retries forever, because there's no circuit breaker. | Two tasks across two AZs behind an ALB with health checks, which gives one stable DNS name. Add a deployment circuit breaker with automatic rollback. |
| Performance Efficiency | 2 | The image is small, and changing the Fargate size is a one-line edit. | The load test (~184 req/s) pushed CPU to ~77%. The app uses Flask's development server and re-reads the CSV file on **every** request. | Run under gunicorn, load the data once (or read from RDS/DynamoDB, the capstone's required change), and add target-tracking autoscaling on CPU. |
| Cost Optimization | 4 | Smallest Fargate size, no NAT Gateway, 7-day log retention, and teardown scripts for every week. November's total was $0.045, all covered by credits. | ECR keeps every image forever, because each deploy pushes a new `:<commit-sha>` tag. | ECR lifecycle policy that keeps the last 10 images. |
| Sustainability | 3 | No servers sit idle the way an EC2 instance would. Fargate only bills for what the task reserves, and I tear everything down between sessions. | The task runs 24/7 even when nobody is calling the API. | Scheduled scaling to 0 outside working hours; try Graviton (ARM64) Fargate, which uses less energy for the same work. |

## What I'd fix first, and why

**Reliability, by putting an ALB in front of two tasks in two AZs.** It's tied for my lowest score, and it fixes three problems at once:

- One task in one AZ is a single point of failure.
- The app's address changes on every deploy, so nothing could depend on it.
- The ALB is also what the Security fix needs (private subnets, HTTPS) and what blue/green deploys need.

So one change moves two pillars and unblocks a capstone depth item.

The capstone's "choose 2" items line up with these gaps: blue/green deploys → Reliability, Secrets Manager → Security, and the backup/restore drill and DR runbook → Reliability.
