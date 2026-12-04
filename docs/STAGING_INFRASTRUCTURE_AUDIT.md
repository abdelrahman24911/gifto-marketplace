# Staging Infrastructure Audit

Status: complete  
Audit date: 2026-11-26  
Scope: production and staging Supabase, Vercel, GitHub, storage, auth, domains, CI, and backups.

## 1. Purpose

This audit records the infrastructure that exists after the staging build-out, the
isolation boundaries between production and staging, and the known gaps that must
be addressed before staging is treated as a release gate.

The production constraint for this work was absolute: production data, storage,
domains, environment variables, and the live production deployment were not to be
changed. The only production-side configuration change was disabling Git-triggered
deployments on the production Vercel project as a safety measure; the live
production deployment, aliases, domains, and environment variables were not changed.

## 2. Production inventory

### 2.1 Supabase

| Item | Value |
| --- | --- |
| Project ref | `hqusykdyjpruysxezsrn` |
| Project URL | `https://hqusykdyjpruysxezsrn.supabase.co` |
| Region | eu-central-1 |
| PostgreSQL | 17.x |
| Applied migrations | 71 |
| Public tables | 40 |
| Public policies | 109 |
| Public triggers | 41 |
| Public functions | 124 |
| Public views | 1 |
| Public sequences | 2 |
| Storage buckets | `occasion-images`, `product-images`, `vendor-media` (all public) |
| Storage objects | 106 objects, 14,317,059 bytes |
| Auth users | 12 |

Production row counts at the latest verified backup (`20261126T101405Z`):

| Table | Rows |
| --- | ---: |
| orders | 51 |
| order_items | 100 |
| order_vendors | 57 |
| products | 69 |
| vendors | 6 |
| profiles | 12 |
| categories | 8 |
| occasions | 6 |
| occasion_products | 59 |
| product_images | 70 |
| commission_entries | 26 |
| settlements | 4 |
| refund_cases | 0 |
| order_status_events | 106 |
| inventory_movements | 109 |
| product_reviews | 0 |
| auth.users | 12 |
| storage.objects | 106 |

### 2.2 Vercel

| Item | Value |
| --- | --- |
| Project | `gifto-marketplace` |
| Project ID | `prj_OtIMmEmX01CpjAi0n1Dwe0R3wIiE` |
| Org ID | `team_5vTgIQ6Fd18L7CTmK2weAIWi` |
| Live production deployment | `dpl_6AYfEG8QRkEZ5UEgaJuMMfgrEAPh` |
| Production URL | `https://gifto-marketplace.vercel.app` |
| Production target | production |
| Git deployments | disabled (`createDeployments: "disabled"`) |
| Repository dispatch | disabled (`disableRepositoryDispatchEvents: true`) |

The live production alias was inspected after the staging work and still resolves
to `dpl_6AYfEG8QRkEZ5UEgaJuMMfgrEAPh` (target production). A newer preview
deployment exists in the production project, but it is not the production alias and
does not serve production traffic.

## 3. Staging inventory

### 3.1 Supabase

| Item | Value |
| --- | --- |
| Project ref | `gsrrvxgyvfoathchcolc` |
| Project URL | `https://gsrrvxgyvfoathchcolc.supabase.co` |
| Org | `bkudojjytwfwpkhpaunh` |
| Region | eu-central-1 |
| PostgreSQL | 17.12 |
| Applied migrations | 73 |
| Public tables | 41 |
| Public policies | 112 |
| Public triggers | 41 |
| Public functions | 126 |
| Public views | 1 |
| Public sequences | 2 |
| Storage buckets | `occasion-images`, `product-images`, `vendor-media` |
| Storage objects | 36 (product-images) |
| Storage bytes | 535,586 |
| Auth users | 8 |

Staging row counts (after the demo seed and synthetic orders):

| Table | Rows |
| --- | ---: |
| orders | 6 |
| order_items | 8 |
| order_vendors | 8 |
| products | 36 |
| vendors | 6 |
| profiles | 8 |
| categories | 8 |
| occasions | 6 |
| occasion_products | 36 |
| product_images | 36 |
| commission_entries | 1 |
| order_status_events | 7 |
| inventory_movements | 9 |
| auth.users | 8 |
| storage.objects | 36 |

Staging auth users are the two test accounts plus six demo vendor accounts:

| User | ID | Role |
| --- | --- | --- |
| `staging-shopper@gifto.test` | `a55fd784-3569-49cb-ae87-54db9d7bd8ea` | shopper |
| `staging-admin@gifto.test` | `8959b507-6b33-4675-ab66-2c5a46d000e2` | platform admin |

Passwords are stored in Windows DPAPI at
`C:\Users\bodyo\GiftoBackups\.secrets\staging-test-users.dpapi`. They are not
recorded in this document or in the repository.

### 3.2 Staging auth configuration

| Setting | Value |
| --- | --- |
| Site URL | `https://gifto-staging-git-staging-abdelrahman-acab.vercel.app` |
| Redirect allow list | staging aliases plus localhost |
| Email autoconfirm | enabled |
| SMTP | Ethereal test SMTP |
| Production auth config | not modified |

The `profiles_protect_platform_admin` trigger blocks direct changes to
`profiles.is_platform_admin` unless the trigger is disabled. The staging admin flag
was set with the trigger temporarily disabled and then the trigger was restored.

### 3.3 Vercel

| Item | Value |
| --- | --- |
| Project | `gifto-staging` |
| Project ID | `prj_5XwiMYMTL9qPB5lgEGMRuAuMO0UZ` |
| Git repo | `abdelrahman24911/gifto-marketplace` (`repoId 1423505089`) |
| Git production branch | `main` |
| Initial deployment | `dpl_3eLtszmk72SGFrQZcDv5G8wg7UKU` |
| Stable alias | `https://gifto-staging.vercel.app` |
| Branch alias | `https://gifto-staging-git-staging-abdelrahman-acab.vercel.app` |
| Deployment protection | SSO Deployment Protection enabled; anonymous requests return 302 to Vercel SSO; smoke uses a Protection Bypass for Automation secret (verified 2026-12-04) |
| Environment variables | 15 (Production and Preview targets) |

Staging environment variable names:

- `NEXT_PUBLIC_SUPABASE_URL`
- `NEXT_PUBLIC_SUPABASE_ANON_KEY`
- `SUPABASE_SERVICE_ROLE_KEY`
- `NEXT_PUBLIC_SITE_URL`
- `SMTP_HOST` = `smtp.ethereal.email`
- `SMTP_PORT` = `587`
- `SMTP_SECURE` = `false`
- `SMTP_USER`
- `SMTP_PASS`
- `MAIL_FROM`
- `MAIL_ADMIN_TO` = `staging-admin@gifto.test`
- `SMTP_TIMEOUT_MS` = `10000`
- `CRON_SECRET`
- `GIFTO_ENVIRONMENT` = `staging`
- `NEXT_PUBLIC_SEO_INDEXING` = `false`

Secret values are stored as Vercel encrypted environment variables. The staging
service role, SMTP credentials, and cron secret are not production values.

The stable alias `gifto-staging.vercel.app` points at the initial staging
deployment. The branch alias `gifto-staging-git-staging-...` is the alias that
tracks the latest `staging` branch deployment; use the branch alias for QA and as
the auth site URL. The initial deployment is the staging project's
production-target deployment; the project's Git production branch is `main`, so
subsequent `staging` branch pushes are preview deployments and update the branch
alias.

### 3.4 Staging presentation controls

Verified in the served HTML:

- `data-environment="staging"`
- `Staging environment - test data only. Nothing here is real.`
- `noindex` robots directive
- `GIFTO_ENVIRONMENT=staging`
- `NEXT_PUBLIC_SEO_INDEXING=false`

The staging site is therefore visibly marked and excluded from indexing.

## 4. GitHub and CI

| Item | Value |
| --- | --- |
| Repository | `abdelrahman24911/gifto-marketplace` |
| Local repo | `C:\Users\bodyo\OneDrive\Desktop\gifto-marketplace` |
| Current local branch | `demo-readiness-stabilization` @ `1b813d4` |
| Staging branch | `staging` @ `d50b5c0` |
| CI workflow | `.github/workflows/ci.yml` on all pushes and PRs |
| Staging smoke workflow | `.github/workflows/staging.yml` on `staging`, manual dispatch, and every 6 hours |

The CI workflow runs lint, typecheck, i18n key guard, Vitest, production build,
security-header Playwright checks, and the RLS suites on a disposable
`supabase/postgres` container. It uses no production credentials.

The staging smoke workflow requires the anonymous staging branch alias to return
HTTP 302 to Vercel SSO, then uses a Protection Bypass for Automation secret to
fetch HTTP 200 and verify the banner, environment marker, `noindex`, and
deployment freshness (READY, `staging` branch, pushed commit).

## 5. Schema drift between production and staging

This is the most important audit finding.

| Item | Production | Staging |
| --- | ---: | ---: |
| Applied migrations | 71 | 73 |
| Public tables | 40 | 41 |
| Public policies | 109 | 112 |
| Public functions | 124 | 126 |
| Public triggers | 41 | 41 |
| Public views | 1 | 1 |
| Public sequences | 2 | 2 |

Staging has applied two migrations that production has not:

1. `00000000000072_vendor_invitations.sql`
   - Adds `public.vendor_invitations`.
   - Adds three policies: owner read, owner insert, owner update.
   - Adds two functions: `list_my_vendor_invitations()` and
     `accept_vendor_invitation(uuid)`.
2. `00000000000073_delivery_coverage_gate.sql`
   - Redefines `public.delivery_coverage_allows(...)` so delivery coverage no
     longer gates checkout; any valid Egyptian governorate is accepted.
   - Does not change table, policy, function, trigger, view, or sequence counts.

The staging environment is therefore a preview of the pending migrations, not a
byte-for-byte copy of the production schema. This is intentional and production
was not migrated. Before staging is used as a release gate, apply migrations 72
and 73 to production in a controlled release window, take a fresh backup before
and after the migration, and re-run the restore verification.

## 6. Backup and restore state

| Item | Value |
| --- | --- |
| Backup root | `C:\Users\bodyo\OneDrive\GiftoBackups` |
| Secrets root | `C:\Users\bodyo\GiftoBackups\.secrets` |
| Encryption | AES-256-GCM, format magic `GIFTOBK1` |
| Key storage | Windows DPAPI, `backup-encryption-key.dpapi` |
| Key fingerprint | `cba15975fd468058` |
| Latest verified set | `20261126T101405Z` |
| Local restore result | `RESTORE_OK 20261126T101405Z` |
| Daily backup task | `Gifto Production Backup`, 02:00 local, last result 0 |
| Monthly restore task | `Gifto Restore Test`, day 1 at 03:00 local, last result 0 |

The backup set contains the public schema, public data, auth data, storage
metadata, and the storage object bytes. The backup is encrypted before it is
written to OneDrive; the encryption key is not in OneDrive.

## 7. Isolation matrix

| Boundary | Production | Staging | Isolated? |
| --- | --- | --- | --- |
| Supabase project | `hqusykdyjpruysxezsrn` | `gsrrvxgyvfoathchcolc` | yes |
| Database | production data | seeded demo data | yes |
| Storage buckets | production buckets | separate staging buckets | yes |
| Auth users | production users | staging test/demo users | yes |
| Vercel project | `gifto-marketplace` | `gifto-staging` | yes |
| Production alias | `gifto-marketplace.vercel.app` | n/a | yes |
| Staging aliases | n/a | `gifto-staging...` | yes |
| Environment variables | production values | staging values | yes |
| SMTP | production mail | Ethereal test mail | yes |
| Git deployment | disabled | linked to `staging` branch | yes |
| Backups | production snapshots | not backed up by production job | yes |

## 8. Known gaps and risks

1. Schema drift: staging is two migrations ahead of production (section 5).
2. The stable staging alias can lag the `staging` branch; use the branch alias
   for current staging code.
3. The daily backup task runs only when the Windows user is logged on and Docker
   Desktop is running. `StartWhenAvailable` catches missed runs, but there is no
   remote alert if the machine is off for several days.
4. The backup encryption key is DPAPI user-scoped. Losing the Windows profile or
   the DPAPI blob makes every encrypted backup unrecoverable. A separate offline
   copy of the key is required for real disaster recovery.
5. The local restore test uses a plain `postgres:17` container and filters
   Supabase-only extensions. It verifies the public schema and data; it does not
   restore auth or storage data and is not a full Supabase project restore.
6. The local restore test filters `supabase_vault`, `pg_net`, `pg_graphql`,
   `pgjwt`, and `pgsodium` from the schema because those extensions are not in
   the plain PostgreSQL image. This is a test-environment adaptation, not a
   backup modification.
7. The production PAT is now stored in DPAPI
   (`supabase-access-token.dpapi`); the previous plaintext token file was
   removed. The token still has write access to production; it should be rotated
   after the release work and scoped down if the Management API supports it.
8. The staging database password DPAPI blob is unreadable; staging SQL is
   performed through the Management API. This is not blocking, but it means the
   staging direct connection password cannot be recovered from DPAPI.
9. The production database password is unavailable; `supabase db dump` uses a
   temporary login role created through the Management API. Docker must be
   running for dumps.
10. Superseded backup sets remain in the backup root. Sets before
    `20261126T013052Z` used a public-data dump that also contained auth data and
    may fail the local restore test. Use the latest verified set for restores.
11. The production Vercel project contains a preview deployment from earlier
    work; it does not serve production traffic, but it should be reviewed and
    removed if it is not needed.
12. There is no automated production migration parity check in CI. The staging
    drift was found by comparing `supabase_migrations.schema_migrations`; add
    this check to the release checklist.

## 9. Verification commands

Use these read-only checks to re-audit the environment:

```powershell
# Production alias and target
vercel inspect https://gifto-marketplace.vercel.app

# Staging alias and banner
curl.exe -s https://gifto-staging-git-staging-abdelrahman-acab.vercel.app |
  Select-String 'data-environment="staging"|noindex'

# Migration parity (requires the DPAPI PAT helper)
. .\scripts\backup\secrets.ps1
$pat = Read-GiftoPat 'C:\Users\bodyo\GiftoBackups\.secrets'
# POST /v1/projects/<ref>/database/query with:
# select version, name from supabase_migrations.schema_migrations order by version;

# Backup task state
Get-ScheduledTaskInfo -TaskName 'Gifto Production Backup'
Get-ScheduledTaskInfo -TaskName 'Gifto Restore Test'
```

## 10. Conclusion

Production and staging are isolated at the Supabase, Vercel, storage, auth, SMTP,
environment-variable, and domain layers. Production data and the live production
deployment were not changed. Staging is healthy, visibly marked, non-indexed, and
backed by a verified local backup/restore process.

Staging is currently two migrations ahead of production. That is the main release
gap to close before using staging as a production sign-off environment.
