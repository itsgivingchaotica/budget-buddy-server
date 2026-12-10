# Budget Buddy — M3 scope: deploy (demo at L0, real use at L1)

**Status:** Approved (owner, 2026-12-05) · PR #90. The owner accepted every recommendation, added real use, and answered Q-37–Q-43 and Q-45–Q-46 (§12); Q-44 stays open for M4.
**Traceability:** D-016 (skills to showcase, v1 rows; AWS under $15/month), D-029 (L0, designed for L1), MVP_SCOPE §7 (v1) and §8 (non-goals), status issue #32. **Task issues:** docs PR #78 · DK1 #79 · DK2 #80 (after #30, Ruby 3.3.x) · WEB0 native#62 · AWS0 #81 · INF1 #82 · DEP1 #83 · BK1 #84 · DS1 #85 · PRIV1 #86 · IOS1 native#63 · OPS1 #87; M4: IMP1 #88 · IMP2 #89 · WEB1 native#64 · WEB2 native#65 (D-053) (server = budget-buddy-server, native = budget-buddy-native).
**Prices:** checked 2026-12-05, us-east-1, on-demand, from AWS pricing pages and price trackers. Re-check before launch.

### Owner direction (2026-12-05)

1. All recommendations accepted: a domain (Q-37), closed sign-up with a shared demo account (Q-38), CloudFormation (Q-40).
2. No usable AWS account (none, or a closed one): open a **new** account (Q-39 → AWS0).
3. **New:** the owner will use the app on her iPhone **with real account data**, and so will 1–3 other people. Demos with several user stories must keep working.
4. Apple Developer Program: yes (Q-41). Imports: **bank accounts and Venmo are both core**; PayPal and Cash App follow (Q-42). D-048 approved (Q-43).

Item 3 changes the level for production: see **D-048**. Development, CI and evals stay synthetic-only (PO-11 unchanged).

---

## 1. Goal

- **Demo:** a reviewer watches the recorded walkthrough, or installs the app through TestFlight, signs in to the demo account and walks the demo script's user stories on demo data (D-053: the browser demo moved to M4).
- **Real use:** the owner and up to 3 invited people use the iPhone app every day on their own real data. That data is encrypted in transit and at rest, backed up, never copied to a development machine, and can be exported or deleted on request.
- **Delivery:** every merge to `main` deploys itself through GitHub Actions with no stored AWS keys. The AWS bill stays under $15/month.

## 2. What exists today (checked in the repos, 2026-12-05)

| Fact                                                                                                | Where                                 | Why it matters for M3                                                                                |
| --------------------------------------------------------------------------------------------------- | ------------------------------------- | ---------------------------------------------------------------------------------------------------- |
| Rails 7.1 API, one Puma process, **no background job backend**                                      | `Gemfile`, `app/jobs`                 | One small server is enough.                                                                          |
| Rails-generated multi-stage `Dockerfile`, non-root user; entrypoint runs `db:prepare` on boot       | `Dockerfile`, `bin/docker-entrypoint` | Base for the production image. Migrations move to a deploy step.                                     |
| CI: Rails tests on `ubuntu-24.04` with **Postgres 17**; no secrets                                  | `.github/workflows/ci.yml`            | Compose uses Postgres 17 too (the Mac runs 14).                                                      |
| `force_ssl = true`; `config.hosts` not set                                                          | `config/environments/production.rb`   | Needs `assume_ssl` and a `/up` exception behind a proxy; hosts must be set.                          |
| **Rack::Attack per-IP throttle, in-memory store**                                                   | `config/initializers/rack_attack.rb`  | Behind CloudFront every request comes from a CloudFront IP: resolve the real client IP first.        |
| Per-user daily AI cap (`AI_DAILY_TOKEN_CAP`, default 200,000); **no global cap**                    | `app/services/ai_budget.rb`           | Add a global cap (DS1).                                                                              |
| CORS exact-origin only via `CORS_ORIGINS`, empty in production                                      | `config/initializers/cors.rb`         | Same-origin routing (D-043) means production needs no CORS origins.                                  |
| Ownership rules on every endpoint, ownership-matrix tests (S3, S3-L)                                | server tests                          | Real users and the demo account can safely share one database: this is what makes D-048 affordable.  |
| **CSV import accepts one generic format** (MVP cut; "real Venmo and bank CSV formats" is a v1 item) | MVP_SCOPE §6–7                        | **Real exports won't import as-is** (Q-42, IMP1–IMP2).                                               |
| Categorization fallback sends transaction text to Claude (as data, never instructions)              | TARGET_MVP_ARCHITECTURE §5            | With real data, merchant descriptions go to Anthropic: users must be told (PRIV1).                   |
| Client: Expo SDK 54, `react-native-web`, `web.output: "static"`; Kinde React Native SDK             | client `package.json`, `app.json`     | Kinde's RN/Expo SDK has no web support → WEB0 spike. The iPhone app needs a production build (IOS1). |

## 3. Hosting decision — D-042 (accepted direction)

| Option                                                      | Monthly (API + DB)                                                   | No stored keys?                         | Verdict                                               |
| ----------------------------------------------------------- | -------------------------------------------------------------------- | --------------------------------------- | ----------------------------------------------------- |
| **A. One EC2 t4g.micro, Docker Compose (Rails + Postgres)** | t4g.micro $6.13 + public IPv4 $3.65 + 20 GB gp3 $1.60 = **≈ $11.40** | Yes                                     | **Chosen**                                            |
| B. Lightsail 1 GB + Compose                                 | $7                                                                   | No (no IAM role on Lightsail instances) | Breaks D-016                                          |
| C. EC2 + RDS db.t4g.micro                                   | ≈ $25                                                                | Yes                                     | Over budget; the L2 path, or sooner if real use grows |
| D. ECS Express / Fargate + RDS                              | > $30 (the ALB alone is ≈ $16.43)                                    | Yes                                     | Over budget                                           |
| E. App Runner                                               | —                                                                    | —                                       | Closed to new customers since 2026-04-30              |

**Why A, even with real data:** with 1–4 real users the risk isn't load, it's losing or leaking data. A covers that with encryption at rest and in transit, a pre-deploy backup plus nightly backups, a tested restore, and no keys or SSH. RDS would add point-in-time recovery for about $12 more a month, which breaks the budget. Accepted trade-off: at worst, a day of changes is lost (recovery point ≤ 24 hours, or since the last deploy). Users can always re-import their CSVs, because the bank still holds the source data.

**Memory:** 1 GiB with Puma 1 worker × 3 threads, a small Postgres, and a 1 GB swap file. DK2 measures it. The t4g.small free trial ends 2026-12-31: don't build on it.

## 4. Decisions D-043 to D-050

**D-043 — One CloudFront distribution, same origin, HTTPS end to end.** One URL: CloudFront's default address (D-050). In M3, CloudFront fronts the API only (D-053): the EC2 server is the one origin, with caching disabled, forwarding `Authorization` and query strings. The iPhone app calls the same API URL. Caddy on the server holds a Let's Encrypt certificate for the origin name (obtained through DNS at Cloudflare, D-052), and CloudFront → origin is **HTTPS only** (required now that real data flows: Q-37 = yes). The security group only accepts CloudFront's managed prefix list; there's no SSH port. Production needs no CORS origins.

**D-044 — Deploys with GitHub OIDC and SSM, no keys, no SSH.**

- One IAM OIDC provider for GitHub. One deploy role in M3 (D-053), trusted only for `repo:itsgivingchaotica/<repo>:environment:production` (a GitHub environment that only `main` can deploy to):
  - `bb-server-deploy`: push to the one ECR repository; `ssm:SendCommand` with one document on the one tagged instance; read the command's result.
  - `bb-web-deploy` (sync the web build, create invalidations): moved to M4 with WEB2 (D-053).
- Instance role `bb-server-instance`: pull from ECR; SSM managed-instance core (Session Manager replaces SSH); read `/bb/prod/*` parameters; write (not read, not delete) to the backup bucket; KMS `GenerateDataKey` (not `Decrypt`) on the backup key.
- Server flow: CI green on `main` → build an **arm64** image on the free `ubuntu-24.04-arm` runner → push to ECR tagged with the commit SHA (immutable tags, keep the last 5) → SSM runs `deploy.sh <sha>`: **backup first** (D-046), pull, run migrations once, `docker compose up -d`, check `/up`, roll back to the previous SHA if the check fails.
- Proof for the README: the IAM credential report shows **zero access keys**.

**D-045 — Secrets in SSM Parameter Store.** Standard-tier `SecureString` parameters under `/bb/prod/`. The deploy script writes them to a root-only env file (mode 600) read by Compose. Never in the image, the repo, logs or Actions output.

**D-046 — Encrypted backups with a restore drill that never leaves AWS.**

- **Encryption at rest:** the EBS volume is encrypted with the default AWS-managed key (no extra cost).
- **Backups:** `pg_dump -Fc` nightly (systemd timer) **and before every deploy**, uploaded to the backup bucket with SSE-KMS under a customer-managed key ($1/month) with an S3 Bucket Key. The bucket blocks public access, has versioning on, and expires dumps after 30 days.
- **Least privilege:** the instance can write backups but can't read, decrypt or delete them. Restoring uses the owner's role.
- **Restore drill** (`bin/restore-drill`), run **on the instance** with a temporary owner session: restore the latest dump into a throwaway Postgres container, compare row counts and per-table checksums with production, print pass/fail only, then drop the container. **Real data is never downloaded to a laptop.** Run once in M3, then monthly; record each result in `PROGRESS.md`.

**D-047 — Sign-in, demo access and cost guard.**

- **Accounts:** self sign-up closed in Kinde production; the owner adds the 1–3 real users by hand (invite only); MFA for real users if the Kinde plan offers it.
- **Demo:** one shared demo account, reset nightly. Its sign-in details are given on request (resume or portfolio page), never committed.
- **Demo reset safety:** `demo:reset` touches only the account named by `DEMO_USER_ID`, refuses to run if that user isn't flagged as demo, and has tests proving it leaves every other user's rows unchanged.
- **Web:** moved to M4 (D-053). WEB0 found that Kinde's React SDK needs a newer React than Expo SDK 54 has, so WEB1 chooses its package then.
- **Cost guard:** `AI_GLOBAL_DAILY_TOKEN_CAP` (all users combined) plus a monthly spend limit in the Anthropic console.

**D-048 — Production is an L1 private beta; the demo account runs alongside. Approved (owner, 2026-12-05); supersedes D-029 for production only.**

- **Production:** real data for the owner + up to 3 invited users, so the L1 must-haves apply: HTTPS end to end, encrypted at rest, automated backups with a tested restore, secrets management, privacy basics, and data export/delete.
- **Development, CI, evals and screenshots:** synthetic only, as before. Production data is never copied to development and never appears in issues, PRs, logs or reports.
- **Accepted L1 deviations (to keep under $15), each with its substitute:**
  - No staging environment → Compose prod-image smoke test in CI + pre-deploy backup + automatic rollback.
  - No third-party error tracker (it would receive request data) → Docker logs with rotation, read through Session Manager.
  - No RDS point-in-time recovery → recovery point ≤ 24 hours or since the last deploy.
- **Uptime check:** one free external monitor hitting `/up` only (no data).

**D-049 — The owner operates AWS and Docker; the Builder writes and explains. Approved (owner, 2026-12-05; Q-45).** Docker and AWS are new skills the owner must be able to explain in interviews, so:

- **Who runs what:** the Builder writes the Compose files, Dockerfile changes, CloudFormation template, workflows and scripts, and explains them. The **owner runs** every AWS-changing step herself from her own terminal and console: `aws login`, `aws cloudformation deploy`, setting Parameter Store values, the first deploy, the first restore drill, adding a Kinde user. The Builder makes no AWS calls; a read-only role for it can be revisited after M3.
- **Agent Toolkit for AWS** (offered by the new AWS console): not installed during M3. It gives a coding agent AWS access whose permissions its setup page doesn't state, and it edits `CLAUDE.md`. Revisit after M3 with a read-only role if wanted.
- **Every DK/INF/DEP/BK PR adds a section to `docs/INFRA_STUDY_NOTES.md`:** the concept in plain words, how Budget Buddy uses it, the trade-off chosen and its alternative, the commands the owner ran, and **5 interview questions with short model answers**. The understanding check for these PRs asks the owner to explain the concept back, not just the code.
- **Concepts the notes must cover by milestone close:** images vs containers, layers and caching, multi-stage builds, Compose services/volumes/healthchecks, arm64 vs amd64; IAM users vs roles vs policies, least privilege, OIDC federation and trust policies, instance roles; ECR; SSM Run Command and Session Manager vs SSH; Parameter Store vs Secrets Manager; KMS envelope encryption and key policies; S3 versioning, lifecycle and Block Public Access; CloudFront origins and behaviours (OAC moves to M4 with WEB2, D-053); EBS encryption; RPO/RTO and why a restore drill matters; CloudFormation stacks, change sets and drift; cost controls.

**D-050 — Stay on the new AWS experience; serve the app on CloudFront's own HTTPS address. Approved (owner, 2026-12-05; Q-46).**

- **Constraint:** a custom domain on CloudFront needs an ACM certificate in us-east-1, and the project is limited to us-east-2 (CloudFront features that create resources outside the project's Region aren't available). Activating advanced features would lift this, but it removes the spend limit and hands the Organization's guardrails to the owner.
- **Decision:** keep the new experience. The app's public URL is CloudFront's default `https://dxxxx.cloudfront.net` (HTTPS with no certificate to manage); the iPhone app and the web demo both use it. The owner's domain is used for the **origin** (D-052): `origin.budgetbuddy.siobhan-ebert.dev` points at the server, where Caddy gets a Let's Encrypt certificate, so CloudFront → server stays HTTPS (D-043, D-048 unchanged).
- **No us-east-1 certificate attempt:** dropped by D-052. The public URL stays CloudFront's default address.
- **Revisit:** activate advanced features only if a later need (multiple Regions, Identity Center) outweighs losing the spend limit; that's its own decision.

## 5. Monthly cost

| Item                                                            | Basis                                                    | $/month           |
| --------------------------------------------------------------- | -------------------------------------------------------- | ----------------- |
| EC2 t4g.micro                                                   | $0.0084/hr × 730                                         | 6.13              |
| Public IPv4 (Elastic IP)                                        | $0.005/hr × 730                                          | 3.65              |
| EBS gp3, 20 GB, encrypted                                       | $0.08/GB-month; AWS-managed EBS key                      | 1.60              |
| KMS customer-managed key (backups)                              | $1/key; requests in the free tier                        | 1.00              |
| ECR                                                             | $0.10/GB-month; ≤ 5 images                               | 0.10–0.20         |
| S3 (~60 dumps)                                      | MBs                                                      | < 0.10            |
| CloudFront                                                      | Always-free tier (1 TB, 10M requests)                    | 0.00              |
| Domain (Cloudflare, D-052) | ≈ $10–20/year (not re-checked); DNS hosting free | 0.80–1.70 |
| **AWS + domain total**                                          |                                                          | **≈ 13.40–14.30** |
| **Outside the AWS budget:** Apple Developer Program (Q-41: yes) | $99/year, for TestFlight                                 | ≈ 8.25            |

- **New account (opened 2026-12-05 on the Free plan):** upgrade it to the **Paid plan** in AWS Settings → Billing → Upgrade before INF1. Upgrading within 6 months keeps the $100 sign-up credit (up to $200 with activities). A Free-plan account is closed automatically after 6 months or when the credits run out, and deleted 90 days later unless upgraded. That's unacceptable for real data. The upgrade can't be undone.
- **New AWS experience (found 2026-12-05):** the account is a _project_ owned by the owner's AWS Builder ID, with AWS-managed Organization policies, a $20 spend limit, and **one Region, us-east-2**, which can't be changed without activating advanced features. Every service M3 uses (EC2, ECR, S3, CloudFront, CloudFormation, IAM, SSM, KMS, EBS, Budgets) is supported. IAM Identity Center and cross-Region features are not. See D-050.
- **Region:** everything in **us-east-2**. Prices in §5 are us-east-1 list prices; DK2/INF1 re-check them for us-east-2.
- **Root email:** an address that isn't on the domain registered inside the same AWS account (closing that account would suspend the domain and cut off its email); a long-lived personal address with 2-step verification, or a `+aws` alias of one.
- **Budget alerts:** forecast alert skipped; the $20 spend limit emails at 50/75/90% (AWS0).

## 6. Architecture (target, 📐 designed)

```mermaid
flowchart LR
  P[iPhone app<br/>TestFlight build] -->|HTTPS| CF
  R[Reviewer's iPhone<br/>TestFlight, demo account] -->|HTTPS| CF[CloudFront<br/>default address<br/>API only]
  CF -->|/api/* and /up<br/>no cache, HTTPS| EC2
  subgraph EC2[EC2 t4g.micro · arm64 · encrypted EBS · no SSH]
    CAD[Caddy TLS] --> APP[Rails API<br/>Puma container]
    APP --> PG[(Postgres 17<br/>real users + demo account)]
    TIMER[nightly + pre-deploy<br/>pg_dump]
  end
  APP -->|HTTPS| ANT[Anthropic API]
  APP -->|JWT verify| KINDE[Kinde<br/>invite-only]
  TIMER -->|SSE-KMS, write-only| S3B[(S3: backups<br/>versioned, 30 days)]
  subgraph GH[GitHub Actions]
    CI[CI tests] --> BUILD[Build arm64 image]
  end
  BUILD -->|OIDC role| ECR[(ECR)]
  BUILD -->|OIDC role: SSM SendCommand| EC2
  EC2 -->|instance role| ECR
  EC2 -->|instance role| PS[(Parameter Store<br/>/bb/prod/*)]
```

## 7. Scope: tasks in build order

| #   | Task ID (plain name)                                 | Repo              | What                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                           | Acceptance (summary)                                                                                             |
| --- | ---------------------------------------------------- | ----------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------- |
| 0   | Docs PR                                              | server            | This scope; D-042–D-050; glossary rows; milestone rename; task issues                                                                                                                                                                                                                                                                                                                                                                                                                                          | Owner merges                                                                                                     |
| 1   | **DK1** (Docker Compose for local dev and CI parity) | server            | `compose.yaml`: `db` (postgres:17), `web` (dev), `test`                                                                                                                                                                                                                                                                                                                                                                                                                                                        | `docker compose run --rm test` passes on a clean clone                                                           |
| 2   | **DK2** (production image)                           | server            | arm64; `assume_ssl`; `/up` excluded from SSL redirect; `config.hosts` from env; real client IP for Rack::Attack, trusted only with our CloudFront's secret header (D-051); migrations out of boot; CI image smoke test                                                                                                                                                                                                                                                                                                                                                   | CI green; image size and memory reported against 1 GiB                                                           |
| 3   | **WEB0** (Expo web spike)                            | client            | Read-only web export test and breakage list                                                                                                                                                                                                                                                                                                                                                                                                                                                                    | Go/no-go report with a WEB1 estimate                                                                             |
| 4   | **AWS0** (new account baseline)                      | owner             | The account is on AWS's **new experience** (a project signed in with AWS Builder ID; no root user or IAM user needed). Upgrade to the **Paid plan**; $20 project spend limit with "Stop new resource launches" only; MFA on the Builder ID (and on the Google/GitHub login if used); **don't activate advanced features** (D-050); region is the project's **us-east-2**; AWS CLI ≥ 2.32 and `aws login`; forecast alert skipped; the $20 spend limit emails at 50/75/90%; domain registered at Cloudflare (D-052); Anthropic spend limit; Apple Developer Program enrolment | Owner confirms each box                                                                                          |
| 5   | **INF1** (infrastructure as code)                    | server `infra/`   | CloudFormation: OIDC provider, 2 roles (server deploy, instance), ECR + lifecycle, 1 S3 bucket (backups), KMS key, EC2 (encrypted EBS) + security group (CloudFront prefix list only), Elastic IP, Parameter Store names (including the D-051 secret, current and previous, and `/bb/prod/CLOUDFLARE_DNS_API_TOKEN`), CloudFront for the API only (D-053) with the `X-Origin-Verify` header and `CloudFront-Viewer-Address` forwarding. No Route 53 or ACM resources: **owner steps at Cloudflare (D-052):** add the origin's A record by hand; create the token (Zone → Zone → Read and Zone → DNS → Edit, `siobhan-ebert.dev` only, client IP filtering limited to the Elastic IP)                                                                                                                                                                                                                                                                                                   | `cfn-lint` clean; IAM reviewed line by line in the PR; 0 access keys                                             |
| 6   | **DEP1** (server deploy pipeline)                    | server            | custom arm64 Caddy image with `caddy-dns/cloudflare` (D-052); `deploy.yml` (`needs:` CI, `environment: production`); `deploy.sh`: backup → migrate → up → `/up` check → rollback                                                                                                                                                                                                                                                                                                                                                                                             | A merge is live in < 10 min; a broken health check rolls back                                                    |
| 7   | **BK1** (encrypted backups + restore drill)          | server            | systemd timer, `bin/backup` (also called by `deploy.sh`), `bin/restore-drill` on the instance                                                                                                                                                                                                                                                                                                                                                                                                                  | Nightly object encrypted with the key; instance can't delete it; drill passes                                    |
| 8   | **DS1** (demo and cost safety)                       | server            | `AI_GLOBAL_DAILY_TOKEN_CAP`; sign-up closed; scoped `demo:reset` with tests; `config.hosts` locked                                                                                                                                                                                                                                                                                                                                                                                                             | Cap tests; reset leaves other users untouched (test); new sign-up refused                                        |
| 9   | **PRIV1** (privacy basics)                           | both              | Short privacy note in the app (what's stored, which services see what: AWS, Kinde, Anthropic for categorization and coach), owner-run `user:export` (CSV/JSON) and `user:delete` rake tasks; check that logs carry no transaction text                                                                                                                                                                                                                                                                         | Tasks tested on synthetic users; note visible from the app; log check recorded                                   |
| 10  | **IOS1** (iPhone production build)                   | client            | Production build profile pointing at the live API; signed build; TestFlight for the owner + up to 3 testers (Q-41 = yes); TestFlight **external testing** for reviewers, which needs Apple's beta review first (D-053)                                                                                                                                                                                                                                                                                                                                                                                       | Owner and one tester sign in on real iPhones; the walkthrough flow runs against production with the demo account |
| 11  | **WEB1** (web sign-in) — **moved to M4, D-053**                               | client            | Kinde React SDK on web behind the existing auth interface                                                                                                                                                                                                                                                                                                                                                                                                                                                      | Sign-in, API calls, sign-out work in a browser; native unchanged                                                 |
| 12  | **WEB2** (web build on S3 + CloudFront) — **moved to M4, D-053**              | client + `infra/` | `deploy-web.yml`; the two origins                                                                                                                                                                                                                                                                                                                                                                                                                                                                              | A merge is live; deep links load                                                                                 |
| 13  | **OPS1** (go-live check and docs)                    | both              | `DEPLOYMENT.md` runbook (deploy, roll back, restore, rotate a secret (including D-051's steps), add or remove a user, export or delete a user's data, tear down); `ARCHITECTURE.md` as built; READMEs                                                                                                                                                                                                                                                                                                                                    | Demo script run end to end on an iPhone against production, and recorded (D-053); check a real IPv6 request's `CloudFront-Viewer-Address` (D-051); cost forecast < $15                                 |

**Importing real exports (Q-42), first in M4:** the importer only accepts the generic format today. Bank accounts and Venmo are both core, so **real use starts once IMP1 and IMP2 are merged** for the banks the owner and testers use.

- **Revised by D-056 (live sync plus raw exports, 2026-12-10):** M4 order is SYNC0 (live sync spike) → SYNC1 (live sync) → IMP1 (Venmo CSV import) → OFX/QFX bank file fallback. OFX replaces IMP2's per-bank CSV profiles as the default bank file path; a CSV profile is added only for a bank with no OFX. The IMP2 notes below stay as history.

- **IMP1 (Venmo CSV import):** one source adapter, detected from the header row.
- **IMP2 (bank CSV import):** banks mostly differ in small ways (column names, date format, one signed amount column vs separate debit and credit columns, which sign means money out, extra header lines), so IMP2 builds **one bank adapter driven by a small profile per bank**, not code per bank. Each profile is a few lines of data (header signature, column map, date format, sign rule) with synthetic fixtures. The first profiles are the banks named in Q-44; adding a bank later is a profile plus fixtures, in one small PR.
- **Both adapters** map rows into the existing generic import, so validation, duplicate detection and categorization stay the single place that saves.
- **IMP3+ (PayPal, Cash App):** after IMP1–IMP2, as their own adapters.
- **Test data:** the owner shares only an export's **header row** (column names, no rows); the Builder writes synthetic fixtures in that shape. Real exports never enter the repo.
- Until IMP1–IMP2 land, an export works only if it's reshaped by hand into the generic format.

**Cut order if time runs short:** (1) the 7-day cost check moves after the milestone; (2) WEB1/WEB2 (the browser demo) replaced by a recorded demo plus iPhone TestFlight access for reviewers, if WEB0 says web costs more than about a day (**applied 2026-12-08, D-053**); (3) INF1 becomes a written console runbook. **Never cut:** HTTPS end to end, OIDC (no keys), encrypted backups with a restore drill, the scoped demo reset, PRIV1, the global AI cap.

## 8. Today's level → next level

| Area              | M3                                                             | Next (L2, or more real users)                  |
| ----------------- | -------------------------------------------------------------- | ---------------------------------------------- |
| Database          | Postgres container; nightly + pre-deploy dumps                 | RDS with point-in-time recovery                |
| Environments      | Production only (D-048 substitutes)                            | Staging                                        |
| Errors and uptime | Docker logs; free `/up` monitor                                | Error tracking with data scrubbing             |
| Rate limiting     | Rack::Attack in memory, one process                            | Shared store before a second process           |
| Users             | Invite only, ≤ 4 real + demo                                   | In-app export/delete, privacy policy and terms |
| Importing         | Generic CSV; Venmo (IMP1) and bank profiles (IMP2) first in M4 | PayPal, Cash App (IMP3+); more bank profiles   |

## 9. Non-goals for M3

Multi-AZ, autoscaling, load balancers, Kubernetes, RDS, Terraform, a staging environment, App Store release, push notifications, monitoring stacks, live bank connections, more than 4 real users, new import formats (M4).

## 10. Milestone housekeeping

Rename "M3 v1" to **"M3 Deploy"** and create **"M4 v1 features"** (IMP1 Venmo and IMP2 banks first, then IMP3+); move the feature issues parked in M3 at M2 close (#36, #43 and the rest) to M4 with a one-line reason.

## 11. Exit criteria

1. Recording plus TestFlight (external testing for reviewers): the recorded walkthrough is available, and a reviewer signs in to the demo account through TestFlight and runs the demo script's user stories end to end (D-053).
2. The owner and at least one invited user sign in on real iPhones against production.
3. A merge to the server repo's `main` deploys with no one touching AWS; a pre-deploy backup is taken; a failed health check rolls back.
4. No long-lived AWS keys (credential report), no SSH port, HTTPS on every hop, secrets nowhere in the repos or logs.
5. Last night's backup exists, is KMS-encrypted, can't be deleted by the instance; the restore drill passed on the instance.
6. `user:export` and `user:delete` work on synthetic users; the privacy note is in the app.
7. Cost Explorer forecast < $15/month.
8. `ARCHITECTURE.md`, `DEPLOYMENT.md` and both READMEs describe what is live.

## 12. Questions

| #    | Question                                                                                                                               | Answer                                                                                                                              |
| ---- | -------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------- |
| Q-37 | Domain for HTTPS end to end?                                                                                                           | **Yes (owner, 2026-12-05)**; now required by D-048                                                                                  |
| Q-38 | Demo access?                                                                                                                           | **Closed sign-up + shared demo account (owner, 2026-12-05)**; real users invited by hand                                            |
| Q-39 | AWS account?                                                                                                                           | **None usable (owner, 2026-12-05)** → new account on the Paid plan (AWS0)                                                           |
| Q-40 | Infrastructure as code?                                                                                                                | **CloudFormation (owner, 2026-12-05)**                                                                                              |
| Q-41 | Join the Apple Developer Program ($99/year) for TestFlight?                                                                            | **Yes (owner, 2026-12-05)**                                                                                                         |
| Q-42 | Which sources will you and the others import from?                                                                                     | **Banks and Venmo are core; PayPal and Cash App follow (owner, 2026-12-05)** → IMP1 Venmo + IMP2 bank profiles open M4; IMP3+ after |
| Q-43 | Approve D-048 (production = L1 private beta, with the three listed deviations)?                                                        | **Approved (owner, 2026-12-05)**                                                                                                    |
| Q-44 | Which banks (and card issuers) do you and the testers use? Needed for IMP2's first profiles, along with each export's header row only. | Open; needed before the M4 IMP2 spec, not for M3                                                                                    |
| Q-45 | Approve D-049 (owner runs AWS changes; study notes and interview questions with each infra PR; no Agent Toolkit in M3)?                | **Approved (owner, 2026-12-05)**                                                                                                                      |
| Q-46 | Approve D-050 (stay on the new experience; CloudFront's default HTTPS address; domain used for the origin)?                            | **Approved (owner, 2026-12-05)**                                                                                                                      |
