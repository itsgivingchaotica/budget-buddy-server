# Handoff to Claude Code #09 — Start M3: scope docs, Docker, and the web spike

**From:** Claude Project (Planner)
**Date:** 2026-12-05 (updated the same day for the owner's direction: real use at L1, D-048, and the answers to Q-37–Q-43)
**Status:** APPROVED (owner direction, 2026-12-05). Ready to send.
**Why this batch first:** none of these steps needs AWS. They settle the two unknowns (memory on a 1 GiB server; whether the app runs on web) while the owner opens the new AWS account and enrols with Apple (AWS0).

## Before you start (owner)

1. Put `M3_SCOPE.md` and this handoff in `bb-server/docs/product/` (commands in the Planner chat).
2. Start a **new** Claude Code session from `~/budget-buddy-app` and paste the prompt below.
3. **Don't paste the "Agent Toolkit for AWS" setup into Claude Code** (D-049): the Builder makes no AWS calls in M3.
4. In parallel, any time (**AWS0**, done by you in the console and your own terminal):
   - Upgrade the account to the **Paid plan** (AWS Settings → Billing → Upgrade). It opened on the Free plan; upgrading within 6 months keeps the credits. Can't be undone.
   - The account is on AWS's **new experience**: you sign in with your AWS Builder ID, and there's no root user or IAM user to set up. Turn on MFA for the Builder ID (and the Google/GitHub login, if you used one).
   - **Don't** click "Activate advanced features" (D-050): it removes the spend limit. Ignore the IAM Identity Center banner.
   - Region: the project is fixed to **us-east-2**; use that everywhere. Install the AWS CLI (≥ 2.32) yourself and run `aws login` (a browser sign-in with your Builder ID; no keys stored).
   - Forecast budget alerts at $10 and $14; register the domain; set a monthly spend limit in the Anthropic console; enrol in the Apple Developer Program (identity checks can take a day or more).

---

## Prompt for Claude Code

> **Context.** Budget Buddy M2 is closed (v0.2.0). M3 = deploy: a demo account at L0, and production as an **L1 private beta with real data** for me and up to 3 invited people (D-048, approved), under $15/month on AWS (D-016). The plan is `docs/product/M3_SCOPE.md` (already in the working tree, uncommitted, along with `docs/product/HANDOFF_CLAUDE_CODE_09.md`). Read only what each step needs: `CLAUDE.md`, the latest `docs/PROGRESS.md` entries, status issue #32, and the scope sections named below. Search `DESIGN_DECISIONS.md` by ID; don't read it end to end.
> **Ground rules as always:** no commits, pushes, issues or PRs without my explicit OK each time; development data stays synthetic (PO-11), and production data must never reach this machine, issues, PRs, logs or reports; never print secrets, the test email or any `.env` value; save points before large edits to uncommitted work; report any `docs/product/` edit so I can sync the Planner. **No AWS calls of any kind in this handoff.**
> **Learning (D-049):** Docker and AWS are new to me and I need to explain them in interviews. For DK1 and DK2, I run the Docker commands myself as the manual test (give me each command and what to look for). Each of those PRs adds a section to `docs/INFRA_STUDY_NOTES.md`: the concept in plain words, how we use it, the trade-off and its alternative, the commands I ran, and 5 interview questions with short model answers. The understanding check asks me to explain the concept back, not just the code.
> **Work lean:** don't re-read files; grep instead of opening whole files; run only the touched tests while iterating and the full suites once before asking to commit; reports ≤ 15 lines (what changed · test counts · decisions needed with your recommendation · Owner action needed).
>
> **Order (one PR per numbered item, each closing its issue):**
>
> 0. **Docs PR `docs/m3-scope` (server).** Commit `docs/product/M3_SCOPE.md` (status → Approved (owner, date) · PR #; Q-37–Q-43 are answered in §12, Q-44 stays open for M4) and `docs/product/HANDOFF_CLAUDE_CODE_09.md`. Add D-042–D-050 to `DESIGN_DECISIONS.md` after D-041, one short entry each pointing to the scope sections (D-049 and D-050 with my answers to Q-45 and Q-46). Note in D-043 that D-050 changes its public URL to CloudFront's default address. D-048 notes that it supersedes D-029 **for production only**; mark D-029 accordingly without deleting it. Add glossary rows for DK1, DK2, WEB0, AWS0, INF1, DEP1, BK1, DS1, PRIV1, IOS1, WEB1, WEB2, OPS1, IMP1 (Venmo CSV import), IMP2 (bank CSV import with one profile per bank), the IMP3+ family (PayPal, Cash App) and Q-37–Q-46. Then, with my OK:
>    - Rename milestone "M3 v1" → "M3 Deploy" in both repos and create "M4 v1 features".
>    - Move the parked feature issues to M4, each with a one-line reason.
>    - Create one `task` issue per M3 task ID (scope §7, with the Traceability block and acceptance list), plus IMP1 and IMP2 in M4.
>    - Update #32.
> 1. **DK1 (Docker Compose for local dev and CI parity).** Scope §7 row 1. `compose.yaml` with `db` (postgres:17, named volume, healthcheck), `web` (development, bind mount, port 3000) and `test` (runs `bin/rails test` against its own database). Env from `.env` (gitignored; keep `.env.example` current, with names only). The fake Claude client and test signing key must behave exactly as in CI. Update the README's "Running it locally" to the Compose path; remove its `{{VERIFY}}` note only after a run from a clean clone. Acceptance: `docker compose run --rm test` passes the full suite on a clean clone.
> 2. **DK2 (production image).** Scope §7 row 2 and §2. Build for `linux/arm64` (Graviton). Production config:
>    - `config.assume_ssl = true`; exclude `/up` from the SSL redirect; `config.hosts` from an env var (allowing the `/up` check).
>    - Resolve the real client IP behind CloudFront before Rack::Attack runs (trusted CloudFront ranges, or `CloudFront-Viewer-Address` only when the request came through CloudFront): propose which, with the trade-off, **before** building.
>    - Make boot-time `db:prepare` opt-in (`MIGRATE_ON_BOOT`, off in production) so the deploy runs migrations once, after its backup.
>    - Add a CI job on `ubuntu-24.04-arm` that builds the image and smoke-tests it with Compose (`/up` returns 200 against Postgres 17).
>
>    Acceptance: CI green. Report the compressed image size and the container's idle and post-demo-flow memory (`docker stats`), with Puma at 1 worker × 3 threads and Postgres with small buffers, against a 1 GiB budget. If it doesn't fit with a 1 GB swap, stop and tell me.
>
> 3. **WEB0 (Expo web spike), client repo, read-only.** Scope §2 and §7 row 3. On a throwaway local branch (never pushed): `npx expo export -p web`, serve the output, point it at the local API, and try sign-in → Home → Activity → Plan → Coach. Kinde's React Native SDK is expected to fail on web. List every breakage with its cause, and estimate WEB1 (Kinde's React SDK on web behind the existing auth interface, chosen by `Platform.OS`) in hours. Write the report to `docs/reports/WEB0-2026-12-xx.md` (the only file you commit, with my OK), with a go/no-go against the cut order in scope §7. The browser demo is lower priority than the iPhone app (IOS1), so recommend no-go if WEB1 looks bigger than about a day.
>
> **Stop after each item** with the short report and wait for my OK.

---

## What comes back to the Planner

- After step 2: image size, memory numbers, and the client-IP approach chosen.
- After step 3: the WEB0 go/no-go. It decides whether WEB1/WEB2 stay in M3.
- Any deviation from the scope, for the decision log.

## Next: Handoff #10 (draft after #09)

AWS0 confirmed → INF1 (CloudFormation; IAM reviewed line by line) → DEP1 (with the pre-deploy backup) → BK1 + restore drill on the instance → DS1 → PRIV1 → IOS1 → WEB1/WEB2 if WEB0 says go → OPS1 and milestone close. Then the M4 specs for IMP1 (Venmo) and IMP2 (bank profiles): send the Planner your bank names (Q-44) and each export's header row only.
