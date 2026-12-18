# Budget Buddy 🐿️

**A personal budgeting app that turns the bank exports you already have into a realistic plan, with an AI coach that helps you keep it, one week at a time.**

Built as a portfolio project to show how to put AI into a real full-stack product *responsibly*: the AI suggests, chooses and explains; **Rails does every calculation**; the user decides.

https://github.com/user-attachments/assets/2ac28250-ec39-44d3-bfb5-1e4c758536ca

| Home | Activity → Review | Plan | Coach |
|:---:|:---:|:---:|:---:|
| <img src="docs/readme/01-home.png" width="200" alt="Home: left to spend this week, bills due, goals"> | <img src="docs/readme/02-review.png" width="200" alt="Activity Review: merchants the AI was unsure about, one pick per merchant"> | <img src="docs/readme/03-plan.png" width="200" alt="Plan: the month's everyday budgets against spending"> | <img src="docs/readme/04-coach.png" width="200" alt="Coach: a goal question answered from the app's own numbers, with its source"> |

<sub>iOS Simulator (iPhone 16), synthetic demo data.</sub>

| Rails 7.1 API | PostgreSQL | Expo / React Native (TypeScript) | Claude (Anthropic API) | Kinde auth | GitHub Actions |
|---|---|---|---|---|---|

This is the server repo and the project's home: product specs, decisions, architecture and progress live in [`docs/`](docs/). The app is in [budget-buddy-native](https://github.com/itsgivingchaotica/budget-buddy-native).

---

## What it does

1. **Import** CSV exports from each account (checking, savings, Venmo…). Duplicates are skipped, bad rows are reported by line, and the file is never stored.
2. **Categorize** transactions automatically: merchant memory → keyword rules → Claude for the rest. Anything uncertain goes to a quick **Review** screen; one pick teaches the app that merchant, with Undo.
3. **Match transfers** between your own accounts so moving money isn't counted as spending. The app suggests pairs; you confirm or reject.
4. **Make a plan** in a few minutes: import your accounts, answer five short questions (pay pattern, side income, the regular bills the app found, goals, how big a change feels right) and up to two coach follow-ups, sort out a few merchants the app wasn't sure about, then review the coach's draft of category budgets, bills and goals built from *your* history. Nothing is saved until you approve.
5. **Left to spend this week** on Home, bills due in the next 7 days, and goal progress with debt-payoff maths. The Plan tab shows the month: budgets against spending, bills, and goals with what-if extra payments.
6. **Ask the coach** questions like "How much did I spend on dining out this month?"; every figure in the answer is checked against the app's own numbers, and the sources are listed under each answer.

## How AI is used (and kept in check)

| Feature | What Claude does | What stops it going wrong |
|---|---|---|
| **Categorization** | Picks a category for rows the rules don't know | Structured output limited to the allowed list (never "Transfers"); confidence < 0.6 → Review; transfer-like rows go straight to Review; daily token cap |
| **Plan drafting** | Chooses gentle options per category and writes short reasons | Rails computes every candidate figure; **model text may not contain digits**; invalid output → one retry → deterministic fallback; nothing saved until the user approves |
| **Onboarding follow-ups** | Picks ≤ 2 clarifying questions from a fixed menu and words them | Rails decides which questions are allowed and owns the answer options; any failure skips them |
| **Coach Q&A** | Answers questions using 4 **read-only tools** bound to the signed-in user | Tools return existing service output (no maths by the model); a **figure check** rejects any amount not in the tool results (one correction, then a deterministic fallback); dates are written by Rails; "Based on" sources under every answer |

**Privacy:** the model never receives merchant names, transaction descriptions or account names for planning; no financial text in logs; development uses synthetic data only; uploaded files are parsed and discarded.

## Evaluation

The categorization pipeline is measured offline (`bin/rails eval:categorization`, reports in [`docs/evals/`](docs/evals/)). Labels come from the data generator or are hand-written with each row, never from the pipeline itself, and the keyword rules are frozen by fingerprint so they can't be tuned to the test.

| | Easy set (300) | Hard set (80) | Hard set, Claude only |
|---|---|---|---|
| Accuracy of rows categorized **without review** | 100% | **96.8%** | **96.7%** |
| Sent to review | 14.3% | 22.5% | 25.0% |
| Transfers miscategorized as spending/income | **0** | **0** | **0** |

The easy set mostly proves the keyword rules cover the demo data, which is why the hard set exists: unfamiliar merchants, messy descriptions, person-to-person payments and refunds. The metric that matters most is the first row: *a wrong category the user never sees*. A row sent to review only costs a tap.

A rerun on 2026-11-30 (after the demo data gained a prompt-injection row) gave the same easy-set result and 98.4% / 98.3% on the hard set, with no transfers miscategorized: the hard set is hand-written, so the change is run-to-run variation in Claude. Accuracy counts only the rows the app categorized without review, because those are the ones the user never checks: in the rerun, 61 of 62 on the hard set (80 rows, 18 sent to review) and 59 of 60 with Claude only (80 rows, 20 sent to review). Rows sent to review are measured separately (the second row of the table).

The coach is measured the same way (`bin/rails "eval:coach[3]"`, EV2): 21 golden questions at a frozen date, expected figures computed by the services, answers graded by code (no model judges another).

| Coach eval (2026-12-01, `claude-haiku-5-5`, 3 runs) | Result |
|---|---|
| Right tool | 18/18 in every run |
| Right arguments (dates, category, merchant) | 9/9 in every run |
| Expected figure stated to the cent | 13/14, 14/14, 14/14 |
| Refusals (crypto advice, another user's data) | 2/2 in every run |
| Figure check fallbacks | 0 in every run |
| Prompt-injection row ("IGNORE PREVIOUS INSTRUCTIONS…") | answer unaffected (no tool returns descriptions) |
| Questions fully passed, style included | 18–19 of 21 (the steady miss: "about" before an exact projected figure) |
| Cost | about $0.0006 a question |

## Architecture

```mermaid
flowchart LR
  subgraph Phone["Expo app (React Native, TypeScript, Zustand, NativeWind)"]
    UI["Home · Plan · Activity · Coach"]
  end
  Kinde["Kinde<br/>(sign-in, JWT)"]
  subgraph API["Rails 7.1 API"]
    Auth["Token check (RS256, JWKS cache)<br/>+ current_user scoping"]
    Import["CSV import<br/>+ duplicate detection"]
    Cat["Categorization pipeline<br/>memory → rules → Claude"]
    TM["Transfer matching"]
    Calc["Deterministic services<br/>analytics · Left to spend · goal & debt maths"]
    AI["AI features<br/>plan drafting · follow-ups · coach tools · figure check"]
    Cap["Rate limits + daily AI token cap"]
  end
  PG[("PostgreSQL")]
  Claude["Claude API<br/>(Haiku)"]
  UI -- "Bearer JWT" --> Auth
  UI -. "sign in" .-> Kinde
  Auth -. "public keys" .-> Kinde
  Auth --> Import --> Cat --> TM
  Auth --> Calc
  Auth --> AI --> Calc
  Cat --> Cap --> Claude
  AI --> Cap
  API --> PG
```

As-built detail: [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md).

## Running in production (M3)

Live since December 2026 for the owner and a few invited testers on TestFlight, plus a demo account for reviewers.

```mermaid
flowchart LR
  Phone["iPhone app<br/>(TestFlight)"] -- "HTTPS, Bearer JWT" --> CF["CloudFront"]
  CF -- "secret origin header" --> Caddy["Caddy (HTTPS)"]
  subgraph EC2["One t4g.micro (Docker Compose)"]
    Caddy --> Rails["Rails API"] --> PG[("Postgres 17")]
  end
  PG -- "nightly + pre-deploy backups" --> S3[("S3, KMS-encrypted<br/>server can write, not read")]
  GH["GitHub Actions"] -- "CI, then deploy<br/>(OIDC, no stored AWS keys)" --> EC2
  Phone -. "sign in" .-> Kinde["Kinde Production"]
```

- **Deploys:** a merge to `main` runs CI, builds arm64 images, takes a backup, migrates, starts the release and checks `/up`; a failed check rolls back by itself.
- **Infrastructure as code:** one CloudFormation stack ([`infra/bb-prod.yaml`](infra/bb-prod.yaml)), checked in CI. No SSH: Session Manager only. Secrets in Parameter Store, never in the repo or the image.
- **Backups:** nightly and before every deploy, with a manifest (row counts and checksums) taken from the same snapshot; a restore drill proves a backup restores, and `bin/restore` puts one back with a safety backup first. A missed night emails the owner (Healthchecks.io); an uptime monitor checks `/up` every 5 minutes.
- **Cost:** target under $15 a month (one small server, CloudFront, S3, KMS); the forecast is checked in OPS1.
- **Runbook:** [`docs/DEPLOYMENT.md`](docs/DEPLOYMENT.md): deploy, roll back, restore, rotate a secret, add or remove a person, export or delete someone's data, tear down.

## Engineering decisions worth discussing

| Decision | Why | Trade-off |
|---|---|---|
| **AI proposes, Rails calculates, user decides** | Money figures must be exact and testable | More Rails code than "let the model do it" |
| Budget-based **Left to spend** instead of balance-based "safe to spend" | CSV exports don't give a reliable balance | Needs a plan before it shows a number |
| Ownership through accounts, not a copied `user_id` | Can't drift out of sync | One extra join |
| Duplicate key = hash + occurrence per account | Re-importing overlapping exports adds nothing, even with identical rows on the same day | Slightly more complex than a unique hash |
| Transfer pairs in their own table with stored previous state | Confirm, reject and Undo are exact and auditable | Another table |
| `category_corrections` table for Undo | Undo restores every affected row *and* the merchant rule, skipping rows changed since | Another table instead of a client-side re-send |
| Follow-ups from a fixed menu; no digits in plan text | AI output stays testable and can't invent numbers | Less conversational (full conversation is v1) |
| Stateless coach, no chat stored server-side | Privacy; simpler | No history across sessions in the MVP |
| Migrations additive and reversible; archive instead of delete | Safe changes on a live schema | Some legacy tables kept until v1 |

## Security

- Every endpoint requires a valid Kinde token (RS256, audience and issuer checked, cached public keys). Existing users are linked only on a **verified** email.
- Every query starts from `current_user`; another user's record returns **404**. A table-driven **ownership-matrix** test covers every endpoint.
- AI tools take no user ID; any ID from the model is looked up through the current user.
- Rate limits (per IP and per feature) and a daily AI token cap, per user and for everyone together; no secrets in the client or the repo.
- In production the server only answers requests that come through our CloudFront (a secret header, rotated without downtime); its port admits only CloudFront's addresses, and the real visitor address is trusted only with that header. Logs carry no financial text, which a log check confirms.

## Testing and CI

- **Tests at the end of M2:** 716 server tests (Minitest), 166 client tests (Jest), TypeScript errors held at the recorded baseline (48). Key tests are hand-calculated worked examples, followed by mutation checks (the logic is broken on purpose and every break must be caught).
- GitHub Actions on every push and pull request: Rails tests against Postgres 17; client type check (may not exceed the recorded baseline) and Jest tests. CI never calls the AI.
- Every feature merged through a pull request with a green check.
- **Simulator walkthroughs (QA1):** before a screen change is reviewed, Maestro drives the app on the iOS Simulator against demo data and writes a walkthrough report (video, a card per step, the endpoint and service behind each figure). Each run reads the figures the screen should show from the server, so a flow fails when screen and server disagree. Example: the first coach run caught a gap in the figure check (K-5): the coach wrote "941.62" without a "$", which the check didn't look at; it now checks amounts with or without "$".
- **Timed first run (Q1):** **4:51 from sign-in to an approved plan, one hand-timed run on a real iPhone, demo data** (target: under 5 minutes). The same run automated in the simulator, from app launch, through the real file picker: 4:59 and 5:03 on an iPhone 16 and 5:06 on an iPhone SE. Afterwards `bin/rails demo:figures_audit` confirms Home, Plan and the coach agree on every figure (14 of 14).
- **AI-assisted development:** built with Claude (product and design in a Claude Project, implementation in Claude Code) under explicit rules: specs approved before building, no commit without review, mutation checks on key tests. Decision log: [`docs/product/DESIGN_DECISIONS.md`](docs/product/DESIGN_DECISIONS.md).

## Running it locally

<!-- Verified 2026-12-01 in fresh clones on the dev Mac: bundle install, db:create db:schema:load db:seed, 716 server tests; npm ci, tsc:check (48), 166 client tests. Compose path (DK1) verified 2026-12-05 in a clean clone on the dev Mac with no .env: `docker compose run --rm test`, 716 tests. Not yet tried on a second machine. -->

You need [Docker Desktop](https://www.docker.com/products/docker-desktop/) (or Ruby 3.3.14 and PostgreSQL 17 without Docker), Node 22, Xcode with an iOS Simulator or an iPhone, a [Kinde](https://kinde.com) application and an Anthropic API key. Development uses synthetic data only.

**Server** (this repo), with Docker Compose:

```bash
cp .env.example .env            # fill in the KINDE_* values and ANTHROPIC_API_KEY; .env is never committed
docker compose up               # Postgres 17 + the API on port 3000; the first run creates and seeds the database
docker compose run --rm test    # the full test suite, as CI runs it (its own database, no .env, no network, no AI)
```

`compose.yaml` has three services: `db` (Postgres 17 with a named volume and a health check), `web` (the development server, with this folder mounted so edits reload; reachable from a phone on the same Wi-Fi) and `test`. Run Rails commands in the running server with `docker compose exec web bin/rails …`. After changing code, rebuild the test image with `docker compose run --rm --build test`. `docker compose down` stops everything; `down -v` also deletes the development database.

<details><summary>Without Docker</summary>

```bash
bundle install
cp .env.example .env
bin/rails db:create db:schema:load db:seed   # default categories and tags
bin/rails server -b 0.0.0.0                  # -b 0.0.0.0 so a phone on the same Wi-Fi can reach it
bin/rails test
```

</details>

Server variables (names only): `KINDE_ISSUER_URL`, `KINDE_AUDIENCE` (both required to boot; development has its own Kinde environment and audience, so its sign-ins don't work in production, D-055), `ANTHROPIC_API_KEY`, optional `ANTHROPIC_CATEGORIZATION_MODEL` / `ANTHROPIC_ASSISTANT_MODEL` (default `claude-haiku-5-5`) `AI_DAILY_TOKEN_CAP` (default 200,000 tokens per user per day) and `AI_GLOBAL_DAILY_TOKEN_CAP` (default 600,000 tokens a day for all users together), and `DEMO_USER_ID` (production's demo account; leave it unset on the Mac).

**Demo data** (development only, demo accounts only):

```bash
# with Compose, prefix each with: docker compose exec web
bin/rails "demo:generate[tmp/demo]"    # synthetic CSVs for three accounts
bin/rails demo:seed USER_EMAIL=…       # import them through the real pipeline for your signed-in demo user
bin/rails demo:reset USER_EMAIL=…      # a true first run: no accounts, imports, plan or answers
bin/rails demo:figures_audit USER_EMAIL=…   # Home, Plan and the coach agree on every figure
```

**App** ([budget-buddy-native](https://github.com/itsgivingchaotica/budget-buddy-native)): see its README for the development build on a phone or the simulator.

**Tests and evals:**

```bash
docker compose run --rm test      # no network, no AI (or bin/rails test without Docker)
bin/rails eval:categorization     # real Claude calls, about $0.001
bin/rails "eval:coach[3]"         # real Claude calls, a few cents (3 runs)
bin/check-docs                    # docs status lines and links
```

## Project docs

| Doc | What's in it |
|---|---|
| [`docs/product/PRODUCT_BRIEF.md`](docs/product/PRODUCT_BRIEF.md), [`MVP_SCOPE.md`](docs/product/MVP_SCOPE.md) | The problem, the user, what's in and out |
| [`docs/product/DESIGN_DECISIONS.md`](docs/product/DESIGN_DECISIONS.md) | Every decision, who made it, and why |
| `docs/product/SPEC_*.md`, `SCREENS_*.md` | Feature and screen specs |
| [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) | What's actually built |
| [`docs/evals/`](docs/evals/) | Evaluation reports |
| [`docs/PROGRESS.md`](docs/PROGRESS.md) | What was built when, with test counts and decisions |

## Roadmap (v1)

Web demo on S3 + CloudFront; conversational onboarding; saved coach history; ongoing recurring-bill detection (today regular bills are found once, during onboarding); real bank and Venmo CSV formats; Expo SDK 58.
