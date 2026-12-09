# Handoff to Claude Code #10 — M3 on AWS: infrastructure, first deploy, backups

**From:** Claude Project (Planner)
**Date:** 2026-12-08
**Status:** DRAFT until the owner approves it (owner, date).
**Builds on:** `M3_SCOPE.md` §7 rows 5–7 (INF1, DEP1, BK1), D-042–D-053. The next handoff (#11) covers DS1 (demo and cost safety), PRIV1 (privacy basics), IOS1 (iPhone production build), OPS1 (go-live check and docs) and the milestone close.
**Why this batch:** it takes the server from "image passes CI" to "live behind CloudFront, deployed by GitHub with no keys, backed up and restorable". Nobody real is invited until #11 (DS1 and PRIV1 first).

## Values already settled (use these, don't re-ask)

| Item | Value |
|---|---|
| AWS account | New AWS experience, a project on the Paid plan, signed in with the owner's AWS Builder ID; $20 spend limit with only "Stop new resource launches"; no advanced features (D-050) |
| Region | **us-east-2** for everything; the project can't use other Regions |
| Owner's CLI | AWS CLI ≥ 2.32 with `aws login --region us-east-2` (temporary credentials, no access keys) |
| Domain | `siobhan-ebert.dev` at **Cloudflare** (D-052); no Route 53 |
| Origin name | `origin.budgetbuddy.siobhan-ebert.dev` → the server's Elastic IP, **DNS only (grey cloud)**, record added by hand |
| Public API address | CloudFront's default `https://dxxxx.cloudfront.net` (D-050), API only (D-053) |
| Origin check | `X-Origin-Verify` secret header plus `CloudFront-Viewer-Address` (D-051) |
| Certificate | Caddy via DNS with `caddy-dns/cloudflare` and the owner's scoped token (D-052) |
| Who runs AWS | **The owner, always** (D-049). The Builder writes, explains and lints; it makes no AWS calls |

## Before you start (owner)

1. **AWS0 (#81):** confirm the remaining boxes: MFA on the Builder ID, the Anthropic spend limit, Apple Developer enrolment started. Domain and forecast alert are done (domain registered; alert skipped because the $20 limit's 50/75/90% emails cover it).
2. **Docker Desktop running**, and `aws sts get-caller-identity` shows the project account.
3. Save this file as `bb-server/docs/product/HANDOFF_CLAUDE_CODE_10.md`, start a **new** Claude Code session from `~/budget-buddy-app`, and paste the prompt below.

---

## Prompt for Claude Code

> **Context.** M3 so far: DK1, DK2, Ruby 3.3.14 and WEB0 are merged; D-051 (origin secret), D-052 (domain at Cloudflare, Caddy certificate through DNS) and D-053 (no web demo in M3) are approved. This handoff is `docs/product/HANDOFF_CLAUDE_CODE_10.md`: INF1 #82 → DEP1 #83 → BK1 #84. Read only what each step needs: `CLAUDE.md`, the latest `docs/PROGRESS.md` entries, issue #32, `M3_SCOPE.md` §4 and §7 rows 5–7, and D-042–D-053 by ID. The settled values table at the top of the handoff is authoritative; don't re-ask those.
> **Ground rules as always:** no commits, pushes, issues or PRs without my explicit OK each time; development data stays synthetic, and production data never reaches this machine, issues, PRs, logs or reports; never print secrets. **You make no AWS calls (D-049).** You write the template, workflows and scripts, lint them, and give me each command to run with what to look for. When I paste output back, it will be non-secret (stack outputs, IDs, status). If any command would print a secret, warn me before I run it.
> **Learning (D-049):** each of the three PRs adds its section to `docs/INFRA_STUDY_NOTES.md` (concept, how we use it, trade-off and alternative, commands I ran, 5 interview questions with short model answers), and the understanding check asks me to explain the concept back.
> **Work lean:** as in #09; reports ≤ 15 lines plus the Owner action block; one decision at a time, with a recommendation.
>
> **Order (one PR per numbered item, each closing its issue; stop after each):**
>
> 1. **INF1 (infrastructure as code, #82).** One CloudFormation template, `infra/bb-prod.yaml`, stack name `bb-prod`, us-east-2. `cfn-lint` runs in CI (no AWS credentials needed). Contents per scope row 5, plus these specifics:
>    - **GitHub OIDC provider and `bb-server-deploy` role:** trust only `repo:itsgivingchaotica/budget-buddy-server:environment:production` with audience `sts.amazonaws.com`. Permissions: push to the two ECR repositories below; `ssm:SendCommand` with `AWS-RunShellScript` on the one instance (by ARN or tag); read that command's result. Nothing else.
>    - **ECR:** settle D-052's open point. I recommend two repositories, `bb-app` and `bb-caddy` (the custom Caddy build), both with immutable tags, basic scan on push, and a lifecycle rule keeping the last 5 images. Say if you'd rather do it differently.
>    - **Instance:** t4g.micro, Amazon Linux 2023 arm64 (latest AMI from the public SSM parameter), 20 GB gp3 **encrypted**, **IMDSv2 required with hop limit 1** (containers don't need AWS credentials; only the host scripts do), no key pair, Elastic IP. User data installs Docker and the Compose plugin and creates a 1 GB swap file; SSM Agent comes with the AMI.
>    - **Instance role `bb-server-instance`:** pull from both ECR repositories; `AmazonSSMManagedInstanceCore`; read `/bb/prod/*` parameters (and `kms:Decrypt` for the default SSM key, if needed for SecureString); `s3:PutObject` only (no Get, no Delete, no List) on the backup bucket's `daily/` and `predeploy/` prefixes; `kms:GenerateDataKey` (not Decrypt) on the backup key.
>    - **Security group:** inbound 443 only from the managed prefix list `com.amazonaws.global.cloudfront.origin-facing`; no port 22; outbound open (Anthropic, Kinde, Cloudflare's API for the certificate, ECR, SSM).
>    - **Backup bucket:** Block Public Access, versioning, SSE-KMS with the customer-managed key and a Bucket Key, a policy denying non-TLS requests, and lifecycle: current dumps expire after 30 days, noncurrent versions after 7.
>    - **KMS key:** key policy lets the account administer it, the instance role only `GenerateDataKey`, and the owner decrypt. Check whether automatic rotation adds a monthly charge before turning it on, and tell me the cost either way.
>    - **CloudFront (API only, D-053):** origin `origin.budgetbuddy.siobhan-ebert.dev`, HTTPS only, TLS 1.2+; caching disabled; all methods allowed; viewer protocol HTTPS only; Price Class 100; access logs off (cost). Origin custom header `X-Origin-Verify` (D-051). **Watch two pitfalls:** (a) don't forward the viewer's `Host` header, or Caddy sees `dxxxx.cloudfront.net` instead of the origin name and TLS fails; use an origin request policy with all viewer headers except Host, plus `CloudFront-Viewer-Address`; (b) check whether CloudFront's custom header can take a Parameter Store dynamic reference; if not, pass the secret as a `NoEcho` template parameter that I supply at deploy time, and note in the study notes that it's visible in the distribution's config to anyone with CloudFront read access.
>    - **Parameter Store:** CloudFormation can't create SecureString parameters, so the template creates none. Instead, write `infra/PARAMETERS.md`: every `/bb/prod/*` name the production Compose file and scripts read (derive the list from `compose.production.yaml`, `.env.example` and the D-051/D-052 entries), what each holds, and the exact `aws ssm put-parameter --type SecureString` command for each, using `read -s` so values never land in shell history or the terminal. The Kinde values must be the **production** Kinde application with self sign-up closed (D-047), and `ANTHROPIC_API_KEY` a key used only for production.
>    - **Outputs:** Elastic IP, distribution domain name, instance ID, both ECR repository URIs, backup bucket name, KMS key ARN, deploy role ARN. No secrets in outputs.
>    - **Prices:** re-check this design's monthly cost at us-east-2 prices and put the table in the PR.
>    - **Docs leftovers (from the Planner's review), in this PR:** remove the glossary's duplicate "Last updated" line (line 8); update D-000's doc map (handoffs up to #10, add `M3_SCOPE.md`); in `M3_SCOPE.md`, replace "budget alerts $10/$14" (AWS0 row and §5) with "forecast alert skipped; the $20 spend limit emails at 50/75/90%", and correct the INF1 glossary row (no DNS; CloudFront and Elastic IP instead).
>
>    **My owner steps after you report, in this order** (give me the exact commands and what success looks like):
>    1. Create a change set and read it with you before executing: `aws cloudformation deploy --no-execute-changeset …`, then describe it, then execute.
>    2. At Cloudflare: add the A record `origin.budgetbuddy` → Elastic IP, DNS only (grey cloud).
>    3. At Cloudflare: create the token (Zone → Zone → Read and Zone → DNS → Edit, `siobhan-ebert.dev` only, client IP filtering = Elastic IP).
>    4. Put every parameter from `infra/PARAMETERS.md`, including the token and both D-051 secrets.
>    5. In GitHub: create the `production` environment, restricted to `main`, with the deploy role ARN, region and repository URIs as **variables** (none are secrets).
>    6. Paste the stack outputs back to you.
>
> 2. **DEP1 (server deploy pipeline, #83).** Per scope row 6 and D-044:
>    - `deploy.yml`: runs only after CI passes on `main`; `environment: production`; OIDC to `bb-server-deploy`; builds `bb-app` and `bb-caddy` for arm64 on `ubuntu-24.04-arm`; pushes SHA tags; sends `deploy/deploy.sh <sha>` through SSM and fails the workflow if the script fails.
>    - `deploy/deploy.sh` on the instance: fetch `/bb/prod/*` into a root-only env file (mode 600) → **pre-deploy backup** (`bin/backup predeploy`; skipped only when no database exists yet, on the very first deploy) → pull → migrations once (one-off container; `MIGRATE_ON_BOOT` stays off) → `docker compose up -d` → `/up` check → roll back to the previous SHA if the check fails.
>    - **`bin/backup` is written here**, because exit criterion 3 needs the pre-deploy backup; BK1 adds the nightly timer and the restore drill.
>    - **Production seeding:** reference data only (categories). No demo generator or demo user in production; DS1 creates the demo account in #11.
>    - Postgres image pinned to an exact 17.x version (the DK1 review note).
>    - **A safe rollback test** that I can run once, proposed by you (for example, a branch build whose `/up` fails on purpose, deployed by hand through the same script).
>    - Acceptance (scope row 6 + exit criterion 3): a merge to `main` is live in under 10 minutes; `curl -i https://<distribution>/up` returns 200 from my Mac; a request straight to the Elastic IP is refused; the rollback test rolls back; the credential report shows 0 access keys.
>
> 3. **BK1 (encrypted backups and restore drill, #84).** Per scope row 7 and D-046:
>    - A systemd timer runs `bin/backup daily` every night (pick a time outside my likely use, e.g. 3:00 AM Eastern), uploading with SSE-KMS under the backup key.
>    - **Restore drill without the instance's permissions:** the instance can't read or decrypt backups, by design. Proposed approach (confirm or improve it): I run `aws s3 presign` on my Mac for the latest dump with a 5-minute expiry; in a Session Manager shell on the instance, `bin/restore-drill <presigned-url>` downloads it straight onto the instance, restores it into a throwaway Postgres container, compares row counts and per-table checksums with production, prints pass/fail only, and removes the container and file. The dump never touches my Mac.
>    - Acceptance (scope row 7 + exit criterion 5): last night's object exists and shows the KMS key; the instance is refused when it tries to read or delete a backup (I run those two commands as the proof); the drill passes and is logged in `PROGRESS.md`.
>
> **Stop after each item** with the short report and wait for my OK.

---

## What comes back to the Planner

- After INF1: the us-east-2 cost table, the KMS rotation answer, how the D-051 secret reaches CloudFront (dynamic reference or `NoEcho`), the ECR layout, and the stack outputs that aren't sensitive (distribution domain, region).
- After DEP1: the first deploy's time from merge to live, and the rollback test result.
- After BK1: the restore drill result and the first two or three days of actual AWS spend from AWS Settings → Billing.
- Any deviation from the scope, for the decision log.

## Next: Handoff #11 (draft after #10)

DS1 (global AI cap, scoped demo reset, demo account in production) → PRIV1 (privacy note, export and delete tasks) → IOS1 (production build, TestFlight for you and testers, external testing for reviewers) → OPS1 (runbook, as-built docs, recorded demo, IPv6 check, cost check) → M3 close. Real data waits for M4's importers (IMP1 Venmo, IMP2 bank profiles), so Q-44 (your banks and each export's header row) is needed before that spec.
