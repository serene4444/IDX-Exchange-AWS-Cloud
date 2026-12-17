# Week 12 Capstone: PropertyLite in Production

**Account:** `intern01` (`604531678534`), us-east-1 · **First full run:** 2026-12-16/17 · **Design:** [architecture.md](./architecture.md) (Step 76, written before any Terraform)

PropertyLite on ECS Fargate in private subnets behind an ALB, reading 55,212 real (PII-free) listings from RDS MySQL. A push to `main` is the only way code ships, through **blue/green deployments with automatic rollback**, and the database password lives only in **Secrets Manager**. Everything is Terraform.

## Run it

```bash
aws sso login --profile intern01        # and start Docker Desktop
python week-12/data/extract_properties.py rets_property.sql week-12/data/properties.csv   # once; CSV is gitignored
./week-12/up.sh <alert-email>           # ~12 min from nothing (AUTO_APPROVE=1 for no prompts)
./week-12/down.sh                       # end of every session (~$0.13/h while up)
```

| File | What it is |
| --- | --- |
| [architecture.md](./architecture.md) | Design doc + diagram: what was kept/replaced from Weeks 1–11, every path, trade-offs, cost |
| [data/extract_properties.py](./data/extract_properties.py) | Builds the seed CSV from the raw dump: 7 non-PII columns, synthetic IDs |
| [bootstrap/](./bootstrap/) | S3 bucket for remote Terraform state (versioned, encrypted, kept between sessions) |
| [infra/](./infra/) | Everything else: `network.tf`, `data.tf`, `app.tf`, `cicd.tf`, `monitoring.tf` |
| [up.sh](./up.sh) / [down.sh](./down.sh) | Build from scratch / tear down, with a leftover check |
| [../propertylite/](../propertylite/) | `app.py` (reads RDS), `seed.py`, Dockerfile (gunicorn, non-root, RDS CA) |
| [../.github/workflows/deploy.yml](../.github/workflows/deploy.yml) | Build → push → blue/green deploy → fail the run unless the deployment is `SUCCESSFUL` |

## Mandatory core: results

| Requirement | Result |
| --- | --- |
| Network: Week 5 VPC with NAT | `10.20.0.0/16`, 2 AZs, public + private subnets, 1 NAT Gateway |
| Compute: Fargate behind an ALB | 2 tasks (us-east-1a + 1b), no public IPs; only the ALB's SG can reach 8080 |
| Data: app reads the real data store | `load_properties()` → SQL on RDS MySQL 8.4 over verified TLS. Seed task loaded **55,212 rows (979 cities) in 5.5 s** |
| Delivery: push to `main` is the only way in | [Run 49989774532](https://github.com/serene4444/IDX-Exchange-AWS-Cloud/actions/runs/49989774532): v2.0 built and deployed via blue/green in **8 min 14 s** |
| Observability | Dashboard (ALB requests/5xx/p95, blue vs green targets, ECS, RDS) + 3 alarms → SNS email |
| Everything in Terraform | **63 resources** (5 bootstrap + 58 infra); `up.sh` built it all from nothing in **12 min 11 s**, no console |

Through the ALB's stable DNS name:

```text
GET /health                 {"status":"ok","version":"2.0"}
GET /properties/R100234     {"L_City":"San Leandro","L_Keyword2":4,"LM_Dec_3":2.0,"LM_Int2_3":1603,"L_SystemPrice":799000,...}
GET /properties?city=Irvine 50 listings
GET /properties/R999999     404
GET :8080/health (test listener, my IP only)  200
```

## Depth item 1: Blue/green deployment

ECS's built-in blue/green strategy (`deployment_configuration.strategy = "BLUE_GREEN"`, AWS provider v6) with two target groups, a production listener (:80), a test listener (:8080, my IP only) and a 5-minute bake time. Rollback is automatic if the deployment circuit breaker trips or the **ALB 5xx alarm** fires.

### A good deploy (zero downtime)

Forced deployment, `/health` polled every ~20 s throughout:

| Time | What happened |
| --- | --- |
| +0 s | `update-service`. Production rule: 100% to the current group. |
| ~+2 min | New tasks healthy in the other target group → **production shifted 100% at once** |
| +2 → +7 min | Bake time: old tasks still running, ready for rollback |
| **+7 min 29 s** | Deployment `SUCCESSFUL`; old tasks stopped. **Every `/health` check returned 200.** |

### A bad deploy (automatic rollback)

I pushed a version where `/health` still passes but `/properties?city=` queries a misspelled table, so it returns **500**. That's the kind of bug a health check can't catch. Traffic: 2 requests/s to `/properties?city=Irvine`, every response logged.

![Bad deploy -> 5xx alarm -> automatic rollback](./rollback-test.png)

| Time (CST) | Event |
| --- | --- |
| 00:20:19 | Pipeline starts the deployment ([run 49991018422](https://github.com/serene4444/IDX-Exchange-AWS-Cloud/actions/runs/49991018422)) |
| 00:22:17 | Broken version passes health checks → takes production traffic |
| 00:22:24 | First 500 |
| 00:25:18 | `propertylite-alb-5xx` alarm → ALARM |
| 00:25:30 | ECS starts the rollback: *"Service deployment rolled back because of one or more active alarms."* |
| 00:25:43 | Last 500: traffic is back on the old version |
| 00:26:23 | `ROLLBACK_SUCCESSFUL`. **The pipeline run failed**, as it should. |

**Measured:** users saw errors for **3 min 19 s** (241 of 504 requests). The rollback itself took **~12 s**; almost all of the window was **detection**: ALB metrics reach CloudWatch about a minute late, and the alarm needs a full 1-minute period. Then I reverted the commit and the pipeline shipped the fixed version ([run 49992055791](https://github.com/serene4444/IDX-Exchange-AWS-Cloud/actions/runs/49992055791)).

**Manual rollback:** `git revert <bad-commit>` and push. The pipeline rebuilds and deploys the previous code through the same blue/green path. (To skip the build, `aws ecs update-service --force-new-deployment` after re-tagging the previous `:<sha>` image as `:latest`.)

**What I'd improve:** catch it **before** any user sees it. ECS blue/green supports **lifecycle hooks**: a Lambda at `POST_TEST_TRAFFIC_SHIFT` could run smoke tests (including `/properties?city=`) against the **test listener** and fail the deployment while production is still 100% on the old version. That turns a 3-minute partial outage into zero errors.

## Depth item 2: Secrets Manager

RDS generates the master password and stores it in a Secrets Manager secret that RDS itself owns and rotates (`manage_master_user_password = true`). Nothing else ever holds the value.

| Where a password could leak | Evidence |
| --- | --- |
| Terraform code / repo | `git grep` for password-like literals: nothing. There's no password variable at all. |
| Terraform state (remote, S3) | `terraform state pull`: the only `password` attribute is `null` |
| Image | Dockerfile has no secret; the app reads `DB_PASSWORD` from its environment |
| Task definition | Only `"valueFrom": "arn:aws:secretsmanager:...:secret:rds!db-ea817dd5-...:password::"`. An ARN, not a value. |
| Who can read it | Only the execution role, only `secretsmanager:GetSecretValue`, only on that one secret ARN |
| Secret metadata | `OwningService: rds`, `RotationEnabled: true`, every **7 days** |

The proof that it works end to end: the seed task and both app tasks authenticated to RDS with that injected password, over TLS with certificate verification.

**Gap I found: rotation vs. running tasks.** RDS rotated the password **3 minutes after creating it** (23:54:57). ECS injects secrets **once, at task start**, so a task that started before a rotation keeps the old password and every query fails until the task is replaced. Here the app tasks started after the rotation, so it was fine, but after the next rotation (7 days) long-running tasks would break. Fixes, from simplest:

1. Redeploy after each rotation (EventBridge rule on the rotation event → `update-service --force-new-deployment`; blue/green makes that zero-downtime).
2. Have the app fetch the secret from Secrets Manager at connect time, with a short cache, and retry once on an auth error.

## Problems I hit (and fixed)

- **First-deployment 503.** On the service's very first deployment, ECS registered healthy tasks in the *green* target group but left the production rule at blue = 100, so the ALB returned 503. The first real blue/green deployment fixed the rule. [up.sh](./up.sh) now detects the 503 and runs that deployment automatically.
- **MySQL 8.0 costs extra now.** It left RDS standard support on 2026-07-31, so new instances pay Extended Support. I used 8.4 LTS on `db.t4g.micro`. (Errata #25.)
- **`aws ecs wait services-stable` lies about blue/green.** After an automatic rollback the service *is* stable (on the old version), so CI would report success for a failed deploy. The workflow now polls `list-service-deployments` and fails unless the deployment is `SUCCESSFUL`.

## Teardown

_TODO: fill in from down.sh: resources destroyed, time, leftover check._

## Final deliverable checklist

- [x] Architecture diagram of the final state: [architecture.md](./architecture.md)
- [x] Terraform that deploys the whole thing from scratch: [bootstrap/](./bootstrap/), [infra/](./infra/), [up.sh](./up.sh)
- [x] README with setup/teardown instructions (this file)
- [x] CloudWatch evidence: [rollback-test.png](./rollback-test.png), rendered by CloudWatch. _TODO: console screenshot of the `propertylite` dashboard during the walkthrough_
- [x] Write-up of both depth items with measurements (above)
- [ ] _TODO: 10-minute recorded walkthrough (link here)_. Needs the stack up: `./week-12/up.sh`, then show the architecture, a live deploy, the test listener, and the rollback.
- [ ] _TODO: 2–3 SAA-C03 practice exam scores + one sentence per missed question_
