# Local Backup Retention

Status: Phase 1 dry-run only; deletion disabled  
Policy: 90 UTC calendar days + 12 UTC calendar months  
Last updated: 2026-11-27

## 1. Scope

This document covers retention for the local-only backup root:

```text
C:\Users\bodyo\OneDrive\GiftoBackups
```

It does not authorize off-site copies, cloud uploads, external drives, or deletion
of existing sets. Phase 1 changes only the local retention script, isolated tests,
and documentation. No production backup or restore was run for this phase.

## 2. Current inventory

| Item | Current value |
| --- | --- |
| Backup sets | 11 |
| Total set size | 157.68 MiB (165,341,334 bytes) |
| Average set size | 14.33 MiB |
| Complete sets | 2 (`20261126T225827Z`, `20261127T125712Z`) |
| Legacy sets without `COMPLETE` | 9 |
| Failed set retained | 1 (`20261126T012251Z`) |
| Latest set | `20261127T125712Z` |
| Latest restore-verified set | `20261126T225827Z` |
| Work directory | 28 files, 13,056,678 bytes (12.45 MiB) |
| C: free | 302,916,075,520 bytes (282.11 GiB) |
| Off-site copies | None |

All 11 sets pass `SHA256SUMS`. All 11 are retained, including the failed set and
the nine legacy sets. The legacy sets are not counted as normal complete backups.

## 3. Approved policy

### 90 UTC calendar days + 12 UTC calendar months

- Keep the latest complete, hash-valid backup for each UTC calendar day in the
  latest 90 UTC calendar days, including the current UTC day.
- Keep the latest complete, hash-valid backup for each UTC calendar month in the
  latest 12 UTC calendar months, including the current UTC month.
- Use UTC for both windows. Do not use local time, file modification times, or
  backup age inferred from anything other than the UTC timestamp in the set name.
- A day or month with no backup does not shift the window. Missing days and months
  are simply absent; older sets do not move into the window.
- Multiple complete backups on one UTC day consume one daily slot. Only the latest
  complete, hash-valid backup for that day is selected by the daily rule.
- The daily and monthly windows can protect the same set. There is no fixed target
  set count. The previous capacity estimate remains about 1.5 GB for 102 sets.
- Reserve at least 10 GB free for growth, logs, and temporary work.

The 30-daily option was not selected. The current free space is sufficient for the
approved policy. These estimates assume the current database and storage size; add
a growth buffer if production data grows significantly.

## 4. Selection rules

1. Preserve all 11 current sets through
   `C:\Users\bodyo\OneDrive\GiftoBackups\retention-protected.json` until the owner
   explicitly approves deleting a specific historical set.
2. Count only complete, hash-valid sets for the 90-day and 12-month windows. Hash
   verification is mandatory; there is no skip-hash switch.
3. Never delete the latest set, the latest complete set, or the latest complete set
   selected by either window.
4. Never delete a set with recorded successful restore evidence. The latest
   successful restore-evidenced set is marked separately.
5. Retain and report incomplete, failed, legacy, invalid, ambiguous, future-dated,
   and unexpected directories; never count them as normal backups and never make
   them eligible for deletion.
6. Validity comes from `COMPLETE`, `manifests\backup-set.json`, and `SHA256SUMS`.
   The UTC timestamp in the directory name is used only to place a valid set in a
   calendar day or month.
7. A future-dated complete set is retained and excluded from both windows.
8. A set name with an invalid UTC timestamp is retained as invalid.
9. If the protected manifest is missing, every directory is protected.
10. Phase 1 has no deletion code. `-Apply` and `-ConfirmDelete` fail closed; the
    script always runs as a dry-run.
11. Do not enable automatic pruning until the owner approves a future phase and a
    restore drill.
12. Keep logs long enough to cover the retained sets.
13. Do not delete sets to make room while the disk is healthy; current free space
    is ample.

## 5. Implementation

The dry-run script is:

```text
C:\Users\bodyo\OneDrive\Desktop\gifto-marketplace\scripts\backup\retention-dry-run.ps1
```

It defaults to dry-run. `-Apply` and `-ConfirmDelete` are rejected in Phase 1. The
script:

- reads the protected-set manifest;
- validates `SHA256SUMS` for every set;
- classifies each set as complete, legacy, invalid, or unexpected;
- protects every manifest entry, the latest set, the latest complete set, the
  latest complete set per UTC day in the 90-day window, the latest complete set per
  UTC month in the 12-month window, every successful restore-evidenced set, and
  the latest restore-evidenced set;
- retains invalid, legacy, incomplete, unexpected, future-dated, and invalid-
  timestamp directories;
- reports eligible sets without deleting them;
- writes an optional JSON report with the policy, window boundaries, reasons, and
  restore evidence.

The current dry-run command:

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File `
  scripts\backup\retention-dry-run.ps1 `
  -ReportPath C:\Users\bodyo\OneDrive\GiftoBackups\logs\retention-<stamp>.json
```

The current result is:

```text
RETENTION_WINDOW daily_start=2026-08-30 monthly_start=2025-12 now_utc=2026-11-27T14:55:20Z
SUMMARY sets=11 complete=2 legacy=9 invalid=0 unexpected=0 protected=11 eligible=0 deleted=0 manifest_loaded=True manifest_unknown=0 daily_days=90 monthly_months=12
```

The latest complete set `20261127T125712Z` is protected by the latest-set,
latest-complete-set, daily-window, and monthly-window rules. The previous complete
set `20261126T225827Z` is protected by the manifest, the daily window, and restore
evidence. Every current set remains protected; no set is eligible for deletion.

## 6. Tests

The isolated test suite is:

```text
C:\Users\bodyo\OneDrive\Desktop\gifto-marketplace\scripts\backup\tests\BackupHardening.Tests.ps1
```

Run it with:

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File scripts\backup\tests\BackupHardening.Tests.ps1
```

Current result: 15 tests, 0 failures. The tests cover the 90-day boundary, the
12-month boundary, missing months, multiple sets on one day, invalid hashes,
latest complete protection, invalid timestamps, legacy and unexpected directories,
future timestamps, manifest protection, restore evidence, missing manifests,
Apply refusal, and the backup preflight failure/success paths.

## 7. Local-only risks

- The laptop is the only copy. Theft, fire, flood, or SSD failure can destroy every
  backup set.
- The backup key is DPAPI user-scoped. There is no recovery file in the current
  phase; losing the Windows profile means the sets cannot be decrypted.
- Filesystem deletion is not secure erasure on an SSD because of wear leveling
  and TRIM.
- BitLocker status could not be verified without administrator access.
- Missed backups have no remote alert; check `logs\last-backup-run.json` and the
  task result.
- The backup root is inside a OneDrive-named folder. OneDrive sync is not
  configured; do not enable it without an owner decision.
- Manifests contain plaintext object metadata even though dumps and storage bytes
  are encrypted.

## 8. Current decision

The 90-day + 12-month policy is approved. Phase 1 dry-run hardening and isolated
tests are complete. No retention deletion has been performed, and the set count
remains 11. The owner must approve the exact eligible sets, after a fresh
verification and restore drill, before any future deletion phase.
