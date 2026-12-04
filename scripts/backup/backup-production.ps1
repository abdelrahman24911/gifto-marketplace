param(
  [string]$WorkDir = 'C:\Users\bodyo\AppData\Local\Temp\opencode\gifto-backup-work',
  [string]$BackupRoot = 'C:\Users\bodyo\OneDrive\GiftoBackups',
  [string]$SecretsDir = 'C:\Users\bodyo\GiftoBackups\.secrets',
  [string]$ProdRef = 'hqusykdyjpruysxezsrn',
  [switch]$KeepStaging,
  [switch]$KeepWorkDir
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'secrets.ps1')
. (Join-Path $PSScriptRoot 'workdir-cleanup.ps1')
$repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$encryptScript = Join-Path $repoRoot 'scripts\backup\encrypt.mjs'
$decryptScript = Join-Path $repoRoot 'scripts\backup\decrypt.mjs'
$setsDir = Join-Path $BackupRoot 'sets'
$stamp = [DateTime]::UtcNow.ToString('yyyyMMddTHHmmssZ')

if (-not (Test-Path -LiteralPath $encryptScript)) { throw "missing $encryptScript" }
if (-not (Test-Path -LiteralPath $decryptScript)) { throw "missing $decryptScript" }
if (-not (Test-Path -LiteralPath $setsDir)) { New-Item -ItemType Directory -Path $setsDir -Force | Out-Null }

$dumpFiles = @(
  'prod-public-schema.sql',
  'prod-public-data.sql',
  'prod-auth-data.sql',
  'prod-storage-data.sql'
)
foreach ($f in $dumpFiles) {
  $p = Join-Path $WorkDir $f
  if (-not (Test-Path -LiteralPath $p)) { throw "missing dump $p" }
}
$storageDir = Join-Path $WorkDir 'prod-storage'
if (-not (Test-Path -LiteralPath $storageDir)) { throw "missing storage dir $storageDir" }
$storageManifestPath = Join-Path $WorkDir 'prod-storage-manifest.json'
if (-not (Test-Path -LiteralPath $storageManifestPath)) { throw "missing $storageManifestPath" }
$storageManifest = Get-Content -LiteralPath $storageManifestPath -Raw | ConvertFrom-Json
if ($storageManifest.Count -eq 0) { throw 'storage manifest is empty' }
$storageSummaryPath = Join-Path $WorkDir 'prod-storage-summary.json'
if (-not (Test-Path -LiteralPath $storageSummaryPath)) { throw "missing $storageSummaryPath" }
$storageSummary = Get-Content -LiteralPath $storageSummaryPath -Raw | ConvertFrom-Json
if ([int]$storageSummary.error_count -ne 0) { throw "storage download reported $($storageSummary.error_count) errors" }
if ([int]$storageSummary.object_count -ne [int]$storageManifest.Count) { throw "storage object count mismatch manifest=$($storageManifest.Count) summary=$($storageSummary.object_count)" }
$manifestBytes = [long](($storageManifest | Measure-Object -Property size -Sum).Sum)
if ([long]$storageSummary.total_bytes -ne $manifestBytes) { throw "storage byte count mismatch manifest=$manifestBytes summary=$($storageSummary.total_bytes)" }

$keyPath = Join-Path $SecretsDir 'backup-encryption-key.dpapi'
$fingerprintPath = Join-Path $SecretsDir 'backup-key-fingerprint.txt'
if (-not (Test-Path -LiteralPath $keyPath)) { throw "missing $keyPath" }
$entropy = [Text.Encoding]::UTF8.GetBytes('gifto-backups-v2')
$keyBlob = [IO.File]::ReadAllBytes($keyPath)
$keyPlain = [Security.Cryptography.ProtectedData]::Unprotect($keyBlob, $entropy, [Security.Cryptography.DataProtectionScope]::CurrentUser)
$keyB64 = [Text.Encoding]::UTF8.GetString($keyPlain)
$keyBytes = [Convert]::FromBase64String($keyB64)
if ($keyBytes.Length -ne 32) { throw 'backup key is not 32 bytes' }
$keyHash = [Security.Cryptography.SHA256]::HashData($keyBytes)
$keyFingerprint = ($keyHash[0..7] | ForEach-Object { $_.ToString('x2') }) -join ''
if (Test-Path -LiteralPath $fingerprintPath) {
  $storedFingerprint = (Get-Content -LiteralPath $fingerprintPath -Raw).Trim()
  if ($storedFingerprint -ne $keyFingerprint) { throw 'backup key fingerprint does not match stored fingerprint' }
}

$finalName = $stamp
$i = 1
while (Test-Path -LiteralPath (Join-Path $setsDir $finalName)) {
  $i++
  $finalName = "$stamp-$i"
}
$staging = Join-Path $setsDir ('.staging-' + $finalName)
$final = Join-Path $setsDir $finalName
$verifyDir = Join-Path $WorkDir ('.verify-' + $finalName)
$tarPath = Join-Path $WorkDir ('.backup-' + $finalName + '.tar')
foreach ($p in @($staging, $verifyDir)) {
  if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Recurse -Force }
}
if (Test-Path -LiteralPath $tarPath) { Remove-Item -LiteralPath $tarPath -Force }

$dbDir = Join-Path $staging 'db'
$storageOutDir = Join-Path $staging 'storage'
$manifestsDir = Join-Path $staging 'manifests'
foreach ($d in @($dbDir, $storageOutDir, $manifestsDir, $verifyDir)) {
  New-Item -ItemType Directory -Path $d -Force | Out-Null
}

$env:GIFTO_BACKUP_KEY = $keyB64
$success = $false
try {
  $dumpManifest = @()
  foreach ($name in $dumpFiles) {
    $src = Join-Path $WorkDir $name
    $enc = Join-Path $dbDir ($name + '.enc')
    node $encryptScript $src $enc
    if ($LASTEXITCODE -ne 0) { throw "encrypt failed for $name" }
    $plainHash = (Get-FileHash -LiteralPath $src -Algorithm SHA256).Hash.ToLowerInvariant()
    $encHash = (Get-FileHash -LiteralPath $enc -Algorithm SHA256).Hash.ToLowerInvariant()
    $dumpManifest += [pscustomobject]@{
      name = $name
      size = (Get-Item -LiteralPath $src).Length
      sha256 = $plainHash
      encrypted_name = $name + '.enc'
      encrypted_size = (Get-Item -LiteralPath $enc).Length
      encrypted_sha256 = $encHash
    }
  }

  & "$env:SystemRoot\System32\tar.exe" -cf $tarPath -C $WorkDir 'prod-storage'
  if ($LASTEXITCODE -ne 0) { throw 'tar failed' }
  $storageEnc = Join-Path $storageOutDir 'prod-storage.tar.enc'
  node $encryptScript $tarPath $storageEnc
  if ($LASTEXITCODE -ne 0) { throw 'encrypt failed for storage tar' }
  $tarHash = (Get-FileHash -LiteralPath $tarPath -Algorithm SHA256).Hash.ToLowerInvariant()
  $storageEncHash = (Get-FileHash -LiteralPath $storageEnc -Algorithm SHA256).Hash.ToLowerInvariant()

  Copy-Item -LiteralPath $storageManifestPath -Destination (Join-Path $manifestsDir 'prod-storage-manifest.json') -Force
  Copy-Item -LiteralPath $storageSummaryPath -Destination (Join-Path $manifestsDir 'prod-storage-summary.json') -Force

  $counts = $null
  $schemaCounts = $null
  $queryError = $null
  for ($attempt = 1; $attempt -le 3; $attempt++) {
    try {
      $pat = Read-GiftoPat $SecretsDir
      $mgmtHeaders = @{ Authorization = "Bearer $pat"; 'Content-Type' = 'application/json' }
      $countSql = "select (select count(*) from public.orders) as orders, (select count(*) from public.order_items) as order_items, (select count(*) from public.order_vendors) as order_vendors, (select count(*) from public.products) as products, (select count(*) from public.vendors) as vendors, (select count(*) from public.profiles) as profiles, (select count(*) from public.categories) as categories, (select count(*) from public.occasions) as occasions, (select count(*) from public.occasion_products) as occasion_products, (select count(*) from public.product_images) as product_images, (select count(*) from public.commission_entries) as commission_entries, (select count(*) from public.settlements) as settlements, (select count(*) from public.refund_cases) as refund_cases, (select count(*) from public.order_status_events) as order_status_events, (select count(*) from public.inventory_movements) as inventory_movements, (select count(*) from public.product_reviews) as product_reviews, (select count(*) from auth.users) as auth_users, (select count(*) from storage.objects) as storage_objects;"
      $countBody = @{ query = $countSql } | ConvertTo-Json
      $counts = Invoke-RestMethod -Uri "https://api.supabase.com/v1/projects/$ProdRef/database/query" -Headers $mgmtHeaders -Method Post -Body $countBody
      $schemaSql = "select (select count(*) from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'public' and c.relkind = 'r') as tables, (select count(*) from pg_policies where schemaname = 'public') as policies, (select count(*) from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'public' and not t.tgisinternal) as triggers, (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public') as functions, (select count(*) from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'public' and c.relkind = 'v') as views, (select count(*) from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'public' and c.relkind = 'S') as sequences;"
      $schemaBody = @{ query = $schemaSql } | ConvertTo-Json
      $schemaCounts = Invoke-RestMethod -Uri "https://api.supabase.com/v1/projects/$ProdRef/database/query" -Headers $mgmtHeaders -Method Post -Body $schemaBody
      $queryError = $null
      break
    } catch {
      $queryError = $_
      if ($attempt -lt 3) { Start-Sleep -Seconds 2 }
    }
  }
  if ($queryError) { throw ('counts query failed after 3 attempts: ' + $queryError.Exception.Message) }
  $counts = $counts | Select-Object -First 1
  $schemaCounts = $schemaCounts | Select-Object -First 1
  if (-not $counts) { throw 'counts query returned no rows' }
  if (-not $schemaCounts) { throw 'schema query returned no rows' }

  $backupSet = [pscustomobject]@{
    format = 'gifto-backup-v1'
    status = 'complete'
    created_at = [DateTime]::UtcNow.ToString('o')
    project_ref = $ProdRef
    key_fingerprint = $keyFingerprint
    encryption = 'aes-256-gcm'
    storage = [pscustomobject]@{
      object_count = $storageManifest.Count
      unique_file_count = (($storageManifest | Select-Object -ExpandProperty sha256 -Unique) | Measure-Object).Count
      total_bytes = (($storageManifest | Measure-Object -Property size -Sum).Sum)
      tar_name = 'storage/prod-storage.tar.enc'
      tar_sha256 = $tarHash
      tar_encrypted_sha256 = $storageEncHash
    }
    db_dumps = $dumpManifest
    counts = $counts
    schema = $schemaCounts
    tools = [pscustomobject]@{
      powershell = $PSVersionTable.PSVersion.ToString()
      node = (& node --version)
    }
  }
  $backupSet | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $manifestsDir 'backup-set.json') -Encoding utf8
  $dumpManifest | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $manifestsDir 'db-dumps-manifest.json') -Encoding utf8

  $publicCountNames = @('orders','order_items','order_vendors','products','vendors','profiles','categories','occasions','occasion_products','product_images','commission_entries','settlements','refund_cases','order_status_events','inventory_movements','product_reviews')
  $countsText = if ($counts) {
    ((($publicCountNames | ForEach-Object { "$_=$($counts.$_)" }) -join ', ') + ", auth_users=$($counts.auth_users), storage_objects=$($counts.storage_objects)")
  } else { 'unavailable' }
  $schemaText = if ($schemaCounts) {
    "tables=$($schemaCounts.tables), policies=$($schemaCounts.policies), triggers=$($schemaCounts.triggers), functions=$($schemaCounts.functions), views=$($schemaCounts.views), sequences=$($schemaCounts.sequences)"
  } else { 'unavailable' }

  $readmeTemplate = @'
Gifto production backup set
===========================

Backup: {{STAMP}}
Production project ref: {{PROD_REF}}
Created (UTC): {{CREATED_AT}}
Format: gifto-backup-v1
Encryption: AES-256-GCM
Key fingerprint: {{KEY_FINGERPRINT}}
Counts at backup time: {{COUNTS}}
Schema counts: {{SCHEMA}}

Contents
--------
db/prod-public-schema.sql.enc   public schema
db/prod-public-data.sql.enc     public data
db/prod-auth-data.sql.enc       auth schema data
db/prod-storage-data.sql.enc    storage schema data
storage/prod-storage.tar.enc    storage object bytes (tar)
manifests/prod-storage-manifest.json   object name -> sha256 map
manifests/db-dumps-manifest.json       plaintext/encrypted dump hashes
manifests/backup-set.json              backup metadata
COMPLETE                               completion marker (covered by SHA256SUMS)
SHA256SUMS                             hashes of every file in this set

Security
--------
The backup contains production PII. Keep it encrypted at rest and in transit.
The encryption key is NOT in this backup. It is stored in Windows DPAPI at:
{{SECRETS_DIR}}\backup-encryption-key.dpapi
Never copy the DPAPI key or its plaintext into OneDrive, Git, chat, or email.

The current local-only phase deliberately does not create or export a recovery
file. If the Windows profile is lost, these sets cannot be decrypted. The export
and import scripts are retained for a future approved phase. See
docs/BACKUP_KEY_RECOVERY.md.

Restore prerequisites
---------------------
- A target Supabase project with the same PostgreSQL major version and the
  public/auth/storage schemas (a fresh Supabase project is the intended target).
- The target project's database connection string (direct connection, not pooler)
  and service_role key.
- The backup encryption key available as GIFTO_BACKUP_KEY (base64, 32 bytes).
- Storage buckets: occasion-images, product-images, vendor-media.

Restore outline
---------------
1. Verify this set:
   Get-FileHash -Algorithm SHA256 <file>   (compare with SHA256SUMS)
2. Decrypt each .enc file with:
   node scripts/backup/decrypt.mjs <input.enc> <output>
   The GIFTO_BACKUP_KEY environment variable must be set.
3. Restore the public schema and data into the target database:
   psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f prod-public-schema.sql
   printf 'SET session_replication_role = replica;\n\\i prod-public-data.sql\n' > data-wrapper.sql
   psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f data-wrapper.sql
   The wrapper disables foreign-key checks for the data load; verify in a new
   connection afterwards.
4. Restore auth data only if the target auth schema matches the source. The
   auth dump contains auth.users/auth.identities rows and password hashes;
   restore it only into a Supabase project whose auth schema version matches:
   printf 'SET session_replication_role = replica;\n\\i prod-auth-data.sql\n' > auth-wrapper.sql
   psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f auth-wrapper.sql
5. Extract the storage tar:
   tar -xf prod-storage.tar
   The manifest maps each bucket/object name to a local sha256 file.
   Upload each object to the target bucket with the Storage API, then verify
   the target storage.objects count and sizes. The prod-storage-data.sql dump
   is a reference for bucket/object metadata.
6. Verify counts:
   {{COUNTS}}
   Also verify public.orders, public.products, auth.users, storage.objects,
   public.profiles, and public.vendors with select count(*).
7. Run the application smoke tests against the restored project before
   switching traffic.

Completion
----------
COMPLETE is written only after all round-trip and storage-content checks pass.
A final set directory without COMPLETE is a legacy set. A hidden .staging-*
directory is incomplete and must not be treated as a backup.

Plaintext cleanup
-----------------
The backup pipeline removes the plaintext dumps, storage download, manifests,
logs, and temporary verify/download/archive files from the work directory on
completion. Use scripts/backup/cleanup-production-workdir.ps1 to remove leftovers
from an interrupted run. This is filesystem deletion, not secure erasure on an
SSD.

Local restore test
------------------
scripts/restore/restore-verify.ps1 performs a local PostgreSQL restore of the
public schema and data, then checks row counts and key constraints. It is a
repeatable smoke test, not a replacement for a full Supabase project restore.

Owner: Gifto operations
'@

  $readme = $readmeTemplate.Replace('{{STAMP}}', $finalName)
  $readme = $readme.Replace('{{PROD_REF}}', $ProdRef)
  $readme = $readme.Replace('{{CREATED_AT}}', $backupSet.created_at)
  $readme = $readme.Replace('{{KEY_FINGERPRINT}}', $keyFingerprint)
  $readme = $readme.Replace('{{COUNTS}}', $countsText)
  $readme = $readme.Replace('{{SCHEMA}}', $schemaText)
  $readme = $readme.Replace('{{SECRETS_DIR}}', $SecretsDir)
  $readme | Set-Content -LiteralPath (Join-Path $staging 'README.txt') -Encoding utf8

  $verifyFiles = @()
  foreach ($name in $dumpFiles) {
    $enc = Join-Path $dbDir ($name + '.enc')
    $out = Join-Path $verifyDir $name
    node $decryptScript $enc $out
    if ($LASTEXITCODE -ne 0) { throw "decrypt verify failed for $name" }
    $orig = (Get-FileHash -LiteralPath (Join-Path $WorkDir $name) -Algorithm SHA256).Hash.ToLowerInvariant()
    $round = (Get-FileHash -LiteralPath $out -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($orig -ne $round) { throw "round-trip hash mismatch for $name" }
    $verifyFiles += $out
  }
  $tarOut = Join-Path $verifyDir 'prod-storage.tar'
  node $decryptScript $storageEnc $tarOut
  if ($LASTEXITCODE -ne 0) { throw 'decrypt verify failed for storage tar' }
  $tarRound = (Get-FileHash -LiteralPath $tarOut -Algorithm SHA256).Hash.ToLowerInvariant()
  if ($tarHash -ne $tarRound) { throw 'round-trip hash mismatch for storage tar' }

  $manifestPaths = @($storageManifest | ForEach-Object { $_.local_path.Replace('\', '/') } | Sort-Object -Unique)
  $tarEntries = @(& "$env:SystemRoot\System32\tar.exe" -tf $tarOut)
  if ($LASTEXITCODE -ne 0) { throw 'tar list failed' }
  $tarFiles = @($tarEntries | ForEach-Object { $_.Replace('\', '/').TrimEnd('/') } | Where-Object { $_ -and (($_ -split '/').Count -eq 3) } | Sort-Object -Unique)
  $missing = @(Compare-Object -ReferenceObject $manifestPaths -DifferenceObject $tarFiles | Where-Object { $_.SideIndicator -eq '<=' })
  $extra = @(Compare-Object -ReferenceObject $manifestPaths -DifferenceObject $tarFiles | Where-Object { $_.SideIndicator -eq '=>' })
  if ($missing.Count -gt 0) { throw "storage tar missing $($missing.Count) manifest files" }
  if ($extra.Count -gt 0) { throw "storage tar has $($extra.Count) unexpected files" }

  $storageVerifyDir = Join-Path $verifyDir 'prod-storage-extracted'
  New-Item -ItemType Directory -Path $storageVerifyDir -Force | Out-Null
  & "$env:SystemRoot\System32\tar.exe" -xf $tarOut -C $storageVerifyDir
  if ($LASTEXITCODE -ne 0) { throw 'tar extract failed' }
  foreach ($entry in $storageManifest) {
    $rel = $entry.local_path.Replace('\', '/')
    $path = Join-Path $storageVerifyDir ($rel.Replace('/', '\'))
    if (-not (Test-Path -LiteralPath $path)) { throw "storage verify missing $($entry.local_path)" }
    $actual = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actual -ne $entry.sha256) { throw "storage verify hash mismatch $($entry.local_path)" }
  }

  $completePath = Join-Path $staging 'COMPLETE'
  @(
    'format=gifto-backup-v1',
    "backup=$finalName",
    "completed_at=$([DateTime]::UtcNow.ToString('o'))",
    "key_fingerprint=$keyFingerprint"
  ) | Set-Content -LiteralPath $completePath -Encoding ascii

  $allFiles = @(Get-ChildItem -LiteralPath $staging -Recurse -File | Where-Object { $_.Name -ne 'SHA256SUMS' } | Sort-Object FullName)
  $sums = foreach ($f in $allFiles) {
    $rel = $f.FullName.Substring($staging.Length + 1).Replace('\', '/')
    $h = (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
    "$h  $rel"
  }
  $sums | Set-Content -LiteralPath (Join-Path $staging 'SHA256SUMS') -Encoding ascii

  Rename-Item -LiteralPath $staging -NewName $finalName
  $success = $true
  Write-Output ("BACKUP_OK " + $final)
  Write-Output ("objects=" + $storageManifest.Count + " unique_files=" + $backupSet.storage.unique_file_count + " storage_bytes=" + $backupSet.storage.total_bytes)
  Write-Output ("key_fingerprint=" + $keyFingerprint)
  Write-Output ("counts=" + $countsText)
  Write-Output ("schema=" + $schemaText)
} catch {
  Write-Output ("BACKUP_FAILED " + $_.Exception.Message)
  if (-not $KeepStaging -and (Test-Path -LiteralPath $staging)) {
    Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue
  }
  throw
} finally {
  Remove-Item Env:\GIFTO_BACKUP_KEY -ErrorAction SilentlyContinue
  if (Test-Path -LiteralPath $tarPath) { Remove-Item -LiteralPath $tarPath -Force -ErrorAction SilentlyContinue }
  if (Test-Path -LiteralPath $verifyDir) { Remove-Item -LiteralPath $verifyDir -Recurse -Force -ErrorAction SilentlyContinue }
  if (-not $KeepWorkDir) {
    $cleanupError = $null
    try {
      Remove-GiftoProductionWorkArtifacts -WorkDir $WorkDir
    } catch {
      $cleanupError = $_
      Write-Output ("CLEANUP_FAILED " + $_.Exception.Message)
    }
    if ($cleanupError -and $success) { throw $cleanupError }
  } else {
    Write-Output ("WARN KeepWorkDir set; production plaintext retained in " + $WorkDir)
  }
}
