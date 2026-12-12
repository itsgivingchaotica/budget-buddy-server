# Handoff to Claude Code #11 — M3 close: Kinde split, demo and cost safety, privacy, iPhone build, go-live

**From:** Claude Project (Planner)
**Date:** 2026-12-11
**Status:** Approved (owner, 2026-12-11).
**Builds on:** `M3_SCOPE.md` §7 rows 8–10 and 13 (DS1, PRIV1, IOS1, OPS1) and §11 (exit criteria), D-042–D-056, KINDE-ENV (server #96, recorded as D-055 when done). Handoff #10 (INF1, DEP1, BK1) is live: merges deploy themselves, nightly encrypted backups run, and the first restore drill passed on 2026-12-11.
**Why this batch:** after it, the owner and up to 3 invited people can sign in on real iPhones against production, a reviewer can run the demo through TestFlight, and M3 closes. **Nobody real is invited until DS1 and PRIV1 are merged** (D-047, D-048).

## Values already settled (use these, don't re-ask)

| Item | Value |
|---|---|
| Production | Stack `bb-prod` in us-east-2; public API at CloudFront's default address; merges to `main` deploy through `bb-deploy` (D-054) |
| Backups | Nightly 3:00 AM New York plus before each deploy; drill monthly (next ≈ 2027-01-11) |
| Who runs AWS, Kinde, Apple | **The owner, always** (D-049). The Builder writes, explains and tests; it makes no AWS calls and signs in to no dashboards |
| Real data | Production only. Never on the Mac, in issues, PRs, logs, reports or screenshots (D-048). Development, CI and evals stay synthetic |
| Real users | The owner + up to 3 invited people; Kinde self sign-up closed in production (D-047) |
| Demo account | One shared account in production, synthetic data only, reset nightly (D-047) |
| Apple | Developer Program approved; TestFlight for testers, external testing (Apple's beta review) for reviewers (D-053) |
| Bundle IDs | Production `dev.siobhan-ebert.budgetbuddy` (registered by the owner with the App Store Connect app record); development builds keep `app.budgetbuddy.mvp.dev`. The owner gives you the app name and Apple ID at IOS1 |
| Importing | Generic CSV until M4 (D-056: live sync, Venmo CSV, OFX). M3 doesn't change import |

## Before you start (owner)

1. **Start the Apple side now**, since it doesn't depend on code and Apple's wait can overlap the build: in App Store Connect, create the app record (name, bundle ID to match the app's, SKU), and note which testers you'll invite. Don't upload anything yet.
2. Send the Planner the AWS spend so far (Billing → daily costs) so it can be checked against the ≈ $12.50/month estimate.
3. Save this file as `bb-server/docs/product/HANDOFF_CLAUDE_CODE_11.md`, start a **new** Claude Code session from `~/budget-buddy-app`, and paste the prompt below.

---

## Prompt for Claude Code

> **Context.** Handoff #10 is live (INF1 #82, DEP1 #83, BK1 #84); the last D-051 proof on #82 is being finished. This handoff is `docs/product/HANDOFF_CLAUDE_CODE_11.md`: KINDE-ENV #96 → DS1 #85 → PRIV1 #86 → IOS1 native#63 → OPS1 #87 → M3 close. Read only what each step needs: `CLAUDE.md`, the latest `docs/PROGRESS.md` entries, issue #32, `M3_SCOPE.md` §4, §7 and §11, and decisions by ID. The settled values table at the top of the handoff is authoritative.
> **Ground rules as always:** no commits, pushes, issues or PRs without my explicit OK each time; development data stays synthetic, and production data never reaches this machine, issues, PRs, logs or reports; never print secrets. **You make no AWS calls and sign in to no dashboards (D-049):** you give me each command or console step, what to look for, and a warning before anything that would print a secret. Steps on the production server run through Session Manager, by me.
> **Learning (D-049):** infra-facing PRs (KINDE-ENV, DS1's timer, IOS1, OPS1) add their section to `docs/INFRA_STUDY_NOTES.md` with 5 interview questions; every PR keeps the understanding check (2–3 core files, walkthrough, 3 questions).
> **Work lean:** reports ≤ 15 lines plus the Owner action block; one decision at a time, with a recommendation.
>
> **Order (one PR per numbered item unless noted, each closing its issue; stop after each):**
>
> 1. **KINDE-ENV (separate Kinde development environment, #96).** Development gets its own Kinde environment, with the API audience `https://api-dev.budgetbuddy.app`; production keeps its own.
>    - Give me the Kinde steps: create the Development environment and its app and API; move the D-037 simulator test user there; remove development and test accounts from production.
>    - Update `.env.example` in both repos and the docs for which values go where. No real values in the repo.
>    - **Proof:** a development token sent to production gets 401 (I run the request; you give me the command, written so the token isn't printed or saved in history).
>    - Record **D-055** with the Planner's wording rule (status, why, decision, proof). Send the Planner the text for the Project copy.
>
> 2. **DS1 (demo and cost safety, #85).** Per scope row 8 and D-047:
>    - **Global AI cap:** `AI_GLOBAL_DAILY_TOKEN_CAP` (all users combined, checked alongside the per-user `AI_DAILY_TOKEN_CAP`), with the same fallback paths as the per-user cap. Propose the value from current usage figures (counts, not text). Tests: hitting the global cap blocks every user's AI calls for the day and each feature falls back as it does today.
>    - **Demo account flag:** an additive migration adds a demo flag to users (reversible `down`). `demo:reset`, `demo:seed` and a new nightly reset are allowed **only** for the user named by `DEMO_USER_ID` **and** flagged as demo; anything else aborts. The `USER_EMAIL` path stays development-only. Production seeds synthetic demo data through the real import pipeline (the demo generator), never real data.
>    - **Tests:** reset and seed leave every other user's rows unchanged (counts and checksums before and after, like the drill); refusal when the ID and flag disagree; refusal of `USER_EMAIL` in production.
>    - **Nightly demo reset:** a systemd timer installed by `deploy.sh` like BK1's, after the 3:00 AM backup (e.g. 4:00 AM New York), sharing `/opt/bb/.lock`.
>    - **Decision needed before you build, with a recommendation: how a reviewer signs in to the demo account.** Kinde sign-in is email code only today (D-037), so a shared account can't receive codes, and Apple's beta review also asks for sign-in details. Check what the production Kinde plan allows (for example a password method alongside email code, with sign-up still closed) and the effect on real users. The demo sign-in details are given on request and never committed (D-047).
>    - **Closed sign-up:** give me the Kinde production steps; proof: a new email can't create an account.
>    - **Hosts:** confirm `config.hosts` allows only the CloudFront address and the origin name, with a test.
>
> 3. **PRIV1 (privacy basics, #86).** Per scope row 9; server PR and client PR:
>    - **Privacy note in the app** (reachable from the account sheet, readable without signing in from Welcome). Plain words: what's stored; that it's encrypted in transit and at rest and backed up for up to 30 days; which services see what — AWS (hosting), Kinde (sign-in), Anthropic (transaction descriptions for rows the rules can't categorize; coach questions and the figures its tools return; no merchant names in plan drafting, D-026). Check Anthropic's current API data terms and cite them in the PR rather than stating retention from memory. How to ask for an export or deletion. Send the Planner the draft text before building the screen.
>    - **`user:export` and `user:delete` rake tasks,** owner-run through Session Manager. Export: CSV/JSON of one user's rows. Propose where the file goes so it never lands on this machine and reaches only that user (for example, an encrypted `exports/` prefix with a short expiry, shared by a short-lived presigned link; that needs a stack update for one more `PutObject` prefix and a lifecycle rule; tell me if there's something simpler). Delete: all of one user's rows in one transaction, with a dry-run count first; the note says backups keep deleted data until they expire (≤ 30 days). Removing the person from Kinde is my step.
>    - **Tests on synthetic users only:** export contains exactly that user's rows; delete removes all of them and leaves every other user unchanged (ownership-matrix style).
>    - **Log check:** search the production logs for transaction text using a method that prints only counts, and record the result.
>
> 4. **IOS1 (iPhone production build, native#63).** Per scope row 10 and D-053:
>    - The repo has no `eas.json`. Propose how to build and sign (EAS Build's free tier vs a local Xcode archive), with current limits checked, and a production profile: `EXPO_PUBLIC_API_BASE_URL` = the CloudFront address, Kinde **production** values (none are secret; they're bundled, as `.env.example` warns), version and build numbers.
>    - Checklist for my App Store Connect steps: export-compliance answer (standard HTTPS only), the beta app description and review notes with the demo sign-in from DS1, anything external testing requires (check whether a privacy policy URL is needed; if so, propose where PRIV1's note is published).
>    - **Testers:** decide internal vs external groups for my 1–3 people with a recommendation; reviewers use external testing (Apple's beta review).
>    - Acceptance: I and one tester sign in on real iPhones against production; the walkthrough flow runs on production with the demo account.
>
> 5. **OPS1 (go-live check and docs, #87).** Per scope row 13:
>    - `docs/DEPLOYMENT.md` runbook: deploy, roll back, restore (the drill and a real restore onto a new server, using the manifest in S3), rotate a secret (D-051's steps), add or remove a user, export or delete a user's data, run the demo reset by hand, tear down.
>    - **Missed-backup alert (from BK1):** propose a free option that receives no data (for example, the backup script pinging a heartbeat check on success, so a missed night emails me). Plus the free `/up` uptime monitor (D-048).
>    - `ARCHITECTURE.md` as built; both READMEs describe what's live, with the architecture diagram.
>    - Checks: a real IPv6 request's `CloudFront-Viewer-Address` (D-051); Cost Explorer forecast < $15/month; credential report still 0 access keys.
>    - The demo script run end to end on an iPhone against production, recorded (the recording uses the demo account only).
>
> 6. **M3 close (docs PR).** Walk §11's exit criteria 1–8 one by one with evidence links; tick #32; close the milestone; list leftovers as M4 issues.
>
> **Stop after each item** with the short report and wait for my OK.

---

## What comes back to the Planner

- After KINDE-ENV: D-055's text for the Project copy.
- After DS1: the demo sign-in decision (with the Kinde plan facts), the global cap value.
- After PRIV1: the privacy note's draft text **before** the screen is built, and the export delivery choice.
- After IOS1: the build route, tester groups, how long Apple's beta review took.
- After OPS1: the IPv6 result, the cost forecast, the alert choice.
- Any deviation from the scope, for the decision log.

## Next: M4 (after M3 closes)

SYNC0 #99 (live sync spike: Plaid Trial vs SimpleFIN, coverage only) → D-057 (provider) → SYNC1 #100 → IMP1 (Venmo CSV) → IMP2 #89 (OFX first). Q-44: the banks and card issuers the spike must cover.
