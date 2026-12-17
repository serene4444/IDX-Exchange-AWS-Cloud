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

![Running task: CLI capture](./running-task.png)

_CLI capture rendered from the real command output at 22:32 CST (after the Week 10 deploys, so it's task `89726878…` serving v1.1). TODO: add an ECS console screenshot of the task page as `running-task-console.png`._

## Debug Lab 9.2: ECS task won't stay running

**How I broke it:** detached `AmazonECSTaskExecutionRolePolicy` from `ecs-task-execution-role` with the CLI (the same as removing it by hand in the console), then forced a new deployment.

**Stopped reason** (ECS → training-cluster → Tasks → Stopped), `stopCode: TaskFailedToStart`:

```text
ResourceInitializationError: unable to pull secrets or registry auth: execution resource retrieval failed:
unable to retrieve ecr registry auth: ... api error AccessDeniedException:
User: arn:aws:sts::604531678534:assumed-role/ecs-task-execution-role/2aeaba95... is not authorized to
perform: ecr:GetAuthorizationToken on resource: * because no identity-based policy allows the
ecr:GetAuthorizationToken action
```

**Container logs:** none. The task failed while ECS was preparing it, before the container existed, so nothing reached `/ecs/property-api`. For this cause, the Stopped reason is the only evidence.

**What users saw:** nothing. ECS kept the old task running (`runningCount` stayed `1`), because the new one never became healthy. Without a deployment circuit breaker, though, ECS keeps launching and failing new tasks forever.

**Fix:** `terraform apply`. The plan showed `aws_iam_role_policy_attachment.ecs_execution will be created`: the same drift detection as Week 8. A new deployment was stable 171 s later, still returning `{"status":"ok","version":"1.1"}`.

**Lesson:** the Stopped reason names the missing permission and the exact role. "Task failed" isn't the answer. The execution role (what ECS uses to _start_ the task) is separate from a task role (what the app uses at runtime), and this error is always the execution role.

## EC2 (Week 3) vs Fargate (this week)

| | EC2 + user data | ECS Fargate |
| --- | --- | --- |
| What I manage | The OS, patches, Python install, the process (`nohup`) | Only the image |
| After a reboot / crash | App doesn't restart (`nohup` doesn't survive a reboot) | ECS replaces the task to keep `desired_count` |
| Deploying a change | SSH in or rebuild the instance | Push a new image, force a new deployment |
| Unit of billing | Instance-hours, even when idle | vCPU + memory per second the task runs |

## Cleanup

Torn down 2026-12-16 after Weeks 10 and 11 (they used this same service): `./week-11/teardown-monitoring.sh`, `terraform destroy` in `week-10/`, then [teardown.sh](./teardown.sh). Terraform destroyed 24 resources; the ECR repo and the Container Insights log group were deleted, and the leftover check was empty.
