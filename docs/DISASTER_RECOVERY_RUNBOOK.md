# Disaster Recovery Runbook

Status: active; local-only phase; Phase 2 automation locally validated, scheduled reliability not yet observed  
Owner: Gifto operations  
Latest complete set: `20261127T125712Z`  
Latest restore-verified set: `20261126T225827Z`  
Last verified: 2026-11-27 (Phase 2 local validation; last public-schema restore was `20261126T225827Z`)

## 1. Scope

This runbook covers recovery from loss or corruption of the production Supabase
project:

- database loss or corruption;
- storage object loss;
- auth user loss;
- a bad migration or destructive data change;
- a Supabase project outage that requires restoring into a new project.

It also covers rebuilding staging, which is not backed up by the production job.

It does **not** cover:

- a Vercel-only outage (redeploy or roll back the Vercel deployment);
- a DNS outage;
- a compromised production credential (follow the incident response process and
  rotate secrets first).

## 2. Recovery objectives

| Objective | Target |
| --- | --- |
| Recovery point objective (RPO) | Up to 24 hours, based on the daily 02:00 backup |
| Recovery time objective (RTO) | 2–4 hours for a full restore to a new Supabase project, depending on storage size and DNS |
| Backup verification | Monthly local restore test; quarterly full Supabase restore drill recommended |

These are targets, not guarantees. The actual RTO depends on the backup set,
network speed, storage size, auth schema compatibility, and domain changes. The
latest successful backup is `20261127T125712Z` at 14:57:22 local. The 27/11
14:35:32 catch-up failed because Docker was unavailable; that run used the old
task action. Phase 2 adds a wrapper with Docker readiness, bounded retries, a
logon trigger, and local event/journal evidence, but no real scheduled run has
been observed since the task update. The next scheduled attempt is 28/11/2026
02:00. If it fails, the 24-hour RPO deadline is approximately 28/11/2026 14:57.
Do not treat the 24-hour RPO as guaranteed until scheduled runs are observed.

## 3. Roles and access

| Role | Responsibility |
| --- | --- |
| Incident lead | Declares the incident, approves the restore target, communicates status |
| Database operator | Runs the schema/auth/data restore and validates counts |
| Storage operator | Recreates buckets and uploads objects from the manifest |
| Application operator | Updates Vercel env vars, deploys, and runs smoke tests |
| Security/secret owner | Provides DPAPI access, rotates credentials after recovery |

Required access:

- the Windows user profile that can read the DPAPI secrets;
- the backup encryption key (`backup-encryption-key.dpapi`); in the current
  local-only phase there is no recovery file;
- the production Supabase organization (to create a target project);
- the production Vercel project;
- DNS access if the domain must move;
- the local backup set under `C:\Users\bodyo\OneDrive\GiftoBackups\sets`; OneDrive
  sync is not configured, so there is no cloud copy;
- a machine with PowerShell 7, Node.js, Docker, the Supabase CLI, `psql`, and
  `tar`.

Current local-only limitation: the owner has deferred creating the key recovery
file. If the Windows profile or DPAPI key is lost, the encrypted backup sets
cannot be decrypted. The recovery-file import procedure in section 7 is retained
for a future approved phase and must not be treated as currently available.

## 4. Decision tree

```text
Is the production Supabase project still reachable?
  ├── Yes, but data is wrong
  │     ├── Can the wrong data be corrected with a targeted SQL fix?
  │     │     ├── Yes → fix forward, take a backup, document
  │     │     └── No  → restore into a new project and switch the app
  │     └── Do not overwrite the live project in place without a verified backup
  └── No / project lost
        └── Restore into a new project and switch the app
```

Prefer restoring into a **new** Supabase project and switching the application to
it. Do not restore over the live production database unless the incident lead
explicitly approves and a verified backup exists.

## 5. Step 0 — Declare and freeze

1. Declare the incident and assign the incident lead.
2. Stop writes if the live database is still reachable:
   - put the app in maintenance mode, or
   - revoke the app's write path, or
   - pause the Vercel production deployment.
3. Preserve evidence:
   - export the current Supabase logs;
   - record the time of the incident and the last known good backup;
   - do not delete the old project, storage buckets, or Vercel deployment.
4. Notify stakeholders with the current status and the next update time.

## 6. Step 1 — Select and verify the backup set

Backup sets are under:

```text
C:\Users\bodyo\OneDrive\GiftoBackups\sets\<yyyyMMddTHHmmssZ>
```

Select the newest set that is complete and verified. The latest complete set at
the time of writing is `20261127T125712Z`. The latest restore-verified set is
`20261126T225827Z`; it is the set with the most recent recorded local restore
pass. Do not assume the newest directory is valid; verify it. The new complete
set has not been restore-tested.

```powershell
$set = 'C:\Users\bodyo\OneDrive\GiftoBackups\sets\20261126T225827Z'
Get-ChildItem -LiteralPath $set -Recurse -File |
  Select-Object FullName, Length

# Verify every file against SHA256SUMS
$ok = $true
foreach ($line in Get-Content -LiteralPath (Join-Path $set 'SHA256SUMS')) {
  if ($line -notmatch '^([0-9a-f]{64})  (.+)$') { throw "bad line: $line" }
  $expected = $Matches[1]
  $path = Join-Path $set ($Matches[2].Replace('/', '\'))
  $actual = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
  if ($actual -ne $expected) { $ok = $false; Write-Output "MISMATCH $path" }
}
if (-not $ok) { throw 'backup set failed SHA256SUMS verification' }
```

Check the metadata:

```powershell
$meta = Get-Content -LiteralPath (Join-Path $set 'manifests\backup-set.json') -Raw | ConvertFrom-Json
$meta | Select-Object created_at, project_ref, key_fingerprint, encryption
$meta.storage
$meta.counts
$meta.schema
```

Requirements:

- `project_ref` is `hqusykdyjpruysxezsrn`;
- `key_fingerprint` matches
  `C:\Users\bodyo\GiftoBackups\.secrets\backup-key-fingerprint.txt`;
- the set has `COMPLETE`, or is a documented legacy set;
- the storage manifest has the expected object count and bytes;
- the counts are plausible for the recovery point.

If the newest set fails verification, move to the previous verified set. The
verified sets are `20261126T013052Z`, `20261126T013908Z`, `20261126T101405Z`, and
`20261126T225827Z`. All 11 current sets pass `SHA256SUMS`, but only these sets have
a recorded local restore pass. The newest complete set `20261127T125712Z` has not
been restore-tested. Older sets before `20261126T013052Z` used the older
public-data dump and may fail the local restore test.

## 7. Step 2 — Decrypt into a secure temporary directory

Use a local temp directory, not OneDrive, for plaintext dumps.

In the current local-only phase there is no recovery file. If the Windows profile
or DPAPI key is unavailable, stop: the sets cannot be decrypted. The following
import procedure is future-only and requires an owner-created recovery file.

If a future approved phase provides the offline recovery file, restore it into a
new DPAPI blob on the recovery machine:

```powershell
pwsh -NoProfile -File scripts/backup/import-backup-key.ps1 `
  -RecoveryPath '<offline-media>\gifto-backup-key-recovery.json' `
  -SecretsDir 'C:\Users\bodyo\GiftoBackups\.secrets'
```

The script prompts for the recovery passphrase and prints `KEY_RESTORED` plus the
key fingerprint. Do not continue if the fingerprint does not match
`backup-set.json.key_fingerprint`. See `BACKUP_KEY_RECOVERY.md`.

```powershell
$work = 'C:\Users\bodyo\AppData\Local\Temp\gifto-dr-' + (Get-Date -Format 'yyyyMMddHHmmss')
New-Item -ItemType Directory -Path $work -Force | Out-Null

. 'C:\Users\bodyo\OneDrive\Desktop\gifto-marketplace\scripts\backup\secrets.ps1'
$env:GIFTO_BACKUP_KEY = Read-GiftoSecret 'C:\Users\bodyo\GiftoBackups\.secrets' 'backup-encryption-key.dpapi'
$repo = 'C:\Users\bodyo\OneDrive\Desktop\gifto-marketplace'

node "$repo\scripts\backup\decrypt.mjs" "$set\db\prod-public-schema.sql.enc" "$work\prod-public-schema.sql"
node "$repo\scripts\backup\decrypt.mjs" "$set\db\prod-public-data.sql.enc" "$work\prod-public-data.sql"
node "$repo\scripts\backup\decrypt.mjs" "$set\db\prod-auth-data.sql.enc" "$work\prod-auth-data.sql"
node "$repo\scripts\backup\decrypt.mjs" "$set\db\prod-storage-data.sql.enc" "$work\prod-storage-data.sql"
node "$repo\scripts\backup\decrypt.mjs" "$set\storage\prod-storage.tar.enc" "$work\prod-storage.tar"
```

Verify the decrypted files against `manifests/db-dumps-manifest.json`:

```powershell
$dumpMeta = Get-Content -LiteralPath (Join-Path $set 'manifests\db-dumps-manifest.json') -Raw | ConvertFrom-Json
foreach ($m in $dumpMeta) {
  $p = Join-Path $work $m.name
  $h = (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant()
  if ($h -ne $m.sha256) { throw "decrypted hash mismatch: $($m.name)" }
}
```

Do not copy the plaintext dumps to OneDrive, Git, chat, or email. The auth dump
contains password hashes and the storage tar contains user-uploaded images.

## 8. Step 3 — Create the target Supabase project

1. Create a new project in the same organization and region (eu-central-1).
2. Use the same PostgreSQL major version (17.x) and, if possible, the same
   Supabase platform/auth schema version.
3. Record:
   - project ref;
   - project URL;
   - anon key;
   - service role key;
   - direct database connection string (not the pooler).
4. Do not enable point-in-time recovery or replicas until the restore is verified.
5. Keep the old project running until the new one is verified.

The target project's `auth` and `storage` schemas are created by Supabase. The
public schema starts empty.

## 9. Step 4 — Restore the public schema

Use the direct connection string. Set it in the environment without echoing it:

```powershell
$env:TARGET_DB_URL = '<direct connection string>'
$psql = 'C:\Program Files\PostgreSQL\18\bin\psql.exe'
& $psql $env:TARGET_DB_URL -v ON_ERROR_STOP=1 -f "$work\prod-public-schema.sql"
```

If the schema dump fails on an extension or schema that the target does not have,
stop and inspect the error. A real Supabase target has the Supabase extensions;
the local restore test filters them only because it uses a plain PostgreSQL
container.

Do not use `ON_ERROR_STOP=0`. A partial schema is worse than a failed restore.

## 10. Step 5 — Restore auth data

The auth dump contains `auth.users`, `auth.identities`, and related auth rows. It
must be restored only into a target whose auth schema version matches the source.
If the target auth schema differs, the COPY statements may fail on missing or
renamed columns.

```powershell
$authWrapper = Join-Path $work 'auth-wrapper.sql'
@'
SET session_replication_role = replica;
\i prod-auth-data.sql
'@ | Set-Content -LiteralPath $authWrapper -Encoding utf8

Push-Location $work
try {
  & $psql $env:TARGET_DB_URL -v ON_ERROR_STOP=1 -f $authWrapper
} finally {
  Pop-Location
}
```

Notes:

- `session_replication_role = replica` disables the auth triggers for the load.
  The setting is session-local; it resets when `psql` exits.
- The dump may include transient auth tables such as sessions, refresh tokens, or
  flow state. They are stale after a restore. Users will log in again.
- Preserve the original `auth.users.id` values. The public `profiles` table and
  storage ownership reference these IDs. Do not recreate users with new IDs unless
  you also remap every public foreign key.
- If the direct auth restore fails because the target auth schema is
  incompatible, use this fallback:
  1. Create the users through the Supabase Admin API with the same IDs if the API
     supports it.
  2. If the API cannot preserve IDs, plan a data migration to remap public
     foreign keys, or use a target project with the same auth schema version.
  3. Force password resets for users whose password hashes could not be
     transferred. Never copy password hashes through unsupported channels.
- Test the auth restore in a disposable Supabase project before relying on it in
  an incident. The monthly local restore test does not cover auth.

Verify:

```sql
select count(*) from auth.users;
select count(*) from auth.identities;
```

Compare to `backup-set.json.counts.auth_users` (12 at the latest backup).

## 11. Step 6 — Restore public data

Load the public data with foreign-key triggers disabled, then validate the
constraints:

```powershell
$dataWrapper = Join-Path $work 'data-wrapper.sql'
@'
SET session_replication_role = replica;
\i prod-public-data.sql
'@ | Set-Content -LiteralPath $dataWrapper -Encoding utf8

Push-Location $work
try {
  & $psql $env:TARGET_DB_URL -v ON_ERROR_STOP=1 -f $dataWrapper
} finally {
  Pop-Location
}
```

The wrapper disables foreign-key checks during the load. It does not remove the
constraints. Validate them in a new connection:

```sql
select conname, conrelid::regclass as table_name
from pg_constraint
where contype = 'f'
  and connamespace = 'public'::regnamespace
  and not convalidated;
```

This should return zero rows. The local restore test verifies 83 foreign keys.

Verify the row counts against the set metadata:

```sql
select
  (select count(*) from public.orders) as orders,
  (select count(*) from public.order_items) as order_items,
  (select count(*) from public.order_vendors) as order_vendors,
  (select count(*) from public.products) as products,
  (select count(*) from public.vendors) as vendors,
  (select count(*) from public.profiles) as profiles,
  (select count(*) from public.categories) as categories,
  (select count(*) from public.occasions) as occasions,
  (select count(*) from public.occasion_products) as occasion_products,
  (select count(*) from public.product_images) as product_images,
  (select count(*) from public.commission_entries) as commission_entries,
  (select count(*) from public.settlements) as settlements,
  (select count(*) from public.refund_cases) as refund_cases,
  (select count(*) from public.order_status_events) as order_status_events,
  (select count(*) from public.inventory_movements) as inventory_movements,
  (select count(*) from public.product_reviews) as product_reviews;
```

Compare to `backup-set.json.counts`. At the latest backup the expected values are:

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

A future backup will have different counts; always use the set's metadata.

## 12. Step 7 — Restore storage

### 12.1 Recreate the buckets

Create three public buckets in the target project:

- `occasion-images`;
- `product-images`;
- `vendor-media`.

Review the production bucket policies and settings and recreate them. The backup
contains object bytes and storage metadata, not the bucket policy configuration.

### 12.2 Extract the tar

```powershell
Push-Location $work
try {
  & "$env:SystemRoot\System32\tar.exe" -xf prod-storage.tar
} finally {
  Pop-Location
}
```

The tar contains `prod-storage/<bucket>/<sha256>` files. It is deduplicated: 106
production objects map to 96 unique files. The manifest is the source of truth.

### 12.3 Upload every object from the manifest

The manifest fields include `bucket_id`, `name`, `sha256`, `size`, `mimetype`,
and `local_path`. For each entry, upload the file at `local_path` to the target
bucket at `name` with the service role.

PowerShell sketch:

```powershell
$service = '<target service role>'
$targetUrl = 'https://<target-ref>.supabase.co'
$manifest = Get-Content -LiteralPath "$set\manifests\prod-storage-manifest.json" -Raw | ConvertFrom-Json
$extractRoot = $work

foreach ($o in $manifest) {
  $file = Join-Path $extractRoot $o.local_path
  if (-not (Test-Path -LiteralPath $file)) { throw "missing $file" }
  $encoded = (($o.name -split '/') | ForEach-Object { [uri]::EscapeDataString($_) }) -join '/'
  $uri = "$targetUrl/storage/v1/object/$($o.bucket_id)/$encoded"
  Invoke-RestMethod -Uri $uri -Method Post `
    -Headers @{ Authorization = "Bearer $service"; apikey = $service; 'x-upsert' = 'true' } `
    -InFile $file -ContentType $o.mimetype
}
```

Uploading the same deduplicated file to multiple object names is intentional.

### 12.4 Verify storage

```sql
select bucket_id, count(*) as objects, sum((metadata->>'size')::bigint) as bytes
from storage.objects
group by bucket_id
order by bucket_id;
```

Compare to `backup-set.json.storage` and the storage manifest. The latest backup
has 106 objects and 14,317,059 bytes across 3 buckets. Spot-check a few public
image URLs.

The `prod-storage-data.sql` dump is a reference for bucket/object metadata. Do not
load it over the target's storage tables unless you have verified the target
storage schema matches and you intend to replace the metadata.

## 13. Step 8 — Recreate the Supabase project configuration

The backup does **not** include the Supabase project configuration. Recreate it
from the production project's settings (capture these settings before an incident
and store them in the operations vault):

- Auth site URL;
- redirect URL allow list;
- email templates;
- SMTP host, port, user, password, sender;
- JWT expiry and refresh token settings;
- email autoconfirm and signup settings;
- MFA settings;
- rate limits and captcha;
- external auth providers;
- auth hooks;
- database extensions and settings;
- edge functions (redeploy from the repository);
- cron jobs and scheduled tasks;
- storage bucket policies;
- API keys and allowed origins.

The new project has new anon and service role keys. Update the application
environment variables after the restore.

This configuration gap is a known risk. A configuration export should be added to
the backup process.

## 14. Step 9 — Switch the application

Preferred approach: keep the existing Vercel production project and point it at
the new Supabase project.

1. Update the production Vercel environment variables:
   - `NEXT_PUBLIC_SUPABASE_URL` = new project URL;
   - `NEXT_PUBLIC_SUPABASE_ANON_KEY` = new anon key;
   - `SUPABASE_SERVICE_ROLE_KEY` = new service role key;
   - `NEXT_PUBLIC_SITE_URL` if it changes;
   - SMTP and `CRON_SECRET` if rotated.
2. Deploy the current production commit manually. Git deployments are disabled on
   the production project.
3. Verify the deployment target is production and the build succeeds.
4. Keep the old Supabase project and the previous Vercel deployment as a
   rollback path until the new one is verified.

Alternative: create a new Vercel project and move the domain. This causes more
downtime and DNS work; use it only if the existing Vercel project is also
affected.

## 15. Step 10 — Verify the restored system

Run these checks before announcing recovery:

| Check | Expected |
| --- | --- |
| Public row counts | Match `backup-set.json.counts` |
| Auth users | Match `backup-set.json.counts.auth_users` |
| Storage objects and bytes | Match `backup-set.json.storage` |
| Foreign keys validated | Zero unvalidated public FKs |
| Login | A canary user can log in |
| Admin access | A platform admin can open the admin area |
| Product listing | Products and images load |
| Order detail | A known order opens and shows the correct items |
| Guest order lookup | A known guest reference + token works through the app |
| Email | A test notification sends through the configured SMTP |
| Cron endpoint | Authenticated with `CRON_SECRET` |
| RLS | The CI RLS suites pass against the restored project if feasible |

Do not create real orders during verification unless the incident lead approves.
Use read-only checks and a controlled test account.

## 16. Step 11 — Close the incident

1. Announce recovery and the verified recovery point.
2. Monitor errors, database connections, storage 404s, and email failures for at
   least 24 hours.
3. Rotate the credentials used during recovery:
   - the Supabase PAT;
   - the production service role if it was exposed;
   - the SMTP password if it was exposed;
   - any temporary database passwords.
4. Delete plaintext dumps and the extracted storage tar from the temp directory.
   Keep the encrypted backup set. The backup pipeline does this automatically for
   its own work directory; for a manual recovery directory, remove it explicitly:

   ```powershell
   Remove-Item -LiteralPath $work -Recurse -Force
   ```

   Filesystem deletion is not guaranteed secure erasure on an SSD.
5. Remove temporary users, roles, and network access created for the recovery.
6. Record the actual RTO/RPO, the backup set used, and every deviation from this
   runbook.
7. Update this runbook and the backup/restore docs with what was learned.
8. Schedule a full restore drill if one has not been done recently.

## 17. Rollback

If the restored system fails verification:

1. Do not delete the new project or the old project.
2. Revert the Vercel environment variables to the old Supabase project.
3. Redeploy the previous production deployment or the current commit with the old
   env vars.
4. Verify the old system is serving traffic.
5. Investigate the restore failure with the plaintext dumps still in the secure
   temp directory.
6. Do not announce recovery until the rollback is verified.

## 18. Rebuilding staging

Staging is not backed up by the production job. To rebuild it:

1. Create a new Supabase project in eu-central-1.
2. Apply all `supabase/migrations` and run the staging seed.
3. Create the two staging test users and set the admin flag with the
   `profiles_protect_platform_admin` trigger temporarily disabled.
4. Store the credentials in DPAPI.
5. Create or relink the `gifto-staging` Vercel project, set the 15 staging
   environment variables, deploy the `staging` branch, and disable deployment
   protection.
6. Verify the staging banner, `data-environment="staging"`, and `noindex`.
7. Run the staging smoke workflow.

See `STAGING_SETUP_REPORT.md` for the full setup sequence and
`STAGING_INFRASTRUCTURE_AUDIT.md` for the inventory.

## 19. Known gaps

1. The backup does not include the Supabase project configuration (auth settings,
   SMTP, edge functions, cron jobs, bucket policies). Capture and back up this
   configuration separately.
2. The monthly restore test covers the public schema and data only. Auth and
   storage restores are manual and version-sensitive.
3. A full Supabase restore drill has not been performed. Schedule one quarterly.
4. The backup encryption key is DPAPI user-scoped. The owner has deferred the
   passphrase-encrypted recovery file in the current local-only phase. If the
   Windows profile is lost, the backups are unrecoverable.
5. The daily backup depends on the Windows user session and Docker Desktop. The
   27/11 14:35 catch-up failed because Docker was unavailable and used the old
   task action. Phase 2 adds a wrapper with Docker readiness, bounded retries, a
   logon trigger, locks, journals, and event IDs, but no real scheduled run has
   been observed. Remote alerting is still absent, and the old failure's exact
   trigger source cannot be proven because Task Scheduler history was disabled
   then.
6. Retention is dry-run only. Deletion is disabled in the current phase; no
   automatic pruning is approved.
7. There is no off-site copy. Laptop loss, theft, fire, or SSD failure can destroy
   every backup set.
8. The production PAT has write access and should be rotated after the release
   work.
9. The local restore test filters Supabase-only extensions because it uses a
   plain PostgreSQL container. A real Supabase target supports them, but the
   schema restore should be tested against a real Supabase project.
10. The auth dump may contain transient session/flow tables; they are stale after
    a restore. Users must log in again.
11. Restoring auth users with new IDs would break public foreign keys. Preserve
    the original IDs or plan a remap migration.
12. Task Scheduler Operational history is enabled and the `GiftoBackup` source
    is verified, but no Gifto task-history event has been observed yet. The source
    test event is not proof that the first scheduled run will succeed.

## 20. Quick reference

| Item | Value |
| --- | --- |
| Latest complete set | `20261127T125712Z` |
| Latest restore-verified set | `20261126T225827Z` |
| Daily backup task status | Last result 1 at 27/11 14:35 (old action, Docker unavailable); manual success at 14:57; no run since Phase 2 update |
| Next scheduled attempt | 28/11/2026 02:00; if it fails, 24-hour RPO deadline approximately 28/11/2026 14:57 |
| Phase 2 automation | Wrappers with due check, lock, journal, Docker readiness, retries, and event IDs; locally tested, real scheduled run not observed |
| Task Scheduler history | Enabled; no Gifto task-history event observed yet |
| GiftoBackup event source | Present; test event ID `1000`, record `142354`, 27/11 23:21:19 local |
| Automation event IDs | `1000`/`1001` backup, `1002` lock skip, `1003` Docker, `1004` network, `1010`/`1011` restore |
| Retention | Dry-run only; deletion disabled |
| Key fingerprint | `cba15975fd468058` |
| Production project ref | `hqusykdyjpruysxezsrn` |
| Staging project ref | `gsrrvxgyvfoathchcolc` |
| Backup root | `C:\Users\bodyo\OneDrive\GiftoBackups` |
| Secrets root | `C:\Users\bodyo\GiftoBackups\.secrets` |
| Daily backup task | `Gifto Production Backup` |
| Daily task action | `scripts/backup/invoke-scheduled-backup.ps1` |
| Monthly restore task | `Gifto Restore Test` |
| Monthly task action | `scripts/restore/invoke-scheduled-restore.ps1` |
| Local restore test | `scripts/restore/run-restore-test.ps1` |
| Full backup pipeline | `scripts/backup/run-production-backup.ps1` |
| Key recovery export/import | Deferred in the current local-only phase; scripts exist for a future approved phase |
| Encryption format | AES-256-GCM, `GIFTOBK1` |
| Production schema | 71 migrations, 40 tables |
| Staging schema | 73 migrations, 41 tables |
