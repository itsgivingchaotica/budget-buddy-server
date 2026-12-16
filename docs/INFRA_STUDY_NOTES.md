# Budget Buddy — Infrastructure study notes

**Status:** Living document (D-049: each DK/INF/DEP/BK PR adds a section) · **Last updated:** 2026-12-13 (DS1 commands the owner ran)

These notes are for the owner, who runs every Docker and AWS step and needs to explain them in interviews. Each section covers the concept in plain words, how Budget Buddy uses it, the trade-off chosen and its alternative, the commands the owner ran, and 5 interview questions with short model answers.

Concepts to cover by the end of M3 (`product/M3_SCOPE.md`, D-049): images vs containers ✅, layers and caching ✅, multi-stage builds ✅, Compose services/volumes/health checks ✅, arm64 vs amd64 ✅; IAM users vs roles vs policies ✅, least privilege ✅, OIDC federation and trust policies ✅, instance roles ✅; ECR ✅; SSM Run Command and Session Manager vs SSH ✅; Parameter Store vs Secrets Manager ✅; KMS envelope encryption and key policies ✅; S3 versioning, lifecycle and Block Public Access ✅; CloudFront origins and behaviours ✅ (OAC moves to M4 with WEB2, D-053); EBS encryption ✅; RPO/RTO and restore drills; CloudFormation stacks, change sets and drift ✅; cost controls.

---

## DK1 — Docker Compose for local dev and CI parity (#79)

### The concept in plain words

- **Image:** a read-only package holding everything a program needs to run: an operating system's files, Ruby, our gems and our code. It's built from a recipe called a **Dockerfile**. Think of it as a class.
- **Container:** a running copy of an image, with its own processes, files and network address, isolated from the Mac and from other containers. Think of it as an instance of that class. Stop it and start another from the same image, and you're back to the image's clean state, unless you kept data in a volume.
- **Layers and caching:** each Dockerfile instruction (`RUN`, `COPY`) makes a layer on top of the one before. Docker reuses a layer from its cache if that instruction and everything before it are unchanged. So the order matters: put what changes rarely (system packages, gems) before what changes often (our code).
- **Docker Compose:** one YAML file (`compose.yaml`) that describes several containers that work together, called **services**, plus their networks and volumes. `docker compose up` starts them all in the right order.
- **Volume:** storage that Docker manages outside any container, so data survives when the container is removed. A **bind mount** is different: it shows a folder from the Mac inside the container, both ways.
- **Health check:** a command Docker runs inside a container on a schedule to ask "are you ready?". Other services can wait for "healthy" instead of guessing with a sleep.

### How Budget Buddy uses it

`compose.yaml` has three services, all built or pulled for the Mac's arm64 chip:

| Service | What it is | Key settings |
|---|---|---|
| `db` | Postgres 17, the same major version as CI | Named volume `pgdata` (the dev database survives restarts); health check `pg_isready`; no published port, so only other services on the Compose network can reach it; no password, like CI's throwaway database |
| `web` | The Rails development server | Built from `Dockerfile.dev`; the working copy is bind-mounted, so code edits reload; `.env` supplies the Kinde and Anthropic values; port 3000 on all interfaces, so the phone can reach it; waits for `db` to be healthy; runs `db:prepare` (creates, loads and seeds the database the first time) |
| `test` | The full test suite, run as CI runs it | Only started by `docker compose run test`; uses the code copied into the image, so no `.env` (excluded by `.dockerignore`); same variables as CI (`RAILS_ENV=test`, `CI=true`, `DATABASE_URL` to its own `bb_server_test` database); same two steps (`db:test:prepare`, `bin/rails test`) |

**CI parity** means a test passes or fails in `test` for the same reasons it would on GitHub Actions: same Postgres version, same variables, no `.env`, the local test signing key for Kinde tokens, and the fake Claude client (`AnthropicClient` refuses real calls in test). One thing I found while building it: GitHub Actions sets `CI=true`, and `config/environments/test.rb` turns on eager loading (load every file at boot) when `CI` is set. Without copying that, a file that fails to load could pass locally and break CI.

`Dockerfile.dev` orders its layers for caching: system packages → `Gemfile` and `Gemfile.lock` → `bundle install` → our code. Editing a controller rebuilds only the last layer, in seconds; changing the Gemfile reinstalls gems.

The production image (`Dockerfile`) stays separate and is DK2's job.

### The trade-off and its alternative

- **Chosen:** containers for Postgres and the test suite, alongside the Mac setup (both still work). New contributors and reviewers need only Docker, not the exact Ruby version and Postgres 17 installed the right way, and "works on my machine" turns into "works in the same container CI uses". **Cost:** about 1 GB of disk for images, a slower first build (about 2 minutes), and file access through a bind mount is a little slower on macOS than native.
- **Alternative 1, native only (what we had):** fastest edit-and-run loop, but setup differs per machine (the README needed a version-pinning note), and CI's environment was never reproduced locally.
- **Alternative 2, a dev container (VS Code Dev Containers / Codespaces):** the editor runs inside the container too. More setup and tied to an editor; Compose is enough for one server and one database.
- **Separate `Dockerfile.dev` vs one Dockerfile with a dev stage:** a separate file keeps DK1 from touching the production image; DK2 can revisit it once the production image exists.
- **Test code baked in vs bind-mounted:** baked in is exact CI parity (no `.env` can leak in, the same files git would check out), at the price of `--build` after each change, which caching makes quick.

### Commands the owner ran

Owner's run (reported 2026-12-08, working copy): `docker compose run --rm test` passed all 716 tests; `docker compose up -d` started 2/2 containers; `docker compose ps` showed `db` healthy and `web` up on port 3000. `curl` to `/up` returned 200. In a clean clone of `main` from GitHub (`~/bb-dk1-check`, no `.env`), `docker compose run --rm test` also passed all 716 tests; the gem layer said CACHED, because Docker's build cache is shared by every folder on the Mac. The block below is the full list, including optional extras.

```bash
docker compose build                       # builds the image; note each step, then run it again: every step says CACHED
docker compose run --rm test               # 716 runs, 0 failures; a fresh db container starts first and turns healthy
docker compose up -d                       # starts db and web in the background
docker compose ps                          # db "healthy", web "running", 0.0.0.0:3000->3000
curl -i http://localhost:3000/up           # HTTP/1.1 200
docker compose exec web bin/rails runner 'puts Category.count'   # 24 (seeded on the first run)
docker compose down && docker compose up -d && docker compose exec web bin/rails runner 'puts Category.count'   # still 24: the volume kept the data
docker volume ls                           # bb-server_pgdata
docker compose down -v                     # stops everything and deletes the dev database volume
```

### Interview questions (with short model answers)

1. **What's the difference between an image and a container?**
   An image is a read-only template built from a Dockerfile; a container is a running instance of it with its own writable layer. You can run many containers from one image, and removing a container doesn't change the image.

2. **Why does the order of instructions in a Dockerfile matter?**
   Each instruction makes a cached layer, and a change invalidates that layer and every layer after it. We copy `Gemfile` and `Gemfile.lock` and run `bundle install` before copying the code, so a code change reuses the gem layer and rebuilds in seconds instead of minutes.

3. **How do you keep data when a container is removed?**
   Put it in a volume. Our Postgres data lives in the named volume `pgdata`, so `docker compose down` and `up` keep the database; `down -v` deletes it. Data written only inside a container's own filesystem disappears with the container.

4. **What does `depends_on` with `condition: service_healthy` do, and why not just `depends_on`?**
   Plain `depends_on` only waits for the database container to start, not for Postgres to accept connections, so Rails could fail on its first query. With a health check (`pg_isready`) and `service_healthy`, Compose starts `web` and `test` only once Postgres answers.

5. **How did you make local tests match CI?**
   The `test` service uses the same Postgres major version and the same environment variables as the GitHub Actions job (including `CI=true`, which enables eager loading), runs the same two commands, and uses code copied into the image without `.env`, just like CI's clean checkout. Tests sign Kinde tokens with a local key and use a fake Claude client, so no secrets or network are needed.

---

## DK2 — Production image (#80)

### The concept in plain words

- **Multi-stage build:** one Dockerfile with several `FROM` sections. An early stage has compilers and builds the gems; the final stage copies only the results. The tools never ship, so the image is smaller and gives an attacker less to work with.
- **arm64 vs amd64:** two families of processor that run different machine code. Your Mac and AWS's Graviton servers are arm64; most other servers are amd64. An image has to be built for the chip it runs on.
- **Reverse proxy:** a server that takes requests from the internet and passes them to the app. Ours are CloudFront (AWS's worldwide network) and then Caddy (on our server, handles HTTPS).
- **Why the visitor's address gets lost:** each proxy opens its own connection, so the app sees the proxy's address. Proxies pass the original along in a header, but anyone can type a header, so the app must know who wrote it.
- **Shared secret header:** CloudFront adds a long random value that only it and our server know. A request with that value came through our CloudFront.
- **Smoke test:** start the real thing and check that the basics work, before going further.

### How Budget Buddy uses it

A request goes visitor → CloudFront (adds the secret and the visitor's address) → Caddy → `OriginGuard` → rate limit → Rails.

| Request | Answer |
|---|---|
| Through our CloudFront, current or previous secret | Let in; the rate limit counts the visitor's own address |
| Straight to our server, or through someone else's CloudFront | 403 |
| `/up` from inside the app's own container | Let in (health check) |

- **Migrations don't run at boot** (`MIGRATE_ON_BOOT` is off). The deploy takes a backup, migrates once, then starts the app. If the app migrated whenever it restarted, the database could change with no backup.
- **The secret stays out of logs.** Caddy hides sign-in tokens by itself but not our custom header, so we drop all headers. It needs two filters, because errors go to a different log than normal requests.

**Measured on the Mac (arm64, 2026-12-08), against a 1 GiB server:**

| | App | Postgres | Caddy | Total |
|---|---|---|---|---|
| Idle | 221 MiB | 32 MiB | 12 MiB | **264 MiB** |
| After the demo flow | 267 MiB | 33 MiB | 13 MiB | **313 MiB** |
| After a 10,000-row import and 504 reads, 3 at a time | 404 MiB | 54 MiB | 16 MiB | **474 MiB** |

The compressed image is 110.2 MB. The server's own system and Docker also need memory; that can only be measured on the real server.

### The trade-off and its alternative

- **Secret header (chosen) vs CloudFront's address list:** the secret proves the request came through *our* distribution, but has to be stored and rotated. The address list needs no secret, but goes out of date and covers every AWS customer's CloudFront.
- **403 without the secret vs only ignoring the address:** refusing means nobody can go around CloudFront. The cost: if the secret is set wrongly, the whole site returns 403, which is why rotation accepts two values.
- **Postgres on the same server vs RDS (Amazon's managed database):** cheaper and it fits in memory, but we run the backups ourselves (D-042).

### Commands the owner ran

Owner's run (2026-12-08): a request without the secret got 403 (`forbidden`), `/up` from inside the container got 200, and `bin/smoke-production-image` ended with "All checks passed". While it was running, the image's content size was 110 MB.

```bash
KEEP=1 bin/smoke-production-image
docker image ls bb-server
docker stats --no-stream
curl -i -H "Host: origin.smoke.test" http://127.0.0.1:18080/up
docker exec bb-smoke-web-1 curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:3000/up
bin/smoke-production-image
```

### Interview questions (with short model answers)

1. **What is a multi-stage build and why use one?**
   The first stage has compilers and builds the gems; the final stage copies only what's needed to run. The image is smaller, deploys faster and has fewer tools an attacker could use.

2. **Why build for arm64?**
   Our server uses AWS's Graviton chip, which is arm64 and cheaper than similar Intel servers. CI builds and tests on an arm64 machine, so we test what we ship.

3. **How do you rate-limit by visitor behind a CDN?**
   The app only sees the proxy's address, so CloudFront passes the visitor's address in a header. We trust it only if the request also has a secret that our CloudFront adds; otherwise anyone could fake an address to dodge the limit.

4. **How do you rotate that secret without downtime?**
   The server accepts the current and the previous value. I add the new one on the server first, then switch CloudFront, then remove the old one. At every moment, what CloudFront sends is accepted.

5. **Why not run migrations when the app starts?**
   A restart could then change the database with no backup, and two copies starting together could both try. Our deploy backs up, migrates once, then starts the app.

---

## INF1 — Infrastructure as code (#82)

### The concept in plain words

- **Infrastructure as code (CloudFormation):** instead of clicking in the console, one YAML file (`infra/bb-prod.yaml`) describes every AWS resource. AWS reads it and creates, changes or deletes resources until reality matches the file. The set of resources is a **stack**.
- **Change set:** a preview of what a deploy would do (add, modify, *replace*) before anything happens. Like `git diff` before a commit. **Drift** is when someone changes a resource by hand so it no longer matches the template; CloudFormation can detect it.
- **IAM user vs role vs policy:** a *user* is a permanent identity with long-lived keys (we have none). A *role* is an identity anyone allowed can step into for a short time and get temporary credentials. A *policy* is the JSON list of what's allowed. A role has two kinds: the **trust policy** (who may step in) and **permission policies** (what they may do once in).
- **Least privilege:** each identity gets exactly the actions it needs on exactly the resources it needs, nothing "just in case".
- **OIDC federation:** GitHub signs a short-lived token saying "this job is repo X, environment production". AWS checks GitHub's signature and our trust policy, then hands back credentials that last at most an hour. No key is ever stored in GitHub.
- **Instance role:** a role the server itself steps into. The AWS CLI on the server gets temporary credentials from the **instance metadata service (IMDS)** at a local address, refreshed automatically.
- **KMS and envelope encryption:** KMS holds a master key that never leaves AWS. To encrypt a file, S3 asks KMS for a fresh *data key*, encrypts the file with it, and stores the data key encrypted by the master key next to the file. Decrypting needs KMS to unwrap that data key, so whoever controls `kms:Decrypt` controls reading. The **key policy** is the key's own access list; even an admin can't use a key its policy doesn't allow.
- **S3 versioning, lifecycle, Block Public Access:** versioning keeps old copies when an object is overwritten or deleted; lifecycle rules delete old objects on a schedule; Block Public Access is a switch that overrides any setting that would make the bucket public.
- **CloudFront origin and behaviour:** the *origin* is where CloudFront fetches from (our server). A *behaviour* says how: which methods, whether to cache, which headers to pass on (the **origin request policy**).
- **Parameter Store vs Secrets Manager:** both store secrets encrypted. Parameter Store's standard tier is free; Secrets Manager costs $0.40 per secret per month and adds automatic rotation for things like database passwords.
- **EBS encryption:** the server's disk is encrypted with an AWS-managed key, at no cost. A copied snapshot is useless without the key.

### How Budget Buddy uses it

| Resource | Why, in one line |
|---|---|
| VPC, one public subnet, internet gateway | Our own small network, so nothing depends on a default VPC |
| Security group | Inbound: only 443, only from CloudFront's address list; no SSH, no port 80 |
| EC2 t4g.micro + Elastic IP | The one server; a fixed address for the Cloudflare A record and the token's IP filter |
| `bb-server-instance` role | Pull images, read `/bb/prod/*`, **write** backups, never read, delete or decrypt them |
| `bb-server-deploy` role + GitHub OIDC | Only `main`'s production jobs: push images, run the deploy on this one server |
| SSM document `bb-deploy` | The one command the deploy role can run: `deploy.sh <sha>`, SHA checked as 40 hex characters |
| ECR `bb-app`, `bb-caddy` | Images tagged by commit, tags can't be overwritten, last 5 kept for rollback |
| KMS key + backup bucket | Backups encrypted with our own key; only the owner can decrypt |
| CloudFront | The public HTTPS address; no caching; adds the D-051 secret header |

**Choices worth explaining:**

- **The instance can't read its own backups.** If an attacker gets onto the server, they can't download or delete the history of backups. The cost: restoring needs the owner (BK1's drill).
- **IMDSv2 with hop limit 1.** Every network hop lowers a packet's limit by 1. A container sits one hop further from the metadata service than the host, so with a limit of 1 its requests die on the way. Only host scripts get AWS credentials; a bug in the app can't steal them.
- **Host not forwarded.** CloudFront then sends `Host: origin.budgetbuddy.siobhan-ebert.dev`, the name on Caddy's certificate. If it forwarded the visitor's `dxxxx.cloudfront.net`, Caddy would have no certificate for that name and the TLS handshake would fail.
- **The D-051 secret as a `NoEcho` parameter.** CloudFormation can only pull `SecureString` values for a short list of properties (database passwords and the like), and CloudFront headers aren't on it. So the owner passes the secret at deploy time. CloudFormation masks it, but **anyone with CloudFront read access can see it** in the distribution's settings. Fine for a one-person account; with a team, use a separate role for CloudFront reads.
- **The AMI is passed by hand.** The template could read "latest Amazon Linux" on every update, but a new image means a *new server*, and our database lives on the server's disk. So the image only changes when the owner chooses.
- **Retain on the key and the bucket.** Deleting the stack keeps both: deleting the key would make every backup unreadable forever.
- **CPU credits "standard".** A t4g earns CPU credits when idle and spends them in bursts. "Unlimited" (the default) bills extra when they run out; "standard" slows down instead. A small app shouldn't run out, and a surprise bill is worse than a slow minute.
- **A custom SSM document instead of `AWS-RunShellScript`.** AWS's ready-made document runs *any* shell command as root, so a bad workflow change on `main` could do anything on the server. Ours takes one parameter, a commit SHA that must match exactly 40 hex characters, so no `;` or `$(…)` can sneak into the shell, and it runs one script. The cost: changing what a deploy does means changing `deploy.sh` (or the document), not just the workflow.
- **Single-PUT uploads.** Big uploads are normally split into parts, and finishing a split upload with SSE-KMS needs `kms:Decrypt`, which the server deliberately lacks. `bin/backup` (DEP1) uses one `put-object` call (fine up to 5 GB).

### The trade-off and its alternative

- **CloudFormation (chosen) vs Terraform:** CloudFormation is built into AWS, keeps its state for us and needs no extra tool. Terraform works across providers and its plans are often easier to read, but we'd have to store its state file somewhere safe. With one cloud and one stack, CloudFormation is simpler (Q-40).
- **Parameter Store (chosen) vs Secrets Manager:** free vs $0.40 per secret per month (about $4 for ours), and we don't need automatic rotation yet.
- **KMS key rotation on:** a new key version every year, transparent to us (old backups still decrypt). It's free in the first year, then $1/month extra after the first rotation and $2/month extra from the second, where the charge stops growing. Turning it off saves that money but leaves one key version protecting every backup forever.
- **One server with its disk vs RDS:** see D-042. Cheaper, and the price is that we own the backups.

### Commands the owner ran

Owner's run (2026-12-09), all from `bb-server/` with `AWS_REGION=us-east-2`:

- **Preview, then build:** the change set showed 23 `Add` rows and nothing else. `CREATE_COMPLETE` in about 10 minutes, with CloudFront last. The server showed `Online` in Session Manager, which proves the instance role and SSM work without SSH.
- **Cloudflare:** the A record `origin.budgetbuddy` → Elastic IP, grey cloud. `dig` returned the Elastic IP. The token is limited to one zone, Zone Read + DNS Edit, and only usable from the Elastic IP.
- **Parameter Store:** 9 `SecureString` values. Secrets were generated straight into AWS or pasted at hidden prompts, so they were never echoed or kept in shell history.
- **GitHub:** `production` environment, deployments from `main` only, 5 variables.
- **Credential report:** one row, `<root_account>`, with no active access keys.
- **Lessons:**
  - A trailing full stop copied with a command made the Region `us-east-2.`, so commands now always sit in their own blocks.
  - AWS opens long output in a pager (`:` at the bottom; press `q`). `AWS_PAGER=""` turns it off.

```bash
aws ssm get-parameter --name /aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-arm64 --query Parameter.Value --output text
aws ec2 describe-managed-prefix-lists --filters Name=prefix-list-name,Values=com.amazonaws.global.cloudfront.origin-facing --query 'PrefixLists[0].PrefixListId' --output text
aws iam get-role --role-name AccountFullAccessRole --query Role.Arn --output text
aws ssm put-parameter --name /bb/prod/ORIGIN_VERIFY_SECRET --type SecureString --value "$(openssl rand -hex 32)"
aws cloudformation deploy --stack-name bb-prod --template-file infra/bb-prod.yaml --capabilities CAPABILITY_NAMED_IAM --no-execute-changeset --tags Project=bb-prod --parameter-overrides AmiId="$AMI" CloudFrontPrefixListId="$PL" OwnerPrincipalArn="$OWNER" OriginVerifySecret="$OV"
aws cloudformation describe-change-set --change-set-name "$CS" --query 'Changes[].ResourceChange.[Action,LogicalResourceId,ResourceType]' --output table
aws cloudformation execute-change-set --change-set-name "$CS"
aws cloudformation describe-stacks --stack-name bb-prod --query 'Stacks[0].StackStatus' --output text
aws ssm describe-instance-information --query 'InstanceInformationList[].[InstanceId,PingStatus,PlatformName]' --output table
dig +short origin.budgetbuddy.siobhan-ebert.dev
aws ssm get-parameters-by-path --path /bb/prod --query 'Parameters[].Name' --output table
gh variable list --env production -R itsgivingchaotica/budget-buddy-server
aws iam get-credential-report --query Content --output text | base64 --decode | cut -d, -f1,9,14
```

### Interview questions (with short model answers)

1. **How does GitHub Actions deploy to your AWS account without any stored keys?**
   Through OIDC federation. GitHub gives each job a signed token naming the repository and environment. Our role's trust policy only accepts tokens whose subject is exactly our repository's production environment and whose audience is STS. AWS swaps that token for credentials that last up to an hour.

2. **What's the difference between a role's trust policy and its permission policy?**
   The trust policy says *who* may assume the role (here GitHub's production jobs, or the EC2 service). The permission policy says *what* the role can do once assumed (push to two ECR repositories, run one command on one server).

3. **Your server writes backups. Why can't it read them?**
   Least privilege, applied to an attacker on the server. The instance role has only `s3:PutObject` on two prefixes and `kms:GenerateDataKey`, but no `GetObject`, `DeleteObject` or `kms:Decrypt`. So a compromised server can't steal the backup history or wipe it. Only the owner's role can decrypt, which is why the restore drill runs with the owner's permissions.

4. **What is envelope encryption?**
   Each object is encrypted with its own data key, and the data key is encrypted by a master key in KMS that never leaves AWS. To read the object, you need KMS to unwrap the data key, so access is controlled by the key policy. A Bucket Key lets S3 reuse one data key for the bucket for a while, which cuts KMS requests and cost.

5. **Why preview a change set instead of deploying straight away?**
   Some changes *replace* a resource rather than edit it. For our server, replacement means a new disk without the database. The change set shows "Replacement: True" before anything happens, so I can stop, take a backup or change the plan.

---

## DEP1 — Server deploy pipeline (#83)

### The concept in plain words

- **Continuous deployment:** every change merged to `main`, once its tests pass, goes to production by itself. Nobody logs in to a server.
- **Container registry (ECR):** a private store for images, like GitHub for code. Each image gets a **tag**. Ours is the commit SHA, the 40-character ID of a commit, so "what's running" always maps to exact code. Our tags are **immutable**: once `bb-app:<sha>` exists, nothing can replace it.
- **SSM Run Command vs SSH:** SSH means an open port and a key that can be stolen. Run Command works the other way round. The SSM agent on the server *calls out* to AWS and asks for work, so no inbound port is needed. Who may send what is an IAM decision, logged by AWS. **Session Manager** is the same idea for an interactive shell.
- **SSM document:** a named, versioned script with typed parameters. Ours, `bb-deploy`, accepts exactly one value (a SHA) and runs one script.
- **Health check:** asking a running program "are you OK?" (`/up` answers 200) before trusting it with traffic.
- **Rollback:** going back to the last release that worked. Because images are immutable and tagged by SHA, the previous release is just "start the previous tag".
- **Recovery point:** the moment you can restore to. Ours is the last backup, which is never older than the last deploy, because each deploy backs up first.

### How Budget Buddy uses it

```text
merge to main → CI (tests, image smoke test, deploy test, template checks)
  → Deploy workflow (OIDC → bb-server-deploy role)
      build bb-app:<sha> and bb-caddy:<sha> for arm64 → push to ECR
      send bb-deploy(sha) to the server through SSM, wait, print its output
  → on the server, the bb-deploy document:
      write /opt/bb/infra.env (repositories, bucket, key: from CloudFormation)
      pull bb-app:<sha>, copy out deploy.sh, bin/backup, compose.production.yaml
      run that deploy.sh:
        1 /bb/prod/* → /opt/bb/prod.env (root only, mode 600)
        2 pull both images
        3 pre-deploy backup → S3 (skipped only on the very first deploy)
        4 migrations once, in a one-off container
        5 docker compose up -d
        6 /up inside the app AND through Caddy's HTTPS on the origin's name
        7 failed? start the previous SHA again, check it, report failure
```

**Choices worth explaining:**

- **The script comes from the image (D-054).** The server runs the `deploy.sh` that was reviewed and merged with that commit. Nothing is copied to the server by hand, so nothing drifts.
- **Backup before migrations.** A migration can change data. With a backup taken a minute earlier, the worst case is restoring that dump. The upload is checked: the dump must read back with `pg_restore --list`, and S3 must report it encrypted with *our* key.
- **Rollback doesn't undo migrations.** Our migrations are additive (house rule), so the previous code still works with the newer tables. A migration that broke old code would need a restore instead.
- **Caddy prints a malformed token.** We found that the Cloudflare module puts an invalid token *into its error message*. So `deploy.sh` checks the token's shape first and stops without showing it.
- **Values in single quotes.** The env file says `NAME='value'`, so Compose never treats a `$` in a secret as a variable.
- **The first certificate.** The very first deploy waits up to 3 minutes for Let's Encrypt via Cloudflare DNS before deciding `/up` failed.

### The trade-off and its alternative

- **Our script on one server vs CodeDeploy, ECS or Kubernetes:** those add rolling deploys, several servers and managed rollbacks, but cost money (a load balancer alone is ≈ $16/month) and add parts. A short script on one server is enough for a handful of users, and it's all visible in ~170 lines.
- **Downtime:** `compose up -d` replaces the app container, so there are a few seconds without the app during each deploy. Zero-downtime would need two app containers behind Caddy, and our 1 GiB of memory has no room for that.
- **`workflow_run` vs one big CI file:** the deploy workflow starts only when the CI workflow *finished successfully* on `main`. CI stays secret-free and runs for every branch; only the deploy has AWS access.

### Commands the owner ran

All on 2026-12-10, from `bb-server/` on the Mac, signed in with `aws login`. The full commands are in `infra/README.md`.

1. **Stack update** (the `bb-deploy` document's new steps): `aws cloudformation deploy … --no-execute-changeset --tags Project=bb-prod`, then `describe-change-set`, then `execute-change-set`, then `wait stack-update-complete`.
   - The first change set listed all 23 resources as `Modify`, because the command was missing `--tags`, so CloudFormation would have removed the stack's tag everywhere. It was deleted without being run. The second listed `DeployDocument` (a new version) and `DeployRole`. `DeployRole` was only there because its policy refers to the document by name (`ResourceReference`, `Dynamic`). The update ran and printed `UPDATED`.
   - **Lesson:** always read the change set before executing it. A list longer than you expect usually means the command is missing something.
2. **First deploy:** merged PR #98. CI 6 min, deploy 3½ min: **9 min 17 s from merge to live**. Seen in Actions → Deploy: `env file written (9 values, mode 600)`, `no database yet (first deploy): no pre-deploy backup`, `migrations`, `health check`, `live: 60feb64b8a4e`.
3. **Live checks:**
   - `curl -i https://<distribution>/up` → healthy (Rails' green `/up` page) through CloudFront.
   - `curl -i --max-time 10 http://<elastic-ip>/up` and the `https://` version → both `Connection timed out`. The security group admits only CloudFront.
4. **Rollback test:** pushed a copy of the live image that never starts (`CMD ["sleep", "infinity"]`) under the made-up SHA `deadbeef…`. Sent it through `bb-deploy` with `aws ssm send-command`. Result `Failed`, which is the expected result:
   - pre-deploy backup uploaded (encrypted with the backup key);
   - `/up` failed after 3 minutes;
   - rolled back to `60feb64b8a4e` in 22 s;
   - `/up` returned 200 again.

   Then deleted the `deadbeef…` tags from ECR.
5. **Caddy checks** through `AWS-RunShellScript` (the owner's role, not the deploy role):
   - The Cloudflare token appears in **0** lines of Caddy's log. The check read the token on the server and printed only a count.
   - Caddy holds **1** certificate from Let's Encrypt. Only the DNS challenge can work, since the server isn't reachable from the internet.

### Interview questions (with short model answers)

1. **How does a merge reach production without any stored credentials?**
   GitHub Actions gets a short-lived OIDC token. AWS exchanges it for a role that only our `main` production jobs can assume. That role can push to two ECR repositories and send one SSM document to one server. The server pulls the images with its own instance role.

2. **Why use SSM Run Command instead of SSH?**
   No inbound port and no key to leak. The agent on the server calls out to AWS for commands. IAM decides who may send what, every command is logged, and our document only accepts a commit SHA.

3. **What happens if a release is broken?**
   The deploy backs up first, migrates, starts the new containers, then checks `/up` inside the app and through HTTPS. If that fails for 3 minutes, it starts the previous SHA's images again, checks them, and marks the deploy as failed so the workflow turns red.

4. **Why tag images by commit SHA, and why immutable?**
   The tag says exactly which code is running, and a rollback is just "run the previous tag". Immutable tags mean nobody can push different code under a tag we've already deployed.

5. **What's your recovery point, and how did you choose it?**
   At worst, the last nightly backup or the last deploy's backup, whichever is newer: up to a day of changes. RDS point-in-time recovery would shrink that to minutes but costs about $12/month more. With a few users who can re-import their CSV exports, a day was an acceptable trade.

## BK1 — Encrypted backups and restore drill (#84)

### The concept in plain words

- **A backup you've never restored is a hope, not a backup.** Dumps can be empty, cut short, missing tables, or encrypted with a key nobody can use. A **restore drill** takes a real backup, restores it somewhere safe, and checks the result.
- **RPO and RTO.** The *recovery point objective* is how much recent data you could lose (here: up to a day, or since the last deploy). The *recovery time objective* is how long getting back takes (here: about an hour by hand: new server, restore, deploy).
- **A snapshot** in Postgres is a frozen view of the database at one moment. Two programs can share one: whatever they read, they read as of that moment, even while users keep writing.
- **Write-only backups.** The server can put new backups into the bucket, but can't read, list, decrypt or delete them. If someone broke into the server, they couldn't download the history or wipe it.

### How Budget Buddy uses it

- **Every night at 3:00 AM New York time**, a systemd timer runs `bin/backup daily`. Deploys run `bin/backup predeploy` before migrations. Each backup is two files in S3, both encrypted with our KMS key:
  - the dump (`pg_dump` custom format);
  - its **manifest**: every table's row count and a checksum of its rows. The manifest has numbers and table names only, never data.
- **Dump and manifest come from the same snapshot.** One psql session opens a read-only transaction and exports its snapshot; `pg_dump --snapshot` and the checksum query both use it. So the manifest describes exactly what's in the dump, even if someone was using the app at 3:00 AM.
- **Fixed session settings for the checksums** (UTC, ISO dates, `extra_float_digits=3`): the checksum is taken over each row's text, and that text depends on settings like the time zone. Fixing them on both sides, with the same Postgres image, means the same data gives the same checksum.
- **The drill** runs on the server, because real data must not reach the Mac (D-048):
  1. On the Mac, the owner presigns the backup: a link that works for 5 minutes, signed with the owner's own permission to read it, and copies it to the clipboard without showing it.
  2. In a Session Manager shell, `sudo /opt/bb/live/restore-drill` asks for the link at a hidden prompt.
  3. It downloads the dump onto the server and checks its SHA-256 against the manifest.
  4. It restores it into a throwaway Postgres container with no network, recomputes the manifest and compares.
  5. It prints `PASS` or `FAIL` and the backup's name, then removes the container and file.
- **The timer and the deploy share a lock** (`/opt/bb/.lock`), so a backup never runs halfway through a deploy.

### The trade-off and its alternative

- **Compare against live production (rejected).** Simpler, but production changes after a backup, so the drill would fail for harmless reasons. The manifest is taken at the same instant instead.
- **EBS snapshots instead of `pg_dump`.** AWS can snapshot the whole disk on a schedule. That's quick to restore, but it captures the disk mid-write (Postgres recovers, usually), it's tied to this one server's layout, and it doesn't prove the database itself is readable. A logical dump plus a drill proves more for our size.
- **RDS with point-in-time recovery** would shrink the recovery point to minutes, at about $12/month more (D-042).
- **The checksum query reads every row into memory**, table by table. Fine for a few users; for large tables it would need hashing in chunks.

### Commands the owner ran

All on 2026-12-10 and 2026-12-11, on the Mac, signed in with `aws login`. The full commands are in `infra/README.md`.

1. **Before the merge:** `aws ssm send-command` (read-only) showed that `flock` is on the server and that its `systemd-analyze` reads the timer as 08:00 UTC, which is 3:00 AM in New York.
2. **First nightly backup:** `aws s3api list-objects-v2` found `daily/2026-12-11T080013Z.dump`, so the timer ran by itself. `aws s3api head-object` showed `aws:kms` and 90,567 bytes, and its key matched the stack's `BackupKeyArn` (`same key`).
3. **The two refusals:** the server tried `get-object` and `delete-object` on that backup with its own role. Both got `AccessDenied` ("no identity-based policy allows" the action).
4. **First restore drill:** `aws s3 presign … | pbcopy`, `aws ssm start-session`, then `sudo /opt/bb/live/restore-drill`: `PASS: daily/2026-12-11T080013Z.dump restored; 22 tables, row counts and checksums match`.
   - The first try stopped at `start-session` with `Invalid length for parameter Target, value: 0`: `$INSTANCE` was empty. **Lesson:** shell variables belong to one terminal window. The runbook's drill block now loads them again and stops if one is missing.

### Interview questions (with short model answers)

1. **How do you know your backups work?**
   We restore one on a schedule. The drill restores a real backup into a throwaway database and compares every table's row count and checksum with a manifest taken when the backup was made. It ran once at launch and then runs monthly, and each result is logged.

2. **Why can't the server read its own backups, and how do you restore then?**
   So a break-in can't download or delete the backup history. The server's role can only put new objects and ask KMS for a data key to encrypt them. To restore, the owner, who can decrypt, makes a 5-minute presigned link, and the server downloads that one backup with it.

3. **Why take the manifest from the same snapshot as the dump?**
   Otherwise rows written between the dump and the count would make a good backup look broken, or hide a bad one. A Postgres snapshot gives both reads the same frozen view.

4. **What is envelope encryption, and where does it appear here?**
   KMS gives S3 a data key to encrypt the object, and that data key is itself encrypted under our KMS key and stored with the object. Reading it means asking KMS to decrypt the data key, which the server's role isn't allowed to do.

5. **What would you change if the database grew a lot?**
   Hash big tables in chunks instead of in one string, stream the restore instead of downloading first, maybe add WAL archiving or RDS for a shorter recovery point, and alert when a nightly backup is missing.

## KINDE-ENV — Separate Kinde development environment (#96)

### The concept in plain words

- **Environment separation** means development and production share nothing that grants access: no accounts, keys or tokens. A mistake or leak in development then stays there.
- **An access token is a signed note** from Kinde. Three parts matter here: `iss` (issuer: who signed it), `aud` (audience: which API it's for) and `sub` (subject: who signed in).
- **The server never asks Kinde "is this token good?"** It checks the signature with Kinde's public keys, then compares `iss` and `aud` with its own settings. So whichever issuer and audience the server is set to trust decides who can get in.

### How Budget Buddy uses it

| | Development | Production |
|---|---|---|
| Kinde environment | Development (own domain, own signing keys) | Production |
| Audience | `https://api-dev.budgetbuddy.app` | `https://api.budgetbuddy.app` |
| Server values | `bb-server/.env` on the Mac | Parameter Store, `/bb/prod/*` |
| App values | `bb-client/.env` on the Mac | the production iPhone build (IOS1) |
| Users | simulator test user, the owner's test sign-in | real users, the demo account (DS1) |

- **Three separate barriers.** A Development token fails production's check on the signing key, on the issuer and on the audience. Any one is enough, so one wrong setting doesn't open the door.
- **The proof has a control.** `kinde:env_proof` first shows that the development server accepts the token, then that production refuses the same one. A 401 alone proves little: a garbled token gets 401 too.
- **Moving environments changes every user's `sub`.** Our users are linked by `sub`, so the development users had to be unlinked once and linked again by verified email.

### The trade-off and its alternative

- **One environment with two audiences (rejected).** The audience check alone would separate the APIs, but accounts and sign-up rules would still be shared, and one wrong audience setting would undo it.
- **Cost of separating:** Kinde copies nothing between environments, so settings are kept alike by hand.

### Commands the owner ran

All on 2026-12-12, in the Kinde dashboard and on the Mac.

1. **Kinde, Development environment:** created the environment, a Front-end and mobile app `Budget Buddy (dev)` (callbacks `budget-buddy-scheme://kinde_callback` and `http://localhost:8765/callback`, logout `budget-buddy-scheme://kinde_logout`) and the API `https://api-dev.budgetbuddy.app`, authorized for that app. Email code on; self sign-up left on in Development only.
2. **`.env` files:** the issuer, client ID and audience switched to Development's; the four unused Kinde names removed from `bb-server/.env`.
3. `bin/rails kinde:unlink_users`, then the simulator test user signed up again with the same tagged address: Home showed the existing demo data (the server linked it by verified email; still 6 users, no duplicate).
   - On the way, the app reported `Network Error`: the Mac's LAN address had changed, so `EXPO_PUBLIC_API_BASE_URL` pointed nowhere. **Lesson:** "Network Error" means no answer at all, not a refusal; fixed in `bb-client/.env` and Metro restarted with `-c`.
4. `bin/rails kinde:env_proof`: `PASS: a Development sign-in can't reach production`.
5. **Kinde, Production → Users:** deleted the simulator test user and other test accounts; 1 user left (the owner).
6. **Token lifetimes:** Kinde copies nothing between environments, so the new app had its own defaults. Development's set to production's: ID token 3,600 s, access 86,400 s, refresh 1,296,000 s.

### Interview questions (with short model answers)

1. **Why did development and production need separate identity environments?**
   Production trusted the same issuer and audience as my Mac, so any test account could have signed in to the live server. Now each has its own users, keys and audience.

2. **What's the difference between the issuer and the audience in a token?**
   The issuer is who signed it; the audience is which API it was made for. Checking only the issuer would accept a token made for another API of the same company.

3. **How does your server check a token without calling Kinde each time?**
   It caches Kinde's public keys and checks the RS256 signature itself, then the expiry, issuer and audience. Kinde is contacted only to refresh the keys.

4. **How did you prove the separation works?**
   One real sign-in, one token, two servers: development accepted it and production answered 401. The accepted half matters, because a broken token would also get 401. The token stayed in memory and was never printed.

5. **What broke when you moved to the new environment, and why not just match users by email?**
   Every user got a new ID, so existing development rows no longer matched. Matching on any email would let someone claim an account with an address they don't own, so the server links only on an email Kinde has verified, and never replaces an existing link.

## DS1 — Demo and cost safety (#85)

### The concept in plain words

- **A systemd timer** is Linux's built-in scheduler, like cron but with two extras: it logs every run to the journal (`journalctl -u <name>`), and `Persistent=true` runs a missed job once when the server comes back.
- **A lock file shared by jobs** (`flock /opt/bb/.lock`) means only one of them runs at a time: a deploy, the 3:00 AM backup or the 4:00 AM demo reset. The others wait.
- **Defense in depth for a destructive job.** The nightly reset deletes data, so it needs two independent keys: the user ID in configuration and a flag in the database. A typo in one can't point it at a real person.
- **A global budget alongside a per-user one** caps total spend, however many accounts are busy at once, including a shared demo account that many reviewers use.
- **Host authorization:** Rails answers only requests addressed to names on its list. That defends against DNS rebinding and forged `Host` headers.

### How Budget Buddy uses it

- `bb-demo-reset.timer` fires at 04:00 America/New_York. It runs `bb-demo-reset.service`, which runs `flock --wait 1800 /opt/bb/.lock /opt/bb/live/demo-reset`. That script runs `bin/rails demo:nightly` inside the running app container with `docker exec`, so it uses the app's own configuration and database connection.
- `demo:nightly` refuses unless `DEMO_USER_ID` names a user with `demo = true`, and no other user has the flag. Only the owner-run `demo:provision` sets the flag; no API parameter can.
- `deploy.sh` copies the script and both units out of the release's image, and installs and enables them after a healthy deploy, the same way as BK1's backup timer.
- `AiBudget.check!` raises the same `Exceeded` for either cap, so every feature's fallback stays exactly the same.
- `APP_HOSTS` holds only the origin's name. CloudFront doesn't forward the visitor's `Host`, so Rails never sees the CloudFront address.

### The trade-off and its alternative

- **A container-level cron (rejected):** a second scheduler inside Docker, with no journal and no shared lock with deploys.
- **A GitHub Actions schedule calling SSM (rejected):** it would need the deploy role to send a second command, which D-054 deliberately forbids.
- **One global cap means one busy day blocks everyone.** At about $0.11/day worst case, the owner chose cost certainty over availability. The per-user cap (200,000) keeps any one account, the demo included, from using more than a third of it.

### Commands the owner ran

Owner's run (2026-12-12 to 13), in the order of `infra/README.md` DS1. Kinde Production steps used the browser; production steps ran through Session Manager. No IDs or secrets are recorded here.

- **Kinde Production:** a registration request (`start_page=registration`, with a `state` of 8+ characters, which Kinde requires) landed on "The specified organization is not accepting registrations". Password selected (it replaces Email code; a user without a password still got a code). The demo user verified its address with a code through Email Routing, replaced its temporary password, and a second sign-in showed the password screen.
- **Production server:** `demo:provision` made the demo account user #1 (the first row in the production database); `DEMO_USER_ID` stored; a re-run of Deploy wrote 10 values to the env file and installed both timers. The reset by hand imported 1,076 synthetic transactions with 16,473 AI tokens (4 categorize calls). The first unattended run, at 09:00 UTC on 2026-12-13, deleted 1,147 rows and imported 1,075 transactions.

```bash
aws ssm start-session --target "$INSTANCE"                         # a shell on the server, no SSH
sudo docker exec "$(sudo docker ps -q --filter label=com.docker.compose.service=web)" ./bin/rails "demo:provision[kp_…]"   # "The demo account is user #1"
aws ssm put-parameter --name /bb/prod/DEMO_USER_ID --type SecureString --value "1"   # {"Version": 1}; then re-run Deploy
sudo flock --wait 1800 /opt/bb/.lock /opt/bb/live/demo-reset        # "Demo account #1: deleted 1 rows, imported 1076 transactions"
sudo systemctl list-timers bb-demo-reset.timer bb-backup.timer --no-pager   # both timers, with their next run
sudo journalctl -u bb-demo-reset --since yesterday --no-pager | tail -3     # the 4:00 AM run, then "Finished bb-demo-reset.service"
```

Lessons: a run by hand isn't in the unit's journal (only timer runs are); a narrow Terminal window cuts `list-timers` columns; Kinde's authorize page refuses a missing or short `state`.

### Interview questions (with short model answers)

1. **Why a systemd timer rather than cron for the nightly reset?**
   It's already on the server, logs each run to the journal, catches up on a missed run with `Persistent=true`, and starts the job as a unit I can check with `systemctl status`. Deploys install it from the same reviewed release.

2. **How do you stop the nightly reset from ever deleting a real user's data?**
   Two independent keys: the ID in Parameter Store and a demo flag in the database that only an owner-run task sets. If they disagree, or two users are flagged, it refuses. A test checksums every other user's rows before and after.

3. **What happens if the demo reset and a deploy start at the same moment?**
   Both take the same file lock (`flock`). Whichever comes second waits up to 30 minutes, so the reset never runs against a half-migrated database.

4. **Why have a global AI cap when there's already a per-user one?**
   The per-user cap bounds one account; the global one bounds the bill. A shared demo account used by many reviewers, or several users at once, can't push spend past about $0.11 a day.

5. **Your API sits behind CloudFront. Which host names should Rails accept?**
   Only what actually arrives. We don't forward the viewer's Host, so CloudFront sends the origin's name, and that's the only name allowed. Anything else gets 403, which blocks DNS rebinding and Host header tricks.

## IOS1 — iPhone production build (native#63)

### The concept in plain words

- **Signing** proves to the iPhone that a build came from your Apple Developer account and hasn't been changed. It takes two pieces: a **distribution certificate** (who signed it) and a **provisioning profile** (which app, which account, allowed to go to TestFlight and the App Store).
- **A bundle ID** is the app's permanent name to Apple (`dev.siobhan-ebert.budgetbuddy`). Two bundle IDs are two different apps on the phone, so the production and development builds can sit side by side.
- **A cloud build service** (EAS Build) runs the native build on a rented Mac from a clean copy of the repo, with the signing pieces it keeps for you. The result doesn't depend on what's lying around on your own Mac.
- **Build-time configuration:** an Expo app's `EXPO_PUBLIC_*` values are copied into the app when it's built. They aren't secrets (anyone can read them from the app); they just decide which server and which sign-in environment that build talks to.
- **TestFlight** is Apple's beta channel. Internal testers (people on your App Store Connect team) get a build without review; external testers (anyone, by email or link) get it after Apple's beta review of the first build of each version. A build stays testable for 90 days.
- **Export compliance:** US export rules cover encryption. An app that only uses standard HTTPS is exempt, and saying so in Info.plist (`ITSAppUsesNonExemptEncryption = NO`) answers Apple's question for every build.

### How Budget Buddy uses it

- `eas.json`'s `production` profile sets `APP_VARIANT=production`; `app.config.ts` turns that into the production bundle ID. Every other build, including the Xcode development build, keeps `app.budgetbuddy.mvp.dev`.
- The profile reads the app values from the Expo project's **production** environment (set by the owner with `eas env:create`). The repo holds only their names, at the end of `.env.example`, and a test fails if the code reads a name that isn't listed or if a value appears in `eas.json`.
- `.env` is gitignored, so EAS never uploads it: the development values (the LAN IP, Kinde Development) can't reach a production build.
- EAS keeps the build number and adds one per build (`appVersionSource: remote`, `autoIncrement`), because App Store Connect refuses a reused build number.
- `eas submit` uploads to the App Store Connect record (Apple ID 6846069817). Testers: the owner internal; external groups "Testers" and "Reviewers" (D-053).

### The trade-off and its alternative

- **A local Xcode archive (rejected):** free and unlimited with no third party, but manual, and easy to build with the development `.env` by mistake. The free EAS plan (15 iOS builds a month, low-priority queue of up to 90+ minutes, 45-minute limit) is plenty for 1–3 testers.
- **Values in `eas.json` (rejected):** simpler, but puts production addresses in a public repo, against KINDE-ENV's rule. The cost of the chosen way: the values live in Expo's dashboard, so the repo alone can't show them; the names list makes up for that.
- **Testers all internal (rejected):** no review wait, but each tester would join the App Store Connect team. External groups need Apple's review once per version, which reviewers need anyway.

### Commands the owner ran

Owner's run (2026-12-13 to 14), from `bb-client` on the IOS1 branch. No values are recorded here (none are secret, but the repo keeps only names).

```bash
npx eas-cli@latest login
npx eas-cli@latest env:set production --visibility plaintext --name EXPO_PUBLIC_API_BASE_URL --value "https://<CloudFront address>/api/v1"   # and 5 more names
npx eas-cli@latest env:list production                                  # exactly the 6 EXPO_PUBLIC_ names
npx eas-cli@latest build --platform ios --profile production            # y to a new distribution certificate and provisioning profile
npx eas-cli@latest submit --platform ios --profile production --latest  # build 1.0.0 (2) to App Store Connect
```

Then in App Store Connect: Test Information (description, feedback email, contact, demo sign-in, review notes, privacy policy URL), an internal group with the owner only, external groups "Testers" and "Reviewers", Submit for Review (2026-12-13, about 8:20 PM).

Lessons: in `env:set` only the text after `--value` changes (the name stays as written); a temporary Kinde password must be made permanent by signing in once before Apple gets it; Apple's ITMS-90725 email is a warning about next year's minimum Xcode, not a failed upload.

### Interview questions (with short model answers)

1. **What do a distribution certificate and a provisioning profile each do?**
   The certificate says who signed the build; the profile ties the app's bundle ID and that certificate to a purpose (App Store/TestFlight distribution). The phone checks both before it runs the app.

2. **Your app's API address is in a public build. Is that a security problem?**
   No: anything bundled into an app can be read by its users, so it must never be a secret. Security comes from the server (token checks, ownership). We still keep production values out of the public repo so a reader can't confuse or reuse them.

3. **How do you make sure a production build can't use development settings?**
   The production values come only from EAS's production environment, the build runs from a clean checkout where `.env` (gitignored) doesn't exist, and a different bundle ID makes it a separate app. A test checks that the build profile names the production environment.

4. **Why does App Store Connect reject an upload, even though nothing in the code changed?**
   Most often a reused build number: each upload of a version needs a higher one. We let EAS keep and increment it remotely.

5. **Internal or external TestFlight testers for a reviewer outside your team?**
   External: they need no access to your Apple account, invited by email or link. The trade-off is Apple's beta review of the first build of each version.

## OPS1 — Go-live check and docs (#87)

### The concept in plain words

- **A runbook** is the list of steps for each job you'll one day do under stress: deploy, undo, restore, rotate a secret, add or remove someone, shut it all down. Written while calm, followed when not.
- **A heartbeat (dead man's switch) alert** works the other way round from a normal alert: the job reports "I'm done" to an outside service, and the service emails you when the report *doesn't* come. That catches the failures that can't report themselves: the server off, the timer broken, the script never started.
- **An uptime monitor** asks the public address every few minutes whether the app answers, and emails you when it stops and when it's back.
- **Restore vs restore drill:** the drill proves a backup *could* be restored, in a throwaway copy. A real restore replaces live data, so it needs a way back (a safety backup), a deliberate confirmation, and a check before the switch.
- **Secret rotation without downtime:** for a while, the receiver accepts both the old and the new secret; you switch the sender, check, then retire the old one. At no moment does a correct request get refused.

### How Budget Buddy uses it

- `bin/backup daily` pings a Healthchecks.io check when it ends: the plain URL on success, `URL/fail` on failure. Healthchecks expects a ping every day at 3:00 AM New York time with 2 hours' grace. The ping is an empty request; the URL is kept in Parameter Store because anyone holding it could fake a "backup done".
- UptimeRobot requests `/up` through CloudFront every 5 minutes. `/up` only says the app answers.
- `bin/restore` takes two 5-minute links (the backup and its manifest, both from S3, so it works on a brand-new server), asks for the backup's date, takes the deploy lock, backs up the current database, restores into a *separate* database, checks it against the manifest, and only then swaps the names. The old database stays on the server until the owner removes it.
- `docs/DEPLOYMENT.md` holds every procedure, with D-051's origin-secret rotation (two accepted values, then CloudFront switched through the stack, then the old value removed).

### The trade-off and its alternative

- **CloudWatch alarms (rejected):** no third party, but a missed backup leaves no metric unless the script publishes one, and alarms with email need SNS set up and cost a little. Healthchecks receives nothing but an empty ping and is free for 20 checks.
- **Restoring straight over production (rejected):** simpler, but a bad or wrong backup would destroy the live data before the check. Restoring beside it costs twice the disk for a moment, and gives a free undo.
- **Hand-typed restore commands (rejected):** no new script to test, but easy to get wrong under stress, and Postgres errors can print rows.

### Commands the owner ran

Owner's setup (2026-12-15), from the Mac. No values are recorded here.

```bash
read -rs 'V?Paste the ping URL: '; print; aws ssm put-parameter --name /bb/prod/BACKUP_HEARTBEAT_URL --type SecureString --overwrite --value "$V"; unset V
aws ssm get-parameter --name /bb/prod/BACKUP_HEARTBEAT_URL --with-decryption --query Parameter.Value --output text | grep -cE '^https://hc-ping\.com/[A-Za-z0-9_/-]+$'
```

Lessons: the text inside `'V?…: '` is only the prompt's label, so a URL typed there lands in shell history (the check was re-created for a new URL). Pasting three times stores the value three times, which the format check (`1` or `0`, never the value) catches.

### Interview questions (with short model answers)

1. **Why does a backup alert ping on success, instead of the script emailing on failure?** — A script that never runs can't report its own failure. With a heartbeat, silence is the alarm, so a dead server, a broken timer or a hung job are all caught.
2. **Your restore check fails halfway. What state is production in?** — Unchanged: the backup was restored into a separate database and compared there; the swap only happens after the check passes. The app is stopped on purpose so the owner decides what's next.
3. **How do you rotate a shared secret between CloudFront and the server without downtime?** — Make the server accept both old and new, switch CloudFront to the new one, check real traffic, then remove the old one from the server.
4. **Why is a monitoring ping URL treated as a secret when it carries no data?** — Anyone holding it can report a success that didn't happen, which silences the alert. Same handling as a token: Parameter Store, never on a command line or in output.
5. **What does tearing down need beyond deleting the stack?** — Turning off termination protection and emptying the image repositories first; then the resources kept on purpose (backup bucket and its key) after the backups expire; and the pieces outside AWS: DNS, Kinde, GitHub, monitors, TestFlight.
