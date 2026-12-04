# Gifto — Executive Summary (Reassessment 2026-11-28)

- **Audit date:** 2026-11-28
- **Worktree:** `~/workspace/gifto-reassessment-2026-11-28`, branch `audit/reassessment-2026-11-28`, HEAD `d50b5c0` (`origin/staging`; tree-identical to `origin/fix/delivery-coverage-gate @ 1b813d4`)
- **Baseline:** 2026-11-24 master audit — NOT READY public 75/100, CONDITIONALLY READY closed pilot subject to 6 conditions.
- **Method:** READ-ONLY. Eight specialist passes plus coordinator verification; all local gates re-run at HEAD; hosted state verified read-only via the Supabase helper. No code was changed, nothing was pushed, merged, deployed, or written to hosted data. No live-site browser test was run.

> **Reconciliation (2026-12-04):** staging is now a separate environment
> (`gsrrvxgyvfoathchcolc.supabase.co` + Vercel `gifto-staging`; anonymous requests
> return 302 to Vercel SSO). The staging statements in §1 and §3 describe the
> 2026-11-28 audit state and are superseded by `STAGING_SETUP_REPORT.md`. The
> seven deliverables are in `docs/muse/`, not `docs/reassessment/`. Migrations
> 72/73 are still unapplied on production unless separately verified.

## 1. Overall health

**The codebase is healthier than it was on 2026-11-24. The hosted state is not — one containment control is off, one dataset is wiped, and the headline fixes are not yet applied on hosted. The verdict does not change.**

What is genuinely better:

- The checkout-refusal bug that blocked the pilot's core flow is **fixed in code** (migration 73 + TS mirror + checkout gate removal, `72e7629`).
- The `dc5a59e` degradation is **reverted for its two named surfaces** in `4081ec8`, and the genuine vendor reviews page it added is retained.
- Vendor invitations, vendor PII masking, and order emails are **implemented**.
- **All local gates pass at HEAD:** lint, typecheck, Vitest **767/767** (81 files, up from 697/697), build **55/55** pages, check:i18n **788 calls / 648 keys**, node:test **13/13**, RLS **19/19** on disposable Postgres.
- **Zero schema drift** on hosted vs migrations 1–71 (40 tables, 403 columns, 136 indexes, 49 triggers, 120 policies, RLS on all 40 tables — identical to the master audit).
- Four master-audit flags are now **verified resolved in code**: C-10 (review purchase-eligibility), V-05 (last-owner guard), A-13/B-01 (rate-change prospectivity), B-10 (cancel stock-restore); F-04 is resolved as documented owner policy.
- CI is green on the staging tip and on both Vercel analytics branches.

What is worse or still open:

- **Hosted demo containment is OFF.** `demo_orders_allowed` flipped to `true` on 2026-11-24 22:03:43 UTC, out of band, with no writer in the repo and no recorded decision. Seven demo-vendor orders followed.
- **Vendor coverage data on hosted is wiped to `{}`.** The 2026-11-25 live test order went through because of this wipe, not because migration 73 was applied. The per-vendor coverage data is gone.
- **Migrations 72 and 73 are NOT applied on hosted** (ledger 71/71). The code fixes above are not live.
- **Admin sign-in on the live site is still broken** and the admin console is entirely untested on live; test order #2f70eecb is still uncancelled.
- **D-11 is still undecided**; the two LEGACY-proof paid settlements (EGP 7,852.60) stand unchanged; C1 and its rollback remain dead.
- **Staging was still a branch, not an environment at audit time** (empty commit `d50b5c0`; no staging Supabase project, Vercel environment, or URL verifiable). Superseded 2026-12-04 — see the reconciliation note and `STAGING_SETUP_REPORT.md`.
- **Monitoring is still not live; no backup drill has ever run; hosted backup/PITR still UNVERIFIED; branch protection still Unknown (401); no version marker** — the deployed commit is unverifiable.
- **New findings:** order emails bypass all PII masking (N-1, P2); the DB does not enforce invite-before-membership against the vendor owner (N-2, P2); R-01's physical-return leg is still blocked (money leg fixed).
- **The integration line (63 commits) still has no PR**, and still contains the poison commits `a876e85` + `dc5a59e` in history. The two Vercel analytics branches are exact duplicates with two open PRs (#2, #3).
- **Documentation is the weakest area:** 72 files, only 17 current, 19 stale, 36 superseded/historical; the feature matrix in the worktree is byte-identical to the master-audit copy; `HOSTED_STATE.md` contradicts itself and still claims `demo_orders_allowed=false`.

## 2. Launch readiness

### Public launch: NOT READY — 75/100 (unchanged)

The score is held, not raised: the real code gains are offset by the new hosted-state regressions (demo containment off, coverage data wiped), the new P2 findings (N-1, N-2), and the fact that the headline fixes (migrations 72/73) are not yet applied on hosted. The score is a judgement against the master audit's scale, not a measurement. Nothing in this reassessment moves the public-launch verdict.

### Closed pilot: CONDITIONALLY READY — conditions not yet met

| # | Pilot condition (from `LAUNCH_READINESS.md` §1) | Status |
|---|---|---|
| 1 | Revert `dc5a59e` + extract vendor reviews + re-run gates | **CLOSED** (with caveat — admin orders/refunds list-surface claim not line-verified) |
| 2 | Decide D-11 | **OPEN** |
| 3 | Brevo SMTP live + real send verified | **PARTIAL** — closed locally; Vercel env still open |
| 4 | Monitoring live | **OPEN** |
| 5 | PR-merge the 60-commit line (merge commit, no squash) after 1–2, CI green | **OPEN** — line is now 63 commits, still no PR |
| 6 | P1 security fixes or written accepted risk | **PARTIAL** — P1-3 fixed in-app (bypassed by email), P1-1/P1-4 partial, P1-2 open |

Net: 1 closed, 2 partial, 3 open. The pilot is not yet cleared on its own terms. In addition, two new hosted-state items must be resolved before any pilot (demo containment intent, coverage-data intent), and admin access must be restored before the admin console can be tested at all.

### Private demo readiness

The storefront and vendor dashboard were tested live on 2026-11-25 (storefront ratings 5–9, vendor 4–9) and the code paths work end to end — a real order was placed. A private demo to a friendly audience is feasible **as a demo**, with the caveats that: admin access is currently broken (no admin console in the demo); the deployed build is unverified (the demo may not include the latest fixes); demo containment is off on hosted (demo orders are currently allowed — confirm this is intended); and the known live bugs (logistics nav, buyer-email leak, blank first renders, filename alt text, misleading overview money labels) will be visible. Do not present the demo as a pilot.

## 3. Top critical blockers

1. **D-11 undecided** — the two LEGACY-proof paid settlements (EGP 7,852.60) cannot be corrected until the owner chooses: forward correction, explicit acceptance with a flag, or backup/PITR restore. Blocks the PR-merge and any claim that the financial record is clean.
2. **Demo containment off + coverage data wiped on hosted** — two hosted-state changes with no recorded decision and no writer in the repo. Until the owner confirms intent, the hosted record cannot be trusted to reflect intent.
3. **Admin lockout** — `admin@gifto.example` cannot sign in on the live site; the admin console is entirely untested; test order #2f70eecb is uncancelled. Reliable fix is a Supabase-dashboard password reset (the reset email will not arrive — no SMTP in Vercel).
4. **R-01 physical-return leg still blocked** — a delivered, paid suborder can never reach `returned`; restock-after-inspection is unreachable for paid returns. Money leg fixed (migration 43 clawback); the status-transition fix must coordinate with the clawback to avoid double recovery.
5. **P1-2 signed-in checkout fail-open + N-1 order-email PII bypass + N-2 invite DB enforcement** — three security items, one unchanged since the master audit (P1-2), two new. N-1 partly undoes the P1-3 masking fix.
6. **Staging was not an environment at audit time and migrations 72/73 are not on hosted** — there was no safe path to apply the headline fixes to production. Staging has since been established (2026-12-04 reconciliation); applying 72/73 on staging remains the next step.
7. **No monitoring, no backup drill, no branch protection confirmation, no version marker** — the project still cannot see itself fail, cannot prove it can restore, cannot prove `main` is protected, and cannot say what is deployed.

## 4. Recommended immediate next action

**One owner session to settle the decisions only the owner can make, in this order:**

1. **D-11** — choose (A) forward correction, (B) explicit acceptance with a flag, or (C) backup/PITR restore; record it in `docs/DECISIONS.md`.
2. **Demo containment** — was flipping `demo_orders_allowed` to `true` intended? Restore `false` or record the decision.
3. **Coverage wipe** — was wiping all vendors' `delivery_coverage` to `{}` intended? Restore the data or record that coverage stays informational.
4. **Admin password** — reset it in the Supabase dashboard, re-save it in the vault, sign in, cancel test order #2f70eecb.

Then, in sequence: make staging real (P1-1) → apply migrations 72/73 on staging and verify → fix the P0 code items (R-01, P1-2, N-1, N-2) → set Brevo env in Vercel → live retest (storefront + vendor + admin) → PR-merge the integration line → monitoring/backup/branch-protection. The full sequenced plan is in `MASTER_EXECUTION_ROADMAP.md` §5. **Nothing in the roadmap is implemented here — it awaits owner approval.**

## 5. The seven deliverables (this branch)

All in `docs/muse/` on branch `audit/reassessment-2026-11-28`, HEAD `d50b5c0`:

1. `CURRENT_STATE_AUDIT.md` — implementation status, workflow classifications, seven-bug verdicts, hosted state, pilot-condition status.
2. `SECURITY_REASSESSMENT.md` — previous findings with current status, new findings N-1–N-7, R-01–R-12 status.
3. `INFRASTRUCTURE_REASSESSMENT.md` — branch/deployment architecture, staging, CI, monitoring, backup.
4. `QA_COVERAGE_AUDIT.md` — gates re-run, test inventory, critical-journey gaps.
5. `BUSINESS_LOGIC_AUDIT.md` — pricing, orders, delivery, settlements; decisions still required.
6. `MASTER_EXECUTION_ROADMAP.md` — sequenced work, P0/P1/P2/P3, acceptance criteria.
7. `EXECUTIVE_SUMMARY.md` — this document.

## 6. What could NOT be verified

- Deployed commit / Vercel env (no Vercel access, no version marker) — affects the blank-render, logo, and badge findings, which may be deploy lag.
- Hosted application/behaviour of migrations 72/73 and of the new code paths; hosted RLS enforcement; Supabase Auth dashboard settings; live email behaviour.
- `codex/logistics-wip @ b71aa11` contents and other agents' uncommitted WIP on the owner's machine (local-only, unverifiable).
- Who flipped `demo_orders_allowed` / wiped the coverage data, and why; whether the 7 post-flip demo orders were live checkouts vs seeds.
- Playwright execution (not run here; only evidence is the owner's 2026-11-23 8/8 machine run); live behaviour generally (no live-site test in this reassessment).
- Performance (no measurements exist), Arabic translation quality / RTL rendering, accessibility (no browser/a11y pass), RLS count-vs-list scoping on the Reviews page, the exact R-01 user-visible failure (needs a disposable-DB test).
- Whether vendors actually remit COD cash on Sundays (no ledger exists to check against).
