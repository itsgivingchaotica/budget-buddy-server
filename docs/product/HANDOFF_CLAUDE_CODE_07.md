# Handoff to Claude Code #07 — Automated phone tests with a visual walkthrough (QA1)

**From:** Claude Project
**Date:** 2026-11-29
**Status:** APPROVED by the product owner (2026-11-29), including the three §6 recommendations (D-037). Send it after the AS1/AS2 commit and before C4 (coach chat screen, client #21), so C4 is the first PR tested this way.

## Before you start (product owner)

1. Approve this handoff (or change the open choices in §6).
2. Create a **Kinde test user** for the simulator (demo data only). **Done (2026-11-29).** Its email lives only in `bb-client/.env.local` as `E2E_USER_EMAIL` (gitignored). The app's Kinde sign-in is **email code only**, so no password is stored anywhere.
3. Paste the prompt below into Claude Code.

## Goal

On every client PR, Claude Code drives the app on the iOS Simulator, records the flow and writes a **walkthrough report** that you can step through visually: what was tapped, what appeared, and what happened in the backend. You review the report instead of doing the phone test yourself, and you do a real-phone pass only at milestone close or when the report flags something the simulator can't show.

---

## Prompt for Claude Code

> **Context.** I want you to run the client phone tests yourself and give me a visual walkthrough to review. Task **QA1 (automated simulator tests and walkthrough reports)**, one `chore/` PR in `bb-client`. Ground rules as always: no commits or pushes without my OK; demo data only in every screenshot and video; never print or commit the test user's credentials.
>
> ### 1. Tooling (propose before installing)
>
> - **Maestro** (free, open-source CLI; YAML flows; not an app dependency) for driving the iOS Simulator. Flows live in `bb-client/.maestro/`. Tell me what it needs installed (it needs Java) and confirm it works with our Expo SDK 54 dev build before writing flows.
> - **`xcrun simctl io booted recordVideo`** (or `maestro record`) for MP4; compress with ffmpeg (H.264, `-preset veryfast`) to keep each video under ~10 MB.
> - Add `testID`s / accessibility labels only where a flow can't find an element by its visible text. Each one also helps VoiceOver.
>
> ### 2. Login
>
> Our Kinde sign-in is **email code only**, so a flow can't sign in by itself. Don't automate it, and never read my email. Instead: I sign in once on the simulator as the test user, the session persists, and every flow starts from the signed-in state. That means no `clearState`, no app reinstall and no simulator erase. Point `demo:reset` at this user's account. Before each run, check the app is signed in. If the session has expired, stop and ask me to sign in again; don't report failures. The `first-run` flow therefore starts after sign-in. **No auth bypass or test-only login route in the app.**
>
> ### 3. Flows (one file per area, run on demo data after `demo:reset`)
>
> `first-run` (welcome → sign in → accounts and import → onboarding → plan approval → Home), `home`, `activity-review`, `plan`, and `coach` (added with C4). Each flow takes a screenshot at every meaningful step with a numbered name (`03-plan-draft.png`).
>
> ### 4. Walkthrough report (what I review)
>
> Output goes to `bb-client/test-runs/<YYYY-MM-DD>-<task-id>/` (**gitignored**): screenshots, the MP4, and a single **`REPORT.html`** that I open in a browser. It contains:
>
> 1. **Summary:** task, branch, commit, simulator and iOS version, demo-reset time, pass/fail per flow.
> 2. **The video** at the top, embedded.
> 3. **One card per step:** step number · what the test did ("Tapped _Approve plan_") · the screenshot · **what to notice** ("Left to spend now shows $63, rounded down") · **under the hood** (endpoint called → Rails service → where the figure comes from, e.g. `GET /outlook/week` → `WeeklyOutlook` → AN1) · pass/fail against the spec section it checks.
> 4. **Flow map:** the screens in order with arrows, so I see the journey at a glance.
> 5. **Try it yourself (optional):** the same steps as a short checklist I can repeat on my real phone.
> 6. **Simulator limits:** anything the run couldn't check (real keyboard feel, Face ID, push, performance, camera/file picker quirks), flagged as "needs a real-phone check".
>
> ### 5. In the PR
>
> - Commit **2–4 key screenshots** per client PR to `bb-client/screens/<task-id>/` and use them in the PR template's Before/After table. Videos and full runs stay local.
> - Every client task issue's owner-only "phone test" box becomes two boxes: **"Simulator run passed (Builder, report path)"**, which you tick with proof, and **"Walkthrough reviewed (owner)"**, which I tick after reading the report. Update the task template and the open client issues (#21 C4 first).
> - Your report to me ends with the report's path and the 3 steps I should look at most closely.
>
> ### 6. Deliverables for QA1
>
> Maestro set up; `home` and `plan` flows working end to end on demo data; one sample `REPORT.html`; a `.maestro/README.md` with the run command (`bin/e2e <flow>` or similar). The other flows come with their next client PRs.

---

## Owner choices (Approved, 2026-11-29)

1. **Real-phone tests:** only at milestone close (Q1 end-to-end run) and when a report flags a simulator limit. _Recommend: yes._
2. **Videos:** local only, gitignored. _Recommend: yes._ To show one in a PR, drag it into the PR comment yourself (GitHub hosts it).
3. **Which simulator:** one iPhone size (e.g. iPhone 16) for every run; add a small-screen run (iPhone SE) at milestone close for layout checks. _Recommend: yes._

## Acceptance

- [ ] `bin/e2e home` and `bin/e2e plan` pass twice in a row from `demo:reset` (not flaky)
- [ ] `REPORT.html` opens locally with the video, step cards, "under the hood" lines and flow map
- [ ] No credentials in the repo, logs or report; demo data only in screenshots
- [ ] Task template and #21 updated with the two new boxes
- [ ] No auth bypass added to the app
