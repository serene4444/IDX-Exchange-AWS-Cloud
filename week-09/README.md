# Week 09: Containers & Orchestration (Docker, ECR, ECS Fargate)

**Region:** us-east-1 · **Account:** `604531678534`, through the `intern01` AWS SSO profile · **Date run:** 2026-12-16 · **Terraform** with AWS provider ~> 5.0

> Sign in first with `aws sso login --profile intern01`, and start Docker Desktop. Run the scripts from Git Bash.

## Lab 9.1: PropertyLite on ECS Fargate

| File | What it is |
| --- | --- |
| [Dockerfile](./Dockerfile) | Copy of [propertylite/Dockerfile](../propertylite/Dockerfile), the one CI builds from |
| [main.tf](./main.tf) | VPC, security group, ECS cluster, execution role, log group, task definition, service |
| [task-definition.json](./task-definition.json) | The task definition as AWS registered it, exported by `build.sh` |
| [build.sh](./build.sh) | ECR repo → `docker build` / `push` → `terraform apply` → wait → verify |
| [task-ip.sh](./task-ip.sh) | Finds the running task's public IP and curls `/health` |
| [teardown.sh](./teardown.sh) | `terraform destroy` + delete the ECR repo + leftover check |

```bash
./week-09/build.sh       # type "yes" at the Terraform prompt
./week-09/task-ip.sh     # any time later, e.g. after a deploy
```

### What I changed from the handbook and why

- **Dockerfile `COPY app.py rets_property_sample.csv ./`.** The handbook writes `.`. With two or more source files, Docker requires the destination to be a directory ending in `/`, so the handbook's version fails to build.
- **Dependencies get their own layer.** `requirements.txt` is copied and installed before `app.py`, so editing the app doesn't reinstall Flask on every build.
- **`PYTHONUNBUFFERED=1`**, so Flask's log lines reach CloudWatch immediately instead of sitting in a buffer.
- **Its own VPC module block** (`training-vpc-ecs`). Week 8's VPC is destroyed, so there's no `module.vpc` to reference. NAT is off because the task runs in a public subnet with a public IP.
- **A security group allowing 8080 from my IP only.** The handbook's service has no `security_groups`, so the task gets the VPC's default SG, which only allows traffic from itself. The final `curl` would time out.
- **A CloudWatch log group + `awslogs` driver.** Debug Lab 9.2 says to read the container logs, but the handbook's task definition never sends them anywhere.
- **The image URI is built from `aws_caller_identity`**, so no account ID is hardcoded.
- **`depends_on` the execution-role policy attachment**, so the first task can't start before the role is allowed to pull from ECR.
- **Container Insights is enabled on the cluster** (added for Week 11).

## Results

`terraform apply`: **24 resources added**. `aws ecs wait services-stable` returned right after.

| Check | Result |
| --- | --- |
| `describe-services` → `runningCount` | `1` |
| `list-tasks` shows one RUNNING task | ✅ `task/training-cluster/8f85c339…`, public IP `54.237.194.156` |
| `curl http://<task-ip>:8080/health` | `{"status":"ok"}` |
| `curl http://<task-ip>:8080/properties/R100234` | `{"L_City":"Sacramento","L_ListingID":"R100234","L_SystemPrice":"450000",…}` |

### Problem I hit: `docker login` to ECR fails on Windows

`aws ecr get-login-password | docker login ...` failed with *"error storing credentials ... The stub received bad data"*. Docker Desktop's credential store (`credsStore: desktop`) saves the password in Windows Credential Manager, and the ECR token is too long for it. The push then failed with `no basic auth credentials`.

**Fix used in [build.sh](./build.sh):** a throwaway `DOCKER_CONFIG` folder whose `config.json` already contains the ECR token under `auths`. When the config has `auths`, Docker reads them from the file and never calls Credential Manager. My normal `~/.docker/config.json` is untouched. (`DOCKER_HOST` points at Docker Desktop's engine pipe, because the throwaway config has no `currentContext`.)

Screenshot: _TODO `running-task.png`, the ECS console task page + the curl output_

## Debug Lab 9.2: ECS task won't stay running

_TODO: reproduce it._ Comment out `aws_iam_role_policy_attachment.ecs_execution` (and the `depends_on` that points at it), then `terraform apply`. In ECS → training-cluster → Tasks → Stopped, read the **Stopped reason**. Restore the attachment and apply again.

- Stopped reason I saw: _TODO_
- What the container logs showed: _TODO_
- Lesson: _TODO, in my own words_

## EC2 (Week 3) vs Fargate (this week)

| | EC2 + user data | ECS Fargate |
| --- | --- | --- |
| What I manage | The OS, patches, Python install, the process (`nohup`) | Only the image |
| After a reboot / crash | App doesn't restart (`nohup` doesn't survive a reboot) | ECS replaces the task to keep `desired_count` |
| Deploying a change | SSH in or rebuild the instance | Push a new image, force a new deployment |
| Unit of billing | Instance-hours, even when idle | vCPU + memory per second the task runs |

## Cleanup

Not yet: Weeks 10 and 11 use this same service. When they're done: `./week-09/teardown.sh`.
