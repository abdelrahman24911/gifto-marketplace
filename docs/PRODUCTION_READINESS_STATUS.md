# Gifto - Production Readiness Status

- Status date: 2026-11-25
- Current line: `demo-readiness-stabilization` / `fix/delivery-coverage-gate` at `1b813d4`
- Production: `https://gifto-marketplace.vercel.app` (`dpl_6AYfEG8QRkEZ5UEgaJuMMfgrEAPh`)
- Last full scored audit: 75/100, **NOT READY for public launch**
- Closed-pilot position: conditionally allowed by the audit, subject to six conditions. Conditions 1 and part of 6 are now addressed in code, but conditions 2, 3, 4, 5, and the database half of 6 remain open or unverified.
- This is not a fresh full audit score. Five commits, including migrations 72/73 and the email change, were added after the 75/100 baseline and have not been fully re-scored.
- Working-tree note: Sentry/Next changes appeared during this review at 18:48-18:58 EET. They were subsequently reviewed and tested on 2026-12-04 (lint, typecheck, 767 Vitest tests, 55/55 build) and are committed separately. Production DSN and live monitoring remain unverified. See `docs/FINAL_BRANCH_RECONCILIATION.md` section 9.

## 1. Decision

| Decision | Current answer |
|---|---|
| Public launch | **NO** |
| Unrestricted production use | **NO** |
| Demo browsing and demo ordering | Working; keep enabled |
| Closed pilot | **Not fully cleared.** The remaining conditions need explicit owner acceptance or closure. |
| Production code deployment | Current `1b813d4` is live |
| Production database alignment | **NO.** Migrations 72 and 73 are not applied |
| Real customer email delivery | **Not verified.** The outbox is stalled |
| Financial records | Preserve as-is; equivalence/evidence unresolved |
| Demo data | Preserve as-is |

## 2. Closed-pilot condition status

| # | Condition | Status | Evidence | Remaining action |
|---|---|---|---|---|
| 1 | Restore list surfaces degraded by `dc5a59e` | **Done in code** | `4081ec8` restored vendor courier columns, admin settlement proof fields, admin order clawbacks, and refund inspection fields. `src/app/vendor/orders/page.tsx` and `src/app/admin/settlements/page.tsx` query/display them. | Add a focused regression test if desired. No data change. |
| 2 | Financial equivalence/evidence after C1 | **OPEN** | Paid settlements are EGP 7,852.60: 479,500 + 305,760 piastres. Paid proof uses generated `LEGACY-*` references and says the original payout proof was not recorded. Paid rows were updated `2026-11-23T14:21:02+02:00`, before commit `a876e85` on `2026-11-24 00:57:31 +02:00`. Who ran it is unverified. | Owner must accept the ledger as-is or approve a separate evidence review. Do not correct or backfill. |
| 3 | Delivered email actually works | **OPEN / NOT VERIFIED** | 12 outbox rows, all pending, attempts 0, all error `SMTP is not configured`. Latest rows are 2026-11-25 13:47:31 EET, before the current deployment. Cron endpoint returns 503; `CRON_SECRET` and `MAIL_ADMIN_TO` are absent. No successful-send evidence. | Verify SMTP/domain, configure cron auth and admin recipient, test to a controlled inbox, then requeue only with approval. |
| 4 | Environment identity is `production_demo` | **OPEN** | `GIFTO_ENVIRONMENT` is unset, so `getEnvironment()` returns `development`. `src/lib/environment.ts` supports only `production`, `staging`, `demo`, and `development`. No demo banner or admin indicator. | Implement and test `production_demo`; set it in production; add banner/badge and mail guards. |
| 5 | Integration is a reviewable PR, not a direct deploy | **OPEN** | HEAD is 63 commits ahead of `main`; no PR or merge found. Production was deployed from `fix/delivery-coverage-gate`. Local branch has no upstream. | Open an approved PR to `main`, run CI, use a merge commit, and re-verify production SHA. |
| 6 | Close or accept the four P1 findings | **PARTIAL** | P1-3 now has app-level PII masking. P1-4 now has invitation code, but migration 72 is unapplied and the old direct `vendor_members` insert policy remains. P1-1 and P1-2 are unchanged. | Close P1-1/P1-2, apply 72/RLS for P1-4, add column/RLS protection for P1-3, or obtain written risk acceptance. |

Result: **1 done, 1 partial, 4 open/not verified.** The closed-pilot conditions are not closed.

## 3. What is ready

- Current code gates pass at `1b813d4`: lint, typecheck, 767/767 Vitest tests in 81 files, i18n check, and 55/55 production build pages. The later Sentry/Next edits were reviewed and tested on 2026-12-04.
- Production serves the correct deployment commit and the storefront responds.
- Four active shops are visible, all demo; 69 products are demo products.
- `app_settings.demo_orders_allowed = true`; hosted checkout has accepted a guest demo order. Demo ordering is working and must remain enabled.
- Login, forgot-password, and unauthenticated admin redirect work.
- Production security headers are present: CSP nonce/strict-dynamic, HSTS, frame denial, nosniff, strict-origin referrer policy, and a restrictive permissions policy.
- No currently verified P0 code vulnerability remains open. The old P0 database dispute was closed; final database trigger/constraint proof is still unverified.
- Admin account remains `gifto.marketplace@gmail.com`; no password reset or email change was performed.

## 4. What is not ready

### Database/code drift

- Migration 72 `vendor_invitations` is absent in hosted (`PGRST205`). Production code contains invitation UI/actions, so staff invitations cannot work until it is applied.
- Migration 73 is not applied. A live service-role call with Cairo-only coverage and an Alexandria address still returns `false`; the informational function would return `true`. Checkout code says coverage is informational, but the hosted database still rejects the order. The old function body is still live; migration 73, which revokes direct PUBLIC/anon/authenticated execution and changes behavior, is not applied.
- Migrations 70/71 behavior is unverified through the visible PostgREST interface.
- Migration 74 for mandatory email was considered but not created.
- Hosted DDL is blocked by an invalid Supabase CLI access token and no database password. Applying 72/73 requires credentials and approval.

### Email

- 12 pending outbox rows prove delivery is not healthy.
- At least one earlier runtime reported `SMTP is not configured`; the current deployment's SMTP scope is not proven.
- `CRON_SECRET` is absent, so the cron endpoint is unusable and returns 503.
- `MAIL_ADMIN_TO` is absent; admin notification falls back to platform-admin profile emails, including `gifto.marketplace@gmail.com`.
- The latest order has no outbox row. A successful send leaves no row, so this does not prove delivery.
- The cron schedule is daily because a more frequent schedule did not build on Hobby. Any retry strategy must respect that cadence.
- SMTP DNS authentication, sender reputation, inbox placement, bounce handling, and Brevo delivery are unverified. Do not run real sends or requeue without approval.

### Security P1s

| ID | Issue | Current state |
|---|---|---|
| P1-1 | Direct Supabase Auth can bypass the app's auth quota | Open; configure CAPTCHA/limits or accept the risk. |
| P1-2 | Signed-in checkout fails open when `consume_checkout_quota` fails | Open. `checkout/actions.ts` rejects unavailable quota for guests only; signed-in users proceed. |
| P1-3 | Vendor staff can read full customer PII through direct `orders` queries | App-level masking added in `src/lib/vendor-pii.ts`; detail pages are role-aware; list pages mask for all roles. Direct REST/PostgREST access still exposes full rows unless RLS/column grants change. |
| P1-4 | Direct `vendor_members` owner INSERT bypasses invitations | Invitation acceptance code exists, but migration 72 is unapplied and the old owner-manage INSERT policy remains. |

The P1-3 masking is a UI mitigation, not a database authorization boundary. The P1-4 invitation flow is not enforceable until migration 72 and the corresponding policy change are live.

### Demo/financial data

Preserve all of it:

- 51 orders: 39 guest; 1 historical null-email order (`GFT-F3EDA5E6B8A8`).
- 69 products, all demo.
- 6 vendors: 5 demo; 4 active, all demo; 2 pending.
- 24 settlement lines and all paid/void/open records.
- 12 pending outbox rows.
- Demo flag `true`; do not disable demo ordering.

No C1 correction, legacy backfill, demo cleanup, deactivation, hiding, or financial edit is authorized.

### Operational readiness

- No staging environment.
- No restore-tested backup or PITR evidence.
- Production Sentry or uptime monitoring is not verified. The Sentry configuration was reviewed and tested on 2026-12-04 (replay masking, PII opt-out, CSP origin), but no production DSN, live event, or uptime evidence was confirmed.
- No branch protection on `main`.
- No authenticated production E2E.
- `manifest.webmanifest` returns 404.
- Public gift-finder API lacks practical rate limiting.
- CI at current HEAD was not re-verified; Playwright is not in CI.
- 19 RLS suites exist, but they were not rerun for this pass.

## 5. Financial snapshot

Recorded, not corrected:

| Item | Amount (piastres) | Amount (EGP) |
|---|---:|---:|
| Paid Legacy settlement | 479,500 | 4,795.00 |
| Paid Nile settlement | 305,760 | 3,057.60 |
| **Paid total** | **785,260** | **7,852.60** |
| Cairo open settlement | 269,250 | 2,692.50 |
| Alexandria voided settlement | 76,200 | 762.00 |

The paid rows use `LEGACY-*` transfer references and state that the original payout proof was not recorded. The Cairo open balance is not paid and must not be added to paid totals. The voided Alexandria settlement is not paid. COD means cash is collected on delivery; the app has no cash-collected, courier-remittance, or COD reconciliation table, so settlements alone do not prove cash handling.

One settlement line is linked to a historical null-email order, and one non-placeholder Gmail appears likely to have been used for testing. Preserve both records.

## 6. Environment and email design gaps

### Environment identity

Current identities: `production`, `staging`, `demo`, `development`.

Missing behavior:

- `production_demo` parsing and validation.
- A visible demo banner and admin-shell demo badge.
- A mail guard that prevents production-demo mail from reaching real customers.
- A preflight that rejects mismatched demo/production configuration.
- A demo-target guard for seed/reset tooling.
- Tests and documentation for all of the above.

Setting `GIFTO_ENVIRONMENT=production_demo` without the implementation would not work; it would fall back or fail validation.

### Mandatory email

- Checkout UI currently labels email as optional and has no `required`.
- `checkout/actions.ts` validates email only when present.
- `_create_order` validates only non-null.
- `orders.contact_email` is nullable.
- One historical order has a null email and must remain readable.
- Migration 74 is not created. A mandatory-email design must preserve historical null rows and require email for new orders.

This is a checkout-conversion and notification decision, not a silent fix.

## 7. Test and verification status

| Gate | Result at `1b813d4` |
|---|---|
| `npm run lint` | Pass |
| `npm run typecheck` | Pass |
| `npm test` | 767/767 tests, 81 files |
| `npm run check:i18n` | Pass; 788 translator calls, 648 shared en/ar keys |
| `npm run build` | Pass; 55/55 pages |
| Playwright | Not run |
| RLS suites | Not rerun; 19 suites exist |
| CI at HEAD | Not verified |
| Production smoke | Partial, unauthenticated |
| Authenticated production E2E | Not run |
| Backup/PITR restore | Not verified |
| Production monitoring | Not verified live; Sentry config reviewed/tested 2026-12-04, production DSN still unset |

## 8. Release gates

Before public launch:

1. Owner accepts or corrects the financial record without erasing history.
2. Email delivery is proven with a controlled test, and cron/auth/recipient config is complete.
3. `production_demo` identity, banner, and mail safeguards are implemented and tested.
4. P1-1, P1-2, P1-3, and P1-4 are closed or formally accepted.
5. Migrations 72 and 73 are applied in order with backup evidence; 72/73 behavior is verified.
6. All 19 RLS suites and current CI pass at the release SHA.
7. Authenticated production E2E covers order placement, notifications, invitations, settlements, and coverage.
8. Staging, backup drill, live production monitoring, and branch protection are in place.
9. PR to `main` is approved and merged with a merge commit; production is verified after deploy.
10. Demo ordering remains enabled and all demo/financial records remain intact.

## 9. Approval boundaries

No action in this document authorizes a merge, deployment, migration, config change, email send, data cleanup, C1 correction, demo-flag change, or settlement edit. Each requires explicit owner approval.

## 10. Related documents

- `docs/FINAL_BRANCH_RECONCILIATION.md`
- `docs/INTEGRATION_STRATEGY.md`
- `docs/DATABASE_AND_MIGRATIONS.md`
- `docs/CI_CD_AND_DEPLOYMENT.md`
- `docs/LAUNCH_READINESS.md`
- `docs/SECURITY_AND_RLS.md`
- `docs/FINANCIAL_INTEGRITY.md`
- `docs/BREVO_SMTP_SETUP.md`
