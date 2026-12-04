# Backup and Restore

Status: local-only phase; Phase 2 automation implemented and locally validated; scheduled reliability not yet observed; retention dry-run only  
Latest complete set: `20261127T125712Z`  
Latest restore-verified set: `20261126T225827Z`  
Last verification: 2026-11-27 (Phase 2 local validation; no real scheduled run since the task update)  
Automatic 02:00 backup: last recorded task result is `1` from the old 27/11 14:35:32 run; next attempt 28/11 02:00; no run observed since Phase 2  
Task Scheduler history and `GiftoBackup` event source: enabled and verified; no Gifto task-history event observed yet

## 1. What is backed up

The production backup captures:

- the complete `public` schema;
- all `public` table data;
- `auth` schema data (users, identities, and related auth rows);
- `storage` schema data (bucket and object metadata);
- the bytes of every object in the production storage buckets.

Production storage buckets: `occasion-images`, `product-images`, `vendor-media`.
At the latest backup there were 106 objects (14,317,059 bytes) in 3 buckets.
The downloader deduplicates identical bytes by SHA-256, so the backup contains
96 unique files (14,168,855 bytes) plus a manifest that maps all 106 objects to
their content-addressed files.

The backup does **not** include:

- the Supabase project configuration (auth settings, SMTP, API keys, edge
  functions, cron jobs);
- Vercel project settings or environment variables;
- the staging project;
- the encryption key (it is stored separately in Windows DPAPI).

## 2. Where it lives

| Item | Path |
| --- | --- |
| Backup root | `C:\Users\bodyo\OneDrive\GiftoBackups` |
| Backup sets | `C:\Users\bodyo\OneDrive\GiftoBackups\sets\<yyyyMMddTHHmmssZ>` |
| Logs | `C:\Users\bodyo\OneDrive\GiftoBackups\logs` |
| Secrets | `C:\Users\bodyo\GiftoBackups\.secrets` |
| Work directory | `C:\Users\bodyo\AppData\Local\Temp\opencode\gifto-backup-work` |

The backup root is inside a OneDrive-named folder, but the OneDrive process is not
running and sync is not configured on this machine. Completed sets are local-only.
The secrets directory is outside OneDrive and is not synchronized. Off-site copying
is not implemented and is deferred for the current phase; see
`OFFSITE_BACKUP_PROPOSAL.md`. Do not enable OneDrive sync without an owner decision.

## 3. Encryption and secrets

| Secret | Storage | Notes |
| --- | --- | --- |
| Backup encryption key | `backup-encryption-key.dpapi` | 32-byte AES key, DPAPI user scope |
| Key fingerprint | `backup-key-fingerprint.txt` | First 8 bytes of SHA-256, not secret |
| Production service role | `prod-service_role.dpapi` | Used for storage download |
| Supabase Management PAT | `supabase-access-token.dpapi` | Used for dumps and metadata queries |
| Staging test users | `staging-test-users.dpapi` | Staging only |
| Staging guest order token | `staging-guest-order.dpapi` | Staging only |

DPAPI entropy: `gifto-backups-v2`. DPAPI scope: current Windows user. The blobs
cannot be read by another user or on another machine.

The backup encryption format is AES-256-GCM with the magic header `GIFTOBK1`
(8 bytes), a 12-byte IV, the ciphertext, and a 16-byte authentication tag.
`scripts/backup/encrypt.mjs` and `scripts/backup/decrypt.mjs` implement the
streaming format. The key is passed to Node through the `GIFTO_BACKUP_KEY`
environment variable as base64 and is never written to disk in plaintext.

The previous plaintext PAT file `supabase-access-token.txt` was deleted after the
PAT was moved to `supabase-access-token.dpapi`. `scripts/backup/secrets.ps1`
prefers the DPAPI blob and falls back to the `.txt` file only if it exists.

The key fingerprint at the latest backup is `cba15975fd468058`. The backup script
refuses to write a set if the key does not match the stored fingerprint.

The DPAPI blob is the only key in the current local-only phase. The owner has
explicitly deferred creating or exporting the passphrase-encrypted recovery file.
If the Windows profile is lost, the encrypted sets cannot be decrypted. The export
and import scripts remain implemented and tested with an ephemeral key, but the
real recovery file must not be created yet. See `BACKUP_KEY_RECOVERY.md`.

## 4. Backup set contents

```text
sets/<stamp>/
  db/
    prod-public-schema.sql.enc
    prod-public-data.sql.enc
    prod-auth-data.sql.enc
    prod-storage-data.sql.enc
  storage/
    prod-storage.tar.enc
  manifests/
    backup-set.json
    db-dumps-manifest.json
    prod-storage-manifest.json
    prod-storage-summary.json
  README.txt
  COMPLETE
  SHA256SUMS
```

`manifests/backup-set.json` records the project ref, creation time, key
fingerprint, encryption, storage totals, row counts, schema counts, and tool
versions. `manifests/db-dumps-manifest.json` records the plaintext and encrypted
sizes and SHA-256 for each dump. `manifests/prod-storage-manifest.json` maps each
bucket/object name to a local content-addressed file and its SHA-256.
`SHA256SUMS` covers every file in the set except itself. `COMPLETE` is a small
marker written only after all checks pass and is covered by `SHA256SUMS`. Sets
created before the marker was added are treated as legacy but still pass hash
verification. `scripts/backup/verify-backup-sets.ps1` verifies every set without
restoring it.

The backup script performs these checks before publishing a set:

1. Every dump exists and is non-empty.
2. Every dump and the storage tar encrypt and decrypt back to the same SHA-256.
3. Every storage manifest file is present in the tar and the tar has no
   unexpected files.
4. Every storage object is extracted from the tar and its SHA-256 matches the
   manifest.
5. The storage summary object and byte counts match the manifest.
6. The key fingerprint matches the stored fingerprint.
7. `SHA256SUMS` is generated over the final set, then `COMPLETE` is written.

A set is assembled under a temporary `.staging-*` directory and renamed only
after all checks pass. A failed `.staging-*` directory is removed; the older
failed set `20261126T012251Z` is retained for investigation. The all-set verifier
treats `.staging-*` directories as a failure and reports legacy sets separately.

## 5. Schedule

| Task | Schedule | Action | Last actual result |
| --- | --- | --- | --- |
| `Gifto Production Backup` | Daily 02:00 local | `scripts/backup/invoke-scheduled-backup.ps1` | 2026-11-27 14:35:32, result 1 (old action, Docker unavailable); manual 14:57:22 success, set `20261127T125712Z`; no run since the Phase 2 task update |
| `Gifto Restore Test` | Day 1 of each month at 03:00 local | `scripts/restore/invoke-scheduled-restore.ps1` | 2026-11-27 01:03:03, result 0; `RESTORE_OK`; no run since the Phase 2 task update |

Phase 2 task changes were applied on 2026-11-27 at 19:51:15 UTC (21:51 local).
Both tasks now call wrappers as the interactive Windows user. The daily 02:00
trigger and the monthly day-1 03:00 trigger were preserved. Both tasks also have a
logon trigger with a 5-minute delay, `RestartCount=2`,
`RestartInterval=PT15M`, `MultipleInstances=IgnoreNew`,
`StartWhenAvailable=True`, `WakeToRun=False`, and `ExecutionTimeLimit=PT2H`.
`RunOnlyIfNetworkAvailable` and `RunOnlyIfIdle` are false. The tasks still depend
on the interactive user session because DPAPI current-user secrets and Docker
Desktop require it.

The wrappers add:

- a due check based on the most recent scheduled occurrence plus a 5-minute grace;
  a successful status after that occurrence skips the run, while `-Force` bypasses
  the check and `-DryRun` records a skip without locking or running the pipeline;
- a single-instance lock at `logs\.backup.lock` or `logs\.restore.lock`;
- an append-only journal at `logs\backup-runs.jsonl` or
  `logs\restore-runs.jsonl`, including stale-running recovery;
- Docker readiness before the existing pipeline: check the daemon with
  `docker version`, try `docker desktop start --timeout 300`, fall back to
  `Docker Desktop.exe` only when the CLI start command is unavailable, and poll
  for up to 300 seconds;
- bounded retries: backup up to 3 attempts and restore up to 2 attempts, 60 seconds
  apart, preserving the child exit code;
- Application event IDs `1000`/`1001` (backup success/failure), `1002` (lock skip),
  `1003` (Docker timeout), `1004` (network failure), and `1010`/`1011` (restore
  success/failure).

Docker AutoStart remains false. The wrapper does not change Docker AutoStart, WSL,
services, contexts, or power settings. Task Scheduler Operational history is now
enabled, and the `GiftoBackup` Application event source is present; a test event
(ID `1000`, record `142354`) was written at 2026-11-27 23:21:19 local. No Gifto
task-history event has been observed yet, so the first real scheduled run remains
the end-to-end evidence. No remote alert is configured.

On 27/11/2026 at 14:35:32 a catch-up run using the old action failed with result 1
because the Docker daemon was unavailable. It did not create a set. The exact
trigger source for that run cannot be proven because Task Scheduler history was
disabled at the time. A manual run at 14:57:22 succeeded with set
`20261127T125712Z`. The tasks have not run since the Phase 2 wrapper update, so
scheduled reliability is not yet proven. Next runs at the time of writing:
28/11/2026 02:00 and 01/12/2026 03:00. If the 28/11 attempt fails, the 24-hour RPO
deadline is approximately 28/11/2026 14:57.

The daily task does not run the restore test; the monthly task does. To run a
backup and restore test together:

```powershell
pwsh -NoProfile -File scripts/backup/run-production-backup.ps1 -RunRestoreTest
```

## 6. Manual backup

Prerequisites:

- Docker Desktop is running (the Supabase CLI uses a temporary Postgres container
  for `db dump`).
- The Supabase CLI is installed (`C:\Users\bodyo\AppData\Roaming\npm\supabase.ps1`).
- Node.js is installed.
- The DPAPI secrets exist in `C:\Users\bodyo\GiftoBackups\.secrets`.

Run the full pipeline:

```powershell
pwsh -NoProfile -File scripts/backup/run-production-backup.ps1
```

Useful switches:

| Switch | Effect |
| --- | --- |
| `-SkipDumps` | Reuse the existing dumps in the work directory |
| `-SkipStorage` | Reuse the existing storage download |
| `-RunRestoreTest` | Run the local restore verification after the backup |
| `-KeepWorkDir` | Leave plaintext work artifacts for debugging; cleanup is skipped |
| `-WorkDir <path>` | Use a different work directory |
| `-BackupRoot <path>` | Write sets and logs somewhere else |
| `-SecretsDir <path>` | Read DPAPI blobs from somewhere else |
| `-ProdRef <ref>` | Target a different project (do not use for production) |

The pipeline writes a transcript to
`C:\Users\bodyo\OneDrive\GiftoBackups\logs\backup-<stamp>.log`, writes
`logs\last-backup-run.json`, and prints `BACKUP_PIPELINE_OK <set path>` on success.
The Docker preflight is inside the main failure handler. A missing Docker daemon
prints `BACKUP_PIPELINE_FAILED Docker daemon is not running; start Docker Desktop
and retry.`, writes `status: failed` with a redacted error, returns a nonzero exit
code, and does not create a set.

Verify every set without restoring it:

```powershell
pwsh -NoProfile -File scripts/backup/verify-backup-sets.ps1
```

The verifier prints `SET_OK` for a complete set, `SET_OK_LEGACY` for a set without
`COMPLETE`, and a failure for any hash, coverage, metadata, or staging problem.

The pipeline removes the plaintext dumps, storage download, manifest, logs, and
`.verify-*`, `.download-*`, and `.backup-*.tar` artifacts from the work directory
in a `finally` block on both success and failure. Use
`scripts/backup/cleanup-production-workdir.ps1` to remove leftovers from an
interrupted run. This is filesystem deletion, not secure erasure on an SSD.

Run only the packaging step after the dumps and storage are already in the work
directory. Packaging also removes the plaintext work artifacts on completion; use
`-KeepWorkDir` only for debugging and clean up manually afterwards:

```powershell
pwsh -NoProfile -File scripts/backup/backup-production.ps1
```

Run only the storage download:

```powershell
pwsh -NoProfile -File scripts/backup/download-prod-storage.ps1
```

The storage downloader retries each object up to three times, checks the expected
size from `storage.objects.metadata`, computes SHA-256, and reuses an existing
file with the same hash. It writes the manifest and summary used by the backup
script.

## 7. Local restore test

The local restore test is a repeatable smoke test. It decrypts the public schema
and public data from the latest set (or a named set), starts a disposable
`postgres:17` Docker container, loads the schema and data, and compares row counts
and key constraints against the backup metadata.

```powershell
pwsh -NoProfile -File scripts/restore/run-restore-test.ps1
```

To test a specific set:

```powershell
pwsh -NoProfile -File scripts/restore/restore-verify.ps1 `
  -BackupSet 'C:\Users\bodyo\OneDrive\GiftoBackups\sets\20261126T225827Z'
```

The restore test:

- verifies every file in the set against `SHA256SUMS`;
- decrypts the schema and data and checks their SHA-256 against the dump manifest;
- starts `postgres:17` with `shared_preload_libraries=pg_stat_statements` and
  `wal_level=logical`;
- creates the `extensions`, `vault`, and `auth` schemas, the `pg_trgm` extension,
  and the `supabase_realtime` publication needed by the dump;
- filters the Supabase-only extensions `supabase_vault`, `pg_net`,
  `pg_graphql`, `pgjwt`, and `pgsodium` that are not present in the plain
  PostgreSQL image;
- loads the public schema, then the public data with
  `SET session_replication_role = replica;`;
- compares 16 public table counts and the 83 foreign keys against the metadata;
- verifies the public schema counts (tables, policies, triggers, functions, views,
  sequences).

It does **not** restore `auth` or `storage` data, and it does not upload storage
objects. Those steps are covered by the full disaster recovery runbook.

Before loading, the test waits for the disposable Postgres instance with two
successful `select 1` probes 2 seconds apart. This avoids a race where
`pg_isready` reports ready while the init-phase server is shutting down.

The monthly task runs this test, writes
`C:\Users\bodyo\OneDrive\GiftoBackups\logs\restore-<stamp>.log`, and writes
`logs\last-restore-run.json`. A passing run prints `RESTORE_OK <stamp>` and
`RESTORE_TEST_OK`; a failing run prints `RESTORE_TEST_FAILED <reason>`. The
failed run is retained in its log; the status file is overwritten by the next run.

## 8. Verified results

| Set | Result | Notes |
| --- | --- | --- |
| `20261126T011430Z` | `RESTORE_OK` | After the count/schema array normalization |
| `20261126T013052Z` | `RESTORE_OK` | After the extensions/publication/public-data fixes |
| `20261126T013908Z` | `RESTORE_OK` | Daily task run |
| `20261126T101405Z` | `RESTORE_OK` | Prior canonical set, DPAPI-only PAT |
| `20261126T225827Z` | `RESTORE_OK` | Latest restore-verified set, `COMPLETE` marker |
| `20261127T125712Z` | Not restore-tested | Latest complete set; manual backup after the failed catch-up |

The latest restore-verified set reports 16 public table counts and 83 foreign keys
verified, with schema counts `tables=40, policies=109, triggers=41, functions=124,
views=1, sequences=2`. That reflects the production schema at 71 migrations.

All 11 current sets pass `SHA256SUMS` verification. Two are complete sets with
`COMPLETE`; the other nine are legacy sets. The all-set verifier reports
`SUMMARY total=11 ok=2 legacy=9 failed=0 staging=0`.

Local-only phase checks on 2026-11-27:

| Check | Result |
| --- | --- |
| Ephemeral-key recovery export/import | `KEY_RECOVERY_TEST_OK`; wrong passphrase and tampered ciphertext rejected |
| Recovery CLI export/import | `CLI_KEY_RECOVERY_TEST_OK` after deleting the original DPAPI blob and fingerprint |
| Recovery-file repository guard | Export refused an in-repo output path before reading the key |
| Packaging cleanup with dummy artifacts | `CLEANUP_OK removed=9`; only non-production files remained |
| Real work-directory cleanup | `CLEANUP_OK removed=14`; no `prod-*` artifacts remained |
| Extra plaintext schema copy | Exact production schema copy removed after hash match |
| Latest-set source hashes | All four work-directory dumps matched the set manifest before deletion |
| Daily task catch-up run | 2026-11-27 14:35:32, result 1; old action, Docker daemon unavailable; no set |
| Manual backup after failure | 2026-11-27 14:57:22, result 0; set `20261127T125712Z` |
| Monthly task actual run | 2026-11-27 01:03:03, result 0; `RESTORE_OK 20261126T225827Z` |
| All-set verification | `SUMMARY total=11 ok=2 legacy=9 failed=0 staging=0` |
| Restore startup race | First run failed with `database system is shutting down`; stable probe fix; rerun passed |
| Post-backup work directory | `CLEANUP_OK removed=7`; no `prod-*`, `prod-storage`, `.verify-*`, `.download-*`, or `.backup-*.tar`; 28 staging/test files remain |
| Backup hardening tests | 15 tests, 0 failures; preflight Docker failure writes `failed` and no set; success path preserved |
| Phase 2 automation tests | 26 tests, 0 failures; fake Docker and fake backup/restore scripts; no real Docker start or backup/restore |
| PowerShell parser checks | All 21 `.ps1` files under `scripts` parsed with 0 failures |
| Phase 2 task configuration | Both wrappers, daily/monthly triggers, 5-minute logon triggers, restart 2/PT15M, `IgnoreNew`, `StartWhenAvailable=True`, `WakeToRun=False`, `PT2H` verified |
| Task Scheduler history | `IsEnabled=True`; no Gifto task-history event observed yet |
| GiftoBackup event source | Source/provider present; test event ID `1000`, record `142354`, 2026-11-27 23:21:19 local |
| Retention dry-run | `sets=11 complete=2 legacy=9 invalid=0 unexpected=0 protected=11 eligible=0 deleted=0 manifest_loaded=True manifest_unknown=0`; no set deleted |
| Real run after Phase 2 update | Not performed; no backup or restore pipeline executed |

## 9. Restore history and fixes

The restore test initially failed for five reasons, all fixed:

1. `$meta.counts` and `$meta.schema` were single-element arrays after JSON
   deserialization, so property access returned null. Both are now normalized to
   the first element.
2. The schema dump referenced the `extensions` and `vault` schemas, which a plain
   PostgreSQL container does not have. The test now creates them before loading
   the schema.
3. The schema dump expected the `supabase_realtime` publication, which a plain
   container does not have. The test now creates it and starts PostgreSQL with
   `wal_level=logical`.
4. The public data dump originally included auth data, so the restore test failed
   on `auth.flow_state`. The dump now uses `--schema public`; auth data is a
   separate dump.
5. `pg_isready` could report ready while the disposable Postgres init server was
   shutting down for restart, producing `FATAL: the database system is shutting
   down`. The test now requires two successful `select 1` probes 2 seconds apart.

The test also starts PostgreSQL with `shared_preload_libraries=pg_stat_statements`
and filters the unsupported extensions listed above.

## 10. Troubleshooting

| Symptom | Cause | Action |
| --- | --- | --- |
| `Docker daemon is not running` | Docker Desktop is closed | The wrapper attempts to start Docker; if it still fails, start Docker Desktop and re-run |
| `DOCKER_NOT_READY` or Docker timeout | Docker did not become ready within 300 seconds | Check Docker Desktop, WSL, and event ID `1003`; re-run manually after Docker is ready |
| `BACKUP_SKIPPED_LOCK` / `RESTORE_SKIPPED_LOCK` | Another wrapper instance holds the lock | Check the journal and lock file; do not delete a live lock |
| `BACKUP_SKIPPED_NOT_DUE` | A successful run already completed after the scheduled occurrence | Use `-Force` only for an intentional extra run |
| `EVENTLOG_SKIPPED source-missing` | The `GiftoBackup` source is unavailable | Create the source from an elevated shell before relying on event evidence |
| `BACKUP_PIPELINE_FAILED` | The pipeline failed before or during packaging | Read the safe error and transcript; `last-backup-run.json` should be `failed` |
| `supabase CLI not found` | CLI not on PATH | Install it or adjust the fallback path |
| `missing secret ...` | DPAPI blob absent | Restore the blob from the secrets backup |
| `backup key fingerprint does not match` | Wrong or replaced key | Stop; do not overwrite the set. Restore the original key |
| `backup hash mismatch` | Corrupt or partial set | Re-download the set; do not restore it |
| `schema "extensions" does not exist` | Old restore test version | Use the current `restore-verify.ps1` |
| `publication "supabase_realtime" does not exist` | Old restore test version | Use the current `restore-verify.ps1` |
| `relation "auth.flow_state" does not exist` | Public data dump included auth | Use a set from `20261126T013052Z` onward |
| `FATAL: the database system is shutting down` | Restore started during Postgres init/restart | Use the current `restore-verify.ps1`; it waits for two stable probes |
| `RESTORE_TEST_FAILED` | See the restore log | Read `logs/restore-<stamp>.log`; fix before trusting the set |

## 11. Security and retention

- The backup contains production PII (customer names, addresses, phone numbers,
  order history) and auth password hashes. Treat every set as sensitive.
- The database dumps and storage tar are encrypted, but set manifests such as
  `prod-storage-manifest.json` are plaintext metadata and can contain object
  names. Keep the entire backup root on encrypted media and restrict access.
- Keep the DPAPI key off OneDrive and out of Git. The current local-only phase has
  no recovery file; if the Windows profile is lost, the encrypted sets cannot be
  decrypted. The export/import mechanism is implemented and tested but must not
  be used until the owner approves a future phase.
- The work-directory cleanup deletes plaintext files but cannot guarantee secure
  erasure on an SSD because of wear leveling and TRIM. BitLocker status could not
  be verified without administrator access.
- The production PAT and service role are DPAPI-protected and are not in the
  repository. The PAT still has write access to production and should be rotated
  after the release work.
- Retention dry-run is implemented; deletion is disabled in the current phase.
  Current inventory: 11 sets, 157.68 MiB (165,341,334 bytes), average 14.33
  MiB/set; C: free 282.11 GiB. Approved policy: latest complete, hash-valid backup
  per UTC calendar day in the latest 90 UTC days, and latest per UTC month in the
  latest 12 UTC months. All 11 current sets are protected by the manifest,
  latest-set, latest-complete, daily/monthly window, or restore evidence. `-Apply`
  and `-ConfirmDelete` fail closed; a future deletion phase requires explicit
  owner approval; see `LOCAL_BACKUP_RETENTION.md`.
- Phase 2 automation journals contain run IDs, timestamps, status, set paths, and
  sanitized errors; they do not contain keys, tokens, or passwords. The lock files
  contain a PID and process start time. Treat both as operational metadata and
  keep them on the local backup root.
- Task Scheduler Operational history is enabled and the `GiftoBackup` Application
  source is verified, but no Gifto task-history event has been observed yet. The
  source test event is not proof that the first scheduled run will succeed.
- Laptop-only risk: no off-site copy means theft, fire, or SSD failure can destroy
  every set; there is no remote failure alert. Do not enable OneDrive sync without
  an owner decision.
- All 11 current sets pass `SHA256SUMS`. Sets before `20261126T013052Z` used the
  older public-data dump and may fail the local restore test. Use the latest
  restore-verified set for restores, or verify the latest complete set first.

## 12. Related documents

- `DISASTER_RECOVERY_RUNBOOK.md` — full restore to a new Supabase project,
  including auth and storage.
- `PRODUCTION_ISOLATION_VERIFICATION.md` — evidence that the backup work did not
  modify production.
- `BACKUP_KEY_RECOVERY.md` — future offline key recovery procedure and test
  evidence; deferred in the current phase.
- `LOCAL_BACKUP_RETENTION.md` — approved 90 UTC calendar days + 12 UTC calendar
  months policy, protected manifest, dry-run implementation, and tests.
- `OFFSITE_BACKUP_PROPOSAL.md` — proposed off-site destination options; deferred,
  not implemented.
- `STAGING_INFRASTRUCTURE_AUDIT.md` — environment inventory and schema drift.

