# Backup Key Recovery

Status: mechanism implemented and tested with an ephemeral key; real recovery
file deferred by the owner for the current local-only phase  
Key fingerprint: `cba15975fd468058`  
Last updated: 2026-11-27

## 1. Why this exists

The production backup encryption key is stored only as a Windows DPAPI blob:

```text
C:\Users\bodyo\GiftoBackups\.secrets\backup-encryption-key.dpapi
```

DPAPI current-user scope means the key cannot be read after the Windows profile
is lost, even if the encrypted backup sets survive. A passphrase-encrypted
recovery file is the independent recovery path.

Current local-only phase: the owner has explicitly deferred creating or exporting
the real recovery file. If the Windows profile is lost now, the encrypted backup
sets cannot be decrypted. Do not run the export procedure until the owner approves
a future phase.

The recovery file is not stored inside any backup set. The backup sets and the
recovery file should be kept in separate locations.

## 2. Mechanism

- Key: existing 32-byte AES-256-GCM backup key.
- KDF: PBKDF2-HMAC-SHA256, 600,000 iterations, 16-byte random salt.
- Encryption: AES-256-GCM with a 12-byte random nonce and 16-byte tag.
- File format: JSON with format version, creation time, key fingerprint, KDF
  parameters, salt, nonce, ciphertext, and tag.
- The key itself is never written to the recovery file in plaintext.
- Import verifies the key fingerprint before writing the new DPAPI blob.

The recovery file is still sensitive: anyone who has both the file and the
passphrase can decrypt every backup set. Protect both.

## 3. Owner setup (future phase only)

Do not perform these steps in the current local-only phase. This procedure is
retained for a future owner-approved phase.

Do this on the machine that currently has the working DPAPI key.

1. Choose a unique recovery passphrase of at least 16 characters. A six-word
   diceware passphrase is recommended. Store it in the owner's password manager,
   not next to the recovery file.
2. Connect the offline media. The output directory must already exist and must be
   outside this repository; the export script refuses repository paths.
3. Run:

```powershell
pwsh -NoProfile -File scripts/backup/export-backup-key.ps1 `
  -OutputPath 'E:\gifto-backup-key-recovery.json'
```

The script prompts twice, writes the encrypted recovery file, and prints
`RECOVERY_FILE_WRITTEN` plus the key fingerprint. Confirm the fingerprint is
`cba15975fd468058`.

The repository ignores `*backup-key-recovery*.json`, `*.gifto-recovery.json`, and
`*.dpapi` as a safety net. That is not storage: keep the only copy off the
repository and off OneDrive.

4. Copy the recovery file to a second offline location. Do not leave the only
   copy in OneDrive, Git, chat, email, or the backup root.
5. Record the recovery-file location and creation date in the owner's password
   manager or operations notes. Do not record the passphrase there.

## 4. Verification on a second machine

This proves the recovery file is independent of the original DPAPI blob. Use a
temporary secrets directory so the test cannot overwrite a real key.

```powershell
$testSecrets = Join-Path $env:TEMP 'gifto-key-recovery-verify'
New-Item -ItemType Directory -Path $testSecrets -Force | Out-Null

pwsh -NoProfile -File scripts/backup/import-backup-key.ps1 `
  -RecoveryPath 'E:\gifto-backup-key-recovery.json' `
  -SecretsDir $testSecrets

Get-Content -LiteralPath (Join-Path $testSecrets 'backup-key-fingerprint.txt')
```

Expected fingerprint: `cba15975fd468058`. The script prints `KEY_RESTORED` and
the fingerprint. Remove the temporary directory after verification:

```powershell
Remove-Item -LiteralPath $testSecrets -Recurse -Force
```

The second machine needs PowerShell 7 and the repository scripts. It does not
need the original Windows profile or the original DPAPI file.

## 5. Recovery on a new machine

1. Install PowerShell 7.
2. Copy the repository `scripts/backup` directory to the recovery machine.
3. Copy the encrypted backup sets and the recovery file from their separate
   offline locations.
4. Create the secrets directory if needed:

```powershell
New-Item -ItemType Directory -Path 'C:\Users\bodyo\GiftoBackups\.secrets' -Force
```

5. Import the key:

```powershell
pwsh -NoProfile -File scripts/backup/import-backup-key.ps1 `
  -RecoveryPath '<offline-media>\gifto-backup-key-recovery.json' `
  -SecretsDir 'C:\Users\bodyo\GiftoBackups\.secrets'
```

6. Confirm `KEY_RESTORED` and fingerprint `cba15975fd468058`.
7. Continue with `DISASTER_RECOVERY_RUNBOOK.md`.

If the target already has a key, the import script refuses to overwrite it. Use
`-Force` only after verifying that the existing key is wrong or obsolete and
that the old backup sets are no longer needed.

## 6. Test evidence

`scripts/backup/test-key-recovery.ps1` runs an ephemeral-key test. It:

- generates a random 32-byte test key, not the production key;
- writes and reads a DPAPI blob;
- exports a passphrase-encrypted recovery file;
- deletes the original DPAPI blob before importing;
- imports the key and writes a new DPAPI blob;
- verifies the recovered bytes and fingerprint;
- rejects a wrong passphrase;
- rejects a tampered ciphertext.

Last result:

```text
RECOVERY_FILE_WRITTEN <temporary path>
key_fingerprint=<ephemeral test fingerprint>
KEY_RECOVERY_TEST_OK
key_fingerprint=<ephemeral test fingerprint>
```

The test key and all temporary files are deleted in `finally`. The production
key was not read, exported, or modified by this test.

A separate CLI test exercised `export-backup-key.ps1` and
`import-backup-key.ps1` end to end with a temporary key, deleted the original
DPAPI blob and fingerprint, imported the recovery file, and verified the restored
fingerprint. Result: `CLI_KEY_RECOVERY_TEST_OK`.

A repository-path guard test confirmed that `export-backup-key.ps1` exits with an
error before reading the key when `-OutputPath` is inside the repository.

## 7. Limits

- There is no backdoor. In the current local-only phase there is no recovery file;
  losing the Windows profile means the backups cannot be decrypted. In a future
  phase, losing both the recovery file and the passphrase means the backups cannot
  be decrypted.
- The passphrase must be strong enough to resist offline guessing if the recovery
  file is stolen.
- The recovery file is not a substitute for testing a full restore. Run a restore
  drill after creating the real file.
- The recovery file does not rotate or change the backup key. Keep recovery files
  for old keys as long as old backup sets are retained.
- Repository ignore rules are only a safety net; they do not protect a recovery
  file that is copied into the repository.
- Filesystem deletion is not secure erasure on an SSD. See
  `BACKUP_AND_RESTORE.md` for the cleanup limitation.

## 8. Deferred owner actions

These actions are deferred in the current local-only phase. Do not perform them
without a new owner decision.

1. If a future phase is approved, create the real recovery file on offline media
   using the command in section 3.
2. Verify it on a second machine using section 4.
3. Store a second copy in a separate physical location.
4. Record the fingerprint and location, but never the passphrase, in operations
   notes.
5. Do not send the recovery file or passphrase through chat or email.

The real recovery file has not been created. The current phase intentionally
operates DPAPI-only; if the Windows profile is lost, the backups cannot be
decrypted.
