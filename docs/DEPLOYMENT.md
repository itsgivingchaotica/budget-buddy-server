# Budget Buddy — production runbook

**Status:** Living document (OPS1, go-live check and docs, #87) · **Last updated:** 2026-12-15

What to do, step by step, for every routine and emergency job on production. The owner runs every AWS command and every step on the server (D-049): AWS commands in the Mac's terminal from `bb-server/`, after `aws login`; server steps in a Session Manager shell. Each step says what success looks like. Steps that are already written in full elsewhere are linked, not copied.

**Before any AWS command,** in each new terminal window:

```bash
export AWS_REGION=us-east-2 AWS_PAGER=""
```

```bash
INSTANCE=$(aws cloudformation describe-stacks --stack-name bb-prod --query "Stacks[0].Outputs[?OutputKey=='InstanceId'].OutputValue" --output text)
```

**Open a shell on the server** (Session Manager; there's no SSH):

```bash
aws ssm start-session --target "$INSTANCE"
```

⚠️ **Never paste into a chat, an issue or a note:** a secret, a presigned link, the Healthchecks ping URL, or any output that shows a person's data. Every tool below prints names and counts only.

## What's live

| Piece | Where | Details |
|---|---|---|
| App | TestFlight (build 1.0.0 (2)), external groups "Testers" and "Reviewers" | client `README.md`, IOS1 |
| API | `https://daifwrht6ttpa.cloudfront.net/api/v1` → CloudFront → one t4g.micro in us-east-2 (Caddy → Rails → Postgres 17, in Docker) | [`ARCHITECTURE.md`](ARCHITECTURE.md) §7.3 |
| Sign-in | Kinde **Production** (self sign-up off); development uses its own Kinde environment (D-055) | below, "Kinde: Production matches Development" |
| Secrets | Parameter Store `/bb/prod/*` | [`infra/PARAMETERS.md`](../infra/PARAMETERS.md) |
| Backups | Nightly at 3:00 AM New York + before each deploy → S3, encrypted, kept 30 days | [`infra/README.md`](../infra/README.md), BK1 |
| Demo account | Reset nightly at 4:00 AM New York | [`infra/README.md`](../infra/README.md), DS1 |
| Alerts | Healthchecks.io (missed or failed backup), UptimeRobot (`/up` every 5 minutes); both email the owner | below |

## Deploy

A merge to `main` deploys by itself: CI passes, then GitHub Actions → **Deploy** builds the images and runs `deploy/deploy.sh` on the server (pre-deploy backup, migrations, start, `/up` check, automatic rollback if `/up` fails). Watch the run go green, then check:

```bash
curl -s -o /dev/null -w '%{http_code}\n' https://daifwrht6ttpa.cloudfront.net/up
```

**Success:** `200`.

**Re-deploy the same commit** (after changing a Parameter Store value, so the app reads it): GitHub → Actions → **Deploy** → the latest successful run → **Re-run all jobs**.

## Roll back

- **Automatic:** if the new release's `/up` fails, the deploy starts the previous release again and reports failure. Proven once by the rollback test ([`infra/README.md`](../infra/README.md), "Rollback test").
- **By hand (the release is healthy but wrong):** on GitHub, open the merged PR → **Revert** → merge the revert PR. That deploys the previous code the normal way, with a backup first. Migrations are additive (house rule), so the older code runs on the newer schema.
- **The data is wrong, not the code:** restore a backup (below).

## Backups and the alert

- **Check last night's backup, prove the server can't read it, run the restore drill** (once in M3, then monthly): [`infra/README.md`](../infra/README.md), "Backups and the restore drill".
- **Missed-backup alert:** after each nightly backup the server pings a Healthchecks.io check (`/fail` if it failed). The check expects a ping daily at 3:00 AM New York time (cron `0 3 * * *`, `America/New_York`, 2 hours' grace); a missing or failed night emails you. The ping URL is `/bb/prod/BACKUP_HEARTBEAT_URL` ([`infra/PARAMETERS.md`](../infra/PARAMETERS.md)). The ping carries no data.
  - **Check it's wired** (the morning after a deploy): Healthchecks shows the check green, last ping around 3:0x AM. On the server, the backup's log ends with `backup: heartbeat sent`:
    ```bash
    sudo journalctl -u bb-backup --since yesterday --no-pager | tail -3
    ```
  - **When the email comes:** run that `journalctl` command. The lines name the failed step, never data. Then take a backup by hand once the cause is fixed:
    ```bash
    sudo flock --wait 1800 /opt/bb/.lock /opt/bb/live/backup daily
    ```
- **Uptime monitor:** UptimeRobot checks `https://daifwrht6ttpa.cloudfront.net/up` every 5 minutes and emails you when it's down and when it's back. `/up` only says the app answers; it reads no data.

## Restore a backup (real)

Replaces the production database with a backup. Use it after a data mistake, or on a new server. It's `bin/restore`; the drill (`bin/restore-drill`) is the rehearsal and changes nothing.

**What it does, and what it changes if a step fails:**

1. Checks both links (the `.dump` and its `.manifest.tsv`) are for the same backup in our bucket. *Nothing changed.*
2. Asks you to type the backup's date. *Nothing changed.*
3. Downloads both and checks the dump against the manifest's checksum. *Nothing changed.*
4. Takes the deploy lock, so no deploy, backup or demo reset runs at the same time. *Nothing changed.*
5. Backs up the current database to S3 (`predeploy/<stamp>.dump`, no commit label). *Nothing changed.*
6. Stops the app, then restores into a new database, `bb_server_restore`.
7. Compares the restored copy with the manifest. **If it differs, it stops:** production's database is unchanged, but the app stays stopped and the script prints what to do next. You decide.
8. Swaps: the current database becomes `bb_server_before_<stamp>` (kept on the server), and the restored copy becomes `bb_server_production`.
9. Starts the app and waits for `/up`.

**On a new server** (the old one is gone or replaced): deploy first (re-run the latest Deploy), so the app, an empty database and the scripts exist. The new server has no manifests of its own, which is why the manifest also comes from S3.

### Steps

**1. Pick the backup** (Mac). The latest nightly one:

```bash
BUCKET=$(aws cloudformation describe-stacks --stack-name bb-prod --query "Stacks[0].Outputs[?OutputKey=='BackupBucketName'].OutputValue" --output text)
KEY=$(aws s3api list-objects-v2 --bucket "$BUCKET" --prefix daily/ --query "sort_by(Contents[?ends_with(Key, '.dump')], &LastModified)[-1].Key" --output text)
print "$KEY"
```

To restore an older one, list them and set `KEY` by hand (keep the `.dump` ending):

```bash
aws s3api list-objects-v2 --bucket "$BUCKET" --prefix daily/ --query "Contents[?ends_with(Key, '.dump')].Key" --output text | tr '\t' '\n'
```

**2. Copy the two links and open a shell, in one go.** The links are never shown; each lets anyone holding it download for 5 minutes. They're copied one after the other: the dump's link now, the manifest's after you've pasted the first.

```bash
aws s3 presign "s3://$BUCKET/$KEY" --expires-in 300 | pbcopy; echo "dump link copied (5 minutes)"
aws ssm start-session --target "$INSTANCE"
```

**3. On the server:**

```bash
sudo /opt/bb/live/restore
```

At `Paste the backup's link (.dump)`: Cmd+V, Return (nothing appears). Then, **in a second Mac terminal window** (same setup lines at the top, plus `BUCKET` and `KEY` from step 1), copy the manifest's link:

```bash
aws s3 presign "s3://$BUCKET/${KEY%.dump}.manifest.tsv" --expires-in 300 | pbcopy; echo "manifest link copied"
```

Back on the server, at `Paste its manifest's link`: Cmd+V, Return. Then type the date it shows you (`2026-12-14`, for example) and Return.

**Success:** `backing up the current database first`, the safety backup's name, `restored copy matches the manifest (N tables, …)`, `swapped: the previous database is kept on this server as bb_server_before_…`, then `PASS: … is now production's database; the app is up`.

**4. Check from the Mac:** the `/up` check under "Deploy", then sign in on the phone.

**5. A few days later, free the space** (the script printed the exact command):

```bash
sudo docker exec "$(sudo docker ps -q --filter label=com.docker.compose.service=db)" dropdb -U bb_server bb_server_before_STAMP
```

**If it says the app is STOPPED:** nothing in production changed. Read the reason (a table name at most), make sure the links were for the backup you meant, then either run it again with another backup, or start the app on the unchanged database with the `docker start` command it printed. Then remove the half-restored copy with the `dropdb … bb_server_restore` command it printed.

**To undo a restore:** restore the safety backup (`predeploy/<stamp>.dump` from step 5) the same way.

## Rotate a secret

The general pattern: put the new value in Parameter Store with `--overwrite` ([`infra/PARAMETERS.md`](../infra/PARAMETERS.md) has the command for each), then re-run the latest Deploy so the app reads it. Typed secrets use `read -rs` so they never show or reach shell history; the text in `'V?…: '` is only the prompt's label, so leave it as it is.

| Secret | Extra steps |
|---|---|
| `ORIGIN_VERIFY_SECRET` | Must be done without downtime: D-051's steps below |
| `ANTHROPIC_API_KEY` | Make the new key first (console, named `bb-prod`), put it, re-deploy, check the coach answers, then delete the old key in the console |
| `CLOUDFLARE_DNS_API_TOKEN` | Make the new token first (same permissions, D-052), put it, re-deploy, then delete the old token |
| `BACKUP_HEARTBEAT_URL` | Delete and re-create the Healthchecks check (a new URL), then put it; takes effect at the next deploy |
| `SECRET_KEY_BASE` | Generated (`openssl rand -hex 64`); the API keeps no sessions or cookies, so nothing breaks |
| `BB_SERVER_DATABASE_PASSWORD` | Not by Parameter Store alone: Postgres keeps the old password in its data. Ask the Builder for a planned change first |

### The origin secret, without downtime (D-051)

CloudFront sends the secret in `X-Origin-Verify`; the server accepts the current value and, during a rotation, the previous one.

**1. Keep the old value as "previous", and put a new current value** (nothing is printed):

```bash
aws ssm put-parameter --name /bb/prod/ORIGIN_VERIFY_SECRET_PREVIOUS --type SecureString --value "$(aws ssm get-parameter --name /bb/prod/ORIGIN_VERIFY_SECRET --with-decryption --query Parameter.Value --output text)"
```

```bash
aws ssm put-parameter --name /bb/prod/ORIGIN_VERIFY_SECRET --type SecureString --overwrite --value "$(openssl rand -hex 32)"
```

**2. Re-run the latest Deploy.** The app now accepts both values. CloudFront still sends the old one, so nothing changes for users. Check `/up` (under "Deploy").

**3. Give CloudFront the new value** through the stack (only this parameter changes; `deploy` keeps the others):

```bash
OV="$(aws ssm get-parameter --name /bb/prod/ORIGIN_VERIFY_SECRET --with-decryption --query Parameter.Value --output text)"
aws cloudformation deploy --stack-name bb-prod --template-file infra/bb-prod.yaml --capabilities CAPABILITY_NAMED_IAM --no-execute-changeset --tags Project=bb-prod --parameter-overrides OriginVerifySecret="$OV"; unset OV
```

Read the change set as [`infra/README.md`](../infra/README.md) "Later changes to the stack" says. **Expected:** one row, `Modify Distribution`, Replacement `False`. Execute it and wait for `UPDATED` (CloudFront takes 5–10 minutes; the wait covers it).

**4. Check:** `/up` gives `200`, and the app on the phone loads Home (a signed-in request).

**5. Retire the old value,** then re-run the latest Deploy:

```bash
aws ssm delete-parameter --name /bb/prod/ORIGIN_VERIFY_SECRET_PREVIOUS
```

**Success:** `/up` still `200`, and the phone still works. The old secret now gets 403.

## Add or remove a person

Sign-up is closed in Kinde Production (D-047), so you add each person yourself.

**Add:**

1. Kinde **Production** → Users → **Add user**: their name and email. No password: they sign in with a code sent to that email.
2. App Store Connect → TestFlight → the "Testers" group → add their email (Apple sends the invite; the first build of each version needs Beta App Review).
3. Tell them: install TestFlight, accept the invite, open Budget Buddy, sign in with that email and the code. The app creates their account on first sign-in and opens Activity.
4. Tell them what the app keeps and where (the privacy note in the app), and that it's a test version.

**Remove:**

1. If they ask for their data, export it first ([`infra/README.md`](../infra/README.md), PRIV1 step 4).
2. Delete their data with `user:delete` (PRIV1 step 5: dry run, then `CONFIRM`), then delete them in Kinde Production.
3. App Store Connect → TestFlight → the group → remove them.
4. Backups keep their rows until they expire (up to 37 days). Say so if they ask.

## Export or delete someone's data

[`infra/README.md`](../infra/README.md), "User data: export, delete and the log check" (PRIV1), steps 4 and 5. Only for a request from the email address Kinde Production has for that person.

## Run the demo reset by hand

[`infra/README.md`](../infra/README.md), "Demo account and cost safety", step 7:

```bash
sudo flock --wait 1800 /opt/bb/.lock /opt/bb/live/demo-reset
```

## Kinde: Production matches Development

Production and Development are separate Kinde environments (D-055). After any change in one, compare these in both (Kinde → the environment → Settings → Applications → the mobile app, and Settings → APIs):

| Setting | Must match? | Production's value |
|---|---|---|
| Allowed callback URLs | yes | `budget-buddy-scheme://kinde_callback` |
| Allowed logout redirect URLs | yes | `budget-buddy-scheme://kinde_logout` |
| Access token lifetime (the app → Tokens) | yes | record it in `PROGRESS.md` when checked |
| Refresh token lifetime (the app → Tokens) | yes | record it in `PROGRESS.md` when checked |
| Authentication method | no | Password, with "Sign in with a code" (DS1) |
| Self sign-up | no | **off** (D-047); Development is your choice |
| API audience | no (each has its own) | `https://api.budgetbuddy.app` |

**Why the token lifetimes matter:** the app refreshes the access token once on a 401 (C0). If Production's access tokens were much shorter, people would see more refreshes; if its refresh tokens were shorter, they'd be sent back to sign in sooner. Neither value is secret.

## Tear down

Only when the project ends. Order matters: some pieces are protected or kept on purpose.

1. **Last copies:** a backup by hand (under "Backups and the alert"), and an export for anyone who asks.
2. **Tell testers** and expire the build: App Store Connect → TestFlight → the build → **Expire build**.
3. **Allow the server to be deleted** (it's protected against accidental termination):
   ```bash
   aws ec2 modify-instance-attribute --instance-id "$INSTANCE" --no-disable-api-termination
   ```
4. **Empty the image repositories** (CloudFormation can't delete them with images inside):
   ```bash
   for r in bb-app bb-caddy; do aws ecr batch-delete-image --repository-name "$r" --image-ids "$(aws ecr list-images --repository-name "$r" --query 'imageIds' --output json)" >/dev/null && echo "$r emptied"; done
   ```
5. **Delete the stack** (server, database, CloudFront, roles; about 15 minutes):
   ```bash
   aws cloudformation delete-stack --stack-name bb-prod
   aws cloudformation wait stack-delete-complete --stack-name bb-prod && echo DELETED
   ```
6. **Kept on purpose:** the backup bucket and its key (`DeletionPolicy: Retain`), so the backups outlive the server. Backups expire after 30 days. After that, empty the bucket (versions too) in the S3 console, delete it, then schedule the key's deletion (KMS console → the key → **Schedule key deletion**, 30 days). The key costs about $1 a month until then.
7. **The rest:** Parameter Store (`/bb/prod/*`), Cloudflare (the `origin.budgetbuddy` A record and the DNS token), GitHub (the `production` environment), Kinde Production (the users, the app), Healthchecks and UptimeRobot (delete the check and the monitor), Expo (the `production` environment variables).
8. **Check the bill** the next month: Billing → Bills shows only the bucket and key, then nothing.

## Monthly

- Restore drill ([`infra/README.md`](../infra/README.md)); record PASS/FAIL in [`PROGRESS.md`](PROGRESS.md).
- Cost: Billing → Cost Explorer, forecast for the month (the target is under $15).
- IAM → Credential report: still 0 access keys.
- `sudo /opt/bb/live/log-check`: `0 lines contain one`.
