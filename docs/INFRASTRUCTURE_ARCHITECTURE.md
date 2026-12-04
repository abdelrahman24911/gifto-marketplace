# Infrastructure Architecture

Status: current as of 2026-11-27; Phase 2 backup automation implemented and locally validated, but no real scheduled run has been observed  
Audience: engineers and operators working on Gifto.

## 1. System context

Gifto is a Next.js marketplace deployed on Vercel with Supabase for Postgres,
Auth, and Storage. Production and staging are separate Supabase projects and
separate Vercel projects. GitHub Actions provides CI, and a Windows Task Scheduler
job produces encrypted production backups.

```mermaid
flowchart LR
  users[Customers / vendors / admins]
  gh[GitHub repository]
  ci[GitHub Actions CI]
  vercelProd[Vercel: gifto-marketplace]
  vercelStage[Vercel: gifto-staging]
  sbProd[(Supabase production)]
  sbStage[(Supabase staging)]
  smtpProd[Production SMTP]
  smtpStage[Ethereal test SMTP]
  backup[Windows backup job]
  onedrive[(OneDrive-named local backup sets)]
  dpapi[(DPAPI secrets)]

  users --> vercelProd
  users --> vercelStage
  gh --> ci
  gh --> vercelStage
  vercelProd --> sbProd
  vercelStage --> sbStage
  vercelProd --> smtpProd
  vercelStage --> smtpStage
  backup --> sbProd
  backup --> onedrive
  backup --> dpapi
```

## 2. Environments

| Concern | Production | Staging |
| --- | --- | --- |
| Purpose | real customers | QA, demos, release preview |
| Supabase project | `hqusykdyjpruysxezsrn` | `gsrrvxgyvfoathchcolc` |
| Vercel project | `gifto-marketplace` | `gifto-staging` |
| Primary URL | `https://gifto-marketplace.vercel.app` | `https://gifto-staging-git-staging-abdelrahman-acab.vercel.app` |
| Stable alias | production alias | `https://gifto-staging.vercel.app` |
| Database data | real | demo seed + synthetic orders |
| Storage | 3 production buckets | 3 staging buckets |
| Auth | production users | 2 test users + 6 demo vendor users |
| Email | production SMTP | Ethereal test SMTP |
| Indexing | allowed by production config | `noindex` |
| Environment banner | none | visible staging banner |
| Migrations | 71 | 73 |
| Git deployments | disabled | `staging` branch |
| Backup | daily encrypted backup via Phase 2 wrapper; real scheduled run not yet observed | not backed up by production job |

The staging environment is not a production clone. It has demo data, synthetic
orders, test SMTP, and two pending migrations. It is a release preview, not a
copy of production.

## 3. Application architecture

```mermaid
flowchart TB
  browser[Browser]
  next[Next.js app on Vercel]
  server[Server actions / route handlers]
  supabase[Supabase API]
  db[(Postgres + RLS)]
  auth[Supabase Auth]
  storage[Supabase Storage]
  email[SMTP]
  sentry[Sentry config in repo]

  browser --> next
  next --> server
  next --> auth
  next --> supabase
  server --> supabase
  server --> email
  supabase --> db
  supabase --> storage
  next --> sentry
```

Key properties:

- The browser uses the Supabase URL and anon key. Row Level Security is the
  primary data boundary.
- Server-side code uses the service role for privileged operations (guest order
  lookup, storage writes, admin actions). The service role is never sent to the
  browser.
- Auth is email/password through Supabase Auth. Platform admin status is stored
  in `profiles.is_platform_admin`; the `profiles_protect_platform_admin` trigger
  prevents direct changes to that flag.
- Product, occasion, and vendor media live in public Supabase Storage buckets.
- Order and vendor notifications go through SMTP.
- Guest order lookup is server-side: `get_guest_order(uuid, text)` is executable
  by the service role, not by `anon`. An anonymous direct call is denied by
  design.

## 4. Data model and migrations

The schema is defined in `supabase/migrations` and applied with the Supabase CLI.
The production database is at migration 71; staging is at 73.

```text
repo migrations (73)
  ├── applied to staging (73)
  └── applied to production (71)
        pending: 72 vendor_invitations
        pending: 73 delivery_coverage_gate
```

Migration 72 adds `public.vendor_invitations` plus three policies and two
functions. Migration 73 redefines `public.delivery_coverage_allows(...)` so
delivery coverage is informational instead of a checkout gate. Production has
neither. This is the main schema drift between the environments.

The backup set's schema counts reflect production at 71 migrations:
40 tables, 109 policies, 41 triggers, 124 functions, 1 view, 2 sequences.

## 5. CI/CD

```mermaid
flowchart LR
  dev[Developer]
  branch[feature / staging branch]
  pr[Pull request]
  ci[ci.yml]
  stagingDeploy[staging Vercel project]
  smoke[staging.yml smoke]
  prodDeploy[production Vercel deployment]

  dev --> branch
  branch --> pr
  pr --> ci
  branch --> stagingDeploy
  stagingDeploy --> smoke
  ci -->|manual release| prodDeploy
```

### 5.1 CI

`.github/workflows/ci.yml` runs on pushes and pull requests:

- lint;
- typecheck;
- i18n key guard;
- Vitest;
- production build;
- security-header Playwright checks;
- RLS suites against a disposable `supabase/postgres` container.

CI uses no production credentials.

### 5.2 Staging deployment

The `staging` branch is linked to the `gifto-staging` Vercel project. The project's
Git production branch is `main`, so the `staging` branch produces preview
deployments and a branch alias. The initial staging deployment was the project's
production-target deployment and is still served by the stable alias. Subsequent
`staging` branch pushes are preview deployments and update the branch alias. The
staging auth site URL and QA checks use the branch alias, because the stable alias
can lag the branch.

### 5.3 Production deployment

The production Vercel project's Git deployments are disabled
(`createDeployments: "disabled"`, `disableRepositoryDispatchEvents: true`). The
current production deployment is pinned to
`dpl_6AYfEG8QRkEZ5UEgaJuMMfgrEAPh`; it predates the staging work. Production
releases are manual while Git deployments are disabled. This prevents a branch
push from accidentally deploying to production.

### 5.4 Staging smoke

`.github/workflows/staging.yml` runs on `staging` pushes, manual dispatch, and
every six hours. It verifies that the anonymous staging alias returns HTTP 302 to
Vercel SSO, then uses `STAGING_BYPASS_SECRET` to fetch HTTP 200. Using
`VERCEL_TOKEN`, it also requires the branch alias to resolve to a READY deployment
from the `staging` branch and, on a push, from the pushed commit. It asserts:

- `data-environment="staging"`;
- the staging banner text;
- the `noindex` directive;
- the response does not contain production markers or the production project ref.

This catches a missing, stale, or mispointed deployment and a staging marker
regression. It is not a full end-to-end test.

## 6. Authentication and authorization

| Layer | Mechanism |
| --- | --- |
| Customer/vendor login | Supabase Auth email/password |
| Session | Supabase cookies/JWT |
| Data access | Postgres RLS policies |
| Platform admin | `profiles.is_platform_admin` |
| Admin flag protection | `profiles_protect_platform_admin` trigger |
| Guest order access | server-side service role + token hash |
| Service role | server-only environment variable |

The staging admin flag was set by temporarily disabling the protection trigger,
updating the profile, and restoring the trigger. The trigger is active again.

The staging test users are:

- `staging-shopper@gifto.test` (`a55fd784-3569-49cb-ae87-54db9d7bd8ea`);
- `staging-admin@gifto.test` (`8959b507-6b33-4675-ab66-2c5a46d000e2`).

Passwords are stored in DPAPI, not in the repository.

## 7. Storage

Production and staging each have three public buckets:

- `occasion-images`;
- `product-images`;
- `vendor-media`.

Production has 106 objects (14,317,059 bytes). The backup downloader computes
SHA-256 for every object and stores identical bytes once, producing 96 unique
files (14,168,855 bytes) and a manifest that maps all 106 objects to their files.
The storage tar in the backup contains the unique files; the manifest is the
source of truth for reconstructing objects during a restore.

The backup includes storage object bytes and storage metadata, but not the
storage API configuration or bucket policies. A full restore must recreate the
buckets and re-upload the objects from the manifest.

## 8. Email

| Environment | SMTP |
| --- | --- |
| Production | production SMTP configuration |
| Staging | `smtp.ethereal.email`, port 587, STARTTLS |
| Staging sender | staging `MAIL_FROM` |
| Staging admin recipient | `staging-admin@gifto.test` |

Staging email is test-only. Ethereal captures messages; they are not delivered to
real inboxes. The production SMTP configuration is not used by staging and was not
read or modified during the staging work.

## 9. Backup architecture

```mermaid
flowchart LR
  task[Task Scheduler: daily 02:00 + logon +5m]
  wrapper[Daily wrapper: due check, lock, retry]
  docker[Docker readiness + Supabase CLI]
  prod[(Production Supabase)]
  work[Temp work dir]
  storage[Storage download]
  enc[AES-256-GCM packaging]
  set[Encrypted backup set]
  onedrive[(OneDrive-named local folder)]
  dpapi[(DPAPI key)]
  restoreTask[Task Scheduler: monthly 03:00 + logon +5m]
  restoreWrapper[Restore wrapper]
  restore[Monthly restore test]
  pg[(postgres:17 container)]
  event[Event Log + JSONL journal]

  task --> wrapper
  wrapper --> docker
  docker --> prod
  wrapper --> work
  wrapper --> storage
  storage --> prod
  work --> enc
  storage --> enc
  dpapi --> enc
  enc --> set
  set --> onedrive
  wrapper --> event
  restoreTask --> restoreWrapper
  restoreWrapper --> event
  restoreWrapper --> restore
  restore --> set
  restore --> pg
```

Daily backup:

1. Task Scheduler starts `invoke-scheduled-backup.ps1` as the interactive user
   from the daily 02:00 trigger or the 5-minute logon trigger.
2. The wrapper checks whether the scheduled occurrence is already covered, takes
   `logs\.backup.lock`, appends to `logs\backup-runs.jsonl`, and checks/starts
   Docker through `docker-readiness.ps1`.
3. The wrapper calls `run-production-backup.ps1` with bounded retries. The pipeline
   reads the PAT from DPAPI, checks Docker, and dumps the public schema, public
   data, auth data, and storage metadata with the Supabase CLI.
4. `download-prod-storage.ps1` reads the service role from DPAPI and downloads
   every storage object, deduplicating by SHA-256.
5. `backup-production.ps1` reads the AES key from DPAPI, encrypts each dump and
   the storage tar, verifies the round trip, verifies the tar manifest, writes
   metadata and `SHA256SUMS`, and publishes the set atomically.
6. The set is written under the OneDrive-named local folder; logs are written under
   `C:\Users\bodyo\OneDrive\GiftoBackups\logs`. The wrapper writes Application
   event IDs `1000`-`1004` and returns the pipeline exit code.

Monthly restore test:

1. Task Scheduler starts `invoke-scheduled-restore.ps1` from the monthly day-1
   03:00 trigger or the 5-minute logon trigger.
2. The wrapper applies the monthly due check, takes `logs\.restore.lock`, appends
   to `logs\restore-runs.jsonl`, checks/starts Docker, and retries the existing
   restore test up to two times.
3. It calls `run-restore-test.ps1`, which calls `restore-verify.ps1`. The verifier
   selects the latest set, verifies hashes, decrypts the public schema and data,
   and loads them into a disposable `postgres:17` container.
4. It compares 16 table counts and 83 foreign keys against the backup metadata.
5. It writes a transcript, prints `RESTORE_OK` / `RESTORE_TEST_OK`, and the
   wrapper writes event IDs `1010`/`1011`.

The local restore test does not restore auth or storage data. The full disaster
recovery procedure is in `DISASTER_RECOVERY_RUNBOOK.md`.

Task Scheduler Operational history is enabled and the `GiftoBackup` Application
event source is verified, but no Gifto task-history event has been observed yet.
No remote alert is configured. The wrappers and Docker startup path are covered by
isolated tests, not by a real scheduled run; the next attempt is 28/11/2026 02:00.

## 10. Trust boundaries

| Boundary | What crosses it | Protection |
| --- | --- | --- |
| Browser → Vercel | user input, session cookies | HTTPS, Supabase auth |
| Browser → Supabase | anon key, RLS-scoped queries | RLS, anon key only |
| Server → Supabase | service role | server-only env var |
| Operator → production | PAT, service role | DPAPI, read-only operations |
| Backup → OneDrive-named local folder | encrypted dumps and storage tar | AES-256-GCM; sync not configured, so no cloud copy |
| Backup → Event Log/journal | run status, set path, sanitized error | no keys, tokens, or passwords |
| Backup key | DPAPI blob | Windows user scope |
| Staging → production | none at runtime | separate projects and keys |
| CI → production | none | CI uses disposable Postgres, no production secrets |

The staging runtime cannot read or write production: it has its own Supabase URL
and keys. The only cross-boundary access is the operator's backup and audit
tooling, which reads production and writes only to the local backup root.

## 11. Failure domains

| Failure | Impact | Mitigation |
| --- | --- | --- |
| Vercel production outage | production site down | Vercel status; manual rollback to a previous deployment |
| Supabase production outage | app data unavailable | Supabase status; restore from backup to a new project |
| Staging outage | QA blocked | Rebuild staging from migrations/seed |
| Docker not running | daily backup fails | wrapper checks and attempts `docker desktop start`; bounded retries; real scheduled run not yet observed |
| Windows machine off | daily backup missed | daily and logon triggers plus `StartWhenAvailable`; remote alert not configured |
| DPAPI profile lost | encrypted backups unreadable | offline key copy (currently a gap) |
| PAT revoked | dumps fail | create a new PAT and re-store in DPAPI |
| Backup set corrupt | restore fails | SHA256SUMS and round-trip verification; use another set |
| Schema drift | staging not a production sign-off | apply pending migrations; re-run backups |

## 12. Observability

- Backup and restore transcripts:
  `C:\Users\bodyo\OneDrive\GiftoBackups\logs\backup-*.log` and `restore-*.log`.
- Append-only automation journals:
  `C:\Users\bodyo\OneDrive\GiftoBackups\logs\backup-runs.jsonl` and
  `restore-runs.jsonl`.
- Single-instance locks:
  `C:\Users\bodyo\OneDrive\GiftoBackups\logs\.backup.lock` and `.restore.lock`.
- Application event IDs: `1000`/`1001` backup success/failure, `1002` lock skip,
  `1003` Docker timeout, `1004` network failure, `1010`/`1011` restore
  success/failure. The `GiftoBackup` source is present.
- Task Scheduler Operational history is enabled. No Gifto task-history event has
  been observed yet; the first real scheduled run is still pending.
- No remote alert is configured. Local status files and journals are the current
  evidence.
- Vercel deployment logs and status: Vercel dashboard/CLI.
- Supabase logs: Supabase dashboard.
- CI: GitHub Actions.
- Sentry configuration exists in the repository. No staging-specific Sentry
  project was configured in this work; confirm whether staging errors are
  reported and where before relying on staging for error triage.

## 13. Architecture decisions

1. **Separate Supabase projects, not a shared database with a schema prefix.**
   This gives a hard credential and data boundary at the cost of duplicating
   migrations and seed data.
2. **Separate Vercel projects, not preview deployments of the production
   project.** This keeps staging env vars, domains, and deployment protection
   separate. The production project's Git deployments are disabled as an extra
   guard.
3. **Staging is seeded, not cloned from production.** No production PII enters
   staging. The tradeoff is that staging data volumes and edge cases differ from
   production.
4. **Staging is ahead of production by two migrations.** This makes staging a
   preview of pending changes, but it means staging is not a byte-for-byte
   production sign-off until the migrations are applied to production.
5. **Backups are encrypted before being written outside the work directory.**
   The sets are under a OneDrive-named local folder, but sync is not configured,
   so there is currently no cloud copy. The DPAPI key is a single point of
   failure; an offline key copy is required.
6. **The restore test is local and disposable.** It is fast and safe, but it
   covers the public schema/data only. Auth and storage restore are manual
   runbook steps.
7. **Storage is content-addressed in the backup.** This saves space for duplicate
   images, at the cost of a manifest-driven restore step.
8. **Scheduled tasks run wrappers as the interactive user.** This is required for
   DPAPI current-user secrets and Docker Desktop, at the cost of depending on the
   user session. The wrappers add due checks, locks, journals, Docker startup,
   retries, and event IDs; the first real scheduled run is still pending.

## 14. Open items

1. Apply migrations 72 and 73 to production in a controlled release window.
2. Add a migration-parity check to the release checklist or CI.
3. Create an offline copy of the backup encryption key.
4. Rotate the production PAT after the release work.
5. Review and remove the stray preview deployment in the production Vercel
   project if it is not needed.
6. Implement retention deletion only after explicit owner approval; the approved
   policy is currently dry-run only.
7. Add remote alerting for missed or failed backup and restore runs; the current
   evidence is local Event Log, journals, and status files.
8. Confirm staging Sentry/error-reporting behavior.
9. Consider a full staging E2E suite; the current smoke workflow checks
   reachability and staging markers only.
10. Keep the staging test-user passwords and guest order token in DPAPI and out
    of the repository.
11. Observe the first real scheduled run at 28/11/2026 02:00 and record its
    result; scheduled reliability is not proven until then.
12. Perform a full restore drill covering auth and storage; the monthly local
    test covers public schema/data only.
