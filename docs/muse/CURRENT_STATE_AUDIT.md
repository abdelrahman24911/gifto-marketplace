# Gifto — Current State Audit (Reassessment 2026-11-28)

- **Audit date:** 2026-11-28
- **Worktree:** `~/workspace/gifto-reassessment-2026-11-28`, branch `audit/reassessment-2026-11-28`
- **HEAD audited:** `d50b5c0` (`origin/staging`; tree-identical to `origin/fix/delivery-coverage-gate @ 1b813d4`)
- **Baseline:** 2026-11-24 master audit (`~/workspace/gifto-master-audit/docs/audit/`), verdict then: NOT READY public 75/100, CONDITIONALLY READY closed pilot subject to 6 conditions
- **Method:** READ-ONLY. Eight specialist passes (docs/product, git/infra, database/hosted, security, application, testing/QA, business logic, UX/i18n) plus coordinator verification. Evidence is cited as `file:line`, commit, hosted query result, or test output. "Verified" means confirmed against current code or hosted state in this pass; "unverified" means it could not be checked from here and is stated as such.
- **Scope note:** this document is the implementation-status record. Security detail lives in `SECURITY_REASSESSMENT.md`, infra in `INFRASTRUCTURE_REASSESSMENT.md`, test coverage in `QA_COVERAGE_AUDIT.md`, money rules in `BUSINESS_LOGIC_AUDIT.md`, sequencing in `MASTER_EXECUTION_ROADMAP.md`, verdicts in `EXECUTIVE_SUMMARY.md`.

> **Reconciliation (2026-12-04):** staging was established after this audit
> (Supabase `gsrrvxgyvfoathchcolc`, Vercel `gifto-staging`; anonymous branch alias
> returns 302 SSO). The "staging is a branch" statements here describe the
> 2026-11-28 state and are superseded by `STAGING_SETUP_REPORT.md`.

## 0. Headline

**The code moved forward materially since 2026-11-24; the hosted state moved backward in one respect and sideways in others; the launch verdict does not change.**

What genuinely improved in code (all verified at HEAD `d50b5c0`):

- The delivery-coverage checkout refusal is fixed in code: migration 73 (`72e7629`) redefines `delivery_coverage_allows()` to "governorate is one of Egypt's 27", the TS mirror agrees (`src/lib/vendor-settings.ts:275-280`), and checkout gates only on governorate validity (`src/app/[locale]/(storefront)/checkout/actions.ts:278-286`).
- The `dc5a59e` degradation is reverted for its two named surfaces in `4081ec8` (vendor orders courier fields, admin settlements real proof/clawback fields — line-verified), and the genuine vendor reviews page it added is retained.
- Vendor staff invitations (migration 72), vendor PII masking in lists/detail, and order-detail emails (`45b2849`) are implemented.
- All local gates pass at HEAD: lint, typecheck, Vitest **767/767** (81 files), production build **55/55** pages, check:i18n **788 calls / 648 keys**, node:test **13/13**, RLS suites **19/19** on disposable Postgres.

What got worse or stayed open:

- **Hosted demo containment is OFF.** `demo_orders_allowed` is now `true` on hosted (was `false` at the master audit), flipped 2026-11-24 22:03:43 UTC with no writer in the repo and no recorded decision. Seven demo-vendor orders were created after the flip. Owner must confirm intent.
- **Vendor coverage data on hosted is wiped to `{}`** for all six vendors. Under the old (still-live-on-hosted) migration-37 function, empty coverage allows everything — this, not migration 73, is why the 2026-11-25 live test order went through. The per-vendor coverage data is gone; owner must confirm intent / whether to restore.
- **Migrations 72 and 73 are NOT applied on hosted** (ledger 71/71, versions 1–71). The code fixes above are not live.
- **Admin sign-in on the live site is still broken** (`admin@gifto.example` rejects the password the owner typed himself, 2026-11-25). No code path explains it; the reliable fix is a password reset in the Supabase dashboard. The admin console is entirely untested on live, and test order #2f70eecb / GFT-045389748957 is still uncancelled.
- **D-11 is still undecided**; the two LEGACY-proof paid settlements (EGP 7,852.60) stand unchanged; C1 and its rollback remain dead.
- **Staging is still a branch, not an environment.** `origin/staging @ d50b5c0` is a single empty commit; no staging Supabase project, Vercel environment, URL, or env var exists anywhere verifiable.
- **Monitoring is still not live** (Sentry SDK wired, DSN unset; UptimeRobot monitors not created). **No backup drill has ever run**; hosted backup/PITR still UNVERIFIED. **Branch protection still Unknown (401).** **No version marker** — the deployed commit is unverifiable.
- **New findings since the baseline:** order emails bypass all PII masking (N-1, P2); the DB does not enforce invite-before-membership against the vendor owner (N-2, P2); R-01's physical-return leg is still blocked (money leg fixed by migration 43).

**Updated verdict: NOT READY public, 75/100 (unchanged). CONDITIONALLY READY closed pilot, subject to the remaining conditions in §6.** The score is held, not raised: the real code gains are offset by the new hosted-state regressions (demo containment off, coverage data wiped), the new P2 findings, and the fact that the headline fixes (migrations 72/73) are not yet applied on hosted. The score is a judgement against the master audit's scale, not a measurement.

## 1. What changed since the master audit (2026-11-24 → 2026-11-28)

### 1.1 Git / branches

- `origin/main` unchanged at `b369412` (2026-11-23), now 64 commits behind the tip.
- The integration line is one linear chain: `main b369412` → local `muse/gifto-autonomous-improvement @ 17f6002` (45 commits, fully contained in the line) → `origin/muse/decision-closure-brevo @ 9788fb7` (**60 commits ahead of main, was 58**) → `origin/fix/delivery-coverage-gate @ 1b813d4` (63) → `origin/staging @ d50b5c0` (64, empty trigger commit) → two Vercel analytics branches (65 each, **identical trees**, PRs #2 and #3, both targeting `fix/delivery-coverage-gate`).
- The only two new commits on the decision-closure line since `54c780b` are `4081ec8` ("feat: add vendor invitations, PII masking, and Brevo verification", 2026-11-24) and `9788fb7` (docs only).
- The fix line adds exactly three commits: `72e7629` (migration 73 coverage gate), `45b2849` (order emails), `1b813d4` (daily cron for Hobby limits).
- **Still no PR for the integration line.** Only 3 PRs exist in repo history: #1 (merged, `muse/p0-fixes` → `main`, 2026-11-22), #2 and #3 (the duplicate Vercel analytics PRs, open).
- The line still contains the two poison WIP-preservation commits `a876e85` (migration-36 LEGACY backfill) and `dc5a59e` (hosted-schema degradation). The master audit's "never merge as-is" warning still applies — even though `4081ec8` reverts `dc5a59e`'s *effects* on the two named surfaces, the commit remains in history and D-11 is still undecided.
- `origin/demo/catalogue-seed @ 473fa27` diverged further (1 ahead / 85 behind main), demo-only, do not merge. `codex/logistics-wip @ b71aa11` remains local-only on the owner's machine and unverifiable from here.
- Migrations in repo: **73** (was 71). RLS test files: **20** (was 18).

### 1.2 Code changes verified at HEAD

| Change | Commit | Verified status |
|---|---|---|
| Delivery coverage informational at checkout (migration 73 + TS mirror) | `72e7629` | Implemented and verified in code; **not applied on hosted** |
| Vendor invitations (migration 72 + RLS + accept RPC + UI) | `4081ec8` | Implemented; 4 mocked action tests; RLS suite read, executed by testing pass as part of 19/19; **not applied on hosted** |
| Vendor PII masking (lists mask name/phone; detail gates full contact to owner/manager/admin) | `4081ec8` | Implemented in-app; **bypassed by order emails (N-1)** |
| `dc5a59e` revert: vendor orders courier fields + admin settlements real proof/clawback | `4081ec8` | Line-verified for both named surfaces; vendor reviews page retained |
| Order-detail emails (customer + vendor + admin on placement) | `45b2849` | Implemented; send failure never rolls back the order; **bypasses PII masking** |
| Mail-outbox cron `*/5` → daily `0 3 * * *` (Hobby limit) | `1b813d4` | Implemented; `.env.example:42` still says "every 5 minutes" (stale) |
| Brevo SMTP verifier + docs | `4081ec8` | Implemented; local real send verified 2026-11-24; Vercel env unverified |
| Vercel Web Analytics (`@vercel/analytics` + `<Analytics />`) | Vercel branches only | Exists **only** on the two duplicate Vercel branches, not in the worktree |

### 1.3 Hosted state (verified read-only via Supabase helper, project `hqusykdyjpruysxezsrn`)

- Migrations applied: **71/71 (versions 1–71)**. Migrations 72 and 73 NOT applied (ledger count 71, max 71; `vendor_invitations` table absent; `delivery_coverage_allows` still the migration-37 body).
- **Schema drift: ZERO real drift** vs migrations 1–71 — 40 base tables + `public_vendors` view, 403 columns, 136 indexes, 49 triggers, 11 enums / 38 labels, 120 policies (109 public + 11 storage), RLS on all 40 tables. Identical to the master audit.
- Settlements unchanged: 2 paid with LEGACY proof totalling **785,260 piastres (EGP 7,852.60)** (LEGACY-2c589855 305,760 + LEGACY-7cadf821 479,500, method `'other'`), 1 open (269,250), 1 voided (76,200). All demo vendors.
- **`demo_orders_allowed` is now `true`** (was `false`), flipped 2026-11-24 22:03:43 UTC (= 2026-11-25 00:03:43 EET), out of band — no writer exists in the repo (only reads in `src/lib/demo-containment.ts`). **7 demo-vendor orders (10 suborders)** created after the flip, first 20 minutes later, latest 2026-11-25 13:33:35 UTC (inside the live-test window). Owner must confirm intent; `docs/DATABASE_AND_MIGRATIONS.md` still claims `false` (stale).
- **All six vendors' `delivery_coverage` on hosted is now `{}`** (empty object); trigger `order_vendors_assert_delivery_coverage` enabled. Under the old migration-37 function, empty coverage allows everything. **This resolves the coverage puzzle:** the 2026-11-25 test order went through because the coverage data was wiped, not because migration 73 was applied. The per-vendor coverage data is gone; owner must confirm intent / whether to restore.
- Test order GFT-045389748957 still `placed` (created 2026-11-25 13:33:35 UTC).
- Migration 36's applied statement still contains the LEGACY backfill → C1 and its rollback remain dead; D-11 still pending.
- Could not verify: function EXECUTE ACLs / column grants; exact time/method of the hosted 28–71 run; who flipped `demo_orders_allowed` and why; whether the 7 post-flip demo orders were live checkouts vs seeds; hosted behaviour of new code paths; Vercel/backups/Auth settings.

### 1.4 Gates re-run at HEAD `d50b5c0` (testing pass, disposable resources only)

All pass: `npm ci` (~41s); lint (39s, no warnings/errors); typecheck (28s); **Vitest 767/767, 81 files** (baseline 697/697, 78 files: +70 tests, +3 files); production build **55/55 static pages** (baseline 53/53); check:i18n **788 calls / 648 keys** (identical to baseline); node:test **13/13**; **RLS suites 19/19** on disposable local Postgres 16.15 (baseline 18/18); concurrency FIN-001 PASS; H-01 PASS; C1 rehearsal ALL CHECKS PASSED (46 checks, disposable DB only — stale in range, covers migrations 36–67 only, moot on hosted); migration chain 1–73 applies cleanly from scratch 19×. Playwright NOT RUN (per task rules). Git status clean at end; disposable DBs dropped.

Delta attribution (verified independently at `4081ec8`: 712/712): 712 → 767 = +55 = vendor-settings +52 (27→79, `it.each` over all governorates) + mail +3 (45→48). The invitations actions file has **4 tests** — the analysis doc's "10 new action tests" claim is wrong. Build 53→55 pages (+2 from `4081ec8`: `/[locale]/account/invitations` + accept-invite route). RLS 18→19 suites (new `rls_vendor_invitations_test.sql`, 50 TEST markers); delivery-coverage RLS test rewritten 40→26 TEST markers.

**Gate-evidence gap:** `docs/MUSE_TEST_RESULTS.md` has zero mentions of `4081ec8` / `72e7629` / `45b2849` / `d50b5c0`; last entry is `ec7d3bf` (2026-11-23). Gate evidence for `4081ec8` exists only in `docs/analysis/GIFTO_13_DOCS_ANALYSIS_AND_PLAN.md:49` (712/712). No gate evidence was recorded anywhere for `72e7629` or `45b2849` before this reassessment — the gates above are the first recorded verification of those two commits. The six-item prompt itself is not named anywhere in `docs/` or `README.md`.

## 2. Feature inventory (103 features; baseline was 100)

Source: docs/product specialist, verified against code at HEAD. Three features added since baseline: V-23 vendor invitations, V-24 PII masking, V-25 logistics nav.

| Classification | Count | Notes |
|---|---|---|
| Complete-and-verified | 4 | C-11, C-17, C-18, A-21 — unchanged from baseline |
| Implemented-but-insufficiently-tested | 83 | The bulk of the product; code exists, live/E2E verification missing |
| Partial | 9 | See §3 |
| Blocked | 1 | A-25 monitoring (not live) |
| Broken | 1 | V-25 vendor logistics nav (no route) |
| Not started | 4 | Deliberate (not started by decision) |
| Needs-business-decision | 1 | A-05 category-delete semantics |

Carried-forward flags from the master audit — resolved in code this pass:

- **C-10** purchase-eligibility gating for reviews: implemented — `submit_product_review` enforces verified-buyer via `is_verified_buyer` (migration 54:88-104); guests can never be verified buyers by construction.
- **V-05** last-owner-removal guard: implemented — DB trigger `guard_vendor_last_owner` (migration 08).
- **A-13 / B-01** commission rate-change prospectivity: implemented — rate snapshotted at placement (migration 05:73-75); later changes cannot rewrite past orders. Gap: no rate-change history/audit.
- **B-10** cancel stock-restore: implemented — `restock_cancelled_suborder` trigger (migration 05:186-220), fires on any transition into `cancelled`.
- **F-04** refund window at resolve: resolved as documented owner policy — window governs opening, not resolving (migration 71 header + `MUSE_TEST_RESULTS.md:149-155`).
- **A-05** category-delete semantics: no guard by design (products become uncategorised) → needs owner confirmation, classified Needs-business-decision.

## 3. Workflow classification (44 workflows)

Scale: Complete-and-verified / Implemented-but-insufficiently-tested / Partial / Broken / Missing / Needs-business-decision. "Complete-and-verified" is used only where code + a test/live evidence both confirm the behaviour; this pass is code-only and the deployed build may be older than HEAD, so almost everything lands in "Implemented-but-insufficiently-tested".

### 3.1 Customer (19 workflows)

0 Complete-and-verified · 18 Implemented-but-insufficiently-tested · 1 Partial · 0 Broken · 0 Missing.

| # | Workflow | Class | Evidence |
|---|---|---|---|
| C1 | Sign-in | Insufficiently tested | `src/app/[locale]/(auth)/quota-actions.ts` (`signInAccount`, fail-closed quota); no customer sign-in live test in the 2026-11-25 record |
| C2 | Sign-up | Insufficiently tested | `src/components/auth-form.tsx:86`; signup quota IP-only 5/hr fail-closed |
| C3 | Password reset | Insufficiently tested | `forgot-password/actions.ts:50-70` — `generateLink` + Gifto mail module; delivery depends entirely on SMTP env in Vercel; quota 3/hr/email |
| C4 | Homepage | Insufficiently tested | `src/app/[locale]/(storefront)/page.tsx`; live rating 8 |
| C5 | Product discovery (categories/shops/occasions) | Insufficiently tested | Category/shop/occasion routes via `src/lib/catalog.ts`; live ratings 7–8 |
| C6 | Search / filtering | Insufficiently tested | `search/page.tsx` + `searchProducts`; live rating 9 |
| C7 | Product details | Insufficiently tested | `[productSlug]/page.tsx` (662 lines); live rating 5 (lowest storefront score) |
| C8 | Cart | Insufficiently tested | `cart-provider.tsx:43-51` (localStorage source of truth); live rating 9 |
| C9 | Checkout (incl. COD) | Insufficiently tested | `checkout/page.tsx` + `checkout-form.tsx` (661 lines) + `actions.ts:placeOrder`; COD only payment method in code; live rating 6 |
| C10 | Order creation | Insufficiently tested | `checkout/actions.ts:353` (signed-in) / `:416` (guest); price-check, idempotency key, guest token hash; coverage gate removed by `72e7629` + migration 73. A real order was placed live 2026-11-25 (#2f70eecb, signed-in session); guest path not live-verified |
| C11 | Order status / history | Insufficiently tested | Signed-in `account/orders/[id]/page.tsx`; guest `orders/[id]/page.tsx` + recover flow |
| C12 | Notifications | **Partial** | Email-only. Order emails added in `45b2849` (`src/lib/mail.ts:notifyOrderPlaced`); refund/status emails `mail.ts:1183-1294`; outbox queue + retry worker. No in-app notification centre. All delivery depends on SMTP in Vercel |
| C13 | Gift packaging / messages | Insufficiently tested | `src/lib/gift-options.ts`; stored on order (`checkout/actions.ts:59-75`); surfaced to vendor and admin |
| C14 | Occasions | Insufficiently tested | Occasion pages + homepage carousel; admin CRUD; live rating 8 |
| C15 | Wishlist | Insufficiently tested | Local-storage (`src/lib/wishlist.ts:58-177`); owner fixed a silent wishlist-restore bug 2026-11-23; no runtime re-verification here |
| C16 | Saved addresses | Insufficiently tested | Migration 47 table; checkout pre-fill (`checkout/page.tsx:219-262`); management under `account/addresses/` |
| C17 | Reorder | Insufficiently tested | `src/lib/reorder.ts:31-33,45` (re-checks listing, shop accepting orders, stock) |
| C18 | Refunds — open / cancel case | Insufficiently tested | `refund-actions.ts:20` open / `:141` cancel / `:107` escalate; 7-day window via `src/lib/refunds.ts` |
| C19 | Reviews (submit + read) | Insufficiently tested | `review-actions.ts:23` submit; vendor self-review barred (migration 56); admin moderation |

### 3.2 Vendor (15 workflows)

0 Complete-and-verified · 12 Implemented-but-insufficiently-tested · 1 Partial · 1 Broken · 0 Missing.

| # | Workflow | Class | Evidence |
|---|---|---|---|
| V1 | Staff invitations (new in `4081ec8`) | Insufficiently tested | Invite `vendor/settings/staff/actions.ts:44`; migration 72 (7-day expiry, email/auth-user binding, email-confirmed gate, active-shop gate); accept `account/invitations/actions.ts:14`; RLS tests `rls_vendor_invitations_test.sql` (468 lines). Not live/E2E-verified |
| V2 | Vendor onboarding (new shop) | Insufficiently tested | Manual onboarding (no self-registration UI). Admin `createVendor` (`admin/actions.ts:122`) → `inviteUserByEmail` (`:192-217`) |
| V3 | Auth / authorization | Insufficiently tested | `requireVendorRole` (`src/lib/vendor.ts`); PII masking for non-managers (`4081ec8`) |
| V4 | Dashboard / overview | **Partial** | `vendor/overview/page.tsx`; "Needs you" counts only order lines (`:252-260`) — no refund/review signals; live rating 9 |
| V5 | Product management (incl. delete) | Insufficiently tested | `vendor/products/`; delete requires typing exact product name (client + server re-check) after the 2026-11-23 Plant Pot deletion |
| V6 | Inventory | Insufficiently tested | `vendor/inventory/page.tsx` (476 lines); low-stock threshold 5; live rating 8 |
| V7 | Orders + order detail (confirm/ship/close) | Insufficiently tested | List + detail + `suborder-actions.tsx`; live ratings 9/9 |
| V8 | Delivery handover (courier fields) | Insufficiently tested | Courier name/tracking/handed-over at ship time, displayed in list and detail; restored in `4081ec8` |
| V9 | Commission + finance + settlements | Insufficiently tested | `vendor/finance/page.tsx`; ledger math verified live at 12% on 2026-11-25 |
| V10 | Refunds handling | Insufficiently tested | `vendor/refunds/page.tsx`; `acknowledgeRefundCase`, `confirmRefundReceipt` (no automatic restock — D-09); live rating 8 |
| V11 | Reviews page | Insufficiently tested | `vendor/reviews/page.tsx`; counts/list carry no `vendor_id` filter — scoped by RLS only (migration 54:65-72) |
| V12 | Analytics | Insufficiently tested | `vendor/analytics/page.tsx` (601 lines); 30-day window; not covered in live test |
| V13 | Settings / staff | Insufficiently tested | `vendor/settings/` — store settings, branding upload, pause-orders, staff + invitations |
| V14 | Support | Insufficiently tested | `vendor/support/` — request form + FAQ; admin replies (migration 69); not covered in live test |
| V15 | Logistics (dedicated page) | **Broken** | No `src/app/vendor/logistics/` route exists; nav advertises "Logistics" → `/vendor/orders?status=shipped` (`src/app/vendor/nav.ts:22`) |

### 3.3 Admin (10 workflows)

0 Complete-and-verified · 6 Implemented-but-insufficiently-tested · 3 Partial · 0 Broken · 1 Missing.

| # | Workflow | Class | Evidence |
|---|---|---|---|
| A1 | Dashboard | Insufficiently tested | `src/app/admin/page.tsx:113-165` |
| A2 | Vendor management | Insufficiently tested | `admin/shops/page.tsx`; `setVendorStatus` / `setCommissionRate` / `createVendor` (`admin/actions.ts:34,79,122`) |
| A3 | Product moderation | **Partial** | `admin/products/page.tsx` lists/filters by status; **no approve/reject/status-change server action found** in `admin/products/` — list-only unless it lives elsewhere (flag, not confirmed absence) |
| A4 | Order management + detail | Insufficiently tested | `admin/orders/page.tsx` (556 lines, masked email `:409-413`); detail + `setAdminSuborderStatus`, address correction |
| A5 | Delivery / logistics ops | Insufficiently tested | `admin/logistics/page.tsx` (252 lines) exists and is in admin nav; not live-tested |
| A6 | Financial reconciliation | Insufficiently tested | `admin/commissions/page.tsx` (592 lines); settlements page (proof fields restored in `4081ec8`); `markSettlementPaid` requires exact amount + transfer reference (unit tests `actions.test.ts:126-390`) |
| A7 | User management | **Missing** | No `/admin/users` route; no Users item in `admin/nav.ts`. Platform-admin status is `profiles.is_platform_admin` (`src/lib/auth.ts:16,130,186,231`) — set outside any admin UI |
| A8 | Invitations | **Partial** | No admin invitations list/management page. Only admin-side invite is the owner invite embedded in `createVendor` (`admin/actions.ts:192-217`). No UI to re-invite or revoke a never-accepted owner invite |
| A9 | Settings / operational controls | **Partial** | No admin settings page. Controls scattered: mail-outbox requeue/retry, vendor-side pause-orders, code/migration-level demo containment (migration 67). No central ops-settings surface |
| A10 | Mail outbox + cron worker | Insufficiently tested | Outbox UI + retry/requeue (migration 65 caps); cron `api/cron/mail-outbox/route.ts` — daily 03:00 UTC, `CRON_SECRET` fail-closed; code-verified only, no live cron execution observed |

## 4. The seven 2026-11-25 live-test bugs — verdicts against HEAD

| # | Bug | Verdict | Root cause / evidence |
|---|---|---|---|
| 1 | Vendor Logistics nav → shipped filter; `/vendor/logistics` 404s | **CODE BUG, confirmed** | `src/app/vendor/nav.ts:22` (added by `dc5a59e`, kept since); no route exists. Admin side has a real logistics page, making the vendor gap asymmetric. Fix is a product decision (build the page or rename/remove the nav item) |
| 2 | Buyer-email leak (order detail shows vendor's own email as buyer email) | **CODE BUG, root cause found** | `checkout/page.tsx:219` pre-fills `contact_email` from the signed-in account's email; `checkout/actions.ts:59,353,416` passes it verbatim as `p_contact_email`; vendor detail displays it (`vendor/orders/[id]/page.tsx:125`). Data-semantics bug (account email conflated with recipient contact email), not a cross-vendor leak. Guest checkout unaffected. Severity P2 (see SECURITY_REASSESSMENT.md N-4) |
| 3 | Customer Cancel button dead (tried twice) | **NEEDS MORE INFO + one real gap** | Signed-in path complete in code (`account/orders/[id]/page.tsx:150,502` → `cancelOrder` → RPC `cancel_order`, placed-only, migration 05:490-530). No code path makes that button a no-op. Real gap: guest page `orders/[id]/page.tsx:294` renders `GuestCancelOrderButton` for every placed order with no signed-in check, while `cancelGuestOrder` requires the guest-token cookie a signed-in order never sets — it always fails there. Which page the tester used is unknown. Needs live reproduction |
| 4 | Product + checkout pages first render blank, need reload | **SPLIT** | Checkout: **verified code mechanism** — `checkout-form.tsx:148-150` renders one "Loading…" line while `!ready`, and `ready` is false for the whole server render by design (`cart-provider.tsx:48-51`); page stays near-blank until JS hydrates; reload (warm cache) fixes it. Product: **cannot be determined from code alone** — no client gate; all server-rendered; `loading.tsx` exists; most likely first-render server failure / cold Supabase connection (sequential waterfall shop→product→related→blocked check, Auth-server `getUser()` in `ProductReviews` critical path, uncached product read, no in-page `<Suspense>`). Deploy lag cannot be excluded for either (deployed commit unverified). F-01 streaming-shell mechanism still present by construction |
| 5 | Shop logos blank squares | **NOT REPRODUCED as stated; mechanism found** | `shop-logo.tsx:19-70` falls back to a berry monogram when path is null or both buckets 404; seed sets no `logo_path`, so demo shops should show monograms. But the fallback is **client-state-only**: server render emits a blank `bg-paper-deep` square while loading / after failed load pre-hydration. A blank square implies non-null `logo_path` in hosted data with the file missing from both buckets. Needs hosted logo_path/Storage check |
| 6a | Catalogue mis-assigned (florist sells lamps/perfumes; sunglasses under Personalized Gifts; Rolex-style watch under Corporate Gifts) | **DATA, not code** | Seed assigns coherent categories (`scripts/seed-demo.mjs:159-176`); no lamps/perfumes/sunglasses/watches exist in seed or migrations. Hosted catalogue data diverges from seed. Code enables it (product form offers every category to every vendor, `product-form.tsx:167-174`) but does not cause it |
| 6b | Raw-filename alt text | **CODE BUG, confirmed** | Vendor image upload defaults alt to stripped filename (`vendor/products/[id]/images/actions.ts:173`); renderers fall back to product name only when alt is null. Seed does it correctly (`alt: row.name`). Fix: default alt to product name at upload + rewrite existing hosted alts |
| 7 | Vendor Overview "Needs you" counts (1 refund + 1 review) vs empty Refunds/Reviews pages | **NOT A CODE BUG as stated** | Overview counts order lines only and fetches no refund/review data at all (`overview/page.tsx:252-260`); `git log -S` shows no version ever counted refunds/reviews there. The "1 review to approve" figure lives on the Reviews page stat strip (`reviews/page.tsx:160-175`). Likely tester misattribution; one real fragility — Reviews count queries carry no vendor predicate and rely entirely on RLS (count/list disagreement possible but unverified). Needs live verification |

Additional live-test findings (UX pass):

- **Best sellers empty + Delivered revenue EGP 0.00 vs lifetime net EGP 22,422.40 — code (window semantics + labelling):** best sellers/revenue count only deliveries inside the last 30 days (`vendor-analytics.ts:251-276`); Net earnings sums all-time commission entries with no window label. Empty-state copy ("Best sellers appear after shop lines are delivered") is false when deliveries exist outside the window. Whether EGP 0.00 is data-correct depends on hosted `delivered_at` dates (unverified).
- **~5s vendor skeleton delays — code structure, duration unmeasured:** skeletons gated behind async layouts (vendor layout awaits `requireVendorRole` before any fallback renders); overview runs two sequential-paged `fetchAllRows` scans (up to 20k rows); cold start likeliest contributor for demo-scale data — inferred, not measured.
- **First two Inventory rows lack ACTIVE badge — not reproduced in current code:** every row renders its status pill unconditionally (`inventory/page.tsx:410-414`); either deploy lag, misread, or non-active rows.

## 5. Admin lockout (live site) — code check

- Sign-in path: `quota-actions.ts` `signInAccount` → fail-closed quota check → Supabase `signInWithPassword`. No code-side password mutation, rotation, or rewrite anywhere in the sign-in path. A quota-service failure denies login with a "wait" message, not "Invalid login credentials", so it does not explain the observed symptom.
- Demo-password rotation is **not** the cause (verified 2026-11-25 in audit-branch code): `scripts/demo-passwords.mjs` only rotates `@demo.gifto.example` accounts (line 55); the platform-admin account is not seeded.
- "Invalid login credentials" means the password does not match the Supabase Auth record (or the account does not exist / is unconfirmed, reported identically). Code cannot fix a wrong stored password.
- The "Forgot your password?" reset email almost certainly will NOT arrive from the deployed app: the reset action mints the link with `generateLink` but sends through Gifto's own mail module (`src/lib/mail.ts`), which returns `sent:false` "SMTP is not configured" with no SMTP values in Vercel, and password-reset emails are never enqueued in the outbox. The form always shows the same generic message; quota 3 attempts/hour/email.
- **Reliable path (unchanged):** reset/set a new password directly in the Supabase dashboard (Authentication > Users > `admin@gifto.example`), then re-save the new login in the vault. Until then the admin console is entirely untested on live and test order #2f70eecb remains uncancelled.

## 6. Six pilot conditions — status update

Baseline conditions from `LAUNCH_READINESS.md` §1, re-scored:

| # | Condition | Status 2026-11-28 |
|---|---|---|
| 1 | Revert `dc5a59e` + extract vendor reviews + re-run gates | **CLOSED (with caveat).** Revert line-verified for the two named surfaces in `4081ec8`; vendor reviews page retained (genuine feature); gates re-run at HEAD in this pass — all pass. Caveat: `4081ec8`'s "list-surface restoration" claim for admin orders/refunds was not line-verified in this pass |
| 2 | Decide D-11 | **OPEN.** No D-11 entry in `docs/DECISIONS.md`; backfill still verbatim in migration 36:48-62; C1 dead; no forward-correction migration exists |
| 3 | Brevo SMTP live + real send verified | **PARTIAL.** Closed for local (real send 2026-11-24). Still open: same env vars in Vercel for the deployed app (needs explicit go-ahead); Supabase Auth SMTP separately |
| 4 | Monitoring live | **OPEN.** Sentry SDK wired, DSN unset; UptimeRobot monitors not created; no alert ever fired. (Code comment claiming "owner approval still pending" is stale vs the recorded 2026-11-20 approval — approved per record, not verifiably live) |
| 5 | PR-merge the 60-commit line (merge commit, no squash) after 1–2, CI green | **OPEN.** Line is now 63 commits (`fix/delivery-coverage-gate`) / 64 (`staging`); still no PR; CI green on both tips; still contains poison commits `a876e85` + `dc5a59e` in history |
| 6 | P1 security fixes or written accepted risk | **PARTIAL.** P1-3 fixed in-app (but bypassed by order emails, N-1); P1-1 and P1-4 partially fixed; P1-2 still open. See SECURITY_REASSESSMENT.md |

Net: 1 closed, 2 partial, 3 open. The pilot is not yet cleared on its own terms.

## 7. Documentation health (summary)

72 Markdown files (71 under `docs/` + `README.md`): **17 current, 19 stale, 36 superseded/historical**. Ground truths now: 73 migrations, 57 rollbacks, 19 RLS suites (20 `*_test.sql` files incl. helpers), 81 Vitest files, 17 Playwright specs. Only `README.md` is current on 73. Top conflicts:

1. **Staging:** ~10 docs say "no staging exists" — a staging *branch* now exists but no staging *environment* is proven; no doc draws the distinction.
2. **SMTP:** frozen MUSE docs say the provider is "not chosen" — Brevo was decided 2026-11-23 and a local send verified 2026-11-24.
3. **`PRODUCT_FEATURE_MATRIX.md`** in the worktree is byte-identical to the master-audit copy (wrong on V-14, C-35, C-21, A-22 and on the resolved flags C-10, V-05, A-13/B-01, B-10, F-04).
4. **`HOSTED_STATE.md`** contradicts itself (top rows 2026-11-24 vs per-migration table frozen 2026-11-20 claiming migrations 28–42 "Not applied"); still claims `demo_orders_allowed=false` (now `true` on hosted) and documents only 71 migrations.
5. **Migration 36 / C1:** the decision record says the owner selected C1 vs the executed `a876e85` backfill carrying LEGACY proof; D-11 still open; counts rot (66 vs 71 vs 73).
6. Duplicates: settlement-payout-atomicity vs `review/SETTLEMENT_PAYOUT_ATOMICITY_FINAL_REPORT`; three architecture docs; two mission summaries. `docs/DECISIONS.md` has no D-11; the six-item prompt is named nowhere in `docs/` or `README.md`.

## 8. What could NOT be verified

1. Hosted application of migrations 72/73 and hosted behaviour of new code paths (invitations, PII masking, order emails, coverage gate as code).
2. Deployed commit / Vercel env (no Vercel access, no version marker) — affects the blank-render, logo, and badge findings, which may be deploy lag.
3. Admin password / Supabase Auth dashboard state; the lockout conclusion rests on code + the reported error string.
4. Live behaviour generally — no live-site browser test was run in this reassessment (per task rules).
5. `codex/logistics-wip @ b71aa11` contents (local-only on owner's machine); other agents' uncommitted WIP on the owner's machine.
6. Whether the 7 post-flip demo orders were live checkouts vs seeds; who flipped `demo_orders_allowed` and why; whether the coverage wipe was deliberate.
7. Playwright execution (not run here; only evidence is the owner's 2026-11-23 8/8 machine run).
8. Performance (no measurements exist), Arabic translation quality / RTL rendering, accessibility (no browser/a11y pass), RLS count-vs-list scoping on the Reviews page.
9. Admin product moderation action (A3) — listing verified; an approve/reject action elsewhere was not exhaustively disproven.
10. Whether vendors actually remit COD cash on Sundays (no ledger exists to check against).
