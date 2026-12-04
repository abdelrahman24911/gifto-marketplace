# Gifto — QA Coverage Audit (2026-11-28)

- **Audit date:** 2026-11-28
- **Worktree:** `~/workspace/gifto-reassessment-2026-11-28`, branch `audit/reassessment-2026-11-28`, HEAD `d50b5c0` (`origin/staging`)
- **Baseline:** 2026-11-24 master audit, `TESTING_AND_QUALITY.md` — Vitest 697/697 (78 files), RLS 18/18, build 53/53, i18n 788 calls / 648 keys.
- **Method:** READ-ONLY. All gates re-run at HEAD on disposable resources (local Postgres 16.15 for RLS; fresh disposable DBs for the migration chain). Playwright was NOT executed (per task rules — Chromium download failed before; do not retry without owner approval). No live-site test was run.

## 0. Headline

**Every gate that can run locally passes at HEAD, and the suite grew — but the money-path journeys still have no end-to-end coverage, and the gates that would catch that (Playwright lanes) still do not run in CI.** Vitest is up 697 → **767/767** (81 files), RLS 18 → **19/19**, build 53 → **55/55** pages. The new coverage is concentrated in the delivery-coverage fix (+52 tests) and order emails (+3). The checkout server action, vendor confirm/ship, admin cancel, invitation accept, and password reset have no meaningful end-to-end test. A gate-evidence gap was also found: no test evidence was ever recorded for commits `72e7629` or `45b2849` before this reassessment.

## 1. Gates re-run at HEAD `d50b5c0` — all pass

| Gate | Result | Baseline | Notes |
|---|---|---|---|
| `npm ci` | PASS (~41s) | — | |
| Lint | PASS (39s, no warnings/errors) | pass | |
| Typecheck | PASS (28s) | pass | But see §4: tests and the Playwright harness escape typecheck/lint |
| Vitest | **767/767, 81 files** (21s) | 697/697, 78 files | +70 tests, +3 files |
| Production build | PASS, **55/55** static pages (~91s) | 53/53 | +2 pages from `4081ec8` |
| check:i18n | PASS — **788 calls / 648 shared keys** | identical | en/ar identical |
| node:test | **13/13** | 13 | |
| RLS suites | **19/19** on disposable local Postgres 16.15 (~99s) | 18/18 | New `rls_vendor_invitations_test.sql` (50 TEST markers) |
| Concurrency FIN-001 (settlement atomicity) | PASS | pass | |
| H-01 (parent status) | PASS | pass | |
| C1 rehearsal | ALL CHECKS PASSED (46 checks) | — | Disposable DB only; stale in range (migrations 36–67); **moot on hosted** (C1 dead) |
| Migration chain 1–73 | Applies cleanly from scratch, 19× (once per RLS suite) | 1–71 | |

Git status clean at end; disposable DBs dropped; PG cluster stopped.

### Delta attribution (verified independently in a temp worktree at `4081ec8`)

- 712/712 confirmed at `4081ec8`; 712 → 767 = **+55** = vendor-settings +52 (27→79, `it.each` over all governorates — the delivery-coverage fix) + mail +3 (45→48, order emails).
- The invitations actions file is new with **4 tests** — the analysis doc's "10 new action tests" claim (`docs/analysis/GIFTO_13_DOCS_ANALYSIS_AND_PLAN.md:48`) is wrong.
- Build 53→55 pages (+2 from `4081ec8`: `/[locale]/account/invitations` + accept-invite route).
- RLS 18→19 suites; delivery-coverage RLS test rewritten 40→26 TEST markers.

### Gate-evidence gap

`docs/MUSE_TEST_RESULTS.md` has **zero mentions** of `4081ec8` / `72e7629` / `45b2849` / `d50b5c0`; last entry is `ec7d3bf` (2026-11-23). Gate evidence for `4081ec8` exists only in `docs/analysis/GIFTO_13_DOCS_ANALYSIS_AND_PLAN.md:49` (712/712). **No gate evidence was recorded anywhere for `72e7629` or `45b2849` before this run** — the gates in §1 are the first recorded verification of those two commits. The six-item prompt itself is not named anywhere in `docs/` or `README.md`.

## 2. What exists — test inventory

- **Vitest:** 81 files, 767 tests. Concentrated in lib functions (vendor-settings, mail, finance, refunds, gift-options, environment) and server actions (settlements mark-paid, invitations).
- **RLS suites:** 19 suites (`supabase/tests/*_test.sql`), run by `scripts/run-rls-suites.sh` on disposable Postgres (CI uses Supabase Postgres 17.11 image; local runs used plain PG 16.15 + auth emulation — parity vs hosted not established).
- **node:test:** 13 suites (`scripts/check-deployment-preflight.test.mjs`, `scripts/demo-target-guard.test.mjs`, etc.) — **not wired into CI** (no `node --test` script in `package.json`).
- **Playwright:** 17 spec files. `--list` counts unchanged from baseline (default lane 51 tests / 9 files, admin lane 57 / 8, security lane 4 / 1). Only the security-headers lane runs in CI (`.github/workflows/ci.yml:69`); default + admin lanes do not run in CI. **Not executed in this pass.** The only Playwright evidence is the owner's 2026-11-23 8/8 machine run — mission-browser-pass (5) + environment-banner (3) — not re-run.
- **Concurrency runners and C1 rehearsal:** scripts only, not in CI.
- **Static quality:** `tsconfig` strict true; **but** `tsconfig` excludes tests and `playwright.config.ts` from typechecking, and ESLint globally ignores `tests/**`, `playwright.config.ts`, `specs/**`, `test-results/**`, `playwright-report/**` — the entire Playwright harness (17 spec files, fixtures, global setup) escapes both lint and typecheck.

## 3. Coverage gaps — critical journeys with no coverage

| # | Journey | Gap | Evidence |
|---|---|---|---|
| 1 | **Guest + signed-in checkout (`placeOrder`)** | **No unit test, no E2E.** The money path's server action is covered only at SQL level (RPC price-check); no Playwright spec touches checkout | `checkout/actions.ts:353,416`; grep: no spec references checkout |
| 2 | **Vendor confirm/ship (`setSuborderStatus`) and admin cancel order (`setAdminSuborderStatus`)** | Unit-untested; only SQL transition/audit rules | `suborder-actions.tsx`; `admin/actions.ts:41` |
| 3 | **Invitation accept** | 4 mocked tests only; hosted email-confirmation step unverified | `vendor/settings/staff/actions.test.ts` (4 tests in the invitations file) |
| 4 | **Password reset** | **Zero tests.** The exact reset path the owner needs for the admin lockout is untested end-to-end | `forgot-password/actions.ts`; no test file references it |
| 5 | **Any money-path E2E journey** | None. The 112 listed Playwright tests cover homepage, SEO, occasions, wishlist/locale, search overflow, security headers, admin navigation/guards, tags, product picker, mobile dashboards, environment banner | Playwright `--list` counts (default 51, admin 57, security 4) |
| 6 | **R-01 physical-return failure mode** | No targeted disposable-DB test of `confirm_refund_receipt` on a paid settlement (code analysis only) | Migration 25 trigger; see BUSINESS_LOGIC_AUDIT.md §12 |
| 7 | **Wishlist-restore regression** | `src/lib/wishlist.test.ts` exists; whether it covers the specific silent-restore bug the owner fixed 2026-11-23 was **not verified** | `src/lib/wishlist.ts:58-177` |

### Cross-cutting gaps (unchanged from baseline)

- **No load test, no Lighthouse/a11y audit, no visual regression test, no Arabic-locale or RTL test exists.**
- **No performance measurement anywhere** (no Lighthouse/CWV/timings; `LAUNCH_READINESS.md:41` P-10 still "NOT DONE"; `MASTER_ROADMAP` 5-07 still NOT STARTED).
- **No automated a11y suite** — no `axe`/`jest-axe` dependency, no a11y-specific spec, no screen-reader pass evidenced.
- **No bundle analysis.**
- **No E2E for any money-path journey** (see #5 above).

## 4. Static quality findings

- **Error/loading/empty states present as a pattern** (presence only, not verified per-page): `loading.tsx` ×8, `error.tsx` ×4, `not-found.tsx` ×3; empty states in 12 storefront files. Gaps: no `loading.tsx` for homepage, categories, shops, account, cart, wishlist, orders, auth, legal/help pages (full-page server wait, no skeleton); no `error.tsx` under `[locale]` (storefront segment errors fall back to the root error boundary).
- **Mobile:** responsive prefixes present throughout; admin lane `dashboard-mobile.spec.ts` (25 tests, Pixel 7) asserts no horizontal overflow on 7 routes — **never run here or in CI**.
- **Accessibility spot-check:** `aria-label` in 59 files, `aria-*` in 85 files; **no skip link on the storefront** (only `dashboard-shell.tsx:362` "Skip to dashboard content"); no `role="dialog"`/`aria-modal` on the navigation-guard dialog or `ConfirmSubmit` inline confirm; colour contrast tokens unmeasured.
- **i18n:** key parity verified (788 calls / 648 keys, en/ar identical — Python recount confirms 648 leaf keys, 0 missing, 0 empty). Gaps unchanged: auth form 0 translation calls (fully hardcoded English); legal/policy pages hardcoded English; navigation-guard dialog, pagination Previous/Next, ConfirmSubmit defaults hardcoded; **0 of 96 vendor/admin files** use translations (English-only dashboards, documented decision). No Arabic-locale/RTL test; translation quality not assessed.
- **Performance (structural only, no measurements):** homepage blocks on slowest of 7 parallel loads (`page.tsx:56` `Promise.all`, no per-section `<Suspense>`); `product-image.tsx:91` `unoptimized={!shouldOptimizeImages()}` — `shouldOptimizeImages()` now returns true for non-local Supabase hosts, so PERF-004 partially addressed (optimized on hosted, unoptimized on localhost/loopback); no measurement confirms effect. Homepage preview reads now share a single cached read (`readStorefrontPreviews`, `unstable_cache`, 60s revalidation) — the baseline's "500-row read per load" wording is now mitigated. Vendor analytics caps unchanged (`ANALYTICS_ALL_TIME_ROW_LIMIT = 1_000`; 7d/30d/90d use `fetchAllRows` capped at 20,000 rows).
- **Lint/typecheck blind spot:** the Playwright harness and test files escape both (see §2). The `tests/**` and `specs/**` ESLint ignores mean E2E code quality is unchecked.

## 5. CI coverage gaps (see also INFRASTRUCTURE_REASSESSMENT.md §2.2)

- Default + admin Playwright lanes do not run in CI (only `test:e2e:security`).
- node:test suites not wired into CI.
- `preflight:deploy` manual only.
- Concurrency runners and C1 rehearsal not in CI.
- No migration lint / hosted-state drift check anywhere.
- No secret scanning, dependency scanning (`npm audit`), SAST; no Dependabot config.
- No backup drill in CI.
- One CI failure in the recent window: `fix/delivery-coverage-gate @ 45b2849` run 45510602626, `rls` job only — next push green; root cause not diagnosed (job logs not pulled).

## 6. What could NOT be verified

1. **Playwright execution** — not run here (per task rules); only evidence is the owner's 2026-11-23 8/8 machine run. `--list` counts re-verified, not execution.
2. **Live-site behaviour** — no live browser test in this reassessment; all live ratings are from the 2026-11-25 record.
3. **Hosted DB / Vercel state** — RLS parity vs CI's Supabase 17.11 image (local runs used plain PG 16.15 + auth emulation); C1 rehearsal range (36–67) vs current migrations (through 73); performance; Arabic quality/RTL; wishlist-restore regression coverage.
4. **CI on this HEAD** — CI runs exist for `d50b5c0` (run 45728430342, all 3 jobs success) via the public API; the local gate re-run in §1 is the first recorded verification of `72e7629`/`45b2849`.
5. **Whether the "10 new action tests" claim** (analysis doc) is wrong anywhere else — disproven for the invitations file (4 tests); not exhaustively audited elsewhere.
