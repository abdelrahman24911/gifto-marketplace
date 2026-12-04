# Off-Site Backup Proposal

Status: deferred; not part of the current local-only phase  
No account connection, upload, external media, or budget approval  
Last updated: 2026-11-27

## 1. Current state

- The owner has selected local-only operation for the current phase. No off-site
  copy is required or approved.
- Encrypted backup sets are under `C:\Users\bodyo\OneDrive\GiftoBackups\sets`.
- The backup root is in a local OneDrive-named folder, but the OneDrive process
  is not running and sync is not configured on this machine. The sets are
  local-only.
- The backup encryption key is DPAPI user-scoped at
  `C:\Users\bodyo\GiftoBackups\.secrets\backup-encryption-key.dpapi`.
- The owner has deferred the passphrase-encrypted key recovery file; no real
  recovery file exists.
- The daily backup has a 24-hour RPO. The monthly restore test covers the public
  schema and data only.
- No off-site destination, account, bucket, external drive, or upload exists.

## 2. Requirements

| Requirement | Target |
| --- | --- |
| Encryption in transit | TLS or encrypted removable media |
| Encryption at rest | Encrypted sets plus an encrypted container or bucket policy |
| Key separation | Never store the backup key or recovery passphrase with the backups |
| Integrity | Preserve `SHA256SUMS`; verify after copy |
| Retention | 90 daily and 12 monthly sets |
| Recovery | A second machine can restore the latest verified set |
| Access | Owner-controlled; no public links |
| Monitoring | Alert on missed or failed off-site copies |
| Cost | Explicit owner-approved budget |

The backup sets already encrypt the database dumps and storage bytes, but the
set manifests (`prod-storage-manifest.json`, `prod-storage-summary.json`) are
plaintext metadata and can contain object names. The off-site copy should
therefore be an encrypted container or an access-controlled encrypted bucket,
not just a folder on a shared drive.

## 3. Options

### Option A - Rotated encrypted removable drives

Use two encrypted USB/SSD drives, for example BitLocker To Go or VeraCrypt.

- Copy the latest verified set and its logs to the active drive.
- Keep one drive off-site and one local; rotate on a fixed weekly schedule.
- Verify `SHA256SUMS` after each copy.
- Label drives with the date range and keep an access log.
- Store the key recovery file separately from the drives.

Pros: simple, offline, no cloud account, low recurring cost.  
Cons: manual, easy to miss, physical loss/theft risk, drive failure, no automatic
monitoring. Encryption and key management must be tested.

### Option B - Encrypted object storage

Use Backblaze B2, Amazon S3, Azure Blob Storage, or an equivalent provider.

- Enable server-side encryption, versioning, and object lock/immutability if
  available.
- Use a dedicated bucket and a least-privilege credential.
- Store credentials in DPAPI, not in the repository.
- Upload only encrypted sets and non-secret metadata.
- Apply lifecycle rules for 7 daily, 4 weekly, 12 monthly retention.
- Verify object sizes and SHA-256 after upload.
- Run a quarterly restore from the off-site copy.

Pros: automated, durable, versioned, easy monitoring.  
Cons: requires an account and credentials, recurring cost, network dependency,
provider access and data-residency review, and a new secret to protect.

### Option C - Remote NAS or SFTP server

Use owner-controlled hardware at a second location.

- Sync encrypted sets over SFTP/SSH or a private VPN.
- Encrypt the destination volume.
- Restrict access to the owner and a backup account.
- Monitor disk health and sync failures.

Pros: owner-controlled, no public cloud.  
Cons: hardware and maintenance cost, network exposure, patching, and physical
security at the second site.

## 4. Recommendation

Deferred. Do not start either phase in the current local-only phase. If the owner
later approves off-site work, start with Option A for a low-complexity copy, then
add Option B if automation and monitoring are wanted.

Phase 1A:

1. Buy two encrypted removable drives.
2. Create the real key recovery file first.
3. Copy the latest verified set to drive 1; keep drive 2 off-site.
4. Rotate weekly and verify hashes.
5. Record the off-site location and last-copy date.

Phase 1B, only after owner approval:

1. Select a provider and region.
2. Create a private, encrypted, versioned bucket.
3. Create a least-privilege credential and store it in DPAPI.
4. Implement upload, verification, retention, and failure alerts.
5. Run a restore drill from the off-site copy.

## 5. Future implementation checklist

- [ ] Owner selects destination and budget.
- [ ] Owner approves account creation or media purchase.
- [ ] Real key recovery file created and verified.
- [ ] Off-site copy created from the latest verified set.
- [ ] SHA-256 verification passes on the copy.
- [ ] Retention policy implemented.
- [ ] Restore drill from the off-site copy passes.
- [ ] Monitoring and failure alerts configured.
- [ ] Access and recovery procedures documented.
- [ ] No key, passphrase, or plaintext dump stored with the copy.

## 6. Open owner decisions

1. Destination: removable media, object storage, or remote NAS.
2. Budget and billing owner.
3. Retention period and legal/privacy requirements.
4. Who holds the off-site media or account credentials.
5. Where the key recovery file and passphrase are stored, separately from backups.
6. Acceptable RPO/RTO and whether daily is sufficient.

## 7. Non-goals for this phase

No account has been connected. No bucket or external drive has been created. No
file has been uploaded. No credentials have been requested or stored. No
additional infrastructure or paid service has been added. Implementation waits
for a new owner decision.
