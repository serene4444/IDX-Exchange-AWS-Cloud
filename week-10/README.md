# Week 10: CI/CD with GitHub Actions + OIDC

**Region:** us-east-1 · **Account:** `604531678534` (`intern01`) · **Date run:** 2026-12-16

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
| Actions run is green | ✅ [run 49972489685](https://github.com/serene4444/IDX-Exchange-AWS-Cloud/actions/runs/49972489685), 3.5 min, every step green |
| ECS service event "has started 1 tasks" at the same time | ✅ 22:03:24 started `f34b2e3d…`, 22:04:25 stopped the old task, 22:06:18 "deployment completed" |
| `week-09/task-ip.sh` (new task, new IP) shows `"version": "1.1"` | ✅ `{"status":"ok","version":"1.1"}` from the new IP `3.219.234.193` (old task was `54.237.194.156`) |

## What I changed from the handbook and why

- **Trust policy `sub` = `repo:serene4444@145931132/IDX-Exchange-AWS-Cloud@1384363457:ref:refs/heads/main`.** That's one repo, `main` only, in the format GitHub now actually sends (see Debug Lab 10.2 below). The handbook uses a different repo name and `:*`, which lets any branch, PR or tag in the repo deploy. Its own Common-mistakes list warns against that.
- **`actions/checkout@v7` and `configure-aws-credentials@v6`.** The `@v4` versions run on Node 20, which GitHub has deprecated; the first run warned about it.
- **An inline policy instead of `AmazonECS_FullAccess` + `AmazonEC2ContainerRegistryPowerUser`.** The role can push to the `property-api` repo and update/describe the one `property-api-service`, nothing else. Only `ecr:GetAuthorizationToken` is `*`, because AWS doesn't support scoping it to a repo.
- **`permissions:` on the job.** This gives `id-token: write` only to the job that needs it.
- **`aws-actions/amazon-ecr-login`** instead of hardcoding the registry URL.
- **Images are tagged `:latest` and `:<commit-sha>`**, so every deploy can be traced back to a commit and rolled back to.
- **`aws ecs wait services-stable`** at the end. `update-service` returns as soon as the deployment _starts_, so without the wait a crashing image still gives a green run.
- **A `paths:` filter + `workflow_dispatch`.** README-only commits don't trigger a deploy, which would fail after teardown. The workflow can also be run by hand from the Actions tab.

## Why OIDC is safer than access keys in GitHub secrets

The old way to let GitHub Actions deploy to AWS is to create an IAM user, generate an access key, and paste it into the repo's secrets. That key is a password that never expires on its own. It's valid until someone remembers to rotate or delete it, which in practice can be years. Anything that leaks it has the same access my pipeline has, for as long as the key lives. That could be a debug `echo` in a log, a malicious third-party action, or someone with access to the repo settings.

With OIDC, there is **no stored secret at all**. My repo's secrets page is empty. Here's what happens on every run instead:

1. The job asks GitHub for an identity token. It can only do that because the job has `permissions: id-token: write`.
2. GitHub signs a short JWT that says *who* is asking: `aud: sts.amazonaws.com`, and a `sub` naming the exact repo and branch.
3. AWS STS checks the signature against the OIDC provider I registered, then compares `aud` and `sub` with the role's trust policy.
4. If both match exactly, STS returns credentials that expire after about an hour. If not, `AssumeRoleWithWebIdentity` is denied.

Why that's safer:

- **Nothing long-lived to steal.** Even if a run's credentials leaked, they'd be useless within the hour.
- **Access is tied to _where_ the code runs, not to who holds a key.** Only `main` of this repo can assume the role. A fork, a pull request, another branch or another repo gets a different `sub`, and STS says no. I saw how strict this is firsthand: my first run was denied because GitHub's `sub` had numeric IDs in it that my policy didn't expect (Debug Lab 10.2 below).
- **The IDs protect against a renamed or recreated repo.** If this repo were deleted and someone created a new one with the same name, it would have a different repo ID and couldn't use my role.
- **Least privilege is easy to keep.** The role can push to one ECR repo and update one ECS service. Even a fully valid token can't touch anything else in the account.
- **Nothing to rotate, and easy to revoke.** Deleting the role or the OIDC provider cuts off access immediately. There are no copies of a key floating around.
- **Better audit trail.** CloudTrail logs every `AssumeRoleWithWebIdentity` with the repo and branch in it, including the failed attempts. That's how I found the `sub` mismatch.

## Debug Lab 10.2: can't assume the role

This happened for real on the first pipeline run, with no need to break anything on purpose.

**Symptom:** [run 49972017043](https://github.com/serene4444/IDX-Exchange-AWS-Cloud/actions/runs/49972017043) failed at `configure-aws-credentials` with `Could not assume role with OIDC: Not authorized to perform sts:AssumeRoleWithWebIdentity`.

**Diagnosis:**
1. **GitHub side first** (the lab's advice): the job has `permissions: id-token: write`, and the action got far enough to call STS, so GitHub did issue a token.
2. **AWS side:** the trust policy's `aud` was `sts.amazonaws.com`, correct. The `sub` was `repo:serene4444/IDX-Exchange-AWS-Cloud:ref:refs/heads/main`, which looked correct.
3. **CloudTrail** → `AssumeRoleWithWebIdentity` events showed `AccessDenied`, and `userIdentity.userName` showed the `sub` GitHub actually sent:
   ```
   repo:serene4444@145931132/IDX-Exchange-AWS-Cloud@1384363457:ref:refs/heads/main
   ```
   GitHub now includes the owner's and repo's numeric IDs in the claim. `StringEquals` compares the whole string, so the old format never matched.

**Fix:** set `github_repo` in [main.tf](./main.tf) to `serene4444@145931132/IDX-Exchange-AWS-Cloud@1384363457` and `terraform apply` (1 changed). The next run went green.

**Lesson:** don't guess what's in the token. CloudTrail records the exact `sub` of every failed `AssumeRoleWithWebIdentity`, and that's the string the trust policy has to match. The IDs are also a security improvement: if this repo were deleted and someone recreated it under the same name, it would get new IDs and couldn't assume the role.

**The handbook's root cause, tested:** I moved `permissions:` to the workflow level only (none on the job) and pushed. [Run 49974098755](https://github.com/serene4444/IDX-Exchange-AWS-Cloud/actions/runs/49974098755) was **green**: workflow-level permissions _do_ apply to jobs without their own block. I put the block back on the job anyway, because it gives `id-token: write` to only the job that needs it.

## Cleanup

`terraform destroy` in `week-10/` removes the role and the OIDC provider. Run it with the Week 9 teardown.
