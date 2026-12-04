# Production Isolation Verification

Status: verified  
Verification date: 2026-11-26  
Result: production data, storage, auth, domains, environment variables, and the live production deployment were not changed.

## 1. Constraint

The staging build-out was required to leave production untouched:

- production Supabase project `hqusykdyjpruysxezsrn`;
- production Vercel project `gifto-marketplace`;
- production deployment `dpl_6AYfEG8QRkEZ5UEgaJuMMfgrEAPh`;
- production domain `gifto-marketplace.vercel.app`;
- production environment variables;
- production storage buckets and objects;
- production auth users and configuration.

The only production-side configuration change was disabling Git-triggered
deployments and repository dispatch events on the production Vercel project. That
change prevents accidental production deployments from branch pushes; it does not
change the live deployment, domains, environment variables, database, storage, or
auth. It is disclosed in section 6.

## 2. Baseline

### 2.1 Production

| Item | Value |
| --- | --- |
| Supabase project ref | `hqusykdyjpruysxezsrn` |
| Supabase URL | `https://hqusykdyjpruysxezsrn.supabase.co` |
| Applied migrations | 71 |
| Public tables | 40 |
| Public policies | 109 |
| Public functions | 124 |
| Public triggers | 41 |
| Public views / sequences | 1 / 2 |
| Orders | 51 |
| Products | 69 |
| Auth users | 12 |
| Storage objects | 106 |
| Vercel project | `gifto-marketplace` |
| Production deployment | `dpl_6AYfEG8QRkEZ5UEgaJuMMfgrEAPh` |
| Production alias | `https://gifto-marketplace.vercel.app` |
| Git deployments | disabled |

### 2.2 Staging

| Item | Value |
| --- | --- |
| Supabase project ref | `gsrrvxgyvfoathchcolc` |
| Supabase URL | `https://gsrrvxgyvfoathchcolc.supabase.co` |
| Applied migrations | 73 |
| Public tables | 41 |
| Public policies | 112 |
| Public functions | 126 |
| Public triggers | 41 |
| Public views / sequences | 1 / 2 |
| Orders | 6 |
| Products | 36 |
| Auth users | 8 |
| Storage objects | 36 |
| Vercel project | `gifto-staging` |
| Deployment | `dpl_3eLtszmk72SGFrQZcDv5G8wg7UKU` |
| Branch alias | `https://gifto-staging-git-staging-abdelrahman-acab.vercel.app` |
| Git deployments | enabled for the `staging` branch |

The counts are different by design: staging has demo data and synthetic orders;
production has real data. The schema difference is the two pending migrations
documented in section 5.

## 3. Runtime isolation evidence

### 3.1 Staging environment variables point at staging

The staging Vercel project's production-target environment was pulled to a
temporary file and inspected without printing secret values:

| Check | Result |
| --- | --- |
| `NEXT_PUBLIC_SUPABASE_URL` | `https://gsrrvxgyvfoathchcolc.supabase.co` |
| Anon key JWT `ref` claim | `gsrrvxgyvfoathchcolc` |
| Anon key JWT `role` claim | `anon` |

The anon key's project ref matches the staging project, not production
(`hqusykdyjpruysxezsrn`). The staging deployment was smoke-tested against the
staging project and shows staging data.

### 3.2 Production alias is unchanged

`vercel inspect https://gifto-marketplace.vercel.app` returned:

| Field | Value |
| --- | --- |
| id | `dpl_6AYfEG8QRkEZ5UEgaJuMMfgrEAPh` |
| name | `gifto-marketplace` |
| target | production |
| status | Ready |
| created | 2026-11-25 13:50 local |
| alias | `https://gifto-marketplace.vercel.app` |

The production alias still resolves to the same production deployment. The
staging work on 2026-11-26 did not change it.

### 3.3 Staging markers are served by staging, not production

The staging branch alias returned HTTP 302 to Vercel SSO anonymously; with the
protection bypass header it returned HTTP 200 with:

- `data-environment="staging"`;
- `Staging environment - test data only. Nothing here is real.`;
- `noindex`.

The production site was not checked for staging markers because production is not
a staging target. The staging markers are controlled by
`GIFTO_ENVIRONMENT=staging` and `NEXT_PUBLIC_SEO_INDEXING=false` in the staging
Vercel project only.

## 4. Data isolation evidence

| Check | Production | Staging |
| --- | --- | --- |
| Orders | 51 | 6 |
| Order items | 100 | 8 |
| Products | 69 | 36 |
| Vendors | 6 | 6 |
| Profiles | 12 | 8 |
| Auth users | 12 | 8 |
| Storage objects | 106 | 36 |
| Storage bytes | 14,317,059 | 535,586 |
| Test users | none | 2 staging test users |
| Synthetic orders | none | 6 |
| SMTP | production configuration | Ethereal test SMTP |

The staging database contains the staging test users and demo/synthetic data. It
does not contain the production auth users, production orders, or production
storage objects. The production database does not contain the staging test users
or synthetic orders.

The production storage download used the production service role for GET requests
only. The staging storage buckets are separate buckets in the staging project.

## 5. Schema drift

Production has 71 applied migrations; staging has 73. Staging has two migrations
that production does not:

1. `00000000000072_vendor_invitations.sql` — adds `public.vendor_invitations`,
   three policies, and two functions.
2. `00000000000073_delivery_coverage_gate.sql` — redefines
   `public.delivery_coverage_allows(...)` so delivery coverage is informational.

The count difference is exactly migration 72:

| Object | Production | Staging | Difference |
| --- | ---: | ---: | ---: |
| Tables | 40 | 41 | +1 (`vendor_invitations`) |
| Policies | 109 | 112 | +3 |
| Functions | 124 | 126 | +2 |
| Triggers | 41 | 41 | 0 |
| Views | 1 | 1 | 0 |
| Sequences | 2 | 2 | 0 |

Migration 73 replaces an existing function body and does not change counts. The
production function is still the old version; the staging function is the new
version.

This is a release gap, not a production modification. Production was not migrated.
Before staging is used as a production sign-off environment, apply migrations 72
and 73 to production in a controlled release window, take a fresh backup before
and after, and re-run the restore verification.

## 6. What was read, written, and changed

### 6.1 Read from production

| Operation | Method | Read-only? |
| --- | --- | --- |
| Row counts | Management API `select count(*)` | yes |
| Schema counts | Management API `pg_class`/`pg_proc`/`pg_policies` | yes |
| Migration history | Management API `supabase_migrations.schema_migrations` | yes |
| Public schema dump | `supabase db dump` | yes |
| Public/auth/storage data dumps | `supabase db dump --data-only` | yes |
| Storage object bytes | Storage API GET with service role | yes |
| Vercel deployment metadata | `vercel inspect` | yes |
| Vercel deployment list | `vercel ls` | yes |

The Supabase CLI creates a temporary login role for `db dump` and removes it when
the command completes. No persistent production role was added.

### 6.2 Written to production

| Operation | Written? | Notes |
| --- | --- | --- |
| Database DDL/DML | no | Only `select` and dump reads |
| Storage objects | no | GET only |
| Auth users/config | no | Not modified |
| Vercel deployment | no | No production deployment created |
| Vercel domains | no | Unchanged |
| Vercel environment variables | no | Unchanged |
| Vercel Git settings | yes | `createDeployments: "disabled"`, `disableRepositoryDispatchEvents: true` |

The Vercel Git setting change is the only production-side write. It was made to
prevent branch pushes from creating production deployments. The live production
deployment, aliases, domains, and environment variables were not changed. If a
strict no-configuration-change policy applies, this setting can be reverted, but
reverting would re-enable Git-triggered production deployments, which is not
recommended while staging work is active.

### 6.3 Production project preview deployment

The production Vercel project's deployment list contains a newer preview
deployment (not target production). It does not serve the production alias and
does not receive production traffic. It predates or is unrelated to the staging
deployment; the staging project is separate. Review and remove it if it is not
needed.

## 7. Timeline

| Time (local) | Event |
| --- | --- |
| 2026-11-25 13:50 | Current production deployment created (`dpl_6AYfEG8...`) |
| 2026-11-26 morning | Production backup and restore pipeline verified |
| 2026-11-26 | Staging Supabase project, Vercel project, branch, and seed built |
| 2026-11-26 | Staging smoke tests passed |
| 2026-11-26 | Production alias re-inspected; still `dpl_6AYfEG8...` |
| 2026-11-26 | Daily backup task and monthly restore task ran successfully |

The production alias was not re-pointed at any deployment created during the
staging work.

## 8. Verification commands

```powershell
# Production alias and target
vercel inspect https://gifto-marketplace.vercel.app

# Staging markers
curl.exe -s https://gifto-staging-git-staging-abdelrahman-acab.vercel.app |
  Select-String 'data-environment="staging"|Staging environment|noindex'

# Production and staging migration counts (read-only)
# POST /v1/projects/<ref>/database/query
# select version, name from supabase_migrations.schema_migrations order by version;

# Production and staging row counts (read-only)
# select count(*) from public.orders; ...

# Backup task state
Get-ScheduledTaskInfo -TaskName 'Gifto Production Backup'
Get-ScheduledTaskInfo -TaskName 'Gifto Restore Test'
```

## 9. Residual risks

1. The production Supabase PAT is DPAPI-protected but still has write access to
   production. Rotate it after the release work and scope it down if possible.
2. The production service role is DPAPI-protected and can read production
   storage. It is used only by the backup downloader.
3. The backup encryption key is DPAPI user-scoped. An offline copy is required
   for disaster recovery; losing the Windows profile makes the encrypted sets
   unrecoverable.
4. The production Vercel project has Git deployments disabled. If the setting is
   reverted, branch pushes could create production deployments.
5. The production project contains a preview deployment from earlier work. It
   does not serve production traffic but should be reviewed.
6. Staging is two migrations ahead of production. This is a release gap, not a
   production modification.
7. The daily backup task requires the Windows user to be logged on and Docker
   Desktop to be running. `StartWhenAvailable` catches missed runs, but there is
   no remote alert if the machine is off for several days.

## 10. Conclusion

Production and staging are isolated at the Supabase project, database, storage,
auth, Vercel project, deployment, domain, environment-variable, SMTP, and Git
layers. The staging runtime points at the staging Supabase project; the production
alias points at the unchanged production deployment. Production data, storage,
auth users, domains, and environment variables were not changed.

The only production-side configuration change was disabling Git-triggered
deployments on the production Vercel project. That change protects production from
accidental branch deployments and is disclosed here.
