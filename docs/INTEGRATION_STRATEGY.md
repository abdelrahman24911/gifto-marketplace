# Gifto - Integration Strategy

> **2026-12-04 update — current branch state:** the active branch is
> `fix/checklist-2026-12-04` at the final docs tip (gate commit `b268534`), 0 behind / 83 ahead of `main` including the report commit.
> Migrations 74-77 exist locally and are not applied on hosted; the highest
> applied migration remains 73. Current gates, remaining actions, and merge
> preparation are in `docs/FINAL_CHECKLIST_REPORT_2026-12-04.md`. The phase plan
> below describes the older `1b813d4` base and must be re-baselined before use.

- Date: 2026-11-25
- Integration base: `1b813d4` (`fix/delivery-coverage-gate`, also production)
- Target: `main` at `b369412`, currently 63 commits behind
- Mode: staged, approval-gated, data-preserving
- No merge, deploy, migration, config change, email send, or data cleanup is authorized by this document alone.
- The commit under review is `1b813d4`. Concurrent Sentry/Next edits appeared during the review and were handled as a separate change, reviewed and tested on 2026-12-04; see `docs/FINAL_BRANCH_RECONCILIATION.md` section 9.

## 1. Strategy summary

Do not try to "clean up" the repository by merging stale branches into `main`. The deployed line is already the integration line. The correct sequence is:

1. Freeze the current line and make owner decisions.
2. Apply migrations 72 and 73 in order, with backup and verification.
3. Close the four P1s (or record explicit risk acceptance).
4. Implement `production_demo`, then email operations, then mandatory email.
5. Add staging, backup drill, monitoring, branch protection, and E2E.
6. Open a PR from the deployed line to `main`, run the full gate, merge with a merge commit, deploy, and verify.
7. Preserve demo ordering, all demo records, all orders, and all financial history throughout.

The current production deployment is technically ahead of process: it was deployed from a branch, not from `main`, and the hosted database is behind the deployed code. The priority is to remove that drift without rewriting history.

## 2. Branch handling

| Branch/ref | Action |
|---|---|
| `fix/delivery-coverage-gate` / current HEAD `1b813d4` | Integration base. Do not rebase, force-push, or replace. |
| `demo-readiness-stabilization` | Local equivalent of the base. Keep local; no upstream. Do not push a second remote branch unless approved. |
| `main` | Merge target. Do not develop on it. Merge only via approved PR. |
| `muse/*`, `preview/*`, `origin/muse/p0-fixes`, `origin/sprint-2.1/catalogue-readiness` | Already included. No action. |
| `audit/phase-2-refunds-orders-seo` local | Exclude. Its 3 unique commits are stale docs/CI; current HEAD has 19 RLS suites and no old RLS runner. |
| `origin/audit/phase-2-refunds-orders-seo` | Ancestor; superseded. No action. |
| `codex/logistics-wip` | Exclude. Stale fallback for migration 42, which is already applied; it hides useful columns. |
| `demo/catalogue-seed` | Keep separate. Optional demo-asset work; do not import into hosted without approval. |
| `origin/HEAD -> origin/main` | Leave as-is unless the default-branch policy is deliberately changed. |

Do not merge `main` into the working branch. Because `main` is an ancestor of HEAD, an approved merge to `main` can be clean; use a merge commit, not squash, so branch ancestry remains reviewable. If Vercel auto-deploys `main`, merging will deploy; gate the merge accordingly.

## 3. Decisions required before execution

| Decision | Recommended default | Why it matters |
|---|---|---|
| D1: Financial evidence | Accept the ledger as-is for pilot, or approve a separate evidence process; **never rewrite history** | Two paid settlements total EGP 7,852.60 with legacy placeholder proof; paid rows predate the commit that added proof fields. |
| D2: Coverage behavior | Apply migration 73 and keep coverage informational, or revert the code to restrictive; do not leave code/DB mismatched | Hosted still rejects out-of-coverage orders while code says informational. |
| D3: Email operations | Configure `CRON_SECRET`, `MAIL_ADMIN_TO`, and verified SMTP; test to a controlled inbox before requeue | 12 outbox rows are pending with `SMTP is not configured`; cron returns 503. |
| D4: Environment identity | Implement `production_demo`; do not use `demo` or leave `GIFTO_ENVIRONMENT` unset in production | Runtime currently reports `development`; no banner or mail guard. |
| D5: P1 disposition | Fix all four; otherwise record written risk acceptance | P1-1/P1-2 are open; P1-3 is app-masked only; P1-4 needs migration 72 and policy closure. |
| D6: Mandatory email | Design migration 74 plus UI/action enforcement; preserve the one historical null order | Email is currently optional; requiring it is a product/conversion decision. |
| D7: Demo catalogue seed | Keep separate; do not merge/import for this release | Adds 52 products/assets and is already 148 commits behind HEAD; production already has 69 demo products. |
| D8: Main deployment policy | Prefer PR + merge commit + explicit production promote; avoid unreviewed branch auto-deploy | Prevents another production/database drift. |

## 4. Execution phases

### Phase 0 - Freeze and evidence

- Declare commit `1b813d4` the release candidate; no new risky commits during migration/verification.
- Separate the concurrent Sentry/Next changes from the release candidate. They were reviewed and tested on 2026-12-04 (lint, typecheck, 767 Vitest tests, production build); commit them separately, never blind-stage them into the integration PR.
- Record baseline data counts and hashes/snapshots:
  - 51 orders, 39 guest, 1 null-email historical order.
  - 69 demo products.
  - 6 vendors (5 demo; 4 active all demo; 2 pending).
  - 24 settlement lines (11 paid, 6 Cairo open, 7 Alexandria voided).
  - 12 pending outbox rows.
  - `app_settings.demo_orders_allowed = true`.
- Capture a database backup or verify PITR availability before any DDL.
- Record the current production deployment ID and commit.
- Confirm admin access without changing credentials.

**Gate:** backup/restore point verified; baseline recorded; owner approvals for D1-D8 obtained.

### Phase 1 - Repository and CI review

- Open a draft PR from the existing remote `fix/delivery-coverage-gate` to `main`; do not rebase or force-push.
- Include the five post-audit commits and the three new reconciliation docs. The Sentry/Next changes were separately reviewed, tested, and committed on 2026-12-04; include that commit intentionally.
- Exclude `codex/logistics-wip`, local `audit`, and `demo/catalogue-seed`.
- Update CI to run all 19 RLS suites and add Playwright smoke/E2E to CI.
- Add focused regression tests for:
  - Vendor courier columns and admin settlement proof columns.
  - Signed-in checkout quota failure (P1-2).
  - Invitation creation/acceptance and direct `vendor_members` denial (P1-4).
  - Coverage informational behavior (migration 73).
  - `production_demo` identity and demo mail guard.
  - Mandatory-email enforcement and historical-null compatibility.
- Document that `main` is the release target, not the current production source.

**Gate:** PR review complete; CI green at the release SHA; no unresolved review comments.

### Phase 2 - Hosted migrations 72 and 73

Apply only with credentials, backup, and approval. Order matters.

1. Apply **72_vendor_invitations**:
   - Creates `vendor_invitations`, indexes, RLS policies, list/accept functions.
   - Verify table exists; owner read/insert/update policies work; direct non-owner access denied; invitation accept creates membership.
   - Verify the old direct `vendor_members` owner INSERT path is closed or explicitly accepted.
2. Apply **73_delivery_coverage_gate**:
   - Replaces the coverage function with informational behavior and revokes direct PUBLIC/anon/authenticated execution.
   - Verify Cairo-only coverage plus Alexandria returns `true` through the new function and the checkout UI warns but does not block.
   - Verify direct anon/authenticated execution is revoked. If `service_role` retains direct EXECUTE, confirm that is intended.
3. Run all 19 RLS suites.
4. Verify data counts are unchanged; no order, settlement, or demo row was modified.

Rollback files exist in `supabase/rollbacks`. Do not apply them casually: rolling back 72 while production uses invitations would break the UI; rolling back 73 while code says informational would restore the mismatch. Roll back only with a coordinated code rollback.

**Gate:** migrations verified; 19/19 RLS; zero data-count drift; demo ordering still true; checkout behavior matches code.

### Phase 3 - P1 security closure

1. **P1-1:** Enable Supabase Auth CAPTCHA/rate limits and document the project-level configuration; or obtain written risk acceptance.
2. **P1-2:** In `src/app/[locale]/(storefront)/checkout/actions.ts`, fail closed for signed-in checkout when `consumeQuota()` returns `unavailable`, matching the guest path. Add a regression test.
3. **P1-3:** Move customer PII protection below the UI:
   - Restrict direct `orders`/`is_order_shop_member` access so vendor staff cannot read full contact data.
   - Prefer a safe view or column-level grants for list/detail surfaces.
   - Preserve owner/manager access to the fields they legitimately need.
   - Keep app-level masking as defense in depth.
4. **P1-4:** After migration 72, remove or tighten the legacy owner INSERT policy on `vendor_members`; require invitation acceptance or an admin path. Add RLS coverage.

**Gate:** P1 tests pass; RLS suites pass; no direct PII access by staff role; invitation bypass denied; owner accepts any residual risk.

### Phase 4 - `production_demo`

- Extend `src/lib/environment.ts` to recognize `production_demo`.
- Fail closed on unknown values; do not silently fall back to `development` in production.
- Set `GIFTO_ENVIRONMENT=production_demo` in production.
- Add a visible storefront demo banner and admin-shell demo badge.
- Add a mail guard that blocks real customer/vendor sends in production-demo unless an explicit allowlist/test mode is approved.
- Add deployment preflight and demo-target guards for seed/reset scripts.
- Add tests and documentation.
- Keep `demo_orders_allowed = true` and all demo records visible.

**Gate:** production runtime reports `production_demo`; banner/badge visible; mail guard blocks unintended sends; demo ordering works.

### Phase 5 - Email operations

- Configure `CRON_SECRET` and `MAIL_ADMIN_TO` in the correct Vercel environment scope.
- Verify Brevo SMTP credentials, sender/domain authentication, and the `MAIL_FROM` value.
- Test one message to a controlled inbox; verify SPF/DKIM/DMARC and inbox placement.
- Do not send to real customers yet if production-demo mail guard is not ready.
- With approval, process the 12 pending outbox rows one at a time or in a controlled batch; monitor errors.
- Keep the daily Hobby-compatible cron; do not add an unsupported schedule.
- Add outbox monitoring and alerting.
- Confirm the fallback admin recipient behavior; keep `gifto.marketplace@gmail.com` as the admin account unless explicitly changed.

**Gate:** controlled send succeeds; cron authenticates; outbox drains or has documented failures; no unintended recipient; no duplicate sends.

### Phase 6 - Mandatory checkout email

- Create a migration 74 design that preserves historical nulls:
  - Add a `NOT VALID` check for new orders, or enforce in the RPC/application.
  - Do not backfill or delete the historical null-email order.
  - Keep reads of historical orders working.
- Make the checkout email field required in the form and action.
- Update en/ar copy and validation messages.
- Add tests for blank, invalid, and valid email, including guest checkout.
- Coordinate deployment so UI and database enforcement do not diverge.
- Verify order confirmation, customer/vendor/admin notification behavior.
- If the product decision changes, document the exception; do not silently leave optional UI while the database requires it.

**Gate:** new orders require email; historical null order readable; i18n and E2E pass; no data backfill.

### Phase 7 - Operational readiness

- Create a staging environment with separate credentials and demo data.
- Perform a backup restore drill and record RTO/RPO.
- Finish production Sentry and uptime monitoring: review and test the concurrent local Sentry changes, set production DSN/release/environment/source-map credentials, and create uptime checks for storefront, checkout, auth, cron, and admin.
- Protect `main` with required review and required CI checks.
- Add authenticated production E2E: customer checkout, vendor order update, admin settlement, invitation acceptance, refund/clawback path.
- Fix `/manifest.webmanifest` (404) and verify PWA metadata.
- Add practical rate limiting to the public gift-finder API.
- Complete legal/SEO/accessibility checks before public launch.

**Gate:** staging works; restore drill passes; monitoring alerts; branch protection active; E2E green.

### Phase 8 - Release and merge

- Re-run all gates at the final release SHA.
- Confirm migrations 1-73 are applied and behavior-verified; 70/71 explicitly verified or documented as unverified.
- Confirm all data counts and the demo flag are unchanged.
- Merge the PR to `main` with a merge commit, not squash.
- If deployment is automatic, pause and get approval before merge; if manual, promote explicitly.
- Record the new deployment ID and verify the production SHA.
- Run post-deploy smoke and authenticated E2E.
- Keep the previous deployment available for rollback.

**Gate:** CI green; merge approved; production SHA verified; smoke/E2E pass; no data drift; rollback path documented.

## 5. Data-preservation controls

These apply to every phase:

- Keep `app_settings.demo_orders_allowed = true`. Disabling it would break demo checkout.
- Do not delete, hide, deactivate, rename, or replace demo vendors, products, orders, or settlement rows.
- Do not run `scripts/cleanup-demo.mjs`, `scripts/reset-demo.mjs`, or any destructive seed against hosted.
- Do not run C1 corrections or legacy backfills.
- Do not edit paid settlement amounts, proof fields, or refs to make the ledger look cleaner.
- Do not add the Cairo open amount to paid totals.
- Do not backfill the historical null-email order or the non-placeholder Gmail test order.
- Do not requeue or delete outbox rows without approval.
- Before/after each phase, re-check the counts and flag above; stop on drift.

## 6. Rollback and stop conditions

Stop and escalate if:

- Backup or restore point is not verified.
- Migration 72/73 changes data counts or breaks demo checkout.
- 19 RLS suites fail.
- Demo ordering becomes false or demo catalogue disappears.
- Any order, settlement, paid proof, or financial row changes unexpectedly.
- Email is sent to an unintended recipient or duplicate sends occur.
- Signed-in checkout still fails open after the P1-2 fix.
- Direct vendor PII or direct `vendor_members` insertion remains possible after the P1 fixes.
- CI is not green at the release SHA.
- Production SHA or migration state cannot be verified.

Rollback rules:

- Prefer rolling back the application deployment first; keep data intact.
- Do not apply migration rollback files while deployed code depends on the new schema.
- If 73 must be rolled back, coordinate with reverting the informational-coverage code; otherwise the mismatch returns.
- If 72 must be rolled back, first disable invitation UI/actions and preserve existing invitation rows if possible.
- Never restore a backup over production without explicit approval and a data-loss assessment.

## 7. Release acceptance checklist

- [ ] Owner decisions D1-D8 recorded.
- [ ] Financial history preserved and accepted or separately evidenced.
- [ ] Migrations 72/73 applied and behavior-verified.
- [ ] 19/19 RLS suites pass.
- [ ] P1-1/P1-2/P1-3/P1-4 closed or accepted.
- [ ] `production_demo` live with banner and mail guard.
- [ ] SMTP/domain verified; controlled email delivered; cron authenticated.
- [ ] Mandatory email implemented or explicitly deferred.
- [ ] Staging, backup restore, live production monitoring, branch protection in place.
- [ ] Authenticated production E2E green.
- [ ] PR approved; merge commit made; production SHA verified.
- [ ] Demo flag true; 51 orders, 69 products, 6 vendors, 24 settlement lines intact.
- [ ] No C1 correction, backfill, demo cleanup, or financial edit executed.

## 8. Explicit non-goals

- Do not fix the entire backlog before integration.
- Do not merge stale audit docs, codex fallback, or demo-seed assets to make the branch graph look tidy.
- Do not rewrite history or force-push.
- Do not "reset" production data to match a clean demo.
- Do not treat the 75/100 audit as a current score or a launch approval.
- Do not disable demo ordering to simplify testing.
- Do not send real email or requeue the outbox without approval.
