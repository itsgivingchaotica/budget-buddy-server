# Budget Buddy — production infrastructure (`infra/`)

**Status:** Living document (INF1, infrastructure as code, #82) · **Last updated:** 2026-12-08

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

Edit the template, then repeat steps 1c–1e with no `--parameter-overrides`: `deploy` keeps the stored values, including the secret. Before executing, check the change set's **Replacement** column, using the command below. `True` on `Server` means a new server: the database on it would be gone. Stop and restore from backup first.

```bash
aws cloudformation describe-change-set --change-set-name CHANGE_SET_ARN --query 'Changes[].ResourceChange.[Action,LogicalResourceId,Replacement]' --output table
```
