# IDX Exchange — AWS Cloud Engineer Journey

My work log and portfolio from the **IDX Exchange AWS Cloud Engineer internship**, a 12-week program aligned to the **AWS Certified Solutions Architect – Associate (SAA-C03)** exam.

The program doesn't build a new app every week. It hands you one small, working application, **PropertyLite** (a Flask API for real-estate listings), and takes it further into production each week: deploy it, secure it, scale it, containerize it, automate its releases, and monitor it. That's the day-to-day work of a junior cloud/DevOps engineer.

## Progress

| Week | Topic | Status | Deliverable |
| --- | --- | --- | --- |
| 0 | Environment setup + PropertyLite | ✅ Done | [propertylite/](./propertylite/) |
| 1 | Cloud fundamentals & account security | ✅ Done | [week-01/](./week-01/) |
| 2 | IAM & security foundations | ✅ Done | [week-02/](./week-02/) |
| 3 | Compute: EC2 | ✅ Done | [week-03/](./week-03/) |
| 4 | Storage & databases (S3, RDS, DynamoDB) | 🔄 In progress | [week-04/](./week-04/) |
| 5 | Networking: VPC deep dive | ✅ Done | [week-05/](./week-05/) |
| 6 | Load balancing & auto scaling | ✅ Done | [week-06/](./week-06/) |
| 7 | Serverless & event-driven (Lambda, API Gateway, SQS) | ✅ Done | [week-07/](./week-07/) |
| 8 | Infrastructure as Code (Terraform) | ✅ Done | [week-08/](./week-08/) |
| 9 | Containers (Docker, ECR, ECS Fargate) | 🔄 Labs run, screenshots + write-ups pending | [week-09/](./week-09/) |
| 10 | CI/CD (GitHub Actions + OIDC) | 🔄 Labs run, screenshots + write-ups pending | [week-10/](./week-10/) · [deploy.yml](./.github/workflows/deploy.yml) |
| 11 | Observability, Well-Architected & cost | 🔄 Labs run, screenshots + write-ups pending | [week-11/](./week-11/) |
| 12 | Capstone: PropertyLite in production | ⏳ | |

## What I've done so far

### Week 0: PropertyLite

- Set up the AWS CLI, Git, and VS Code, and ran PropertyLite locally.
- PropertyLite serves `GET /health`, `GET /properties?city=`, and `GET /properties/<id>` on port 8080. Its data uses real RETS field names: `L_ListingID`, `L_City`, `L_SystemPrice`, and so on.

### Week 1: Account security

- Turned on **MFA for the root user** and created a **zero-spend budget alert**.
- Created an IAM admin user for daily work, so I stay off root, and configured the AWS CLI.
- Wrote up root vs IAM and the **Shared Responsibility Model**.

### Week 2: IAM & least privilege

- Wrote a **least-privilege S3 policy**: `PutObject` and `GetObject` on one bucket's objects only, attached to a CLI-only test user.
- Confirmed it with an expected `AccessDenied` on `aws s3 ls`. That denial is least privilege working, not a bug.
- Turned on **IAM Access Analyzer** for continuous auditing.
- Documented the policy evaluation rule: implicit deny by default, and an explicit Deny always wins.

### Week 3: EC2

- Deployed PropertyLite to an **EC2 `t3.micro` running Amazon Linux 2023**. A **user data bootstrap script** installs Python and Flask, writes the app, and starts it on first boot, with no manual setup.
- Opened SSH only to my IP and port 8080 to the public through the security group. Connected over SSH with a key pair.
- Practiced **EBS snapshots** and documented how to debug SSH timeouts, which are usually a stale "My IP" rule.
- Tore everything down at the end of the week to avoid charges.

### Week 5: VPC networking

- Built a two-AZ VPC (`10.0.0.0/16`) with public and private subnets, an Internet Gateway, a NAT Gateway, and explicit route tables, all scripted with the AWS CLI.
- Set up the **bastion host pattern**: SSH from my IP into the bastion, then into a private instance whose security group only allows the bastion's security group.
- Proved the private instance has outbound internet only through the NAT (its outbound IP was the NAT's Elastic IP).
- Reproduced Debug Lab 5.3 by breaking a route table association, then fixed it.
- Tore everything down with a teardown script that checks for leftover resources.

### Week 6: Load balancing & auto scaling

- Put PropertyLite on an **Auto Scaling Group** (2 instances, scaling 1–4) in **private subnets**, behind an internet-facing **Application Load Balancer**. Only the ALB's security group can reach port 8080.
- **Self-healing:** terminated an instance. The ASG replaced it and the new one passed health checks in **178 s**.
- **Scale-out:** ran `stress-ng` on every instance with **SSM Run Command** (no SSH, no bastion). Target tracking at 50% CPU scaled **2 → 4 about 4 minutes** after the spike. Graphs and timings are in the [load test report](./week-06/load-test-report.md).
- Reproduced Debug Lab 6.3. The real symptom is a **504**, not the handbook's 502, and I documented why.

### Week 7: Serverless & event-driven

- Re-hosted PropertyLite's `GET /properties/<id>` on **API Gateway (HTTP API) → Lambda → DynamoDB**, with no always-on compute. Measured a 1.98 s cold start and 0.32 s warm.
- The Lambda's role can only `GetItem` on one table, which I verified with the IAM policy simulator.
- Built an **SQS queue with a dead-letter queue** and showed a message moving to the DLQ after 3 failed receives.
- Found that the handbook's Lambda code returns 500 on its own test data (a `Decimal` JSON bug), diagnosed it from **CloudWatch Logs**, and fixed it.

### Week 8: Infrastructure as Code

- Rebuilt the Week 5 VPC in **Terraform** with the `terraform-aws-modules/vpc` module. About 10 lines of config became 19 resources, applied in 2 minutes and destroyed in 71 seconds.
- Reproduced **drift**: deleted a managed route outside Terraform, `plan` caught it, and `apply` put it back.
- Reproduced a **lost-state** problem with `state rm`, where plan wanted to create a duplicate IGW. Fixed it with `terraform import`.
- Moved to us-east-1 in my `intern01` SSO account. State files are gitignored because they can contain secrets.

## Skills & services

**AWS:** IAM (users, roles, policies, Access Analyzer, policy simulator), AWS Organizations SCPs, EC2, EBS, S3, RDS (MySQL), DynamoDB, VPC (subnets, route tables, IGW, NAT Gateway), security groups, ALB, Auto Scaling, Lambda, API Gateway, SQS, CloudWatch (metrics, alarms, logs), Systems Manager, Budgets  
**Tools:** Terraform, AWS CLI v2 (incl. SSO profiles), Git/GitHub, Python/Flask, Bash, SSH  
**IaC:** Terraform (modules, state, plan/apply/destroy, import, drift)  
**Coming up:** Docker, ECR, ECS Fargate, GitHub Actions (OIDC), CloudWatch dashboards, SNS

## Repo layout

```text
propertylite/     The Flask app operated all program (app.py, requirements, sample data)
week-01/          Account security evidence + concepts write-up
week-02/          IAM policies (JSON) + README explaining each one
week-03/          EC2 runbook, user data bootstrap script, curl evidence
week-04/          S3 lifecycle, RDS PII cleanup SQL, storage decision guide
week-05/          VPC build/teardown scripts, diagram, traffic-path write-up
week-06/          ALB + ASG build/teardown scripts, load test report with CloudWatch graphs
week-07/          Lambda code, least-privilege role policy, API/SQS scripts, curl collection
week-08/          Terraform VPC (main.tf + lock file), plan/apply/destroy + state write-up
week-09/          Dockerfile, ECS Fargate Terraform, build/verify/teardown scripts
week-10/          GitHub OIDC provider + least-privilege deploy role (Terraform), OIDC write-up
week-11/          CloudWatch dashboard + alarm scripts, load generator, Well-Architected review
.github/workflows/  deploy.yml: build -> ECR -> ECS redeploy on push to main
HANDBOOK-ERRATA.md  Handbook corrections found while doing the labs
```

## Habits I follow every week

- **Tear down every resource** at the end of each lab and check that billing stays at about $0.
- **Never commit secrets.** Access keys, `.pem` files, DB passwords, and raw data exports containing PII are all gitignored.
- Use least-privilege identities for testing and never use root for daily work.
- Commit at the end of every session.

## Goal

Take the **SAA-C03** exam the Monday after Week 12. Finish with a Terraform-defined, monitored, CI/CD-deployed PropertyLite that I can tear down and rebuild from scratch.
