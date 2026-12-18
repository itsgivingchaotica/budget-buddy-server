# Budget Buddy — Decision Log & Open Questions

Running log of product and architecture decisions. Explicit decisions by the product owner are recorded separately from Claude's suggestions. **IDs are explained in `claude/GLOSSARY.md`**; per the house rule (D-022), each ID is written with its plain name.

**Status values:** Implemented & verified · Partial / unverified · Proposed (Claude) · Preliminary (owner direction, unconfirmed) · **Approved** (owner explicitly confirmed; source of truth) · Deferred · Superseded

**Reference state (2026-11-25, from Claude Code's reports):** Security S1a–S3, DM-1 through AI2, DEMO-G, S4-min and `demo:reset` (`ec567da`) committed on the server. Client: UP1 Expo upgrade to SDK 54 committed (`7cc9083`); LG1 new tab layout passed the owner's phone check, commit approved. C2, TR1 (transfer matching) and C2b (review and transfer screens) merged to main via PRs with CI; EV1 (categorization eval) built, harder golden set next. MVP runs on a fresh synthetic-only database; the old database is untouched. Project Knowledge does not update automatically.

**Repo copies (updated 2026-11-26):** all project docs now live in the **server repo**, `bb-server/docs/`: product docs in `bb-server/docs/product/` (screenshots in `product/screens/`), `GLOSSARY.md`, `ARCHITECTURE.md`, `PROGRESS.md`, `IMPLEMENTATION_PLAN.md` and `evals/` in `bb-server/docs/`. The client repo (`bb-client`) has no docs folder; its README links to the server repo's docs. Paths written `claude/…` here correspond to `bb-server/docs/product/…` (PO-19).

---

## D-000 — Documentation hierarchy

**Status:** Approved (2026-11-22)

| Document                                                                                                                                         | Role                                                                                                     | Maintained by                                 |
| ------------------------------------------------------------------------------------------------------------------------------------------------ | -------------------------------------------------------------------------------------------------------- | --------------------------------------------- |
| `bb-server/docs/ARCHITECTURE.md`                                                                                                                 | **As-built** record; Claude Code added an "As-built changes since the audit" section (S1a–DM-1)          | Claude Code                                   |
| `claude/TARGET_MVP_ARCHITECTURE.md`                                                                                                              | **Intended** architecture, with built/designed status labels                                             | Claude Project; Claude Code flags differences |
| `claude/GLOSSARY.md`                                                                                                                             | One sentence per task ID and ID family                                                                   | Claude Project                                |
| `bb-server/docs/IMPLEMENTATION_PLAN.md`                                                                                                          | Rev. 4.1 (approved)                                                                                      | Claude Code                                   |
| `bb-server/docs/PROGRESS.md`                                                                                                                     | Progress log, PO questions, auth status                                                                  | Claude Code                                   |
| `claude/PRODUCT_BRIEF.md`                                                                                                                        | Approved Phase 2 summary                                                                                 | Claude Project + owner                        |
| `claude/MVP_SCOPE.md`                                                                                                                            | Approved scope with milestones (D-018)                                                                   | Claude Project + owner                        |
| `claude/SPEC_LEFT_TO_SPEND.md`                                                                                                                   | Approved Home outlook spec                                                                               | Claude Project + owner                        |
| `claude/SCREENS_ACTIVITY.md`, `claude/SCREENS_WELCOME.md`, `claude/SCREENS_PLAN.md`, `claude/SPEC_COACH_QA.md`, `claude/SPEC_ONBOARDING_PLAN.md` | Screen and feature specs (all approved)                                                                  | Claude Project + owner                        |
| `claude/M3_SCOPE.md`                                                                                                                             | Approved M3 (deploy) scope: hosting, D-042–D-053 context, task order, cost, exit criteria                | Claude Project + owner                        |
| `claude/HANDOFF_CLAUDE_CODE_01.md` … `_10.md`                                                                                                    | Handoffs: #01, #04–#07 and #09 completed; #10 in progress (M3: INF1, DEP1, BK1); #02 and #03 superseded by #04; #08 not kept in the repo | Claude Project                                |
| Design canvas (https://claude.ai/artifact/DkfvXfySAgRetsnG4b9MFf)                                                                                | Brand page (D-020), "Welcome & account", "Home & onboarding", "Activity", "Coach" and "Plan" screens     | Claude Project + owner                        |
| This log                                                                                                                                         | Decisions and open questions                                                                             | Claude Project + owner                        |

---

## Product decisions (Approved 2026-11-22 unless noted)

| #     | Decision               | Summary                                                                                                                                                                                                                                                      |
| ----- | ---------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| D-001 | Primary user           | Lapsed spreadsheet budgeter (partly the owner). Core job: "can I cover what's coming, on time?"                                                                                                                                                              |
| D-002 | Plan creation          | Import history → interview → coach drafts plan → user approves; small changes first. Plan = category budgets + obligations + goals. AI proposes, Rails calculates, user decides. MVP interview: structured + light conversation; fully conversational in v1. |
| D-003 | Primary views          | Home = Today / This week; monthly dashboard one tap away. Home metric **"Left to spend this week"** (D-018, D-021).                                                                                                                                          |
| D-004 | AI capabilities        | Categorization, Q&A, insights, plan suggestions, onboarding interview, coaching tone. Split per MVP_SCOPE.                                                                                                                                                   |
| D-005 | First-session aha      | Plan the day/week, goal milestones, see where money goes. Forecasting in v1.                                                                                                                                                                                 |
| D-006 | The app is the budget  | No named budgets; each category has a budget; goals separate.                                                                                                                                                                                                |
| D-007 | Accounts and transfers | Multiple accounts with purposes; transfers matched and excluded; savings linked to goals (manual in MVP); cash optional (v1).                                                                                                                                |
| D-008 | Privacy                | No per-user agent; stateless calls; user-scoped data; minimization; no financial text in logs; synthetic data only in development.                                                                                                                           |
| D-009 | Timeline               | **Revised by D-018:** two MVP milestones (Days 1–3, Days 4–7), then v1 through day ~14.                                                                                                                                                                      |
| D-010 | Financial profile      | Stored per user from history + answers; visible/editable UI in v1.                                                                                                                                                                                           |
| D-011 | Debt                   | Balance + APR + payment; deterministic interest, payoff date, total interest, +$X savings; assumptions shown.                                                                                                                                                |
| D-012 | Categories             | Flat list + Income + Transfers; optional labels.                                                                                                                                                                                                             |
| D-013 | Goals                  | All three types in MVP (upcoming payment, purchase, debt payoff).                                                                                                                                                                                            |
| D-014 | Success criteria       | <5 min sign-up to approved plan; coach figures match views; zero cross-user access; zero duplicates on re-import.                                                                                                                                            |
| D-015 | MVP scope              | `claude/MVP_SCOPE.md` approved.                                                                                                                                                                                                                              |
| C-1   | Constraint             | CSV import only; data-through date on every forecast. **Amended by D-056 (2026-12-10): live sync and raw exports in M4.**                                                                                                                                                                                                        |

---

## D-016 — Skills to showcase

**Status:** Approved (2026-11-22)

| Skill                                                                         | Product use                                                                                               | Tier                                            |
| ----------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------- | ----------------------------------------------- |
| LLM API integration, structured outputs, function calling, prompt engineering | Categorization, plan drafting, onboarding follow-ups, coach Q&A                                           | MVP                                             |
| LLM evaluation (lite)                                                         | Golden synthetic transactions → categorization accuracy; Q&A cases → right tool + figures match analytics | MVP (categorization eval in M1, Q&A eval in M2) |
| GitHub Actions (minimal CI)                                                   | Rails tests + client type-check on every push                                                             | MVP (M1)                                        |
| AI-assisted testing                                                           | Claude Code drafts tests and edge-case CSVs; developer reviews; documented in README                      | MVP practice; write-up v1                       |
| Docker / Compose                                                              | Local dev + CI parity; production image                                                                   | v1 week 1                                       |
| AWS pipeline + IAM                                                            | GitHub Actions → ECR → deploy; least privilege; OIDC (no stored keys)                                     | v1 week 1                                       |
| AWS S3                                                                        | Expo web build on S3 + CloudFront (clickable demo); encrypted DB backups                                  | v1 week 1                                       |
| LLM evaluation (full)                                                         | Scheduled evals with cost cap; LLM-as-judge for tone; regression history                                  | v1 week 2                                       |

**AWS budget: under $15/month** (owner, 2026-11-22). Uploaded CSVs are parsed and discarded, not stored.

---

## D-017 — Feasibility review results (handoff #01)

**Status:** Accepted (2026-11-22). Details in `docs/PROGRESS.md` and plan rev. 4.

Scope 56–82 h vs ~24–30 h in 3 days → milestones. Data model: soft-retire budgets; categories additive; new tables owned by the user or through accounts. Generic CSV format and deterministic synthetic demo generator loaded through the real import pipeline.

---

## D-018 — Plan rev. 4 approved with amendments; PO answers

**Status:** Approved (owner, 2026-11-22)

**Milestones:** M1 = Days 1–3, M2 = Days 4–7, then v1.

**Amendments:** (1) AI-0 Claude connection, a minimal S4 rate limits and AI cost cap, and AI2 Claude categorization move into M1; TR1 transfer matching slips to M2 if needed. (2) Home metric "Left to spend this week". (3) Tabs Home, Plan, Activity, Coach. (4) Minimal CI in M1; eval-lite in M1 (categorization) and M2 (Q&A).

**PO answers:** PO-1 scope approved · PO-4 obligation = from cash flow, upcoming-payment goal = saved ahead; emergency fund = undated purchase goal · PO-5 income pattern on profile, manual mark-paid · PO-6 budget-based formula · PO-7 global read-only labels · PO-8 one Income + Insurance + Other · PO-9 card payments = Debt Payments unless confirmed transfer · PO-10 hide legacy tabs, scope legacy endpoints, drop tables only in v1 with approval · PO-11 fresh synthetic-only dev DB · PO-12 per-user week start/time zone (default Monday, device tz) · PO-13 monthly budgets only · PO-14 `plan_proposals` approved · PO-15 10,000 rows / 2 MB · PO-16 3-day window, different accounts · PO-17 credit cards allowed · PO-18 CSV format approved · PO-19 repo copies in `docs/product/` · PO-20 S1a approved.

---

## D-019 — Navigation, first run and mascot (Phase 4)

**Status:** Approved (owner, 2026-11-22)

Tabs Home, Plan, Activity, Coach. First run: accounts and import → coach interview → top 3–5 merchants → approve plan → Home. Squirrel as logo and coach avatar.

---

## D-020 — Brand

**Status:** Approved (owner, 2026-11-22); mascot update approved 2026-11-25

Logo A · Acorn Keeper. Palette "Forest Floor": Pine #2F5D46, Moss #7A9A5B, Fern #DCE6D2, Birch #F6F1E7, Acorn #B5652E, Chestnut #8E4A1F, Bark #3A2A1E, Ember #C0563A. Type: Bricolage Grotesque + Inter. Mascot only in onboarding, coach avatar, empty states, celebrations (Proposed). Logo polish in v1.

**Mascot update (Approved, owner, 2026-11-25):** the Acorn Keeper squirrel is redrawn in a cuter style the owner chose: big eyes with highlights; head turned about 45° toward the viewer (two ears, two eyes); a tall S-curve tail; flat cartoon shapes in Acorn and Chestnut with a cream belly and muzzle; still holding an acorn. Applied on the canvas to the logo, lockup, app icon, small sizes, coach avatar, Home "no plan", onboarding and Welcome screens. The Logo B and C boards are rejected concepts and keep the old drawing. Source files: `bb-client/assets/brand/mascot.svg`, app icon `bb-client/assets/images/app-icon-1024.png`.

---

## D-021 — Home outlook spec

**Status:** Approved (owner, 2026-11-24). Spec: `claude/SPEC_LEFT_TO_SPEND.md`.

Left to spend over the calendar week; uncategorized counts as spending; conservative rounding; states `no_plan` > `stale` > `no_data_this_week` > `ok`; bills over the rolling next 7 days; mark paid per bill occurrence.

---

## D-022 — Schema design, build order and naming rule

**Status:** Schema and DM-1 design approved; S3 commit approved (owner, 2026-11-24). Build order followed; UP1 resolved (Q-36).

- **Schema (Claude Code's design, 2026-11-24):** reviewed by Claude Project, no conflicts with D-000–D-021. Recorded in `TARGET_MVP_ARCHITECTURE.md` §3. Confirmations: `week_starts_on` uses Ruby day numbers (1 = Monday, default); new categories leave `category_type` NULL so the old app's `categories#default` is unchanged; `need_want` and `recurrence_label` defaults accepted.
- **Build order (PO-33):** TS0 TypeScript baseline → C0 app sends the login token → DM-2 accounts and onward. Reason: the current app gets 401 on every call until C0, and C0 doesn't depend on UP1.
- **UP1 Expo upgrade (Approved, 2026-11-25):** SDK 51 → 54 in M1, one SDK at a time; SDK 54 is the newest that works with Xcode 16.4. Kinde 1.3.1 kept with a shared-module workaround (documented in `ARCHITECTURE.md`); Storybook removed; NativeWind 2 → 4. v1 list: SDK 54 → 58 plus the Xcode 26.4 install; Kinde 2.x upgrade.
- **Naming rule (owner request, 2026-11-24):** every task ID or question ID in docs and messages is written with a plain name the first time, e.g. "DM-1 (new category list)". Glossary: `claude/GLOSSARY.md`. Claude Code to follow the same rule.

---

## D-023 — Welcome (signed-out) screen and log out

**Status:** Approved (owner, 2026-11-25). Spec: `claude/SCREENS_WELCOME.md` (C9 welcome and account screens).

- **Welcome:** Option A "forest morning" on the canvas page "Welcome & account": light Birch screen; forest-clearing illustration with the mascot on a tree stump beside a jar of saved acorns; two-tone "Budget / Buddy" name; tagline from the brief; Pine "Sign in" and outlined "Create an account"; one-line Terms and Privacy. Option B "Buddy note" (dark Pine, mascot on a banknote) kept on the canvas as a rejected alternative.
- **After sign-in:** ~~no accounts → Activity tab (first run); otherwise Home.~~ Amended by D-041 (2026-12-01): always Home; a user with no plan sees the set-up or plan card there.
- Amended 2026-12-13 (owner; found in PRIV1 (privacy basics), #86): while sign-up is closed (D-047), Welcome hides "Create an account". In its place, a short line says "Budget Buddy is invite only for now.", next to the privacy note link. A build setting decides it, closed by default in every build, so reopening sign-up later needs no code change. Built in PRIV1's client PR, which already touches Welcome for the privacy link.
- **Sign-in and create-account forms** stay Kinde's hosted pages; the owner brands them in the Kinde dashboard (logo, colours).
- **Log out:** moves from the Home placeholder to an account sheet opened from the user's initial on Home; no confirm dialog.

---

## D-024 — Finish M1: transfer matching, review and undo (handoff #05)

**Status:** Approved (owner, 2026-11-25). Contracts: `claude/HANDOFF_CLAUDE_CODE_05.md` §A–C.

- **Order:** TR1 (transfer matching) → C2b (review and transfer screens) → CI1 (GitHub Actions CI) → EV1 (categorization eval) → C9 (welcome and account screens).
- **TR1:** deterministic pairs (same user, different accounts, equal and opposite amounts, ≤ 3 days); one link per transaction; rejected pairs never re-suggested; confirm stores the rows' previous state so Undo restores it; Transfers set only by a confirm.
- **`suggested_category_id`:** Claude's low-confidence guess, shown as a "Name?" chip; does not count as categorized until confirmed; never Transfers.
- **Undo a category fix:** new `category_corrections` table storing each affected row's previous state and the merchant rule's previous state; undo restores only rows still in the corrected category. Chosen over a client re-send, which would leave merchant memory and the other updated rows wrong (owner chose the table, 2026-11-25).
- **Review list:** one server summary grouped by merchant, with the suggestion and up to two deterministic alternatives (no AI call).
- **Import:** upload starts only on an explicit **Import** tap after choosing account and file (no undo for imports in MVP).

---

## D-025 — Coach Q&A choices and Plan tab

**Status:** Approved (owner, 2026-11-25).

- **Coach Q&A (`SPEC_COACH_QA.md`, approved):** chat history in memory only; merchant questions via `merchant_contains`; `get_week_outlook` as the fourth read-only tool; the figure check.
- **Plan tab (`SCREENS_PLAN.md`):** budgets can be edited in the MVP; Plan → Budgets is the monthly dashboard (P9), opened by Home's Month switch; "+ Add a bill" in the MVP; goals created only in onboarding, "+ Add goal" in v1.
- **Correction (Approved):** a budget change applies to the **whole current month** (`effective_from` = the 1st, as the approved schema requires), not "from this week". No visible difference in the MVP.
- **Mascot detail (Approved):** the full-size mascot holds a small green dollar bill behind the acorn; tiny icon sizes and the round coach avatar keep the simpler drawing.

---

## D-026 — Onboarding, plan drafting, EV1 rigour and Milestone 2 order

**Status:** Approved (owner, 2026-11-25). Specs: `claude/SPEC_ONBOARDING_PLAN.md`; handoff `claude/HANDOFF_CLAUDE_CODE_06.md`.

- **Follow-ups (ON2)** from a fixed menu of slots: Claude picks at most 2 and words them; Rails owns the options; any AI failure skips them.
- **No digits in model text** for plan drafting (PL1): every figure on screen comes from Rails; invalid output → one retry → deterministic fallback.
- **Budget options:** keep = usual rounded up to $5; trim = 10% less; stretch = 20% less (only for "Push me a bit"; never for Groceries, Healthcare, Transportation); at most 3 trims for "Small trims".
- **Likely-bill detection in onboarding** (same merchant, fixed category, 2 of 3 months, ±10%, ±3 days) pre-fills the bills question; full recurring detection stays v1.
- **Privacy:** no merchant names, descriptions or account names in any model request (request-capture test).
- **EV1 (categorization eval):** the first run scored 100% mostly because the keyword rules were written alongside the demo data. Add a hand-written hard golden set (labels set at authoring, keyword rules frozen) and a Claude-only run; the GitHub `workflow_dispatch` eval job is deferred to v1.
- **Milestone 2 order (handoff #06):** budgets/bills/goals → goal and debt maths → analytics → Home → Plan tab → onboarding → plan drafting and approval → coach and EV2 → timed end-to-end run.

---

## D-027 — Deterministic first, AI as assistant (engineering principle)

**Status:** Approved (owner, 2026-11-26), including the three changes below.

Following advice from an experienced AI engineer: build scripts and deterministic systems first, use AI to connect and assist them, and make sure the developer understands and verifies what gets built. Budget Buddy already follows the core rule (D-002 "AI proposes, Rails calculates, user decides"); this makes it a standing rule for every feature.

**The split in Budget Buddy:**

| Deterministic code decides                                              | AI assists                                                                         |
| ----------------------------------------------------------------------- | ---------------------------------------------------------------------------------- |
| CSV parsing, duplicate detection, import limits                         | —                                                                                  |
| Transfer matching (suggestions; user confirms)                          | Second safety net: low confidence on transfer-like rows sends them to review       |
| Keyword rules and merchant memory                                       | Categorizing rows the rules don't know, from a fixed list, with a confidence score |
| Budget options, income check, Left to spend, bills, goal and debt maths | Choosing among Rails-computed options and explaining them (no digits in its text)  |
| Onboarding facts (pay pattern, side income, likely bills)               | Picking and wording ≤ 2 follow-up questions from a fixed menu                      |
| Analytics answering coach questions; the figure check                   | Understanding the question, picking read-only tools, wording the answer            |
| Access control, rate limits, AI cost cap                                | —                                                                                  |

**AI feature contract** (every AI feature must state all of these in its spec): inputs (and what is deliberately excluded); what the AI decides; what code decides; validation of the output; fallback when it fails; how it's evaluated (labels independent of the system); what's logged (no financial text).

**Changes (Approved 2026-11-26):**

1. **Show where a category came from.** Rows categorized by Claude without review get a small "by coach" marker in Activity, and a filter to review them (with C8 or as a small follow-up to C2b, Claude Code's choice). The user can always see and override AI decisions, not just uncertain ones.
2. **Understanding check per PR.** Each PR report from Claude Code lists the 2–3 files that hold the core logic, a plain-language walkthrough, and 3 questions the owner should be able to answer. The owner reads those files before approving. Started with the G2 (goal and debt maths) PR.
3. **Figures audit script for Q1.** A rake task that computes the same figures through Home, Plan and the coach's tools for the demo user and fails if any differ. Built in step 9 (Q1 end-to-end check).

---

## D-028 — Uncategorized money in, refunds across categories, unbudgeted spending

**Status:** Approved (owner, 2026-11-26). Raised by Claude Code while building AN1/AN2 (spending analytics).

- **Uncategorized rows count only money going out** (Home, Plan and the coach alike). The original `SPEC_LEFT_TO_SPEND.md` §3.2 netted all flexible and uncategorized rows, so an uncategorized paycheck could cancel a week's spending. Spec amended (§2, §3.2, §4.2) with worked examples 10–11.
- **Each flexible category floors at $0 separately**, so a refund in one category can't offset spending in another.
- **Unbudgeted spending:** budget vs actual lists flexible categories with spending but no budget; the Plan tab shows them in a "No budget yet" group where tapping one sets a budget (`SCREENS_PLAN.md` §3).
- **Other AN1 choices accepted:** "near" = 90% or more spent ($0 budget with spending = over); API range 366 days, service 24 months (coach); the context endpoint takes an optional `amount`; change percent to one decimal, omitted when the previous period had no spending.

---

## D-029 — Ambition level (project-build-workflow)

**Status:** Approved (owner, recorded by the Builder 2026-11-27). **Superseded for production only by D-048 (2026-12-05):** production is an L1 private beta; development, CI, evals and screenshots stay at L0 with synthetic data.

**L0 (portfolio / learning), designed for L1 (private beta).** Synthetic demo data only; build what L0 needs, and make hard-to-reverse choices (money as decimal, time in UTC shown in the user's zone, user-owned data, hosted auth) so a move to L1 doesn't need a rewrite. Recorded as D-029 because D-001 was already taken.

---

## D-030 — Trim follow-up threshold (ON2)

**Status:** Approved (owner, 2026-11-28). Decision issue: server #38.

The `biggest_trim_ok` follow-up is eligible only when the top everyday category's usual spending is **≥ 120%** of its lowest recent month.

---

## D-031 — Onboarding as built (ON1, ON2, C5)

**Status:** Approved (owner, 2026-11-27/28). Merged: server #33, #35; client #29, #32.

- **C5:** tapping an earlier answer bubble reopens that question; the bills checklist always lists every detected bill, with removed ones unticked (owner's option 2).
- **ON2 failures:** a successful follow-up result (even "none") is stored; a failure (refusal, outage, AI cap) is **not stored** and is retried next time. Onboarding never blocks on AI.
- **ON2 client:** earlier answers aren't tappable during the follow-ups (accepted; a "change earlier answers" link is client #36, M3).
- **Prefill:** comes from `GET /onboarding` (`questions[].prefill`), as SPEC_ONBOARDING_PLAN §4 describes; the issue text naming `/onboarding/context` was wrong.
- **Spec-order and scope choices accepted** (ON1 report): pay question first; no free-text boxes; no week-start or time-zone questions; date chips instead of a date picker (with a "No date" option for undated goals).
- **K-1 (CI test timeout):** Jest limit raised to 20 s on CI; onboarding tests wait for each step (client #34).

---

## D-032 — Plan drafting and approval details (PL1, PL2, C6)

**Status:** Approved (owner, 2026-11-28). Raised by the Builder before PL1; spec amended (`SPEC_ONBOARDING_PLAN.md` §6.2, §6.4, §7).

1. **Income:** data median, unless the user changed the paycheck amount in question 1 (then amount × paychecks per month, same monthly-average function as bills).
2. **Irregular pay without a stated floor:** the **lowest** of the last 3 full months ("Based on your lowest recent month"), not the median.
3. **Debt payment:** counted as committed unless a kept bill is in Debt Payments.
4. **Existing rows at approval:** this month's budgets replaced only for categories in the draft; duplicate-named bills and goals skipped and listed in the response.
5. **Rent from "Add it":** median Rent spending of the last 3 full months, on the usual day, labelled "from your spending", editable.
6. **Goal order:** the user's order wins; the model's only when they didn't answer.
7. **Statuses:** `draft` / `approved` / `superseded`, stale computed on read; a second approve → 409 `already_approved`, treated as success by the app.
8. **Three PRs:** PL1 #24 → PL2 #25 → C6 #20.

---

## D-033 — Plan fallback for "Push me a bit"

**Status:** Approved (owner, 2026-11-28). Raised in the PL1 (plan drafting) review; spec amended (`SPEC_ONBOARDING_PLAN.md` §6.3).

- When the model fails twice, refuses, is unavailable or the AI cap is reached, "Push me a bit" falls back like "Small trims": **trim the 2 largest non-essential categories that have a trim**. The fallback never gives less change than the user asked for; stretch stays model-only; "Keep things as they are" keeps everything.
- **Unknown categories in the model's answer stay strict:** the check fails → one retry → fallback (not silently dropped).

---

## D-034 — Plan draft honesty and display (PL1 tone review)

**Status:** Approved (owner, 2026-11-28). From the Planner's review of the PL1 sample draft on demo data; spec amended (`SPEC_ONBOARDING_PLAN.md` §4.1, §6.3, §6.5).

1. **At least one change when asked:** for "Small trims" and "Push me a bit", at least one non-keep option whenever a non-essential category has a trim (still ≤ 3 trims). If no trim exists, the model is told so and the intro must not claim changes. (The sample kept everything while its intro said "Small changes only".)
2. **Unplanned money and undated goals on C6:** show "Unplanned each month: $X" (Rails figure); undated goals show "No date set · add a date to get a weekly amount" with an Add a date action, never "$0.00 a month". (The sample left $1,690/month unplanned while two goals got $0.)
3. **Tidy bill names at detection** (Title Case, common bank noise removed; raw merchant key kept for matching; editable). Built as a small separate fix PR.
4. **Rounding unchanged** (keep rounds up to $5); C6 shows "Your usual" in whole dollars.
5. **Intro nudge toward goals (added 2026-11-28):** Rails sends the model two yes/no flags, "money left over each month" and "goals without a date". When both are true, the intro may add one line nudging the user to date their goals (e.g. "You'll have room left each month. Give your goals a date and I'll turn it into a weekly amount."). No digits, no goal names; same checks. The re-run sample (3 trims, truthful intro, $1,755.93 unplanned) passed the Planner's tone review.

**Where each lands:** 1 and 5 in PL1 before its PR (sample re-run); 3 as its own fix PR; 2 and 4 in C6.

---

## D-035 — Plan intro length and limits in the request (PL1 reliability)

**Status:** Approved (owner, 2026-11-28; the 240-character limit approved in advance, the 180 target on the evidence). Eval: `bb-server/docs/evals/plan-drafting-2026-11-28.md`. Spec amended (`SPEC_ONBOARDING_PLAN.md` §6.3).

- **Evidence:** two 10-draft runs on demo data, **0/20 fallbacks**. With intro ≤ 200: 8 passed first try, 2 after the retry (both intro too long). With ≤ 240: 5 first try, 5 after the retry (missing category ×3, intro too long ×2): the model simply wrote longer intros (mean 174 → 214 characters).
- **Decision:** keep the hard limit at **240 characters**, and ask the model to **aim for about 180** (soft target well below the cap). **State every validated limit in the request**, including the exact list of categories to return, which targets the missing-category retries.
- **Tracked metrics:** fallback rate (target < 10%) and first-try pass rate, reported in `docs/evals/` for each change to the drafting prompt.
- **Lesson worth keeping:** loosening a limit didn't improve reliability; telling the model the limits and giving it a target below the cap is the lever.

---

## D-036 — Coach Q&A details (AS1/AS2)

**Status:** Approved (owner, 2026-11-29). Raised by the Builder before AS1/AS2 (coach Q&A, server #26); spec amended (`SPEC_COACH_QA.md` §2–§5, §9, §10, §12).

1. **Endpoint:** `POST /api/v1/coach/messages`, as in the approved spec; issue #26's `/assistant/messages` was wrong and is corrected. The daily AI cap records coach calls under the existing `assistant` feature.
2. **Total vs everyday spending:** `get_spending_summary` returns `total_spent` (all spending, bills included) **and** `everyday_spent` (flexible categories plus uncategorized money out, the Plan tab's figure). Both come from one shared AN1 (spending analytics) method, so the coach and the Plan tab can't drift apart. `everyday_spent` is `null` when `category_slug` or `merchant_contains` is set. The coach quotes the total by default and says "in total, bills included"; it uses the everyday figure for plan or budget questions. EV2 (coach Q&A eval) gets a row for this.
3. **Figure-check rounding:** amounts with cents must match exactly; a whole-dollar amount passes if it equals a tool value rounded **down or up** (for $63.73, "$63" or "$64"), because Home and Plan round in both directions. Whole-number percentages follow the same rule; one-decimal percentages must match exactly. The prompt asks for exact cents, so whole-dollar mentions stay rare. Only two-decimal money strings from tool results count as money values, so an ID or a count can't make an invented amount pass.
4. **Figure-check counts:** three integer counters on `ai_usage` (`figure_check_passed`, `figure_check_corrected`, `figure_check_fallback`, default 0), added by an additive migration with a tested rollback. Counts only, no text.
5. **PR order:** AS1/AS2 server PR (#26) → C4 coach screen (client #21) → EV2 (#27). The injection row joins `demo:generate` in the EV2 PR, followed by `demo:reset` and a check that the EV1 golden sets and demo-script figures still hold.
6. **Builder choices as built (accepted with the AS1/AS2 commit):** another user's `goal_id` gives `not_found` when the tool runs, because the model picks IDs during the conversation; nothing about the other user's goal is sent to Claude. Transaction descriptions are never returned by any tool. An empty final answer gets the fixed fallback. Tool errors aren't listed as sources. The question text is a filtered request parameter.
7. **Comparing like with like (added 2026-11-29):** `change` compares only the days up to `data_through` with the matching days before (from the 1st within a month → the same days of the previous month, capped at its end; a whole month → the month before; otherwise the same length just before). Totals still cover the whole range, because some accounts have later data. `change` returns the compared days and their total, and the coach names those days and quotes that total beside the change, never the range total. `previous`/`change` are null when the range has no data. The percent is rounded to one decimal (D-028). AN2's summary endpoint uses the same method. Migration rollback for the counters was tested by hand (no automated test), accepted at L0.
8. **Known gap (MVP):** the figure check covers money and percentages only. Dates and counts (e.g. "7 transactions") rely on the prompt and are checked by EV2; extending the check is a v1 item.

---

## D-037 — Automated simulator tests and walkthrough reports (QA1)

**Status:** Approved (owner, 2026-11-29), including the three recommendations. Handoff: `claude/HANDOFF_CLAUDE_CODE_07.md`.

- **The Builder runs the phone tests:** Maestro flows on the iOS Simulator from `demo:reset`, with a screenshot at every step and an MP4 per run.
- **The owner reviews a walkthrough:** a local `REPORT.html` per run with the video, a flow map and one card per step (action, screenshot, what to notice, the endpoint → service behind it, pass/fail), plus an optional "try it yourself" checklist and a list of simulator limits.
- **Issue boxes:** the phone-test box becomes "Simulator run passed (Builder, report path)" and "Walkthrough reviewed (owner)".
- **Real-phone tests:** only at milestone close (Q1 end-to-end run) and when a report flags a simulator limit.
- **Videos:** local only and gitignored; 2–4 key screenshots per client PR are committed for the PR's Before/After table.
- **Simulators:** one iPhone size for every run, plus a small-screen run (iPhone SE) at milestone close.
- **Login:** a dedicated Kinde test user with demo data only. Kinde sign-in is email code only, so the owner signs in once on the simulator and flows start from that session; if it expires, the Builder stops and asks. The Builder never reads the owner's email. No auth bypass in the app.

---

## D-038 — Coach reply formatting in code, and amounts from the user's question

**Status:** Approved (owner, 2026-11-29/30). Built in server #56 (PR #58). Details in `bb-server/docs/PROGRESS.md`; spec amended (`SPEC_COACH_QA.md` §4, §5).

- **One formatting step in code, `format_reply`,** runs **before** the figure check and again on a corrected answer, so the text checked is exactly the text shown. It never changes a value.
  1. Removes **paired** `**…**` and `__…__` emphasis, keeping the words. A lone `*` or `_` is never touched (e.g. "SQ \*HARBOR BEAN", "file_name").
  2. Adds thousands commas to amounts ("$2949.03" → "$2,949.03").
- **Stays a prompt rule, measured by EV2:** no hedging before an amount ("about $64.45"), because "about" isn't always a hedge ("you asked about $1,200 rent") and rewriting it in code could break a sentence. The prompt also says "plain text only, no Markdown", and EV2 flags any Markdown left in a reply.
- **Amounts from the user's latest question are allowed by the figure check (option A).** E.g. "Can I afford $300?" may be echoed. Only the latest question's amounts count, and the coach presents them as the user's figure, not as data from their accounts.
- **Evidence:** EV2 three-run report in `docs/evals/coach-2026-11-30.md`; rerun after D-038 (`coach-2026-11-30-d038.md`): 20/20 fully passed, 0 fallbacks, 0 style issues.

---

## D-039 — "By coach" marker, filter and correction from Activity (#22, server #62)

**Status:** Approved (owner, 2026-11-30). Fulfils D-027 change 1 ("the user can always see and override AI decisions"). The Builder found that Activity rows couldn't be tapped, so the override existed only on Review.

- **Filter:** `GET /transactions?source=ai` returns rows Claude categorized that the user hasn't reviewed or corrected; it combines with an account; any other `source` → 422; ownership-matrix row.
- **Chip:** at the end of the account chips, after a small divider, as an on/off filter that combines with any account. Empty state "Nothing categorized by the coach to check"; selected state announced by VoiceOver; ≥ 44 pt.
- **Correction (option A):** tapping a "by coach" row opens a **Change category** sheet (Review card style): merchant, date, amount, "Categorized by your coach"; Review's chips (current marked, 1–2 alternatives, More…). A preview endpoint supplies the current category, alternatives and the count, so nothing changes until Save, and Save stays disabled until the count loads. Before saving: "Also updates N other rows from <merchant>". After saving: an Undo toast (now a shared component), the marker goes and the row leaves the filter. MVP: only "by coach" rows are tappable; correcting any Activity row is M3.
- **Which other rows change:** the merchant's other rows categorized by the coach (including those waiting for review). Never rows the user set, rows set by rules or merchant memory, or rows already in the new category. Undo restores all of them. The same rule now applies to picks on Review.
- **Rejected:** marker and filter only (B), which would leave D-027 unmet; sending the row back to Review (C), which changes it away from where the user tapped.

---

## D-040 — Coach date labels, refusals and hedging (#61)

**Status:** Approved (owner, 2026-11-30). Built in server #61; spec amended (`SPEC_COACH_QA.md` §3, §4, §9). Evals: `docs/evals/coach-2026-12-01.md` and `docs/evals/coach-2026-12-01-projections.md`.

- **Date labels in code:** every date in a tool result carries a Rails-made label ("Nov 15"; "May 20, 2027" when not this year; months "November" / "June 2028"). The coach copies labels exactly and never writes a date itself. EV2 fails any date in a reply that isn't one of that answer's labels (or today's).
- **Declining:** when the coach declines, it mentions no dates or amounts. Result: invented dates in the other-user refusal went from 2 of 3 runs to 0 of 3.
- **Hedging:** C kept: projected figures are described "at your current pace / payment" instead of "about"; hedging went from 4 hedged answers in 3 runs (car-fund 3 of 3, card-payoff 1 of 3) to 0 in 3 runs (21 of 21 fully passed in every run).

---

## D-041 — Land on Home after sign-in; the set-up card (client #53)

**Status:** Approved (owner, 2026-12-01). Built in budget-buddy-native#53. Amends D-023's "After sign-in" line.

- **After sign-in:** every user lands on Home, with or without a plan. The first run no longer starts on Activity: since M2 it starts from the no-plan card (SPEC_ONBOARDING_PLAN §1).
- **No-plan card, on Home and on the Plan tab alike:**
  - **No transactions yet** (no accounts, or accounts added without importing): "Let's get you set up. Add your accounts and transactions, and I'll help you make a plan." Button: "Get started".
  - **Transactions but no plan:** unchanged: "Your transactions are in. Answer a few questions…", button "Make a plan with your coach", "Takes about 3 minutes".
  - Both buttons open onboarding step 1. Code decides which card from the accounts list (any account with transactions); if the accounts can't be loaded, the set-up card shows.

---

## D-042 — Hosting: one EC2 t4g.micro running Docker Compose (Rails + Postgres)

**Status:** Approved (owner, 2026-12-05). Scope: `M3_SCOPE.md` §3.

- One Graviton t4g.micro (1 GiB, 1 GB swap), Rails and Postgres in Compose, about $11.40 a month. Lightsail (no instance role), RDS and Fargate (over budget) and App Runner (closed to new customers) were rejected.
- Accepted trade-off: no point-in-time recovery; recovery point ≤ 24 hours or since the last deploy (D-046). RDS is the L2 path.

---

## D-043 — One CloudFront distribution, same origin, HTTPS end to end

**Status:** Approved (owner, 2026-12-05). Scope: `M3_SCOPE.md` §4. **Amended by D-050:** the public URL is CloudFront's default `https://dxxxx.cloudfront.net` address, not the owner's domain; the domain names the origin only. **D-052** sets that domain and how Caddy gets its certificate.

- ~~Web build from a private S3 bucket (Origin Access Control);~~ moved to M4 by D-053, so in M3 CloudFront fronts the API only. `/api/*` and `/up` to the EC2 origin, uncached, forwarding `Authorization` and query strings. The iPhone app uses the same API URL.
- CloudFront → origin is HTTPS only (Caddy with Let's Encrypt); the security group accepts only CloudFront's prefix list; no SSH port; no CORS origins in production.

---

## D-044 — Deploys with GitHub OIDC and SSM, no keys, no SSH

**Status:** Approved (owner, 2026-12-05). Scope: `M3_SCOPE.md` §4.

- GitHub OIDC with two deploy roles (`bb-server-deploy`, and `bb-web-deploy`, moved to M4 by D-053), each trusted only for its repo's `production` environment; instance role `bb-server-instance` with least privilege.
- Server flow: CI green on `main` → arm64 image → ECR (SHA tags) → SSM runs `deploy.sh`: backup, migrate once, up, `/up` check, roll back on failure. Proof: zero access keys in the credential report.
- **Amended by D-054:** the deploy role runs only the custom SSM document `bb-deploy`, not `AWS-RunShellScript`.

---

## D-045 — Secrets in SSM Parameter Store

**Status:** Approved (owner, 2026-12-05). Scope: `M3_SCOPE.md` §4.

- Standard-tier `SecureString` parameters under `/bb/prod/`, written by the deploy script to a root-only env file (mode 600). Never in the image, the repo, logs or Actions output.

---

## D-046 — Encrypted backups with a restore drill that never leaves AWS

**Status:** Approved (owner, 2026-12-05). Scope: `M3_SCOPE.md` §4.

- Encrypted EBS; `pg_dump -Fc` nightly and before every deploy to a versioned, private bucket with SSE-KMS (customer-managed key), expiring after 30 days. The instance can write backups but not read, decrypt or delete them.
- `bin/restore-drill` runs on the instance into a throwaway container and prints pass/fail only; real data never reaches a laptop. Once in M3, then monthly, logged in `PROGRESS.md`.
- **Amended 2026-12-10 (owner; BK1 (encrypted backups and restore drill), #84): the drill checks against a manifest taken with the dump, not against live production.** Production keeps changing after a backup, so a live comparison would fail for harmless reasons.
  - `bin/backup` exports one Postgres snapshot and uses it for both `pg_dump --snapshot` and a manifest: each table's row count and checksum, with nothing else. The checksum session is fixed (UTC, ISO dates, `extra_float_digits=3`), and the restore uses the same pinned Postgres 17 image, so the text forms match.
  - The manifest is kept on the server (root only) **and uploaded next to the dump** with the same encryption, so a restore onto a new server can be verified too.
  - Retention is up to 37 days, not 30 (found in PRIV1, 2026-12-13): a dump expires after 30 days, but versioning keeps it as an old version for 7 more. The privacy note says 37; the stack stays as it is.
  - The drill reads the presigned link from a hidden prompt and refuses any other bucket. The throwaway container has no network. It prints `PASS`/`FAIL`, the backup's name and table names at most, and always cleans up.

---

## D-047 — Sign-in, demo access and cost guard

**Status:** Approved (owner, 2026-12-05; Q-38). Scope: `M3_SCOPE.md` §4.

- Self sign-up closed in Kinde production; the owner invites the 1–3 real users by hand. One shared demo account, reset nightly; its sign-in details are never committed.
- `demo:reset` touches only `DEMO_USER_ID`, refuses non-demo users, and is tested to leave other users' rows unchanged. Web sign-in (WEB1) moved to M4 (D-053). Cost guard: `AI_GLOBAL_DAILY_TOKEN_CAP` plus an Anthropic monthly spend limit.
- **As built in DS1 (#85; owner, 2026-12-12):**
  - **Global cap: 600,000 tokens a day**, all users together. That's the demo account's 200,000 plus two real users at their own 200,000 each. At Haiku 5.5 list prices ($0.10/MTok input, $0.50/MTok output) the worst case is about $0.30 a day. Raise it if real users hit it.
  - **Demo safety:** the reset and seed run only for the user named by `DEMO_USER_ID` **and** marked as the demo account; `USER_EMAIL` is refused in production. The nightly reset runs at 4:00 AM New York time under the deploy lock.
  - **Hosts:** production accepts only the origin name. CloudFront doesn't forward the visitor's `Host` (D-043's origin request policy), so Rails never sees the CloudFront address. Only `/up` is exempt.
  - **Found:** the production Compose file wasn't passing optional settings to the app, including the per-user AI cap. It now passes both caps and `DEMO_USER_ID`.

---

## D-048 — Production is an L1 private beta; the demo account runs alongside

**Status:** Approved (owner, 2026-12-05; Q-43). Scope: `M3_SCOPE.md` §4. **Supersedes D-029 for production only;** development, CI, evals and screenshots stay at D-029 (synthetic data only).

- Production holds real data for the owner and up to 3 invited users, so the L1 must-haves apply: HTTPS end to end, encryption at rest, automated backups with a tested restore, secrets management, privacy basics, data export and delete.
- Production data is never copied to development and never appears in issues, PRs, logs or reports.
- Accepted deviations with substitutes: no staging (CI prod-image smoke test, pre-deploy backup, automatic rollback); no third-party error tracker (rotated Docker logs via Session Manager); no point-in-time recovery (recovery point ≤ 24 hours).

---

## D-049 — The owner operates AWS and Docker; the Builder writes and explains

**Status:** Approved (owner, 2026-12-05; Q-45: yes). Scope: `M3_SCOPE.md` §4.

- The Builder writes and explains the Compose files, Dockerfile, CloudFormation, workflows and scripts, and makes no AWS calls. The owner runs every AWS-changing step and the Docker manual tests herself.
- No Agent Toolkit for AWS in M3. Every DK/INF/DEP/BK PR adds a section to `docs/INFRA_STUDY_NOTES.md` (concept, how we use it, trade-off and alternative, commands run, 5 interview questions with model answers); the understanding check asks the owner to explain the concept back.

---

## D-050 — Stay on the new AWS experience; serve the app on CloudFront's own HTTPS address

**Status:** Approved (owner, 2026-12-05; Q-46: yes). Scope: `M3_SCOPE.md` §4. Amends D-043's public URL.

- The project is limited to us-east-2, so a custom-domain certificate (us-east-1) isn't available without activating advanced features, which would remove the spend limit. Decision: keep the new experience; the public URL is `https://dxxxx.cloudfront.net` for the iPhone app and the web demo.
- The owner's domain names the origin (`origin.<domain>`, Caddy with Let's Encrypt), so CloudFront → server stays HTTPS. ~~INF1 tries the us-east-1 certificate once; `app.<domain>` is added only if allowed.~~ Dropped by D-052 (2026-12-08).

---

## D-051 — Verifying requests come from our CloudFront

**Status:** Approved (owner, 2026-12-08). Built in DK2 (production image, server #80). Adds to D-043 (one CloudFront distribution) and D-045 (secrets in Parameter Store).

- **Why:** behind CloudFront the server doesn't see visitors' addresses, so the per-IP rate limit would be shared. CloudFront's address ranges cover every AWS customer's distributions, so an address can't prove a request came through ours.
- **Decision:** our distribution adds a secret header, `X-Origin-Verify`, to every origin request (CloudFront overwrites a visitor's own copy). Only with a valid secret does the server trust `CloudFront-Viewer-Address` as the visitor's address. `X-Forwarded-For` is never used.
- **No valid secret → 403.** The one exception is `GET /up` from inside the app's own container (health check, deploy script). The external uptime monitor uses the CloudFront address.
- **Rotation without downtime:** two values are accepted, `ORIGIN_VERIFY_SECRET` (current) and `ORIGIN_VERIFY_SECRET_PREVIOUS`. Steps, for `DEPLOYMENT.md` (OPS1):
  1. Generate a new value (`openssl rand -hex 32`).
  2. On the server, set previous = the old value and current = the new one; restart. Both now work.
  3. Change the header in CloudFront to the new value and wait until the distribution shows "Deployed".
  4. Check `/up` and a signed-in request through CloudFront.
  5. Clear the previous value and restart. The old secret now gets 403.
- **Never in logs:** the app removes the header before anything else runs and keeps only digests. Caddy's access and error logs drop all request headers and query strings. `bin/smoke-production-image` checks the real logs in CI.
- **If the address can't be read:** the request is served, those visitors share one rate limit, and a warning without the value is logged. AWS documents no IPv6 example, so OPS1 checks a real IPv6 request.
- **Rejected:** trusting CloudFront's published ranges (the list goes out of date, and it isn't specific to us).

---

## D-052 — Domain at Cloudflare; Caddy's certificate through DNS

**Status:** Approved (owner, 2026-12-08). Amends D-050 (CloudFront's default address; domain for the origin) and completes D-043 (HTTPS end to end). Built in INF1 and DEP1.

- **Why:** the domain couldn't be registered through Route 53 (refused twice), so the owner registered `siobhan-ebert.dev` at Cloudflare. DK2 also found that Let's Encrypt's usual checks must reach the server from the internet, which the CloudFront-only firewall (D-043) blocks.
- **Origin address:** the server gets an Elastic IP. The owner adds one A record by hand, `origin.budgetbuddy` → that IP (`origin.budgetbuddy.siobhan-ebert.dev`), **DNS only (grey cloud)**, so traffic doesn't pass through Cloudflare's proxy.
- **Certificate:** Caddy proves control of the name through DNS: it adds a temporary TXT record at Cloudflare, which Let's Encrypt reads. No inbound port opens. This needs a custom Caddy build with `caddy-dns/cloudflare`.
- **Token:** created by the owner during INF1, once the Elastic IP exists. Two permissions, **Zone → Zone → Read** (find the zone) and **Zone → DNS → Edit** (add the temporary record), both for `siobhan-ebert.dev` only, with client IP filtering limited to the Elastic IP. Stored as `/bb/prod/CLOUDFLARE_DNS_API_TOKEN` (D-045). No new AWS permission.
  - The token can change any DNS record in the zone, not only the origin's; the IP limit is the safeguard. Caddy must reach Cloudflare from the Elastic IP, so the server's outgoing traffic stays IPv4.
- **INF1 drops:** the Route 53 records and hosted zone, and the us-east-1 certificate attempt. **INF1 settles:** where the custom Caddy image is stored (D-044 planned one ECR repository, for the app).
- **Cost:** about $0.50 a month less (no hosted zone).
- **Rejected:** opening port 80 to everyone for Let's Encrypt's check.

---

## D-053 — Web demo deferred to M4

**Status:** Approved (owner, 2026-12-08). From WEB0 (Expo web spike, budget-buddy-native#62); applies step 2 of the cut order in `M3_SCOPE.md` §7. Amends D-043, D-044 and D-047.

- **Decision:** no browser demo in M3. Reviewers get the recorded walkthrough plus TestFlight with the demo account.
- **What WEB0 found:** the screens work in a browser, but sign-in doesn't. WEB1 (web sign-in) is estimated at 8–11 hours against a limit of about a day, with WEB2 (hosting the web build) on top. Report: `docs/reports/WEB0-2026-12-08.md` in budget-buddy-native.
- **Moved to M4:** WEB1, WEB2 and the Kinde SDK 2.x upgrade (budget-buddy-native#26). The current SDK works on iPhone, so IOS1 (iPhone production build) doesn't need the upgrade.
- **INF1 (infrastructure as code) drops** the web bucket, the `bb-web-deploy` role and the default static-files behaviour. CloudFront stays, for the API only.
- **Reviewers outside the team** need TestFlight's external testing, which goes through Apple's beta review first. That's part of IOS1.
- **Exit criteria:** 1 becomes recording plus TestFlight. 3 covers the server repo only, because the client no longer deploys to AWS in M3.
- **D-016 (skills to showcase):** S3 is still shown through the encrypted backups; the clickable web demo waits for M4.

---

## D-054 — Custom SSM deploy document

**Status:** Approved (owner, 2026-12-09). Amends D-044 (deploys with GitHub OIDC and SSM). Built in INF1 (infrastructure as code, server #82) and DEP1 (server deploy pipeline, #83).

- **Why:** INF1's first draft let the deploy role send `AWS-RunShellScript`, which runs any command as root on the server. A bad or hijacked workflow on `main` could then do anything there.
- **Decision:** the deploy role (`bb-server-deploy`) can send only one SSM document, `bb-deploy`, and only to the one server.
  - **One parameter:** `sha`, which must match exactly 40 lowercase hex characters (`^[0-9a-f]{40}$`), so no spaces, `;` or `$(…)` can reach the shell.
  - **What it runs:** the `deploy.sh` copied out of the image `bb-app:<sha>`, so each deploy runs the script reviewed and merged with that commit.
- **Built in INF1:** the document, the parameter pattern and the role's permission.
- **Built in DEP1 (#83):** the extraction. `deploy/deploy.sh`, `bin/backup` and `compose.production.yaml` are inside `bb-app:<sha>`. The document writes `/opt/bb/infra.env` (image repositories, backup bucket and key, from the stack; nothing secret), pulls `bb-app:<sha>`, copies the three files to `/opt/bb/releases/<sha>/` and runs that `deploy.sh`. `UpdateMethod: NewVersion` keeps the document's name. `bin/test-deploy` runs the document's own script against a local registry in CI.
- **Checks:** `infra/check_template.py` fails CI if the role can send any other document (including `AWS-RunShellScript`), if the pattern is loosened, if the SHA is used more than once or unquoted, or if the document stops ending with the copied `deploy.sh` or gains downloads, secret reads or tracing.
- **Trade-off:** changing what a deploy does means changing `deploy.sh` (and, rarely, the document) through a reviewed PR, not only the workflow file.
- **Rejected:** `AWS-RunShellScript` with the command built in the workflow (any shell command as root).

---

## D-055 — Separate Kinde development environment

**Status:** Approved (owner, 2026-12-11, handoff #11). Built in KINDE-ENV (separate Kinde development environment, server #96). Proven 2026-12-12.

- **Why:** Kinde had one environment, used by both development and production. The production server trusted the same issuer and audience as the Mac, so any development or simulator account could have signed in to production. Sign-up rules also apply to a whole environment, so closing sign-up in production closed it in development too.
- **Decision:** development has its own Kinde environment, with its own domain (issuer), app, users and API audience, `https://api-dev.budgetbuddy.app`. Production's issuer and audience don't change.
  - **Where values live:** Development's only in `bb-server/.env` and `bb-client/.env` on the Mac; production's only in Parameter Store (server) and the iPhone production build (IOS1).
  - **Who is where:** the simulator test user (D-037) exists only in Development. Production holds only real users and, from DS1 (demo and cost safety), the demo account.
- **Proof (owner, 2026-12-12, `bin/rails kinde:env_proof`):** one Development sign-in (the simulator test user). The development server's own check accepted the token (issuer, audience and signature), and production answered the same token with the API's own 401. `PASS`. The token was never printed or saved.
- **Trade-off:** two sets of Kinde settings to keep alike by hand, because Kinde copies nothing between environments. The free plan allows one non-production environment, so there's no room for a third.
- **Rejected:** a second API audience inside the one environment (accounts and sign-up rules would still be shared).

---

## D-056 — Importing without hand-made CSVs: live sync plus raw exports

**Status:** Approved for direction (owner, 2026-12-10). The sync provider is chosen after the M4 spike (SYNC0). **Amends C-1** (CSV import only, no live bank link) and the M4 plan in `M3_SCOPE.md` §7 (IMP2). M3 scope is unchanged. Issues: SYNC0 #99 · SYNC1 #100 · IMP2 #89, renamed "IMP2 (bank file import: OFX first, CSV fallback)".

- **Why:** the generic CSV (`date`, `description`, `amount`) means renaming columns and fixing signs by hand for every export. For daily use on a phone, that makes the app too tedious.
- **Rule:** a user never builds or edits a CSV. Every path below feeds the existing import pipeline (validation, duplicate detection, transfer matching, categorization), so that stays the one place that saves rows.
- **M4 order:**
  1. **SYNC0 (live sync spike, about half a day), #99:** the owner connects her own accounts through the **Plaid Trial** (free, up to 10 Items, US) and **SimpleFIN Bridge** ($15/year per user, read-only, no developer key). Record which of her banks and Venmo each covers, how far back history goes, and the setup steps for a tester. The owner picks one: that becomes D-057. Coverage is checked without fetching transactions (Plaid's institution search and sign-in screen, SimpleFIN's website); a history-depth check prints counts and earliest/latest dates only. Real fetching starts in SYNC1, on production (D-048).
  2. **SYNC1 (live sync), #100:** connect an account once; new transactions arrive on their own (a manual "Refresh" first; scheduled syncing after). Per-user access tokens are encrypted in the database (Rails encrypted attributes) and never logged. PRIV1's note lists the provider.
  3. **IMP1 (Venmo CSV import):** reads Venmo's own statement CSV **as downloaded**, unchanged, picked up from the iPhone Share menu or Files. Needed whatever SYNC0 finds, in case the chosen provider doesn't cover Venmo.
  4. **Bank file fallback (IMP2, #89):** OFX/QFX ("Quicken") downloads, one standard parser, for any bank the chosen provider misses. This replaces IMP2's bank-by-bank CSV profiles as the default file path; a CSV profile is added only for a bank with no OFX.
- **Rejected for now: screenshots to transactions.** On-device text recognition (no Claude) can read a screenshot, but Venmo's feed shows relative dates ("2d") and cut-off notes, and overlapping screenshots produce duplicates that can't be matched safely. Venmo's own CSV holds exact dates, amounts and IDs. Revisit only if a source has no export and no sync.
- **Q-44** becomes: which banks and card issuers SYNC0 must cover.

---

## D-058 — Demo account sign-in: password alongside email code

**Status:** Approved (owner, 2026-12-12). Built in DS1 (demo and cost safety, #85). Completes D-047's shared demo account. (D-057 stays reserved for the sync provider.)

- **Why:** Kinde sign-in was email code only. A shared demo account can't hand codes to reviewers, and Apple's beta review needs working sign-in details. Kinde has no fixed test codes.
- **Decision:** select Kinde's free **Password** method, in both environments (D-055 keeps settings alike). Kinde allows one email method, so Password replaces Email code; users without a password still get a code.
  - **Demo user:** `demo@siobhan-ebert.dev`, forwarded to the owner by Cloudflare Email Routing, so reviewers never see a personal address. The owner sets a temporary password, signs in once, and changes it to a long random one, so reviewers never hit the forced change.
  - **The password** is given only on request and in App Store Connect's review notes, never committed (D-047). Change it after each review.
- **Proven in Development (owner, 2026-12-12):** a user without a password still gets a code, so real users see no change. A user with a password gets the password screen, with "Sign in with a code" still offered.
- **Risks accepted:** 5 wrong passwords lock the demo for 5 minutes. The account holds synthetic data only, is reset nightly, and is limited by the global AI cap.
- **Rejected:** a separate password-only Kinde app (a TestFlight build carries one client ID); the owner forwarding codes (reviewers can't wait).

---

## D-059 — iPhone production build: EAS, values outside the repo, two TestFlight groups

**Status:** Approved (owner, 2026-12-13). Built in IOS1 (iPhone production build, native#63); closed 2026-12-15. (D-057 stays reserved for the sync provider.)

- **Build route:** EAS Build on the free plan. `eas.json` defines a `production` profile that can't pick up a development `.env`. Rejected: local Xcode archives (manual, and easy to build with development values).
- **Production values:** stored as EAS environment variables in Expo's "production" environment, not in the public repo. They aren't secret (anyone can read them from the app), but keeping them out of the repo follows KINDE-ENV's rule (D-055). `.env.example` lists every variable name, without values.
- **App identity:** `APP_VARIANT=production` selects the bundle ID `dev.siobhan-ebert.budgetbuddy`; development builds keep `app.budgetbuddy.mvp.dev`. App Store Connect record: "Budget Buddy: Finance Coach" (Apple ID 6846069817). EAS raises the build number by one for every build. The app declares no non-exempt encryption.
- **Testers:** the owner is the only internal tester. Everyone else is in external groups: "Testers" for real users and "Reviewers" for reviewers. No tester becomes an App Store Connect user.
- **Result:** Apple's beta review approved external testing about 18 hours after submission (2026-12-14). The owner and one external tester signed in on real iPhones against production.

---

## Open questions register

| #    | Question                                                              | Phase | Status                                                                                          |
| ---- | --------------------------------------------------------------------- | ----- | ----------------------------------------------------------------------------------------------- |
| Q-08 | Insights: deterministic rules + AI wording, or LLM-selected?          | 8     | Open (v1)                                                                                       |
| Q-17 | Re-import cadence and nudges                                          | 4     | Open (v1)                                                                                       |
| Q-34 | Screen-by-screen journey and layouts for each tab                     | 4/6   | Resolved for the MVP: all four tabs, Welcome and onboarding designed; specs approved            |
| Q-36 | UP1 Expo upgrade: do it in M1 before the new screens, or defer to v1? | 7     | **Resolved 2026-11-25:** SDK 54 in M1 (`7cc9083`); SDK 54 → 58 + Xcode 26.4 and Kinde 2.x in v1 |
| Q-44 | Which banks and card issuers do the owner and testers use? | M4 | Open: since D-056, the list SYNC0 (live sync spike) must cover; header rows needed only for a bank with no sync and no OFX |

Resolved: Q-01–Q-07, Q-09–Q-16, Q-18–Q-33, Q-35 (auth status reported), Q-36, Q-37–Q-43 and Q-45–Q-46 (M3 deploy, answered 2026-12-05 in `M3_SCOPE.md` §12).
