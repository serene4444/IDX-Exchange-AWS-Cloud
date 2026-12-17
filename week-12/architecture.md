# Week 12 Capstone: PropertyLite in Production (Architecture)

**Written:** 2026-12-16, before any Terraform (handbook Step 76) · **Account:** `intern01` (`604531678534`), us-east-1
**Depth items:** blue/green deployment + Secrets Manager · **Data store:** RDS MySQL

## Goal

The same PropertyLite API (`/health`, `/properties?city=`, `/properties/<id>`), now:

- reading **real listing data from RDS** instead of a CSV in the image,
- running on **ECS Fargate in private subnets behind an ALB**, across 2 AZs,
- shipped **only** by a push to `main`, using **blue/green** so a bad version never takes traffic,
- with **no password anywhere in code, Terraform, images or task definitions**,
- monitored, and **entirely defined in Terraform**: `terraform destroy` + `apply` rebuilds it with no console clicks.

## What I'm keeping, replacing and dropping from Weeks 1–11

| Week | What I built | In the capstone |
| --- | --- | --- |
| 1–2 | Root MFA, IAM admin, least-privilege policies | **Kept** as the way I work: every role below is scoped to the exact resources it needs. |
| 3 | EC2 + user data | **Replaced** by Fargate (Week 9). No servers to patch, and no `nohup` that dies on reboot. |
| 4 | RDS MySQL, PII cleanup, DynamoDB | **RDS kept, rebuilt** in us-east-1 by Terraform. Instead of cleaning PII after import, **only 7 non-PII columns ever leave my laptop** (see Data). DynamoDB dropped. |
| 5 | VPC: 2 AZs, public + private subnets, NAT | **Kept**, as the Terraform VPC module (Week 8). |
| 6 | ALB + Auto Scaling Group | **ALB kept**, now pointing at ECS tasks instead of EC2. ASG replaced by the ECS service (+ optional CPU target tracking). |
| 7 | API Gateway → Lambda → DynamoDB, SQS | **Dropped.** One container service is simpler for this read API. |
| 8 | Terraform | **Everything** is Terraform, now with **remote state** in S3 (my Well-Architected Ops fix). |
| 9 | Docker, ECR, ECS Fargate | **Kept.** ECR repo and cluster are now in Terraform too. |
| 10 | GitHub Actions + OIDC | **Kept.** The OIDC role moves into the capstone Terraform, retargeted at the new service. |
| 11 | Dashboard, CPU alarm, SNS | **Kept and extended:** ALB 5xx / latency / unhealthy hosts, RDS CPU, and alarms that also **roll back** a bad deploy. |

## Final-state diagram

```mermaid
flowchart TB
    user([Internet user]) -->|HTTP :80| alb
    me([Me, testing]) -->|HTTP :8080 test listener, my IP only| alb
    gh([GitHub Actions on push to main]) -->|OIDC, no keys| iam[IAM deploy role]
    iam -->|push image| ecr[(ECR propertylite)]
    iam -->|update-service| svc

    subgraph vpc[VPC 10.20.0.0/16, us-east-1a + us-east-1b]
      subgraph pub[Public subnets]
        alb[Application Load Balancer]
        nat[NAT Gateway]
      end
      subgraph priv[Private subnets]
        svc[ECS service property-api, 2 Fargate tasks]
        seed[One-off seed task]
        rds[(RDS MySQL 8.0, db.t3.micro)]
      end
    end

    alb -->|prod listener: blue target group| svc
    alb -.->|test listener: green target group| svc
    svc -->|3306, SG-to-SG only| rds
    seed -->|load 55,212 rows| rds
    svc -->|pull image, read secret, write logs, via NAT| nat
    sm[(Secrets Manager, RDS-managed password)] -.->|injected at task start| svc
    s3[(S3 private bucket, properties.csv)] -.->|GetObject| seed
    svc --> cw[CloudWatch logs, metrics, alarms]
    cw -->|alarm| sns[SNS email]
    cw -.->|alarm during deploy = automatic rollback| svc
```

## How each path works

**Request path.** Internet → ALB (public subnets, port 80) → healthy task in a private subnet (8080) → RDS (3306). The tasks have **no public IP**. Their security group only accepts 8080 from the ALB's security group, and RDS only accepts 3306 from the tasks' security group (Week 4's SG-to-SG pattern). That fixes Week 11's security gap, and the **ALB's DNS name never changes**, which fixes the "new IP every deploy" problem.

**Deploy path (depth item 1: blue/green).** Push to `main` → GitHub Actions assumes the deploy role through OIDC → builds and pushes the image → `aws ecs update-service --force-new-deployment`. The service uses **ECS's built-in blue/green strategy** (`deployment_configuration.strategy = "BLUE_GREEN"`):

1. ECS starts the new ("green") tasks in the alternate target group. The production listener (:80) still sends 100% of traffic to blue.
2. The **test listener (:8080, my IP only)** routes to green, so I can curl the new version before users see it.
3. ECS shifts production to green, then waits a **bake time** (5 min) with blue still running.
4. If the **5xx or unhealthy-host alarms** fire during that time, ECS **rolls back** to blue automatically. Otherwise blue is stopped.

Manual rollback = re-run the deploy for the previous commit's image tag. I'll measure and document the real cutover and rollback timings.

**Secrets path (depth item 2: Secrets Manager).** RDS creates and rotates its own master password in Secrets Manager (`manage_master_user_password = true`), so **the password never appears in Terraform code, state outputs, the image or the task definition**. The task definition only references the secret's ARN in its `secrets` block. The ECS agent fetches it at task start with the **execution role**, which may only `GetSecretValue` on that one secret, and passes it to the app as `DB_PASSWORD`. Proof I'll capture: `describe-task-definition` shows only an ARN, and `grep` over the repo and image finds no password.

**Data path.** [data/extract_properties.py](./data/extract_properties.py) reads the raw dump **locally** and writes only `L_ListingID` (synthetic, R100001…), city, beds, baths, sqft, price and status: 55,212 rows, 2.4 MB. The raw dump never leaves the laptop, and the CSV is gitignored. Terraform uploads the CSV to a private, encrypted S3 bucket. A **one-off ECS task** (same image, command `python seed.py`, task role allowed `s3:GetObject` on that one object) creates the table and loads it into RDS from inside the VPC, so RDS never needs to be public. The one required code change: `load_properties()` becomes SQL queries (`WHERE L_City = %s`, `WHERE L_ListingID = %s`) using a connection that reads `DB_HOST`, `DB_USER` and `DB_PASSWORD` from the environment.

**Observability.** A dashboard with ALB requests, 5xx, p95 latency, healthy hosts, ECS CPU/memory, and RDS CPU/connections. Alarms: ECS CPU > 70% (Week 11), ALB target 5xx, unhealthy hosts > 0. All alarms email through SNS, and the 5xx and unhealthy-host alarms also trigger deployment rollback.

## Design decisions and trade-offs

| Decision | Why | Trade-off I'm accepting |
| --- | --- | --- |
| **1 NAT Gateway**, not one per AZ | $0.045/h each; this is a training environment | If us-east-1a fails, private tasks in 1b lose outbound internet. They keep serving, but can't pull images. Noted in the DR section of the README. |
| **RDS single-AZ** `db.t3.micro` | Multi-AZ doubles the cost | An AZ failure takes the DB down. Backups are on (1-day retention). |
| **HTTP only, no HTTPS** | HTTPS needs an ACM certificate, which needs a domain I own | Traffic isn't encrypted in transit. Listed as the first next step. |
| **ECS built-in blue/green** instead of CodeDeploy | Same safety (test listener, bake time, alarm rollback) with no AppSpec files or CodeDeploy app | Newer feature; needs AWS provider v6. |
| **Gunicorn**, 2 workers | Flask's dev server isn't for production (Week 11 review) | Slightly bigger image. |
| **Remote state** in S3 with native lock file | Fixes Week 11's Ops gap; safe if CI ever runs Terraform | A tiny `bootstrap/` config creates the bucket first (state chicken-and-egg). |
| **Gitignored seed CSV + S3** | The listing data is internship material, not mine to publish in a public repo | A fresh clone needs the dump to re-run the extract. |

## Cost, and how I'll run it

| While running | ~$/hour |
| --- | --- |
| NAT Gateway | 0.045 |
| ALB | 0.023 |
| 2 Fargate tasks (0.25 vCPU / 0.5 GB) | 0.025 |
| RDS db.t3.micro + 20 GB gp3 | 0.019 |
| Public IPv4 (ALB ×2, NAT ×1) | 0.015 |
| **Total** | **≈ $0.13/h ≈ $3/day** |

I'll `apply` at the start of each work session and `destroy` at the end, like Week 8, and keep the `intern01` $10/month budget alerts on. The state bucket, ECR images and the seed CSV in S3 cost cents per month and survive between sessions.

## Terraform layout and build order (Steps 77–79)

```text
week-12/
  architecture.md          this doc
  data/extract_properties.py
  bootstrap/               S3 state bucket (applied once, kept)
  infra/                   everything else, remote state
    network.tf             VPC module, NAT, security groups
    data.tf                RDS (+ managed secret), S3 seed bucket, seed task definition
    app.tf                 ECR, cluster, task definition, service (blue/green), ALB, target groups, listeners
    cicd.tf                GitHub OIDC provider + deploy role
    monitoring.tf          dashboard, alarms, SNS
propertylite/              app.py reads RDS; seed.py; gunicorn in the Dockerfile
```

Commit after each working piece:

1. bootstrap state bucket
2. network
3. RDS + secret
4. app code + image
5. seed + verify data
6. ALB + service
7. CI/CD retarget
8. monitoring
9. blue/green test (good deploy, then a deliberately bad one → automatic rollback)
10. Secrets Manager proof
11. full `destroy` + `apply` from scratch, timed
