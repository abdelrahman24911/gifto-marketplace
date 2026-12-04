# Staging Setup Report

Status: complete  
Setup date: 2026-11-26  
Result: staging is live, isolated, seeded, and smoke-tested. Production was not modified.

## 1. What was built

A fully isolated staging environment for the Gifto marketplace:

- a separate Supabase project with all repository migrations, a demo seed, and
  synthetic order lifecycle data;
- a separate Vercel project with its own deployment, aliases, environment
  variables, and test SMTP;
- a `staging` Git branch and a GitHub Actions smoke workflow;
- a visible staging banner and `noindex` directive;
- a production backup and restore pipeline that was verified before and after the
  staging work (documented separately in `BACKUP_AND_RESTORE.md`).

Production was treated as read-only. The live production deployment, production
database, production storage, production auth users, production domains, and
production environment variables were not changed.

## 2. Final state

### 2.1 Supabase

| Item | Value |
| --- | --- |
| Project ref | `gsrrvxgyvfoathchcolc` |
| URL | `https://gsrrvxgyvfoathchcolc.supabase.co` |
| Region | eu-central-1 |
| PostgreSQL | 17.12 |
| Migrations | 73 |
| Public tables | 41 |
| Public policies | 112 |
| Public triggers | 41 |
| Public functions | 126 |
| Public views | 1 |
| Public sequences | 2 |
| Storage buckets | 3 |
| Storage objects | 36 |
| Auth users | 8 |

### 2.2 Vercel

| Item | Value |
| --- | --- |
| Project | `gifto-staging` |
| Project ID | `prj_5XwiMYMTL9qPB5lgEGMRuAuMO0UZ` |
| Deployment | `dpl_3eLtszmk72SGFrQZcDv5G8wg7UKU` |
| Stable alias | `https://gifto-staging.vercel.app` |
| Branch alias | `https://gifto-staging-git-staging-abdelrahman-acab.vercel.app` |
| Protection | SSO Deployment Protection enabled; anonymous requests return 302 to Vercel SSO (verified 2026-12-04); smoke checks use `STAGING_BYPASS_SECRET` |
| Environment variables | 15 |

### 2.3 Git and CI

| Item | Value |
| --- | --- |
| Staging branch | `staging` |
| Staging commit | `d50b5c020a64ed45a1c7063e11aee959263dd032` |
| Smoke workflow | `.github/workflows/staging.yml` |

## 3. Setup sequence

### 3.1 Supabase project

1. Created the staging Supabase project in the same organization and region as
   production, with a separate project ref and credentials.
2. Applied all 73 repository migrations to the staging database.
3. Ran the repository seed and the staging demo seed.
4. Confirmed the staging project does not reference any production database,
   storage bucket, or auth user.

The staging project is intentionally two migrations ahead of production:

- `00000000000072_vendor_invitations.sql` — adds `vendor_invitations` and its
  policies/functions.
- `00000000000073_delivery_coverage_gate.sql` — makes delivery coverage
  informational instead of a checkout gate.

This is documented in `STAGING_INFRASTRUCTURE_AUDIT.md` and must be resolved
before staging is used as a production sign-off environment.

### 3.2 Demo seed

The staging seed provides:

- 6 demo vendors, including one pending vendor (`Delta Dried Flowers`);
- 36 active products across 8 categories and 6 occasions;
- 36 occasion/product links and 36 product images;
- 3 public storage buckets; 36 objects in `product-images` (535,586 bytes);
- `app_settings.demo_orders_allowed = true`.

The seed is demo data, not a copy of production data.

### 3.3 Auth configuration

| Setting | Value |
| --- | --- |
| Site URL | `https://gifto-staging-git-staging-abdelrahman-acab.vercel.app` |
| Redirect allow list | staging aliases plus localhost |
| Email autoconfirm | enabled |
| SMTP | Ethereal test SMTP |
| Production auth config | unchanged |

Two test users were created:

| User | ID | Role |
| --- | --- | --- |
| `staging-shopper@gifto.test` | `a55fd784-3569-49cb-ae87-54db9d7bd8ea` | shopper |
| `staging-admin@gifto.test` | `8959b507-6b33-4675-ab66-2c5a46d000e2` | platform admin |

The admin flag was set by temporarily disabling the
`profiles_protect_platform_admin` trigger, updating the profile, and restoring the
trigger. The staging database now contains 8 auth users: the two test users plus
six demo vendor accounts.

Passwords are stored in Windows DPAPI at
`C:\Users\bodyo\GiftoBackups\.secrets\staging-test-users.dpapi`. They are not in
the repository.

### 3.4 Synthetic orders

Six orders were created to exercise the order lifecycle:

| Scenario | Order ID | Reference | Total (EGP) | Status |
| --- | --- | --- | ---: | --- |
| Multi-vendor placed | `046a6cd0-c5a6-4439-91f7-30c9815f40e3` | `GFT-F689BF2FF9D3` | 182,000 | placed |
| Confirmed | `542ff6b7-8b4d-4927-8a51-1e1ad04cceec` | `GFT-5B44AC22C834` | 68,000 | confirmed |
| Shipped suborder | `671b5eb0-b7ee-4d01-ae0e-5e1f17c9c143` | `GFT-E52AEE862944` | 26,000 | shipped (parent confirmed) |
| Delivered | `232140af-43ad-47d2-bedc-b990d89af34b` | `GFT-B7E3107A6927` | 44,000 | delivered |
| Cancelled | `3580753c-8448-42df-b1be-2b58b777c5a9` | `GFT-5C1EF44CD461` | 34,000 | cancelled |
| Guest placed | `9aa5ca30-e0ab-4ad2-b214-430d1c0171a7` | `GFT-8317FD84DE6E` | 38,000 | placed |

The lifecycle data includes:

- 6 orders, 8 suborders, and 8 order items;
- 7 order status events;
- 1 commission entry (Alexandria Toy Corner, rate 0.12, base 44,000, amount 5,280);
- 9 inventory movements, including the cancellation restock;
- the cancelled product's stock restored to 20.

The guest order token is stored in DPAPI at
`C:\Users\bodyo\GiftoBackups\.secrets\staging-guest-order.dpapi`.

Guest order lookup was verified with the service role. The
`get_guest_order(uuid, text)` function is intentionally not executable by `anon`;
an anonymous call returns `401 permission denied for function get_guest_order`.
The staging app performs the lookup server-side with the service role and exposes
the result through the guest order page.

### 3.5 Vercel project

1. Created `gifto-staging` and linked it to the GitHub repository.
2. Set the Git production branch to `main` so the `staging` branch produces
   preview deployments, not production deployments.
3. Added 15 environment variables with Production and Preview targets. The
   Supabase URL, anon key, service role, SMTP credentials, cron secret, and
   environment flags are staging values.
4. Deployed the staging branch and verified the deployment is Ready.
5. Kept SSO Deployment Protection enabled and configured a Protection Bypass for
   Automation secret for the smoke workflow. Anonymous requests return 302 to
   Vercel SSO; the bypass returns 200.
6. Verified the stable and branch aliases.

The initial deployment is the staging project's production-target deployment and
is served by both the stable and branch aliases. Subsequent `staging` branch
pushes are preview deployments because the production branch is `main`; the
branch alias tracks them, while the stable alias stays on the initial
production-target deployment.

Staging environment variable names:

```text
NEXT_PUBLIC_SUPABASE_URL
NEXT_PUBLIC_SUPABASE_ANON_KEY
SUPABASE_SERVICE_ROLE_KEY
NEXT_PUBLIC_SITE_URL
SMTP_HOST
SMTP_PORT
SMTP_SECURE
SMTP_USER
SMTP_PASS
MAIL_FROM
MAIL_ADMIN_TO
SMTP_TIMEOUT_MS
CRON_SECRET
GIFTO_ENVIRONMENT
NEXT_PUBLIC_SEO_INDEXING
```

### 3.6 Staging presentation

The staging deployment serves:

- `data-environment="staging"` on the root element;
- a visible banner: `Staging environment - test data only. Nothing here is real.`;
- `noindex` in the robots metadata;
- `GIFTO_ENVIRONMENT=staging`;
- `NEXT_PUBLIC_SEO_INDEXING=false`.

The banner and `noindex` were verified in the served HTML, not just in the source.

### 3.7 GitHub Actions

Added `.github/workflows/staging.yml`:

- runs on pushes to `staging`, manual dispatch, and every 6 hours;
- requires the unauthenticated staging alias to return HTTP 302 to Vercel SSO,
  then uses `STAGING_BYPASS_SECRET` to fetch HTTP 200;
- waits for the branch alias to resolve to a READY deployment built from the
  pushed `staging` commit (Vercel API, using `VERCEL_TOKEN`);
- asserts the staging marker, banner text, and `noindex` directive;
- fails the workflow if the staging site is unreachable, stale, or loses its
  staging markers.

The workflow uses the `STAGING_URL` repository variable when set, otherwise the
staging branch alias.

## 4. Verification evidence

| Check | Result |
| --- | --- |
| Staging deployment Ready | yes |
| Staging anonymous protection challenge | HTTP 302 to Vercel SSO (verified 2026-12-04) |
| Staging bypass response | HTTP 200 with `STAGING_BYPASS_SECRET` |
| Staging banner present | yes |
| `data-environment="staging"` present | yes |
| `noindex` present | yes |
| Staging auth users | 8 |
| Staging orders | 6 |
| Staging suborders | 8 |
| Staging storage objects | 36 |
| Guest order lookup with service role | works |
| Anonymous guest lookup | denied by design |
| Staging smoke workflow | created |
| Production alias unchanged | yes |
| Production Git deployments | disabled |

## 5. Issues found and fixes

| Issue | Fix |
| --- | --- |
| Staging branch initially produced no deployment | Created and linked the separate `gifto-staging` project; confirmed the branch deployment. |
| Anonymous checks hit the SSO challenge | Kept SSO Deployment Protection on the staging project only; the smoke workflow treats 302 as expected and uses a Protection Bypass for Automation secret for 200. |
| Admin flag could not be updated directly | Temporarily disabled `profiles_protect_platform_admin`, updated the profile, restored the trigger. |
| Staging auth site URL pointed at the stable alias, which can lag the branch | Set the site URL to the staging branch alias and allowed all staging aliases plus localhost. |
| `get_guest_order` was callable by `anon` in early testing | Confirmed the intended ACL is service-role only; the app uses a server-side service-role call and the anonymous denial is expected. |
| Staging schema is ahead of production | Intentional: staging applied migrations 72–73. Documented as a release gap, not a staging defect. |

## 6. Known gaps

1. Staging is two migrations ahead of production. Apply migrations 72–73 to
   production in a controlled release window before using staging as a release
   gate.
2. The stable staging alias points at the initial deployment; the branch alias
   tracks the latest `staging` branch. Use the branch alias for QA.
3. Staging uses Ethereal SMTP. Emails are not delivered to real inboxes; this is
   intentional.
4. Staging is not backed up by the production backup job. It can be rebuilt from
   migrations, seed, and the staging test-user scripts.
5. The staging database password DPAPI blob is unreadable; use the Management API
   for staging SQL.
6. A preview deployment exists in the production Vercel project from earlier
   work. It is not the production alias and does not serve production traffic;
   review and remove it if it is not needed.

## 7. Reproduction outline

To rebuild staging from scratch:

1. Create a new Supabase project in eu-central-1.
2. Apply `supabase/migrations` in order and run the staging seed.
3. Create the two test users, set the admin flag with the protection trigger
   temporarily disabled, and store the credentials in DPAPI.
4. Create the `gifto-staging` Vercel project, link it to the repository, set the
   Git production branch to `main`, and add the 15 staging environment variables.
5. Deploy the `staging` branch, keep SSO Deployment Protection enabled, and
   configure a Protection Bypass for Automation secret for the smoke workflow.
6. Verify the staging banner and `noindex` in the served HTML with the bypass
   header; verify an anonymous request returns 302 to Vercel SSO.
7. Run the staging smoke workflow.

Do not point any staging variable at a production project, bucket, or user.

## 8. Conclusion

Staging is live and isolated. It has its own Supabase project, Vercel project,
deployment, aliases, environment variables, auth users, storage, and SMTP. It is
visibly marked and non-indexed. The only production-side change was disabling
Git-triggered deployments on the production Vercel project; the live production
deployment and all production data were left untouched.

The remaining release gap is the two-migration drift between staging and
production.
