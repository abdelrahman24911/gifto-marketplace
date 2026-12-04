# Gifto Marketplace

Multi-vendor gift marketplace connecting gift shops across Egypt. Alexandria focus for initial operations.

Separate product and infrastructure from FL Tase3 (single-vendor store). This repository never reuses FL Tase3 code, credentials, database, or business logic.

## Tech Stack

- Next.js App Router, React, TypeScript (strict)
- Tailwind CSS
- Supabase (Auth, Postgres, Row Level Security, Storage)
- ESLint

## Getting Started

```bash
npm install
cp .env.example .env.local   # then fill in Gifto Supabase values
npm run dev
```

### Environment variables (names only)

| Name | Exposed to browser | Purpose |
|---|---|---|
| `NEXT_PUBLIC_SUPABASE_URL` | yes | Gifto Supabase project URL |
| `NEXT_PUBLIC_SUPABASE_ANON_KEY` | yes | Supabase anon key (RLS-scoped) |
| `SUPABASE_SERVICE_ROLE_KEY` | **no** | Server-only. Never expose or commit. |
| `NEXT_PUBLIC_SITE_URL` | yes | Public site URL (auth redirects). |
| `NEXT_PUBLIC_SEO_INDEXING` | yes | Set to `true` only when public search indexing is approved; otherwise pages and `robots.txt` stay noindex. |

Never commit `.env*`. Only variable *names* belong in `.env.example`.

### Supabase Auth URL configuration

In the Supabase Dashboard, open **Authentication → URL Configuration**:

- Set **Site URL** to `https://gifto-marketplace.vercel.app`.
- Add `https://gifto-marketplace.vercel.app/auth/callback` and
  `https://gifto-marketplace.vercel.app/auth/accept-invite` to **Redirect URLs**.
- For local development, also add `http://localhost:3000/auth/callback` and
  `http://localhost:3000/auth/accept-invite`.

The application builds signup confirmation and server-side recovery URLs from
the validated site URL. Production defaults to the deployed URL above when
`NEXT_PUBLIC_SITE_URL` is not set; development defaults to
`http://localhost:3000`. Do not put a localhost URL in Vercel production
environment variables.

## Scripts

```bash
npm run dev       # local dev server
npm run build     # production build (webpack; --webpack works everywhere)
npm run build:turbo  # production build via Turbopack (needs native SWC bindings)
npm run lint      # eslint
npm test          # vitest run — 37 files, 357 cases (recounted 2026-11-20; see "Verification status")
```

On win32/x64 this machine cannot load the native SWC bindings, so Turbopack builds
fail and `build` is pinned to `--webpack`.

Type check: `npm run typecheck` (alias for `npx tsc --noEmit`, TypeScript strict mode).

Unit tests live next to the modules they cover (`src/lib/*.test.ts`) and run in a
plain Node environment via Vitest - no browser, no database. The RLS suites below
cover the database side. Counts: 37 Vitest files, 357 cases
(`find src -name "*.test.ts" | wc -l` → 37; 355 `it(` + 1 `it.each` with 2 rows
= 357, recounted 2026-11-20; the 3 `test(` hits in the files are `RegExp.test()`
calls, not cases).

## Database / Migrations

All schema changes live in version-controlled SQL under `supabase/migrations/`.

```bash
supabase link --project-ref <gifto-project-ref>
supabase db push          # applies pending migrations to the linked Gifto project
supabase migration list   # verify applied migrations
```

Only ever apply migrations to the **Gifto** project. Do not link or push to the FL Tase3 project.

Current hosted state is tracked in exactly one place: `docs/HOSTED_STATE.md`.
Do not rely on any hosted-state claim elsewhere in this file or in `docs/` —
the table there is the single source of truth. Locally, forward migrations run to 73
(`ls supabase/migrations/*.sql | grep -v rollback | wc -l`  73, recounted 2026-11-24;
73 removes the delivery-coverage checkout gate): migration 11
adds guest COD checkout; migration 12 hardens the order tables to least-privilege grants; migration
13 adds failed-COD-delivery handling and the parent-only `partially_completed` status. Migration 14
adds managed vendor onboarding; 15 adds active-vendor hardening, stock-column grants, normalized
email uniqueness and the atomic vendor-creation RPC; 16 adds settlement audit actors and
one-open-per-vendor uniqueness; 17 adds the `voided` status and release/void metadata; 18 adds the
append-only void lifecycle, active-allocation uniqueness and the reason-required void RPC; 19
removes Supabase's default-ACL write grants from the `public_vendors` view so it stays read-only for
API roles. Migrations 20-25 add vendor profile privacy, vendor media, checkout pause, support
requests, analytics indexes, and atomic settlement payout; 26-27 add occasion discovery and atomic
occasion matching-rule replacement; 28 adds order status history, the audited status RPC, and
delivered-at indexes; 29 originally enforced vendor delivery coverage at checkout and on direct
suborder inserts (migration 73 removes the coverage gate); 30 adds refund cases, an append-only commission-adjustment ledger, guest/customer/admin
refund RPCs, and net-commission settlement creation; 31 locks the parent order row before
recounting suborders (parent-status race fix); 32 adds token-gated guest order cancellation;
72 adds pending vendor invitations; 73 makes vendor delivery coverage informational and keeps
only the Egyptian-governorate validity check.
Migrations 28-73 are applied locally only and
have not been pushed to the hosted project (hosted state is UNVERIFIED; see
`docs/HOSTED_STATE.md`). Apply migrations in order. Pushing requires a valid CLI
login (`supabase login`) and the project database password for `db push`.

See `docs/PHASE_2A_MANAGED_VENDOR_ONBOARDING.md` for the managed onboarding setup, Supabase Auth
redirect requirements, verification steps and rollback notes. Executable rollback files for
migrations 14–18 live in `supabase/rollbacks/`; roll back 18 before 17, then 16, 15 and 14. Rollback
18 and 17 refuse when void/release audit history exists, and rollback 16 refuses once the newer
columns or void history exist. Migration 19 deliberately has no executable rollback: restoring the
pre-19 broad write grants on the security-definer view would reopen the exposure.

### Continuous integration

`.github/workflows/ci.yml` runs on every push and pull request, in three jobs:
`app` (lint, typecheck, i18n, Vitest, build), `security-headers` (the isolated
Playwright CSP/header contract against a production build and a loopback
Supabase stub), and `rls` (all RLS suites on a disposable
`supabase/postgres:17.11.0.003` container, via `scripts/run-rls-suites.sh`).
CI uses no production credential and never touches a hosted project. The RLS
suites can also be run locally with the same script against a disposable
database - see `scripts/run-rls-suites.sh` for the required environment
variables. Local runs require the `gifto_rehearsal_control` marker database on
port 5432; provision it once on the disposable server with
`GIFTO_REHEARSAL_PROVISION=yes node scripts/rehearsal-target-guard.mjs --provision-marker --confirm`.
Hosted state, staging, monitoring, and the backup drill are tracked in
`docs/HOSTED_STATE.md`.

> **CI RLS bootstrap fixed locally (2026-11-21):** a freshly created database
> on the `supabase/postgres` image does not inherit `auth.users`, and the
> image's `postgres` role cannot `ALTER ROLE service_role` (reserved role).
> `scripts/auth-emulation.sql` now checks whether `service_role` already has
> `BYPASSRLS`, only attempts the `ALTER` when it is missing (and fails loudly
> if that would require a superuser), and asserts that `anon`/`authenticated`
> do not bypass RLS. The exact fresh-database path passed all 17 suites
> locally. All three jobs passed on the P0 remediation commit `d4e6e0e`:
> PR run https://github.com/abdelrahman24911/gifto-marketplace/actions/runs/44966671507
> and push run https://github.com/abdelrahman24911/gifto-marketplace/actions/runs/44966667711.
> The push run's `rls` job needed one rerun after a Docker pull failure during
> container setup; attempt 2 passed all three jobs. The rerun was infrastructure
> recovery, not an RLS test failure.
> `.gitattributes` now forces `*.sh` (and itself) to LF so Windows checkouts
> do not feed CRLF scripts to Git Bash or Linux CI.

### Verifying RLS locally

Seventeen suites exercise the policies against a disposable `supabase/postgres` container
(`ls supabase/tests/*_test.sql | wc -l` → 17, recounted 2026-11-21; all 17 pass on a
fresh database through migrations 1–66 via the CI-equivalent path, run 2026-11-22)
(its default database already ships the `auth` schema, `auth.users`, `auth.uid()`, and the
`anon`/`authenticated`/`service_role` roles; a freshly created database does not inherit them,
and `scripts/auth-emulation.sql` bootstraps the minimum auth surface — see the CI note above).
They simulate Supabase request context the
way PostgREST does and abort non-zero on any failure. Each test sets both
`request.jwt.claim.sub` and `request.jwt.claims`.

The suites are destructive, so they refuse to run unless
`gifto.rls_test_disposable = 'yes'` is set in the same psql session. Each suite opens a
transaction and ends with `rollback`, even on success.

`scripts/run-rls-suites.sh` is additionally guarded by
`scripts/rehearsal-target-guard.mjs`: it accepts only loopback/private servers on
port 5432, the `postgres` user, and allowlisted disposable databases. It reads a
marker database as proof that the server is a disposable rehearsal target.
Provision that marker once on the disposable server with
`GIFTO_REHEARSAL_PROVISION=yes node scripts/rehearsal-target-guard.mjs --provision-marker --confirm`
after setting `PGHOST`, `PGPORT=5432`, `PGUSER=postgres`, `PGPASSWORD`, and
`PGDATABASE=gifto_rls_test`.

| Suite | Coverage |
|---|---|
| `supabase/tests/rls_foundation_test.sql` | Phase 1: vendor privacy, membership, self-elevation guard, status history, `public_vendors` view |
| `supabase/tests/rls_onboarding_test.sql` | Phase 2/14/15: profile provisioning, managed-only onboarding, active-vendor authorization, pending/suspended profile+roster denial, atomic service-role vendor creation, approval, pending invisibility |
| `supabase/tests/rls_catalog_test.sql` | Phase 3/15: categories, products, product images, slug derivation, vendor isolation, stock-column denial, audited stock RPC, inactive catalog delete denial |
| `supabase/tests/rls_orders_test.sql` | Phase 4/15: checkout split/pricing/stock, suborder transition rules, privacy (buyer, each shop, admin), pending-shop PII denial, cancellation and restock; migration 42 (P1-15): shipping requires courier and tracking reference, handover time is stamped, courier/tracking are ignored on other transitions; migration 51 (R-03): legacy no-check checkout RPCs dropped, only the price-check RPCs remain, order creation in tests goes through `supabase/tests/test_helpers.sql` |
| `supabase/tests/rls_commissions_test.sql` | Phase 6/15: commission earned on delivery (rate × subtotal), idempotent delivery, return reversal, admin-only settlements, vendor isolation, suspended-vendor denial |
| `supabase/tests/rls_inventory_test.sql` | Phase 7/15: manual stock adjustments are audited and role-gated, no direct movement or stock-column writes, validation and history isolation |
| `supabase/tests/rls_hardening_test.sql` | Phase 8: admin self-provisioning INSERT guard, dropped `is_vendor_staff`, last-owner demotion/deletion guard, service-role bootstrap path |
| `supabase/tests/rls_guest_orders_test.sql` | Phase 11: guest COD checkout with no Auth user, service-role-only RPCs, catalog pricing, idempotent retries, token-gated confirmation, checkout quota, authenticated path unchanged; migration 42 (P1-15): guest order payload carries courier, tracking reference and handover time after shipment |
| `supabase/tests/rls_occasions_test.sql` | Phase 26/27: occasion/tag curation, vendor suggestions, slug redirects, matching modes, storage policies, least-privilege grants |
| `supabase/tests/rls_vendor_dashboard_test.sql` | Migrations 20-25: vendor profile privacy, media isolation, checkout pause, support queue, analytics index; migration 41 (P1-14): owner-only roster management, `list_vendor_members` isolation, last-owner guard |
| `supabase/tests/rls_order_audit_test.sql` | Migration 28: audited status RPC, stale-page protection, required admin reasons, actor resolution, event read isolation; migration 40 (P1-13): admin address correction with mandatory reason, delivered/returned guard, and its own append-only audit table; migration 73: coverage no longer blocks a valid correction |
| `supabase/tests/rls_delivery_coverage_test.sql` | Migration 73: vendor coverage lists no longer gate checkout; all 27 Egyptian governorates (English and Arabic) pass, invalid/missing governorates fail, and stored coverage data remains unchanged |
| `supabase/tests/rls_refunds_test.sql` | Migration 30: customer/guest case creation, buyer isolation, admin approval, commission-adjustment ledger, net settlement and active-settlement guard |
| `supabase/tests/concurrency_parent_status_test.sql` | Migration 31: parent-order status race — concurrent suborder transitions, parent lock ordering, audit events; discovered by `scripts/run-rls-suites.sh` like the other suites |

Three details matter when running them:

1. **Use the `17.11.0.003` image tag.** `17.6.1.106` segfaults its backend whenever a role
   is denied `EXECUTE` on a function, which kills the `psql` session running the orders suite.
2. **Wait for image init, not just `pg_isready`.** The Supabase image creates the
   `anon`/`authenticated` roles and the `auth` schema *after* Postgres starts accepting
   connections. Poll for `(select count(*) from pg_roles where rolname in ('anon','authenticated')) = 2`
   and `to_regrole('service_role') is not null` before applying migrations, otherwise the
   first migration can fail intermittently.
3. **Run each suite against a fresh schema.** Some assertions use exact row counts
   (`anon sees 1 vendor`), so fixtures from another suite would make them fail. Reset
    `public` and re-apply all migrations before each suite.

```bash
docker run -d --name gifto-rls-test -e POSTGRES_PASSWORD=postgres \
  -p 65432:5432 public.ecr.aws/supabase/postgres:17.11.0.003
# wait for the init gate described above, then for each of the sixteen suites:
docker exec gifto-rls-test psql -U postgres -c \
  'drop schema public cascade; create schema public; grant usage on schema public to anon, authenticated, service_role;'
docker cp supabase/tests/storage_stub.sql gifto-rls-test:/tmp/storage_stub.sql
docker exec -e PGPASSWORD=postgres gifto-rls-test \
  psql -U supabase_admin -d postgres -v ON_ERROR_STOP=1 -f /tmp/storage_stub.sql
for s in rls_foundation rls_onboarding rls_catalog rls_orders rls_commissions rls_inventory rls_hardening rls_guest_orders rls_occasions rls_vendor_dashboard rls_order_audit rls_delivery_coverage rls_refunds concurrency_parent_status; do
  docker exec gifto-rls-test psql -U postgres -c \
    'drop schema public cascade; create schema public; grant usage on schema public to anon, authenticated, service_role;'
  docker cp supabase/migrations gifto-rls-test:/tmp/migrations
  docker cp "supabase/tests/${s}_test.sql" gifto-rls-test:/tmp/$s.sql
  docker exec gifto-rls-test sh -c 'for f in /tmp/migrations/*.sql; do psql -q -v ON_ERROR_STOP=1 -U postgres -f "$f"; done'
  docker cp supabase/tests/test_helpers.sql gifto-rls-test:/tmp/test_helpers.sql
  docker exec gifto-rls-test psql -q -v ON_ERROR_STOP=1 -U postgres -f /tmp/test_helpers.sql
  docker exec gifto-rls-test psql -v ON_ERROR_STOP=1 -U postgres \
    -c "set gifto.rls_test_disposable = 'yes';" -f "/tmp/$s.sql"
done
docker rm -f gifto-rls-test
```

The storage stub is applied once before the loop, **as `supabase_admin`** (the
raw image's `postgres` role is not a superuser and does not own the `storage`
schema; the stub re-owns its tables to `postgres` so the migration runner can
create policies). The raw image has no `storage` tables, and migration 9
creates the `product-images` bucket plus its `storage.objects` policies.
Hosted projects already have storage — never apply the stub there. The
`storage.objects` table (and its policies) survive the per-suite
`drop schema public`, and migration 9 re-creates its policies idempotently
(`drop policy if exists`).


### Phase 1 schema (implemented)

- `profiles` — linked to `auth.users`; single privilege flag `is_platform_admin`.
- `vendors` — store identity: name, slug, description, `logo_path` (Storage path only),
  `status` (`pending` | `active` | `suspended` | `rejected`), city/governorate,
  `delivery_coverage` (jsonb), `commission_rate`, timestamps.
- `vendor_members` — profile ↔ vendor membership with role (`owner` | `manager` | `staff`).
- `vendor_status_history` — audit trail of vendor status transitions.
- Committed-privilege helpers (`is_platform_admin`, `is_vendor_member/owner/manager/staff`),
  `SECURITY DEFINER` with pinned `search_path` and restricted `EXECUTE` grants.
- A trigger that prevents ordinary users from granting themselves platform-admin.
- A trigger that stops vendor owners from changing `status`/`commission_rate`
  (platform-admin-only fields).

`supabase/config.toml` uses non-default local ports (64320–64329, inspector 8183) so a
local Gifto stack can run alongside other Supabase projects on the same machine.

### Phase 2a schema (profile provisioning; managed onboarding in migration 14)

- `public.handle_new_user()` + `on_auth_user_created` trigger on `auth.users` —
  auto-provisions a `public.profiles` row on signup (idempotent; never grants
  `is_platform_admin`).
- Migration 14 replaces self-service vendor applications with admin-managed onboarding.
  It drops `public.apply_as_vendor(...)`, keeps `is_vendor_manager(uuid)` but restricts
  it to `active` vendors, and leaves the existing membership/status-history/RLS model
  intact. The invited owner is created via Supabase Auth and linked by an admin-created
  `pending` vendor plus owner membership. The shop becomes operational only after a
  platform admin activates it.

Wired into the app: `/signup`, `/account` (shop status), `/admin` (create + invite +
activate), `/auth/accept-invite`, and `/auth/callback`. A signup-triggered profile row is
required for this to work, which is why `handle_new_user` ships with migration 2.

Note when seeding a first platform admin: the trigger auto-creates the profile, so the
row must be inserted through `auth.users` and the self-elevation guard temporarily
disabled — see `supabase/tests/rls_foundation_test.sql` for the working recipe.

### Phase 3 catalog schema (implemented)

`supabase/migrations/00000000000004_catalog.sql`:

- `categories` — platform-managed taxonomy; public reads active rows only, writes are
  platform-admin only.
- `products` — owned by one vendor. `price_minor int` + `currency` (integer piastres,
  EGP only), `stock`, `status` (`draft` | `active` | `archived`), `unique (vendor_id, slug)`.
  The web address is derived by a `BEFORE INSERT` trigger from the name (or an explicit
  slug), deduplicated per vendor, and **stays fixed after creation**.
- `product_images` — Storage `path` + alt + position. No binaries in the database.
- `is_public_vendor(uuid)` — `SECURITY DEFINER` helper so catalog policies do not need
  the anon role to read `vendors` (whose `SELECT` was revoked in migration 3).
- Policies: the public sees `active` products of `active` vendors; vendor managers/owners
  write their own rows; platform admins moderate everything; only owners (or admins) delete.

Seed categories for local development: `supabase/seed.sql` (8 gift categories, idempotent).
Running it through the API requires platform-admin — it is a development convenience.

### Phase 4 orders schema (implemented)

`supabase/migrations/00000000000005_orders.sql` (business rules: `docs/DECISIONS.md` D-01/D-03/D-04/D-05/D-08):

- `orders` — one checkout: COD only, `EGP` only, integer piastres, delivery address, optional
  `user_id` (nullable so deleting an account keeps order history).
- `order_vendors` — one shop's slice of an order, fulfilled independently. Carries a frozen
  `commission_rate` (per-vendor, snapshotted at placement) and per-stage timestamps.
- `order_items` — immutable line snapshots (name, slug, unit price, quantity, line total).
- `inventory_movements` — audit trail of every stock change (`order_placed`, `order_cancelled`,
  `manual_adjustment`).
- `place_order(p_items, …)` — `SECURITY DEFINER` atomic checkout: requires a session, validates the
  address and cart, locks the product rows, prices everything **from the database**, rejects
  non-active products and vendors with no public presence, then splits the cart per vendor,
  decrements stock and writes the movement ledger. Rejections use `22023`.
- `cancel_order(p_order_id)` — order owner or platform admin, only while the order is `placed`;
  cascades to the suborders and restocks them.
- Triggers enforce the transition table (`placed → confirmed → shipped → delivered`, plus
  `cancelled`/`returned`), including `shipped → cancelled` for a failed COD delivery, stamp the
  stage timestamps, restock on cancellation, and keep the parent order status derived from its
  suborders. Mixed terminal outcomes become the parent-only `partially_completed` state.
- RLS: customers read their own orders; vendors read (and may only update the status of) their own
  suborders, plus the delivery address of any parent order that holds one of their suborders
  (via the `SECURITY DEFINER` helper `is_order_shop_member` — a plain subquery would recurse,
  since `order_vendors` policies point back at `orders`); platform admins read everything.
  Customers never have `INSERT`/`DELETE`; the only write grant in this group is `status` on
  `order_vendors`. Orders are never insertable through PostgREST — only `place_order` writes them.

### Phase 5 checkout app surface (implemented)

- **Cart** (`src/lib/cart.ts`, `src/lib/cart-store.ts`, `src/components/cart-provider.tsx`) — browser
  cart in `localStorage`, keyed by product id, wrapped in a cached external store so
  `useSyncExternalStore` does not loop. Only product ids and quantities are ever sent for
  checkout; prices come from the database.
- `Add to cart` and `Buy now` on the product page (`src/components/product-purchase-panel.tsx`).
  Buy Now checks out only that gift and leaves the existing cart unchanged; sold-out products and
  paused shops show an unavailable state.
- `/cart` — grouped by shop, quantity edit, remove, free-delivery summary.
- `/checkout` — delivery form (recipient, phone, email, address, city, governorate, notes) with a
  COD notice. `/checkout` is public: signed-in customers call `place_order_with_idempotency`;
  guests call the service-role-only `place_guest_order` with a browser-generated token and receive
  an HttpOnly, order-scoped confirmation cookie. On success the cart is cleared and the customer
  is redirected to the order page. Every price is recomputed in the database.
- `/account/orders` and `/account/orders/[id]` — customer history and detail, with self-service
  cancellation while the order is still `placed` (`cancel_order`, which restocks).
- `/orders/[id]` — the token-gated guest confirmation page, with the same placed-only
  self-service cancellation for guests (`cancel_guest_order`, migration 32; P0-05).
- `/vendor/orders` — the shop queue: delivery details, line items, and the lifecycle buttons
  (confirm / ship / deliver / cancel) allowed by `VENDOR_NEXT_STATUSES`. Only owners, managers
  and admins see the buttons; staff get a read-only queue. After dispatch, a vendor can record a
  failed COD delivery, which cancels the line, restocks it, and asks for confirmation first.
- `docs/DECISIONS.md` D-06: delivery is free at launch (`delivery_fee_minor = 0`); later, a flat fee per shop, paid by the customer and kept by the delivering vendor, reviewed after 100 orders.

### Phase 6 commissions schema (implemented)

`supabase/migrations/00000000000006_commissions.sql` (business rules: `docs/DECISIONS.md` D-01/D-02/D-08):

- `commission_entries` — one row per delivered suborder, unique on `order_vendor_id` so delivery is
  idempotent. Stores the snapshotted `rate`, the `base_minor` (product subtotal only, D-02) and
  `amount_minor`, with a `CHECK (amount_minor = round(base_minor * rate))` so the ledger cannot be
  inconsistent. `status` is `earned` or `reversed`.
- `settlements` / `settlement_lines` — a manual, admin-driven payout batch: an `open` settlement
  collects a shop's `earned`, unsettled entries, then `mark_settlement_paid` records the payout.
  Entries can have historical lines in multiple settlements, but the partial unique index
  `settlement_lines_one_active_per_entry` allows only one active (`released_at is null`) line.
- Migration 16 adds `created_by`, `paid_by`, `voided_by` and `voided_at`, plus the one-open-settlement
  unique index. Migrations 17-18 add the explicit `voided` status, `void_reason`, release metadata
  (`released_at`, `released_by`, `release_reason`) and the append-only void lifecycle. Voiding keeps
  the settlement and every line, releases the commission for a later batch, and requires an
  administrator plus a 1-500 character reason. Paid settlements cannot be voided.
- Triggers on `order_vendors.status`: `record_commission_on_delivery` earns commission on the
  transition into `delivered` (D-08); `reverse_commission_on_return` reverses an entry with no active
  settlement line on a return, and raises `23514` while an active allocation exists. Fully released
  history does not block a return reversal.
- RPCs `create_settlement(p_vendor_id, p_note?)`, `mark_settlement_paid(p_settlement_id)` and
  `void_settlement(p_settlement_id, p_reason)` — platform-admin only (`42501`), `SECURITY DEFINER`
  with a pinned `search_path`.
- RLS: vendor members read only their own entries/settlements/lines; platform admins read everything;
  there is **no** `INSERT`/`UPDATE`/`DELETE` grant — the ledger is written only by the triggers and RPCs.

### Refunds and delivery coverage (migrations 29-30, implemented locally)

- `refund_cases` records a request against one vendor suborder, with customer, guest,
  or admin source and `open`/`approved`/`rejected`/`cancelled` status.
- Customers and guests can request a refund after a suborder ships. Admins resolve
  the case with approve/reject, a refund amount, and an optional note.
- `commission_adjustments` is an append-only negative ledger keyed to one approved
  case. It reduces the shop's earned commission proportionally and caps at the
  commission still available.
- Approval is blocked while the commission is allocated to an active settlement;
  void or release the settlement first. Fully adjusted entries become `reversed`.
- `create_settlement` snapshots the net commission after adjustments, and
  `mark_settlement_paid` verifies the line still equals the entry plus adjustments.
- Guest refund RPCs are service-role-only and require the order token hash. Direct
  writes to the refund tables are not granted; all changes go through RPCs.
- Migration 29 originally added per-vendor delivery coverage at checkout through
  a trigger on `order_vendors`. Migration 73 removes that gate: Gifto ships the
  order, so vendor governorate/area lists are informational and remain stored
  and editable in the admin/vendor settings. The trigger now only requires a
  valid Egyptian governorate (same normalisation as `src/lib/governorates.ts`).
- Return policy (D-09, decided 2026-11-20): 7 days from delivery, suborder-level
  only, admin approves and the vendor inspects, return courier paid by the customer
  unless the gift is wrong/damaged (then the vendor pays), inspect-then-restock
  manually, never automatic. The terms are published on `/refund-policy` and
  `/delivery-returns` (P0-06) and the payout hold rule is written up in
  `docs/RUNBOOK_RETURNS_AND_SETTLEMENTS.md` (P0-07). Still open: no in-system
  clawback for a refund after a paid settlement (N-01), and customers cannot yet
  cancel their own open refund case in the product (N-03).

### Phase 7 inventory adjustments (implemented)

`supabase/migrations/00000000000007_inventory_adjustment.sql`:

- `inventory_movements.note` — an optional short reason attached to a movement.
- `adjust_product_stock(p_product_id, p_delta, p_note?)` — the single audited door for manual stock
  changes, restricted to the product's owners/managers (or a platform admin), `42501` otherwise. It
  locks the product row, rejects a zero/oversized delta (`22023`) and a result below zero or above
  1,000,000 (`23514`), updates `products.stock` and writes one `manual_adjustment` movement.
- After creation, **stock is no longer editable through the product form** (an intentional change);
  the form only sets opening stock, and all later changes go through the inventory page.

### Phase 11 guest checkout (implemented)

`supabase/migrations/00000000000011_guest_checkout.sql` (business rule: `docs/DECISIONS.md` D-03,
superseded on 2026-10-19):

- Guests can place a COD order without an Auth account. `orders.contact_email`,
  `orders.guest_token_hash`, `orders.idempotency_key` and `orders.public_reference` were added,
  with unique partial indexes for idempotency keys and public references.
- `place_guest_order(...)` is service-role-only and writes `user_id = NULL`. The browser generates
  a random access token; only its SHA-256 hash reaches the database. `get_guest_order(...)` returns
  an order only when the order id and token hash both match.
- The raw token lives in an HttpOnly, `SameSite=Lax`, order-scoped cookie. The guest confirmation
  page is `/orders/[id]`; authenticated history remains `/account/orders/[id]`.
- `place_order_with_idempotency(...)` keeps the authenticated path idempotent without changing the
  existing `place_order` signature or behaviour.
- `checkout_rate_limits` and `consume_checkout_quota(...)` add a service-role-only hourly checkout
  quota. RLS is enabled with no client policies by design.

### Phase 12 order-table privileges (implemented)

`supabase/migrations/00000000000012_order_table_privileges.sql` closes a default-ACL over-grant
found during hosted verification:

- `anon`, `authenticated` and `public` lose all privileges on `orders`, `order_vendors`,
  `order_items` and `inventory_movements`.
- `authenticated` keeps `SELECT` on `orders`, `order_items` and `inventory_movements`, and
  `SELECT` plus column-level `UPDATE (status, updated_at)` on `order_vendors`.
- Customers cannot update financial or identity columns such as `subtotal_minor`,
  `commission_rate` or `order_id`; vendors can still run the guarded status workflow.
- `service_role` keeps full access for the database RPCs and server-only guest checkout path.

### Phase 9B failed COD delivery (implemented and verified)

`supabase/migrations/00000000000013_failed_delivery.sql` (business rules: `docs/DECISIONS.md`
D-04/D-05; return treatment is D-09):

- A dispatched suborder can now move `shipped -> cancelled` when the COD delivery fails (customer
  refuses or is unreachable). The existing cancellation path restocks every line and writes an
  `order_cancelled` movement; `shipped_at` and `cancelled_at` preserve the fact that the failure
  happened after dispatch. No commission is earned or reversed because the suborder never reached
  `delivered`.
- A parent order whose suborders all finish with mixed outcomes becomes the parent-only
  `partially_completed` state (for example, one shop delivered and another cancelled). The
  suborder transition trigger rejects `partially_completed`, so it cannot leak into fulfilment.
- The vendor queue offers `Delivery failed - cancel and restock` after dispatch, with a browser
  confirmation before the action is submitted.

### App surface (implemented)

- Public: `/`, `/categories`, `/categories/[slug]`, `/shops`, `/shops/[slug]`,
  `/shops/[slug]/[productSlug]`.
- Customer: `/cart`, `/checkout`, `/account/orders`, `/account/orders/[id]`, and the token-gated
  guest confirmation page `/orders/[id]`.
- Vendor: `/vendor/products` (list + shop switcher), `/vendor/products/new`,
  `/vendor/products/[id]` (edit, owner-only delete), `/vendor/products/[id]/inventory` (audited
  stock adjustments + movement history), `/vendor/orders` (fulfilment queue).
  Guarded by `/vendor` in `src/proxy.ts`.
- Admin: `/admin` (vendor approval and commission, category creation),
  `/admin/orders` (oversight of every order across all shops, with a detail page
  per order showing commission per suborder and an admin status override —
  address correction is not built yet), `/admin/settlements` (settlement
  list/detail/create/paid/void, with a returns-before-payout warning on the
  detail page), and `/admin/refunds` (refund-case queue and resolution).
- Money helpers in `src/lib/money.ts` (`parseEgpToMinor`, `formatEgp`) keep all arithmetic
  in integer piastres.

**Image upload (implemented):** the `product-images` bucket is public-read with
owner/manager-scoped writes (`{vendor_id}/{product_id}/{uuid}.{ext}`), the edit
product page has an upload/manage gallery panel, and public pages render real
photos (the monogram panel remains as the graceful fallback).

### Status semantics (enforced by `place_order` / `place_guest_order`)

- `pending` — submitted, awaiting review; not public.
- `active` — approved and selling; publicly visible.
- `suspended` — blocked by admin; not public; checkout rejects its products
  (`is_public_vendor` must hold, and the product must be `active`).
- `rejected` — declined; not public.

## Architecture notes (decided direction — not yet built)

The catalog (Phase 3), the order/checkout backend (Phase 4), the checkout screens (Phase 5), the
commission ledger and settlements (Phase 6), audited inventory adjustments (Phase 7), image upload,
guest COD checkout (Phase 11), refunds (migration 30), the order audit trail (migration 28),
delivery-coverage enforcement (migration 29), legal pages (6 routes, draft content), and
sitemap/robots/Product JSON-LD (indexing off by default) are implemented. The following are
documented for direction only:

- **Catalog extras**: tags are implemented (`src/lib/tagging.ts`, occasion/tag curation in
  migration 26); product options/variants are not implemented.
- **Settlement automation**: settlements are a manual admin batch today. The cadence and payout
  direction are decided (`docs/DECISIONS.md` D-08: weekly every Sunday, vendor remits Gifto's
  commission to Gifto, "mark paid" attests receipt and requires a bank transfer reference);
  automating the cadence and recording the transfer reference are P1-05.
- **Delivery fee**: free at launch (D-06); later, a flat fee per shop, paid by the customer and
  kept by the delivering vendor, reviewed after 100 orders.
- **Subscriptions**: no subscription at launch (D-07, decided 2026-11-20) — commission-only,
  revisited after the pilot. `subscription_plans` / `vendor_subscriptions` do not exist.

## Security model

- RLS is the authorization boundary — UI hiding is never relied on.
- A vendor cannot read or mutate another vendor's private data.
- Ordinary users cannot self-assign platform-admin; vendor owners cannot grant platform-admin;
  users cannot create memberships for vendors they do not control.
- Vendor self-application goes through one audited RPC: an applicant can only create a
  `pending` vendor for themselves and cannot set `status`/`commission_rate`.
- The commission ledger is append-only to clients: it is written only by database triggers and the
  admin-only `SECURITY DEFINER` RPCs, with no `INSERT`/`UPDATE`/`DELETE` grant. Manual stock changes
  go through `adjust_product_stock`, never a direct table write.
- Privileged `SECURITY DEFINER` functions pin `search_path` and restrict `EXECUTE`.
- Orders are written only by database RPCs. Migration 12 removed the default-ACL over-grant on the
  four order tables: `anon` has no order-table privileges, and `authenticated` is read-only except
  for the guarded `order_vendors.status` / `updated_at` columns.
- Migration 19 removed the default-ACL write grants from the auto-updatable `public_vendors` view;
  `anon` and `authenticated` have `SELECT` only. The view remains intentionally `SECURITY DEFINER`
  and is still reported by the security advisor.
- **Residual risk:** Supabase's default privileges still grant ALL on *future* `public` tables to
  `anon` and `authenticated`. New tables need explicit revokes/grants, or a future migration should
  change the default ACL.

## Verification status

Everything below was actually executed unless explicitly marked otherwise; nothing here is
aspirational.

| Check | Result |
|---|---|
| P0 remediation validation (2026-11-22) | `npm run lint`, `npm run typecheck`, `npm run check:i18n` (774 calls), `npm test` (58 files / 538 tests), `npm run build`, all 17 RLS suites, and the isolated Playwright security-header lane (4/4) pass locally. No hosted access; GitHub Actions has not run this branch. |
| Recovered bundle validation (2026-11-21) | lint, typecheck, i18n (774 calls), Vitest 56 files / 520 tests, and build pass; all 17 SQL suites pass on a fresh disposable `supabase/postgres:17.11.0.003` database through the CI-equivalent `scripts/run-rls-suites.sh` path (no manual bootstrap); `.gitattributes` fresh-checkout check keeps shell scripts LF; Playwright discovery 90 tests / 13 files. No hosted access. |
| `npm run lint` | 0 errors, 0 warnings |
| `npm run typecheck` | clean |
| `npm test` | 538 passing unit tests across 58 files (2026-11-22; was 357 across 37 on 2026-11-20) |
| `npm run build` | exit 0 (all routes), including Tailwind CSS verification |
| DB suites in disposable container | All fourteen suites passed on a fresh schema after migrations 1–32 (run 2026-11-20, P0-04/P0-05; P0-02 ran thirteen suites on migrations 1–30), including `rls_order_audit_test.sql`, `rls_delivery_coverage_test.sql`, `rls_refunds_test.sql`, `rls_guest_orders_test.sql`, and `concurrency_parent_status_test.sql` |
| Migration 30 settlement regression | Full suite caught a zero-value payout regression in `mark_settlement_paid`; fixed and re-ran all thirteen suites successfully (thirteen at the time) |
| Phase 1 dashboard validation | `npm run lint`, `npm run typecheck`, `npm test` (356 at the time; 357 now, recounted 2026-11-20), and `npm run build` pass; admin orders list/detail, vendor/admin analytics, category edit/delete, and support pagination/search are implemented |
| Migrations 14-15 local apply + suites | `supabase start` applied migrations 1-15 and `seed.sql` successfully; all eight guarded suites then passed against the local Supabase CLI stack |
| Migrations 16-18 local apply + commissions suite | `supabase db reset --local` applied migrations 1-18 and `seed.sql`; updated `rls_commissions_test.sql` passed all 15 tests in the disposable container, including preserved lines, required reasons, active-allocation uniqueness, re-settlement and reversal after release |
| Phase 2B app checks | vendor finance and admin settlement list/detail/create/paid/void actions typecheck, lint, pass unit tests and build |
| Browser E2E for failed COD delivery | 11/11 checks passed against the live app and hosted DB: two-shop guest checkout, mixed terminal outcomes, failed-delivery restock, ledger, commission, guest confirmation, repeated-cancel no-op, and fixture cleanup |
| Page smoke test (`next start`, earlier) | `/`, `/categories`, `/shops`, `/cart` → 200; unknown paths → 404; `/account`, `/account/orders`, `/vendor/orders`, `/admin` → 307 to login. `/checkout` was protected then; it is now intentionally public for guests. |
| End-to-end render against hosted DB | seeded a temporary category/shop/product, confirmed all public pages rendered it (price formatted as `EGP 150.00`), then deleted the fixture |
| Current hosted state | See `docs/HOSTED_STATE.md` — the single hosted-state table. The hosted smoke-test rows below are earlier execution history, not current hosted state. |
| Hosted guest checkout smoke test (rollback-only) | `place_guest_order` created the order, suborder, item and inventory movement; stock 25→24; repeated idempotency key returned the same order; wrong token and wrong-token replay rejected; order rolled back and stock restored |
| Hosted authenticated checkout smoke test (rollback-only) | `place_order_with_idempotency` created the order; stock 15→14; vendor status update worked; `order_vendors.subtotal_minor` update blocked; anon `orders` select blocked; rolled back with zero residue |
| Hosted privilege check | `anon` has no order-table privileges; `authenticated` has select-only on orders/items/movements plus `status`/`updated_at` update on suborders; `service_role` retains full access |
| Hosted end-to-end (migrations 5–7, earlier) | seed temp shop/product → `place_order` → deliver → ledger earns `rate × subtotal` → `adjust_product_stock` records an audited movement → rolled back (no residue) |

Three limits on the current verification:

- **The broad browser E2E is a temporary harness, not a repo test suite.** It lives in
  `C:\Users\bodyo\AppData\Local\Temp\opencode\gifto-e2e` and is not wired into `npm test` or CI.
  The separate, isolated security-header Playwright lane *is* wired into CI; other
  vendor/admin/customer write paths remain covered by the DB suites rather than browser tests.
- **Default database ACLs remain broad.** Migration 12 hardened the current order tables, but
  Supabase still grants ALL on future `public` tables to `anon`/`authenticated`; every new table
  needs explicit grants or a default-ACL migration.
- **Local Supabase CLI verification needs one storage adjustment.** `supabase start` works,
  but local `storage.objects` has a `protect_objects_delete` trigger that the raw test image
  does not. For a disposable local run, disable that trigger as `supabase_admin` before the
  catalog suite, or use the raw-container workflow above. Never disable it on a hosted project.
- **Raw-container image pin matters.** For the raw-container workflow, use
  `public.ecr.aws/supabase/postgres:17.11.0.003`; the older `17.6.1.106` tag crashes its
  backend when a role is denied `EXECUTE` on a function, which aborts the orders suite.
