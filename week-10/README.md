# Week 10: CI/CD with GitHub Actions + OIDC

**Region:** us-east-1 · **Account:** `604531678534` (`intern01`) · **Date run:** _TODO_

## Where the workflow lives

The handbook's deliverable is `week-10/.github/workflows/deploy.yml`, but **GitHub only runs workflows from `.github/workflows/` at the repo root.** A copy under `week-10/` would never trigger. The real file is [.github/workflows/deploy.yml](../.github/workflows/deploy.yml).

| File | What it is |
| --- | --- |
| [main.tf](./main.tf) | GitHub OIDC identity provider + `github-actions-deploy-role` + its least-privilege policy |
| [../.github/workflows/deploy.yml](../.github/workflows/deploy.yml) | Build → push to ECR → force a new ECS deployment → wait until stable |

## Lab 10.1 steps

Prerequisite: the Week 9 stack is up (`week-09/build.sh`). The pipeline deploys to that cluster and service.

```bash
cd week-10
terraform init
terraform apply          # output role_arn must match ROLE_ARN in deploy.yml
```

If `apply` says the OIDC provider already exists (only one is allowed per account), import it:

```bash
terraform import aws_iam_openid_connect_provider.github \
  arn:aws:iam::604531678534:oidc-provider/token.actions.githubusercontent.com
```

Step 69: change `/health` in [propertylite/app.py](../propertylite/app.py) to return `version="1.1"`, commit, push to `main`, and then check:

| Check | Result |
| --- | --- |
| Actions run is green | _TODO, link to the run_ |
| ECS service event "has started 1 tasks" at the same time | _TODO_ |
| `week-09/task-ip.sh` (new task, new IP) shows `"version": "1.1"` | _TODO_ |

## What I changed from the handbook and why

- **Trust policy `sub` = `repo:serene4444/IDX-Exchange-AWS-Cloud:ref:refs/heads/main`.** The handbook uses a different repo name and `:*`, which lets any branch, PR or tag in the repo deploy. Its own Common-mistakes list warns against that.
- **An inline policy instead of `AmazonECS_FullAccess` + `AmazonEC2ContainerRegistryPowerUser`.** The role can push to the `property-api` repo and update/describe the one `property-api-service`, nothing else. Only `ecr:GetAuthorizationToken` is `*`, because AWS doesn't support scoping it to a repo.
- **`permissions:` on the job.** This gives `id-token: write` only to the job that needs it.
- **`aws-actions/amazon-ecr-login`** instead of hardcoding the registry URL.
- **Images are tagged `:latest` and `:<commit-sha>`**, so every deploy can be traced back to a commit and rolled back to.
- **`aws ecs wait services-stable`** at the end. `update-service` returns as soon as the deployment _starts_, so without the wait a crashing image still gives a green run.
- **A `paths:` filter + `workflow_dispatch`.** README-only commits don't trigger a deploy, which would fail after teardown. The workflow can also be run by hand from the Actions tab.

## Why OIDC is safer than access keys in GitHub secrets

_TODO: rewrite in my own words. Points to cover:_

- **Nothing long-lived to steal.** An access key works until someone rotates it, possibly years. If it leaks through a log, a fork, a compromised action or a copied secret, the attacker has standing access. With OIDC, GitHub signs a token per job; AWS STS exchanges it for credentials that expire in about an hour.
- **The trust is scoped to _where_ the code runs.** AWS checks the token's `aud` (`sts.amazonaws.com`) and `sub` (this repo, `main` branch). A fork, another branch or another repo gets a token with a different `sub`, and `AssumeRoleWithWebIdentity` is denied.
- **No rotation chores.** Nobody has to rotate, store or revoke keys. Remove the role or the provider and access is gone.
- **Auditable.** CloudTrail shows each `AssumeRoleWithWebIdentity` with the repo and ref, instead of one IAM user doing everything.

## Debug Lab 10.2: can't assume the role

_TODO: reproduce._ Two ways to break it, one at a time, using **Actions → Run workflow**:

1. Remove `id-token: write` from the job's `permissions:`. Expected: `configure-aws-credentials` fails before it reaches AWS, because GitHub won't issue a token.
2. Put it back, and change the trust policy's `sub` to another branch (`refs/heads/dev`) and `terraform apply`. Expected: `Not authorized to perform sts:AssumeRoleWithWebIdentity`, the handbook's symptom.

Also test the handbook's root cause: move `permissions:` to the workflow level only. As I understand GitHub's docs, workflow-level permissions _do_ apply to every job that doesn't set its own, so I expect this to still work. If it does, add it to the errata.

- Error I saw: _TODO_
- Lesson: _TODO_

## Cleanup

`terraform destroy` in `week-10/` removes the role and the OIDC provider. Run it with the Week 9 teardown.
