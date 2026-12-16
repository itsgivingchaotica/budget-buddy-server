# Budget Buddy — production parameters (`/bb/prod/*`)

**Status:** Living document (INF1, infrastructure as code, #82) · **Last updated:** 2026-12-15 (OPS1)

Every value the production server reads from SSM Parameter Store (D-045, secrets in Parameter Store). CloudFormation can't create `SecureString` parameters, so `infra/bb-prod.yaml` creates none: the owner puts each one by hand with the commands below (D-049, the owner runs AWS). The deploy script (DEP1) copies every `/bb/prod/*` value into a root-only env file (mode 600) that Compose reads. The name after `/bb/prod/` is the environment variable's name.

**Where the list comes from:** `compose.production.yaml` (every `${…:?}` is required), the app's `ENV` reads, D-051 (the origin secret, current and previous) and D-052 (the Cloudflare token). The Kinde values here are **production's**. Development has its own Kinde environment, whose values live only in the two `.env` files on the Mac (D-055, separate Kinde development environment).

## The list

| Name | Required | What it holds | Who reads it | Where the value comes from |
|---|---|---|---|---|
| `BB_SERVER_DATABASE_PASSWORD` | yes | Postgres password for `bb_server` | `db`, `web` | generated (`openssl rand -hex 32`) |
| `SECRET_KEY_BASE` | yes | Rails' signing secret | `web` | generated (`openssl rand -hex 64`) |
| `ORIGIN_VERIFY_SECRET` | yes | D-051 secret CloudFront sends as `X-Origin-Verify` (also passed to the stack, see below) | `web` | generated (`openssl rand -hex 32`) |
| `ORIGIN_VERIFY_SECRET_PREVIOUS` | **only while rotating** | The old D-051 secret during a rotation | `web` | the old value; deleted when the rotation ends |
| `APP_HOSTS` | yes | Host names Rails answers to: `origin.budgetbuddy.siobhan-ebert.dev` (CloudFront sends the origin's name as Host) | `web` | fixed text, not secret |
| `ORIGIN_SITE` | yes | The name Caddy gets a certificate for: `origin.budgetbuddy.siobhan-ebert.dev` | `caddy` | fixed text, not secret |
| `CLOUDFLARE_DNS_API_TOKEN` | yes | Cloudflare token for Caddy's DNS check (D-052) | `caddy` (wired in DEP1) | Cloudflare dashboard, shown once |
| `KINDE_ISSUER_URL` | yes | `https://<domain>.kinde.com` of the **production** Kinde business, self sign-up closed (D-047) | `web` | Kinde: production environment → Details |
| `KINDE_AUDIENCE` | yes | The production Kinde API's audience | `web` | Kinde: production → APIs |
| `ANTHROPIC_API_KEY` | yes | An Anthropic key used **only** by production, under the console's spend limit | `web` | Anthropic console → API keys (new key, named `bb-prod`) |

**Optional** (the app has defaults; `compose.production.yaml` passes these to `web`, blank meaning the default):

| Name | What it holds | Default |
|---|---|---|
| `DEMO_USER_ID` | DS1 (demo and cost safety): the demo account's user id, printed by `demo:provision` (`infra/README.md`, DS1 step 5). Without it, the nightly demo reset refuses to run | none |
| `AI_GLOBAL_DAILY_TOKEN_CAP` | DS1: tokens per day for all users together | 600,000 |
| `AI_DAILY_TOKEN_CAP` | Tokens per user per day | 200,000 |

**Read by the server's own scripts, not the app** (in the env file, never passed to a container):

| Name | What it holds | Without it |
|---|---|---|
| `BACKUP_HEARTBEAT_URL` | OPS1 (go-live check and docs): the Healthchecks.io ping URL (`https://hc-ping.com/…`) for the missed-backup alert. `bin/backup daily` pings it when the nightly backup succeeds, and `…/fail` when it fails. A secret: anyone holding it could report a backup that never ran. Only `https://hc-ping.com/` URLs are used | the backup runs and says "no heartbeat configured"; no alert |

**Not passed to the container today**, so setting them changes nothing until `compose.production.yaml` lists them: `ANTHROPIC_CATEGORIZATION_MODEL`, `ANTHROPIC_ASSISTANT_MODEL`, `API_REQUESTS_PER_IP_PER_5MIN`, `RAILS_LOG_LEVEL` (found in DS1).

**Why there's no "previous" value at the start:** Parameter Store can't hold an empty value, and any placeholder would be accepted as a valid secret. The app treats a missing `ORIGIN_VERIFY_SECRET_PREVIOUS` as "no previous secret". Create it only during a rotation (D-051 steps), then delete it.

**Not here, on purpose:** `BB_IMAGE` and the Caddy image (the deploy script sets them per commit), `MIGRATE_ON_BOOT` (stays off), `DATABASE_URL` (Compose builds it).

## Commands

Run in **your Mac's terminal (zsh)**, signed in as in `infra/README.md`. None of them prints a value: `put-parameter` replies with only `Version` and `Tier`.

**How these work:**

- **Typed or pasted secrets** use zsh's `read -rs`. It doesn't echo what you paste and doesn't save it in shell history. The `print` afterwards just ends the line.
- **Generated secrets** go straight from `openssl` into Parameter Store, and nobody ever sees them. Nobody needs to: the server reads them.
- `--overwrite` is only needed to change a value later. The first `put` doesn't need it.

Start with one setup line, so every command below targets the project's Region:

```bash
export AWS_REGION=us-east-2
```

### Generated secrets (nothing to type)

Put `ORIGIN_VERIFY_SECRET` **first**: the stack deploy reads it (see `infra/README.md`, step 1).

```bash
aws ssm put-parameter --name /bb/prod/ORIGIN_VERIFY_SECRET --type SecureString --value "$(openssl rand -hex 32)"
```

```bash
aws ssm put-parameter --name /bb/prod/BB_SERVER_DATABASE_PASSWORD --type SecureString --value "$(openssl rand -hex 32)"
```

```bash
aws ssm put-parameter --name /bb/prod/SECRET_KEY_BASE --type SecureString --value "$(openssl rand -hex 64)"
```

Never overwrite `BB_SERVER_DATABASE_PASSWORD` once the database exists. Postgres keeps the password it was created with, so the app would stop connecting.

### Fixed names (not secret)

```bash
aws ssm put-parameter --name /bb/prod/APP_HOSTS --type SecureString --value "origin.budgetbuddy.siobhan-ebert.dev"
```

```bash
aws ssm put-parameter --name /bb/prod/ORIGIN_SITE --type SecureString --value "origin.budgetbuddy.siobhan-ebert.dev"
```

(They're `SecureString` too, so the deploy script fetches everything with one call.)

### Pasted values (hidden while you paste)

Each block: run it, paste the value at the prompt, press Enter.

```bash
read -rs 'V?Cloudflare DNS token: '; print; aws ssm put-parameter --name /bb/prod/CLOUDFLARE_DNS_API_TOKEN --type SecureString --value "$V"; unset V
```

```bash
read -rs 'V?Production Kinde issuer URL (https://…kinde.com): '; print; aws ssm put-parameter --name /bb/prod/KINDE_ISSUER_URL --type SecureString --value "$V"; unset V
```

Optional, for the missed-backup alert (OPS1; Healthchecks.io → the check → its ping URL). The next deploy copies it into the env file:

```bash
read -rs 'V?Healthchecks ping URL (https://hc-ping.com/…): '; print; aws ssm put-parameter --name /bb/prod/BACKUP_HEARTBEAT_URL --type SecureString --value "$V"; unset V
```

```bash
read -rs 'V?Production Kinde API audience: '; print; aws ssm put-parameter --name /bb/prod/KINDE_AUDIENCE --type SecureString --value "$V"; unset V
```

```bash
read -rs 'V?Production-only Anthropic API key: '; print; aws ssm put-parameter --name /bb/prod/ANTHROPIC_API_KEY --type SecureString --value "$V"; unset V
```

### Check (names only, never values)

```bash
aws ssm get-parameters-by-path --path /bb/prod --query 'Parameters[].Name' --output table
```

**Success:** the table lists 9 names: every row in "The list" except `ORIGIN_VERIFY_SECRET_PREVIOUS`.

⚠️ Never add `--with-decryption` to a command whose output goes to the terminal: it prints the values.
