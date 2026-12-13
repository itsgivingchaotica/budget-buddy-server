# Budget Buddy — production infrastructure (`infra/`)

**Status:** Living document (INF1, infrastructure as code, #82) · **Last updated:** 2026-12-12 (DS1)

| File | What it is |
|---|---|
| `bb-prod.yaml` | The CloudFormation template: stack `bb-prod`, us-east-2 |
| `check_template.py` | Security checks cfn-lint doesn't make (least-privilege IAM, no SSH, encryption). CI runs both |
| `PARAMETERS.md` | Every `/bb/prod/*` value and the command to put it |

The owner runs every AWS command (D-049). Concepts: `docs/INFRA_STUDY_NOTES.md` (INF1 section).

**Check locally (optional, no AWS needed; CI runs the same checks).** macOS has no bare `pip` or `python`, and its own `python3` (3.9) is too old for cfn-lint 1.62, so install it once with Homebrew's Python 3.12 into its own environment in your home folder (outside the repo):

```bash
python3.12 -m venv ~/.venvs/cfn-lint && ~/.venvs/cfn-lint/bin/pip install cfn-lint==1.62.0
```

Then, from `bb-server/`:

```bash
~/.venvs/cfn-lint/bin/cfn-lint --regions us-east-2 -- infra/bb-prod.yaml && ~/.venvs/cfn-lint/bin/python infra/check_template.py
```

**Success:** no cfn-lint output, then `All INF1 template checks passed`.

## First deploy (owner, in this order)

All commands run in your Mac's terminal from `bb-server/`. Sign in first:

```bash
aws login --region us-east-2
```

Then start each terminal session with:

```bash
export AWS_REGION=us-east-2
```

### 1. Create a change set, read it, then execute it

**a. Look up three values** (read-only; nothing secret is printed):

```bash
aws ssm get-parameter --name /aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-arm64 --query Parameter.Value --output text
```

Shows the image ID, `ami-…`.

```bash
aws ec2 describe-managed-prefix-lists --filters Name=prefix-list-name,Values=com.amazonaws.global.cloudfront.origin-facing --query 'PrefixLists[0].PrefixListId' --output text
```

Shows the prefix list ID, `pl-…`.

```bash
aws sts get-caller-identity --query Arn --output text
```

Shows who you're signed in as. If it's `arn:aws:sts::<account>:assumed-role/<RoleName>/<session>`, the key policy needs the **role's** ARN. Get it with the command below, replacing `ROLE_NAME` with `<RoleName>` from that output:

```bash
aws iam get-role --role-name ROLE_NAME --query Role.Arn --output text
```

That `arn:aws:iam::…:role/…` value is `OwnerPrincipalArn`. If the first command already printed `arn:aws:iam::…:user/…`, use it as it is.

**b. Put the origin secret** (the first command in `PARAMETERS.md`), then load it into a variable without printing it:

```bash
aws ssm put-parameter --name /bb/prod/ORIGIN_VERIFY_SECRET --type SecureString --value "$(openssl rand -hex 32)"
```

```bash
OV="$(aws ssm get-parameter --name /bb/prod/ORIGIN_VERIFY_SECRET --with-decryption --query Parameter.Value --output text)"
```

**c. Create the change set without running it.** Replace the three `…` values with what step a printed:

```bash
aws cloudformation deploy --stack-name bb-prod --template-file infra/bb-prod.yaml --capabilities CAPABILITY_NAMED_IAM --no-execute-changeset --tags Project=bb-prod --parameter-overrides AmiId=ami-… CloudFrontPrefixListId=pl-… OwnerPrincipalArn=arn:aws:iam::…:role/… OriginVerifySecret="$OV"; unset OV
```

It ends by printing a `describe-change-set` command that names the change set (an ARN).

**d. Read the change set** (the secret is masked as `****`). Replace `CHANGE_SET_ARN` with that ARN:

```bash
aws cloudformation describe-change-set --change-set-name CHANGE_SET_ARN --query 'Changes[].ResourceChange.[Action,LogicalResourceId,ResourceType]' --output table
```

**Success:** 23 rows, all `Add`. Paste the table to Claude Code and read it together before executing.

**e. Execute it and wait** (CloudFront takes about 5–10 minutes):

```bash
aws cloudformation execute-change-set --change-set-name CHANGE_SET_ARN
```

```bash
aws cloudformation wait stack-create-complete --stack-name bb-prod && echo CREATED
```

**Success:** `CREATED`. If it fails instead, run the command below and paste the result (resource names and reasons only, no secrets):

```bash
aws cloudformation describe-stack-events --stack-name bb-prod --query "StackEvents[?contains(ResourceStatus,'FAILED')].[LogicalResourceId,ResourceStatusReason]" --output table
```

**Outputs** (not secret; you need `ElasticIp` for steps 2 and 3):

```bash
aws cloudformation describe-stacks --stack-name bb-prod --query 'Stacks[0].Outputs[].[OutputKey,OutputValue]' --output table
```

### 2. Cloudflare: the origin's A record

Cloudflare dashboard → `siobhan-ebert.dev` → DNS → Records → Add record:

- Type `A`, Name `origin.budgetbuddy`, IPv4 address = `ElasticIp`.
- Proxy status **DNS only** (grey cloud), TTL Auto.

**Success:** the command below prints the Elastic IP (it can take a minute):

```bash
dig +short origin.budgetbuddy.siobhan-ebert.dev
```

### 3. Cloudflare: the DNS token (D-052)

My Profile → API Tokens → Create Token → Custom token:

- Name `bb-prod-caddy-dns`.
- Permissions: **Zone → Zone → Read** and **Zone → DNS → Edit**.
- Zone resources: Include → Specific zone → `siobhan-ebert.dev`.
- Client IP Address Filtering: Is in → the Elastic IP.
- No expiry (rotate it by hand; OPS1 writes the runbook).

The token is shown **once**. Don't copy it anywhere but the next step's prompt.

### 4. Parameter Store

Run every remaining command in `PARAMETERS.md`, including the Cloudflare token. `ORIGIN_VERIFY_SECRET` already exists from step 1b. **Success:** the check at the end of `PARAMETERS.md` lists 9 names.

### 5. GitHub: the `production` environment

Values come from the stack outputs. None of them is a secret: they are **variables**, not secrets. Run each block, replacing the `…` values:

```bash
gh api -X PUT repos/itsgivingchaotica/budget-buddy-server/environments/production -F 'deployment_branch_policy[protected_branches]=false' -F 'deployment_branch_policy[custom_branch_policies]=true'
```

```bash
gh api -X POST repos/itsgivingchaotica/budget-buddy-server/environments/production/deployment-branch-policies -f name=main -f type=branch
```

```bash
R=itsgivingchaotica/budget-buddy-server
gh variable set AWS_REGION --env production -R $R --body us-east-2
gh variable set AWS_DEPLOY_ROLE_ARN --env production -R $R --body 'arn:aws:iam::…:role/bb-server-deploy'
gh variable set ECR_APP_REPOSITORY --env production -R $R --body '….dkr.ecr.us-east-2.amazonaws.com/bb-app'
gh variable set ECR_CADDY_REPOSITORY --env production -R $R --body '….dkr.ecr.us-east-2.amazonaws.com/bb-caddy'
gh variable set BB_INSTANCE_ID --env production -R $R --body 'i-…'
```

**Success:** the command below lists the five variables:

```bash
gh variable list --env production -R itsgivingchaotica/budget-buddy-server
```

### 6. Proof and hand-back

Credential report (D-044's "zero access keys"). Report generation can take a few seconds, so if the second command errors, run it again:

```bash
aws iam generate-credential-report
```

```bash
aws iam get-credential-report --query Content --output text | base64 --decode | cut -d, -f1,9,14
```

**Success:** every row ends `false,false` (`access_key_1_active`, `access_key_2_active`).

Paste the outputs table from step 1e and the credential report's result back to Claude Code.

## Later changes to the stack

Edit the template, then create a change set with no `--parameter-overrides`: `deploy` keeps the stored values, including the secret. From `bb-server/`, on the branch that holds the change:

```bash
aws cloudformation deploy --stack-name bb-prod --template-file infra/bb-prod.yaml --capabilities CAPABILITY_NAMED_IAM --no-execute-changeset --tags Project=bb-prod
```

Always keep `--tags Project=bb-prod`. Without it, CloudFormation removes the stack's tag from every resource, and the change set lists all 23 as `Modify`.

```bash
CS=$(aws cloudformation list-change-sets --stack-name bb-prod --query "Summaries[?Status=='CREATE_COMPLETE'] | [-1].ChangeSetId" --output text)
```

Read it, checking the **Replacement** column. `True` on `Server` means a new server, and the database on it would be gone: stop and restore from backup first.

```bash
aws cloudformation describe-change-set --change-set-name "$CS" --query 'Changes[].ResourceChange.[Action,LogicalResourceId,Replacement]' --output table
```

If it's what you expected, execute it and wait:

```bash
aws cloudformation execute-change-set --change-set-name "$CS"
```

```bash
aws cloudformation wait stack-update-complete --stack-name bb-prod && echo UPDATED
```

## Deploys (DEP1)

A merge to `main` deploys by itself: CI passes, then `.github/workflows/deploy.yml` builds `bb-app` and `bb-caddy` for the commit and sends the `bb-deploy` document to the server. The document copies that commit's `deploy/deploy.sh` out of the image and runs it (D-054): backup, migrations, start, `/up` check, rollback. Watch it in GitHub → Actions → **Deploy**.

**Check it's live** (replace `DISTRIBUTION` with `DistributionDomainName` from the stack outputs):

```bash
curl -i https://DISTRIBUTION/up
```

**Success:** `HTTP/2 200`.

**Check the server refuses direct visits** (replace `ELASTIC_IP`). The security group drops the packets, so this waits and then gives up:

```bash
curl -sS --max-time 10 -o /dev/null -w '%{http_code}\n' https://ELASTIC_IP/up
```

**Success:** `curl: (28) … timed out` and `000`. No answer at all, not even an error page.

## Rollback test (once, DEP1)

This proves a broken release rolls back by itself. You build a copy of the **live** release whose app never starts, push it under a made-up SHA, and send it through the same `bb-deploy` document. The deploy takes a pre-deploy backup, starts the broken copy, sees `/up` fail, and puts the live release back. The made-up SHA is never on `main`.

All in Terminal from `bb-server/`, after `aws login`. Docker Desktop must be running.

**1. Values.** Replace `DISTRIBUTION` with `DistributionDomainName` from the stack outputs:

```bash
export AWS_REGION=us-east-2 AWS_PAGER=""
APP=$(aws cloudformation describe-stacks --stack-name bb-prod --query "Stacks[0].Outputs[?OutputKey=='AppRepositoryUri'].OutputValue" --output text)
CADDY=$(aws cloudformation describe-stacks --stack-name bb-prod --query "Stacks[0].Outputs[?OutputKey=='CaddyRepositoryUri'].OutputValue" --output text)
INSTANCE=$(aws cloudformation describe-stacks --stack-name bb-prod --query "Stacks[0].Outputs[?OutputKey=='InstanceId'].OutputValue" --output text)
LIVE=$(gh run list -R itsgivingchaotica/budget-buddy-server --workflow Deploy --status success --limit 1 --json headSha --jq '.[0].headSha')
BROKEN=deadbeefdeadbeefdeadbeefdeadbeefdeadbeef
print "LIVE=$LIVE"
```

**Success:** `LIVE=` and a 40-character SHA: the commit the last successful deploy shipped.

**2. Build and push the broken copy** (same image, but the app process never starts):

```bash
aws ecr get-login-password | docker login --username AWS --password-stdin "${APP%%/*}"
docker pull --platform linux/arm64 "$APP:$LIVE"
printf 'FROM %s\nCMD ["sleep", "infinity"]\n' "$APP:$LIVE" | docker build --platform linux/arm64 -t "$APP:$BROKEN" -
docker push "$APP:$BROKEN"
aws ecr put-image --repository-name bb-caddy --image-tag "$BROKEN" --image-manifest "$(aws ecr batch-get-image --repository-name bb-caddy --image-ids imageTag="$LIVE" --query 'images[0].imageManifest' --output text)" >/dev/null && echo "caddy tagged"
```

**3. Deploy it through the same document:**

```bash
CMD=$(aws ssm send-command --document-name bb-deploy --instance-ids "$INSTANCE" --parameters "sha=$BROKEN" --comment "rollback test" --query Command.CommandId --output text)
```

Wait about 5 minutes (the `/up` check tries for 3), then:

```bash
aws ssm get-command-invocation --command-id "$CMD" --instance-id "$INSTANCE" --query '[Status, StandardOutputContent]' --output text
```

**Success:** status `Failed`, and the output's last lines say `/up check failed for deadbeefdead…` and `rolled back to <first 12 of LIVE>, which is healthy`. Then:

```bash
curl -i https://DISTRIBUTION/up
```

**Success:** `HTTP/2 200`, the live release, back on its own.

**4. Tidy up** (removes the made-up tags from ECR; your own role can delete, the deploy role can't):

```bash
aws ecr batch-delete-image --repository-name bb-app --image-ids imageTag="$BROKEN" >/dev/null && aws ecr batch-delete-image --repository-name bb-caddy --image-ids imageTag="$BROKEN" >/dev/null && echo "removed"
```

The rollback test leaves one pre-deploy backup named `…-deadbeefdead.dump`; it expires with the others after 30 days.

## Backups and the restore drill (BK1)

The server backs up the database every night at 3:00 AM New York time, and before every deploy. Each backup is two files in the backup bucket: the dump and its **manifest** (each table's row count and checksum, taken from the same moment). The server can write backups but can't read, decrypt or delete them, so a restore drill needs a short-lived link that you make on your Mac.

All on the Mac from `bb-server/`, after `aws login`. Start with the values:

```bash
export AWS_REGION=us-east-2 AWS_PAGER=""
INSTANCE=$(aws cloudformation describe-stacks --stack-name bb-prod --query "Stacks[0].Outputs[?OutputKey=='InstanceId'].OutputValue" --output text)
BUCKET=$(aws cloudformation describe-stacks --stack-name bb-prod --query "Stacks[0].Outputs[?OutputKey=='BackupBucketName'].OutputValue" --output text)
print "INSTANCE=${INSTANCE:0:4}… BUCKET=${BUCKET%%-[0-9]*}…"
```

### Check last night's backup

```bash
KEY=$(aws s3api list-objects-v2 --bucket "$BUCKET" --prefix daily/ --query "sort_by(Contents[?ends_with(Key, '.dump')], &LastModified)[-1].Key" --output text)
print "$KEY"
```

**Success:** `daily/` followed by this morning's date and a time around `08:00Z` (3:00 AM New York in winter; `07:00Z` in summer). Then:

```bash
aws s3api head-object --bucket "$BUCKET" --key "$KEY" --query '[ServerSideEncryption, SSEKMSKeyId, ContentLength]' --output text
```

**Success:** `aws:kms`, a key ARN and a size in bytes. Then check that it's our backup key:

```bash
WANT=$(aws cloudformation describe-stacks --stack-name bb-prod --query "Stacks[0].Outputs[?OutputKey=='BackupKeyArn'].OutputValue" --output text)
GOT=$(aws s3api head-object --bucket "$BUCKET" --key "$KEY" --query SSEKMSKeyId --output text)
[ -n "$WANT" ] && [ "$GOT" = "$WANT" ] && print "same key" || print "DIFFERENT KEY"
```

**Success:** `same key`.

### Show the server can't read or delete it

The server tries both with its own role. These must fail:

```bash
C=$(aws ssm send-command --document-name AWS-RunShellScript --instance-ids "$INSTANCE" --parameters "commands=[\"aws s3api get-object --region us-east-2 --bucket $BUCKET --key $KEY /tmp/should-not-exist 2>&1 | tail -1; rm -f /tmp/should-not-exist\",\"aws s3api delete-object --region us-east-2 --bucket $BUCKET --key $KEY 2>&1 | tail -1\"]" --query Command.CommandId --output text)
```

Wait about 10 seconds, then:

```bash
aws ssm get-command-invocation --command-id "$C" --instance-id "$INSTANCE" --query StandardOutputContent --output text
```

**Success:** two lines, each ending in `AccessDenied` (… `is not authorized to perform: s3:GetObject` and `s3:DeleteObject`). Anything else: stop.

### Restore drill (once in M3, then monthly)

**1. Once only: install the Session Manager plugin** (lets `aws ssm start-session` open a shell on the server):

```bash
brew install --cask session-manager-plugin
```

**2. Copy the link and open a shell on the server, in one go.** The link is never shown. It lets anyone holding it download that backup for 5 minutes, so paste it only at the drill's prompt. Values set in one terminal window don't exist in another, so this block loads them again and stops if one is missing:

```bash
export AWS_REGION=us-east-2 AWS_PAGER=""
INSTANCE=$(aws cloudformation describe-stacks --stack-name bb-prod --query "Stacks[0].Outputs[?OutputKey=='InstanceId'].OutputValue" --output text)
BUCKET=$(aws cloudformation describe-stacks --stack-name bb-prod --query "Stacks[0].Outputs[?OutputKey=='BackupBucketName'].OutputValue" --output text)
KEY=$(aws s3api list-objects-v2 --bucket "$BUCKET" --prefix daily/ --query "sort_by(Contents[?ends_with(Key, '.dump')], &LastModified)[-1].Key" --output text)
if [ -n "$INSTANCE" ] && [ -n "$BUCKET" ] && [ -n "$KEY" ] && [ "$KEY" != None ]; then
  aws s3 presign "s3://$BUCKET/$KEY" --expires-in 300 | pbcopy; echo "link copied (valid 5 minutes)"
  aws ssm start-session --target "$INSTANCE"
else echo "VALUES MISSING: run aws login, then paste this block again"; fi
```

**Success:** `link copied (valid 5 minutes)`, `Starting session with SessionId…`, then the server's prompt.

**3. Run the drill** (within the 5 minutes). Type this instead of copying it, because copying would replace the link on the clipboard:

```bash
sudo /opt/bb/live/restore-drill
```

At `Paste the presigned link (hidden)`, press Cmd+V, then Return. Nothing appears while you paste; that's expected.

**Success:** `restore drill: checking daily/….dump`, then `restore drill: PASS: daily/….dump restored; N tables, row counts and checksums match`. Type `exit` to leave the server. If the link expired, repeat steps 2 and 3.

**4. Record it** in `docs/PROGRESS.md`: the date, the backup's name, PASS or FAIL. Nothing else.


## Demo account and cost safety (DS1)

**What's built:** a global AI cap for all users together (`AI_GLOBAL_DAILY_TOKEN_CAP`, default 600,000 tokens a day, about $0.11), and one shared demo account that a timer resets every night at 4:00 AM New York time, an hour after the backup. Outside development, the demo tasks touch **only** the user named by `DEMO_USER_ID` **and** flagged `demo` in the database. Anything else is refused (D-047). Reviewers sign in with a password, and real users keep the email code (D-058, demo account sign-in).

**Owner checklist, in this order.** Every Kinde step here is in **Kinde Production**: check the environment menu at the top of Kinde each time. (Kinde Development is the one your Mac and phone use; leave it as it is.) AWS commands are on the Mac from `bb-server/`, after `aws login`, with `export AWS_REGION=us-east-2 AWS_PAGER=""`.

### 1. The demo address (done 2026-12-12)

`demo@siobhan-ebert.dev` is forwarded to you by Cloudflare Email Routing (Cloudflare → `siobhan-ebert.dev` → Email → Email Routing → Routing rules). Reviewers will see this address, so it isn't a personal one.

**Check:** send an email to it from another account. It arrives in your inbox.

### 2. Close sign-up, and prove it

In **Kinde Production**: Settings → Environment → Policies: **Allow self-sign up** off. It has been off since 2026-12-09, so only confirm it.

**Proof that a new email can't create an account.** Open this address in a private browser window. First replace `PROD_DOMAIN` (Kinde Production → Settings → Applications → the mobile app → Details → Domain, without `https://`) and `PROD_CLIENT_ID` (the same page). Neither is secret.

```text
https://PROD_DOMAIN/oauth2/auth?response_type=code&client_id=PROD_CLIENT_ID&redirect_uri=budget-buddy-scheme%3A%2F%2Fkinde_callback&scope=openid&start_page=registration&state=signupproof2026&code_challenge=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA&code_challenge_method=S256
```

Kinde needs `state` (any text of 8 or more characters); without it the page shows `invalid_state`.

**Success:** the page says "The specified organization is not accepting registrations", so no email can create an account (owner, 2026-12-12). Record what the page said, in words, with no address.

### 3. Password sign-in in Kinde Production

In **Kinde Production**: Settings → Environment → Applications → the mobile app → **Authentication** → select **Password** → **Save**. Kinde allows one email method, so Password replaces Email code. Users without a password still get a code, and users with one get the password screen with "Sign in with a code" offered (proven in Kinde Development, 2026-12-12).

**Check (browser, not the phone: the phone signs in through Kinde Development until IOS1):** in a private window, open the step 2 address with `start_page=login` in place of `start_page=registration`, and enter your own email. Kinde asks for a code, not a password. Entering it ends with "Failed to launch … no registered handler": that's expected, as the browser has no app to return to. Don't paste that address anywhere: it holds a one-time sign-in code.

### 4. Create the demo user in Kinde Production

1. Users → **Add user**: first name `Demo`, last name `Reviewer`, email `demo@siobhan-ebert.dev`.
2. On that user: Admin actions → Manage passwords → **Set temporary password**. Make it with your password manager's generator (24+ characters), not in a terminal.
3. In a private browser window, sign in once with the step 3 check address and the demo email. The first time, Kinde sends a code to verify the address: it arrives in your inbox through Email Routing. Then it asks for the temporary password and a new one: make another long random password and save it in your password manager as "Budget Buddy demo (App Review)". It ends with the same "Failed to launch" message; close the window.
4. **Check:** sign in again the same way. Kinde now goes straight to the password screen, with "Sign in with a code" underneath. That's what App Review will see.
5. Copy the user's **Kinde ID** (`kp_` and 32 letters and digits) from the user's page. It isn't secret, but keep it out of issues.

⚠️ The demo password goes only into App Store Connect's review notes (IOS1) and your password manager. It never goes into the repo, issues or chat (D-047).

### 5. After the DS1 PR is merged and deployed: create the demo account's row

In a Session Manager session (`aws ssm start-session --target "$INSTANCE"`, with `INSTANCE` set as in the backups section):

```bash
sudo docker exec "$(sudo docker ps -q --filter label=com.docker.compose.service=web)" ./bin/rails "demo:provision[kp_PASTE_THE_ID]"
```

**Success:** `The demo account is user #N. Store DEMO_USER_ID=N in Parameter Store.` If it's refused with "already has an account that isn't the demo account", stop and tell the Builder. The demo user must not sign in to the app before this step.

### 6. Store `DEMO_USER_ID`, then redeploy so the app reads it

On the Mac (replace `N`; it isn't secret):

```bash
aws ssm put-parameter --name /bb/prod/DEMO_USER_ID --type SecureString --value "N"
```

The app reads Parameter Store values at each deploy. On GitHub: Actions → **Deploy** → the latest successful run → **Re-run all jobs**.

**Success:** the run is green.

### 7. Run the reset once by hand

In a Session Manager session:

```bash
sudo flock --wait 1800 /opt/bb/.lock /opt/bb/live/demo-reset
```

**Success:** `Demo account #N: deleted 1 rows, imported … transactions`, with no names or descriptions. The first run deletes 1 row: the new account's empty onboarding answers being cleared. Later runs delete the previous night's data (about 1,150 rows). The `[ai] feature=categorize …` lines above it are expected (counts only): the synthetic data goes through the real import pipeline. The `csv` warning is harmless.

A reset run by hand doesn't appear in `journalctl`: only timer runs do. So check the next morning:

```bash
sudo systemctl list-timers bb-demo-reset.timer bb-backup.timer --no-pager
```

```bash
sudo journalctl -u bb-demo-reset --since yesterday --no-pager | tail -3
```

**Success:** both timers are listed with their next run (a narrow window cuts the columns; widen it to read them), and the log ends with `Demo account #N: deleted … rows, imported … transactions` at 09:00 UTC (4:00 AM New York time), then `Finished bb-demo-reset.service`. First unattended run: 2026-12-13, `deleted 1147 rows, imported 1075 transactions`.

### 8. Today's AI use (counts only)

```bash
sudo docker exec "$(sudo docker ps -q --filter label=com.docker.compose.service=web)" ./bin/rails runner 'AiUsage.where(day: 14.days.ago.to_date..).group(:day).sum("input_tokens + output_tokens").sort.each { |d, n| puts "#{d} #{n}" }'
```

It prints one date and one token count per day: no users and no text. The global cap is 600,000 a day, unless `/bb/prod/AI_GLOBAL_DAILY_TOKEN_CAP` says otherwise.

## User data: export, delete and the log check (PRIV1)

**What's built:** the privacy note in the app (Welcome's "Privacy Policy" link, and "Your privacy" in the account sheet), and three owner-run tools on the server, used through Session Manager. Each prints counts and names only, never data:

- `/opt/bb/live/user-export <id>`: one user's data as a zip (README, `data.json`, one CSV per table). It's uploaded under `exports/` in the backup bucket, encrypted with the backup key, under a random name. No copy stays on the server. The server can add files there but never read, list or delete them. S3 deletes each export after 1 day, old versions too.
- `bin/rails "user:delete[<id>]"`: a dry run with counts. With `CONFIRM=<id>` it deletes all of that user's rows in one transaction. It refuses the demo account (that belongs to `demo:reset`).
- `/opt/bb/live/log-check`: counts the log lines that contain any transaction description, account, goal or bill name, or a person's name or email. It never prints the texts or the lines.

Every step here is yours (D-049). AWS commands run on the Mac from `bb-server/`, after `aws login`, with `export AWS_REGION=us-east-2 AWS_PAGER=""`.

### 1. Before the PRIV1 PR is merged: the stack change

On the Mac, from `bb-server/` on the PRIV1 branch, run these three in order. The first two print nothing you need to act on: the second only stores the change set's name in `CS`.

```bash
aws cloudformation deploy --stack-name bb-prod --template-file infra/bb-prod.yaml --capabilities CAPABILITY_NAMED_IAM --no-execute-changeset --tags Project=bb-prod
```

```bash
CS=$(aws cloudformation list-change-sets --stack-name bb-prod --query "Summaries[?Status=='CREATE_COMPLETE'] | [-1].ChangeSetId" --output text)
```

```bash
aws cloudformation describe-change-set --change-set-name "$CS" --query 'Changes[].ResourceChange.[Action,LogicalResourceId,Replacement]' --output table
```

**Success:** 2 rows, both `Modify`: `InstanceBackupPolicy` (the server may also add files under `exports/`; its Replacement may be empty or `None`) and `BackupBucket` (the new 1-day rule for `exports/`, Replacement `False`). Anything else, or `True`: stop and paste the table to Claude Code. Then execute it as "Later changes to the stack" says.

### 2. The privacy address

Cloudflare → `siobhan-ebert.dev` → Email → Email Routing → Routing rules: `privacy@siobhan-ebert.dev` → your inbox, the same way as `demo@`.

**Check:** send an email to it from another account. It arrives in your inbox.

### 3. After the merge and deploy: the log check

In a Session Manager session (`aws ssm start-session --target "$INSTANCE"`, with `INSTANCE` set as in the backups section):

```bash
sudo /opt/bb/live/log-check
```

**Success:** one line per log source, then `log-check: N texts checked against M log lines from K sources: 0 lines contain one (none shown)`. Paste it to Claude Code: it holds counts and container names only. If a source shows matches, stop and tell Claude Code which source. Don't look at the lines in a chat or an issue.

### 4. When someone asks for their data

Only answer a request that comes from the email address Kinde Production has for that person.

1. Find their user id (prints only a number):
   ```bash
   sudo docker exec "$(sudo docker ps -q --filter label=com.docker.compose.service=web)" ./bin/rails runner 'puts User.find_by_email_ci(ARGV[0])&.id || "no user"' 'THEIR_EMAIL'
   ```
2. Export it:
   ```bash
   sudo /opt/bb/live/user-export N
   ```
   **Success:** `Export for user #N: … rows in … tables`, then `user-export: uploaded exports/<name>.zip (… bytes) …`. Copy the `exports/…zip` name.
3. On the Mac, make a link that lasts 4 hours (14,400 seconds). ⚠️ **The link is a key to their data:** anyone holding it can download the file until it expires. Paste it only into your email to them, never into a chat, an issue or a note.
   ```bash
   BUCKET=$(aws cloudformation describe-stacks --stack-name bb-prod --query "Stacks[0].Outputs[?OutputKey=='BackupBucketName'].OutputValue" --output text)
   aws s3 presign "s3://$BUCKET/exports/PASTE_THE_NAME.zip" --expires-in 14400
   ```
   A link can't outlive your `aws login` session: if your session ends sooner, so does the link. Make it just before sending.
4. Email the link to their address. Tell them it works for 4 hours, and that the file is deleted after a day. Don't open it yourself: the file must not land on the Mac.

### 5. When someone asks to be deleted

1. Find their user id as in step 4.1.
2. Dry run (counts only):
   ```bash
   sudo docker exec "$(sudo docker ps -q --filter label=com.docker.compose.service=web)" ./bin/rails "user:delete[N]"
   ```
3. If the counts look right, delete:
   ```bash
   sudo docker exec -e CONFIRM=N "$(sudo docker ps -q --filter label=com.docker.compose.service=web)" ./bin/rails "user:delete[N]"
   ```
   **Success:** `Deleted user #N: … rows in one transaction; none left. …`
4. Kinde Production → Users → that person → **Delete user**. Without this they could sign in again and start an empty account.
5. Tell them it's done, and that backups keep their data until they expire, for up to 37 days.

### 6. First proof, with the demo account (synthetic data only)

- Step 4.2 with `N` = the demo account's id: an export is uploaded. Skip steps 4.3–4.4.
- Step 5.2 with the demo account's id: a dry run with counts. Then step 5.3 with it: refused with `user #N is the demo account; use demo:reset`, and nothing deleted.

Paste the output lines to Claude Code (counts and the object name only).
