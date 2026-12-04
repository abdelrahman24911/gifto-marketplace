param(
  [string]$BackupSet = '',
  [string]$BackupRoot = 'C:\Users\bodyo\OneDrive\GiftoBackups',
  [string]$SecretsDir = 'C:\Users\bodyo\GiftoBackups\.secrets',
  [string]$ContainerName = '',
  [switch]$KeepContainer,
  [switch]$KeepFiles
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$decryptScript = Join-Path $repoRoot 'scripts\backup\decrypt.mjs'
$publicCountNames = @('orders','order_items','order_vendors','products','vendors','profiles','categories','occasions','occasion_products','product_images','commission_entries','settlements','refund_cases','order_status_events','inventory_movements','product_reviews')

function Test-BackupSetHashes($set) {
  $sumsPath = Join-Path $set 'SHA256SUMS'
  if (-not (Test-Path -LiteralPath $sumsPath)) { throw 'missing SHA256SUMS' }
  foreach ($line in Get-Content -LiteralPath $sumsPath) {
    if ($line -notmatch '^([0-9a-f]{64})  (.+)$') { throw "bad SHA256SUMS line: $line" }
    $expected = $Matches[1]
    $rel = $Matches[2]
    $path = Join-Path $set ($rel.Replace('/', '\'))
    if (-not (Test-Path -LiteralPath $path)) { throw "missing backup file $rel" }
    $actual = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actual -ne $expected) { throw "backup hash mismatch $rel" }
  }
}

if (-not (Test-Path -LiteralPath $decryptScript)) { throw "missing $decryptScript" }
if (-not $BackupSet) {
  $setsDir = Join-Path $BackupRoot 'sets'
  if (-not (Test-Path -LiteralPath $setsDir)) { throw "missing $setsDir" }
  $latest = Get-ChildItem -LiteralPath $setsDir -Directory | Where-Object { $_.Name -match '^\d{8}T\d{6}Z(-\d+)?$' } | Sort-Object Name -Descending | Select-Object -First 1
  if (-not $latest) { throw 'no backup sets found' }
  $BackupSet = $latest.FullName
}
if (-not (Test-Path -LiteralPath $BackupSet)) { throw "missing backup set $BackupSet" }
$BackupSet = (Resolve-Path -LiteralPath $BackupSet).Path
if ((Split-Path -Leaf $BackupSet) -like '.staging-*') { throw 'refusing to restore from an incomplete staging directory' }
if (-not (Test-Path -LiteralPath (Join-Path $BackupSet 'COMPLETE'))) {
  Write-Output 'SET_LEGACY_NO_COMPLETE'
}
$metaPath = Join-Path $BackupSet 'manifests\backup-set.json'
$dumpMetaPath = Join-Path $BackupSet 'manifests\db-dumps-manifest.json'
if (-not (Test-Path -LiteralPath $metaPath)) { throw "missing $metaPath" }
if (-not (Test-Path -LiteralPath $dumpMetaPath)) { throw "missing $dumpMetaPath" }
$meta = Get-Content -LiteralPath $metaPath -Raw | ConvertFrom-Json
$dumpMeta = Get-Content -LiteralPath $dumpMetaPath -Raw | ConvertFrom-Json
if ($meta.counts -is [System.Array]) { $meta.counts = $meta.counts[0] }
if ($meta.schema -is [System.Array]) { $meta.schema = $meta.schema[0] }
if (-not $meta.counts) { throw 'backup metadata has no counts' }

Test-BackupSetHashes $BackupSet

$schemaEnc = Join-Path $BackupSet 'db\prod-public-schema.sql.enc'
$dataEnc = Join-Path $BackupSet 'db\prod-public-data.sql.enc'
if (-not (Test-Path -LiteralPath $schemaEnc)) { throw "missing $schemaEnc" }
if (-not (Test-Path -LiteralPath $dataEnc)) { throw "missing $dataEnc" }

$keyPath = Join-Path $SecretsDir 'backup-encryption-key.dpapi'
if (-not (Test-Path -LiteralPath $keyPath)) { throw "missing $keyPath" }
$entropy = [Text.Encoding]::UTF8.GetBytes('gifto-backups-v2')
$keyBlob = [IO.File]::ReadAllBytes($keyPath)
$keyPlain = [Security.Cryptography.ProtectedData]::Unprotect($keyBlob, $entropy, [Security.Cryptography.DataProtectionScope]::CurrentUser)
$keyB64 = [Text.Encoding]::UTF8.GetString($keyPlain)
$keyBytes = [Convert]::FromBase64String($keyB64)
if ($keyBytes.Length -ne 32) { throw 'backup key is not 32 bytes' }
$keyHash = [Security.Cryptography.SHA256]::HashData($keyBytes)
$keyFingerprint = ($keyHash[0..7] | ForEach-Object { $_.ToString('x2') }) -join ''
if ($meta.key_fingerprint -and $meta.key_fingerprint -ne $keyFingerprint) { throw 'backup key fingerprint mismatch' }

$tempRoot = Join-Path $env:TEMP ('gifto-restore-' + [guid]::NewGuid().ToString('N'))
$containerStarted = $false
$container = $ContainerName
if (-not $container) { $container = 'gifto-restore-' + ([guid]::NewGuid().ToString('N').Substring(0, 8)) }
$env:GIFTO_BACKUP_KEY = $keyB64
try {
  New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null
  $schemaFile = Join-Path $tempRoot 'prod-public-schema.sql'
  $dataFile = Join-Path $tempRoot 'prod-public-data.sql'

  node $decryptScript $schemaEnc $schemaFile
  if ($LASTEXITCODE -ne 0) { throw 'decrypt schema failed' }
  node $decryptScript $dataEnc $dataFile
  if ($LASTEXITCODE -ne 0) { throw 'decrypt data failed' }

  $schemaMeta = $dumpMeta | Where-Object { $_.name -eq 'prod-public-schema.sql' } | Select-Object -First 1
  $dataMeta = $dumpMeta | Where-Object { $_.name -eq 'prod-public-data.sql' } | Select-Object -First 1
  if (-not $schemaMeta) { throw 'schema dump missing from manifest' }
  if (-not $dataMeta) { throw 'data dump missing from manifest' }
  $schemaHash = (Get-FileHash -LiteralPath $schemaFile -Algorithm SHA256).Hash.ToLowerInvariant()
  $dataHash = (Get-FileHash -LiteralPath $dataFile -Algorithm SHA256).Hash.ToLowerInvariant()
  if ($schemaHash -ne $schemaMeta.sha256) { throw 'decrypted schema hash mismatch' }
  if ($dataHash -ne $dataMeta.sha256) { throw 'decrypted data hash mismatch' }

  $unsupportedExtensions = @('supabase_vault','pg_net','pg_graphql','pgjwt','pgsodium')
  $schemaText = Get-Content -LiteralPath $schemaFile -Raw
  $filteredText = $schemaText
  foreach ($ext in $unsupportedExtensions) {
    $e = [regex]::Escape($ext)
    $filteredText = $filteredText -replace ('(?m)^CREATE EXTENSION IF NOT EXISTS "' + $e + '".*\r?\n?'), ''
    $filteredText = $filteredText -replace ('(?m)^COMMENT ON EXTENSION "' + $e + '".*\r?\n?'), ''
    $filteredText = $filteredText -replace ('(?m)^ALTER EXTENSION "' + $e + '".*\r?\n?'), ''
  }
  if ($filteredText -ne $schemaText) {
    Set-Content -LiteralPath $schemaFile -Value $filteredText -Encoding utf8 -NoNewline
    Write-Output 'schema filtered unsupported extensions for local restore'
  }

  docker version --format '{{.Server.Version}}' *> $null
  if ($LASTEXITCODE -ne 0) { throw 'Docker is not running' }
  $null = docker run -d --name $container -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_DB=gifto_restore postgres:17 -c shared_preload_libraries=pg_stat_statements -c wal_level=logical
  if ($LASTEXITCODE -ne 0) { throw 'docker run failed' }
  $containerStarted = $true

  $ready = $false
  for ($i = 0; $i -lt 90; $i++) {
    $probe = @(docker exec $container psql -U postgres -d gifto_restore -tA -c 'select 1;' 2>&1)
    $probeOk = ($LASTEXITCODE -eq 0 -and (($probe -join "`n").Trim() -eq '1'))
    if ($probeOk) {
      Start-Sleep -Seconds 2
      $probe = @(docker exec $container psql -U postgres -d gifto_restore -tA -c 'select 1;' 2>&1)
      if ($LASTEXITCODE -eq 0 -and (($probe -join "`n").Trim() -eq '1')) {
        $ready = $true
        break
      }
    }
    Start-Sleep -Seconds 1
  }
  if (-not $ready) { throw 'postgres did not become ready and stable' }

  function PsqlScalar($sql) {
    $out = @(docker exec $container psql -U postgres -d gifto_restore -tA -v ON_ERROR_STOP=1 -c $sql 2>&1)
    if ($LASTEXITCODE -ne 0) { throw ("psql failed: " + ($out -join "`n")) }
    $line = @($out | Where-Object { $_.Trim() -ne '' }) | Select-Object -Last 1
    if ($null -eq $line) { return '' }
    return $line.Trim()
  }

  foreach ($role in @('anon', 'authenticated', 'service_role')) {
    $exists = PsqlScalar "select 1 from pg_roles where rolname = '$role';"
    if ($exists -ne '1') {
      $out = @(docker exec $container psql -U postgres -d gifto_restore -v ON_ERROR_STOP=1 -c "CREATE ROLE $role NOLOGIN;" 2>&1)
      if ($LASTEXITCODE -ne 0) { throw ("create role $role failed: " + ($out -join "`n")) }
    }
  }

  $authSql = @'
CREATE EXTENSION IF NOT EXISTS pg_trgm WITH SCHEMA public;
CREATE SCHEMA IF NOT EXISTS extensions;
CREATE SCHEMA IF NOT EXISTS vault;
CREATE PUBLICATION supabase_realtime;
CREATE SCHEMA IF NOT EXISTS auth;
CREATE OR REPLACE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT NULL::uuid $$;
CREATE TABLE IF NOT EXISTS auth.users (id uuid PRIMARY KEY);
'@
  $authFile = Join-Path $tempRoot 'auth-setup.sql'
  $authSql | Set-Content -LiteralPath $authFile -Encoding utf8
  docker cp $authFile "${container}:/tmp/auth-setup.sql" *> $null
  if ($LASTEXITCODE -ne 0) { throw 'docker cp auth setup failed' }
  $out = @(docker exec $container psql -U postgres -d gifto_restore -q -v ON_ERROR_STOP=1 -f /tmp/auth-setup.sql 2>&1)
  if ($LASTEXITCODE -ne 0) { throw ("auth setup failed: " + ($out -join "`n")) }

  docker cp $schemaFile "${container}:/tmp/schema.sql" *> $null
  if ($LASTEXITCODE -ne 0) { throw 'docker cp schema failed' }
  $out = @(docker exec $container psql -U postgres -d gifto_restore -q -v ON_ERROR_STOP=1 -f /tmp/schema.sql 2>&1)
  if ($LASTEXITCODE -ne 0) { throw ("schema restore failed: " + ($out -join "`n")) }

  docker cp $dataFile "${container}:/tmp/data.sql" *> $null
  if ($LASTEXITCODE -ne 0) { throw 'docker cp data failed' }
  $dataWrapper = "SET session_replication_role = replica;`n\i /tmp/data.sql`n"
  $dataWrapperFile = Join-Path $tempRoot 'data-wrapper.sql'
  $dataWrapper | Set-Content -LiteralPath $dataWrapperFile -Encoding utf8
  docker cp $dataWrapperFile "${container}:/tmp/data-wrapper.sql" *> $null
  if ($LASTEXITCODE -ne 0) { throw 'docker cp data wrapper failed' }
  $out = @(docker exec $container psql -U postgres -d gifto_restore -q -v ON_ERROR_STOP=1 -f /tmp/data-wrapper.sql 2>&1)
  if ($LASTEXITCODE -ne 0) { throw ("data restore failed: " + ($out -join "`n")) }

  foreach ($table in $publicCountNames) {
    $prop = $meta.counts.PSObject.Properties[$table]
    if (-not $prop) { throw "backup metadata missing count for $table" }
    $expected = [long]$prop.Value
    $actual = [long](PsqlScalar "select count(*) from public.$table;")
    if ($actual -ne $expected) { throw "count mismatch $table expected=$expected actual=$actual" }
  }

  if ($meta.schema) {
    $schemaChecks = @{
      tables = "select count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind='r';"
      policies = "select count(*) from pg_policies where schemaname='public';"
      triggers = "select count(*) from pg_trigger t join pg_class c on c.oid=t.tgrelid join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and not t.tgisinternal;"
      functions = "select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public';"
      views = "select count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind='v';"
      sequences = "select count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind='S';"
    }
    foreach ($key in $schemaChecks.Keys) {
      $expected = [long]$meta.schema.$key
      $actual = [long](PsqlScalar $schemaChecks[$key])
      if ($actual -ne $expected) { throw "schema count mismatch $key expected=$expected actual=$actual" }
    }
  } else {
    Write-Output 'WARN backup set has no schema counts; skipping schema count checks'
  }

  $expectedFk = (Select-String -LiteralPath $schemaFile -Pattern 'ADD CONSTRAINT .* FOREIGN KEY').Count
  $actualFk = [int](PsqlScalar "select count(*) from pg_constraint where connamespace='public'::regnamespace and contype='f';")
  if ($actualFk -ne $expectedFk) { throw "fk count mismatch expected=$expectedFk actual=$actualFk" }

  $rlsMissing = [int](PsqlScalar "select count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind='r' and not c.relrowsecurity and exists (select 1 from pg_policies p where p.schemaname='public' and p.tablename=c.relname);")
  if ($rlsMissing -ne 0) { throw "rls missing on $rlsMissing tables with policies" }

  $refChecks = @(
    @{ name = 'orders->profiles'; sql = "select count(*) from public.orders o left join public.profiles p on p.id=o.user_id where o.user_id is not null and p.id is null;" },
    @{ name = 'order_vendors->orders'; sql = "select count(*) from public.order_vendors ov left join public.orders o on o.id=ov.order_id where o.id is null;" },
    @{ name = 'order_items->order_vendors'; sql = "select count(*) from public.order_items oi left join public.order_vendors ov on ov.id=oi.order_vendor_id where ov.id is null;" },
    @{ name = 'products->vendors'; sql = "select count(*) from public.products p left join public.vendors v on v.id=p.vendor_id where v.id is null;" },
    @{ name = 'occasion_products'; sql = "select count(*) from public.occasion_products op left join public.occasions o on o.id=op.occasion_id left join public.products p on p.id=op.product_id where o.id is null or p.id is null;" },
    @{ name = 'commission_entries->order_vendors'; sql = "select count(*) from public.commission_entries ce left join public.order_vendors ov on ov.id=ce.order_vendor_id where ov.id is null;" },
    @{ name = 'product_images->products'; sql = "select count(*) from public.product_images pi left join public.products p on p.id=pi.product_id where p.id is null;" },
    @{ name = 'order_status_events->profiles'; sql = "select count(*) from public.order_status_events e left join public.profiles p on p.id=e.actor_id where e.actor_id is not null and p.id is null;" },
    @{ name = 'inventory_movements->products'; sql = "select count(*) from public.inventory_movements m left join public.products p on p.id=m.product_id where m.product_id is not null and p.id is null;" }
  )
  foreach ($check in $refChecks) {
    $n = [int](PsqlScalar $check.sql)
    if ($n -ne 0) { throw "referential check failed $($check.name) count=$n" }
  }

  $badStatus = [int](PsqlScalar "select count(*) from public.orders where status::text not in ('placed','confirmed','shipped','delivered','cancelled','returned','partially_completed');")
  if ($badStatus -ne 0) { throw "invalid order statuses: $badStatus" }
  $enumCount = [int](PsqlScalar "select count(*) from pg_enum e join pg_type t on t.oid=e.enumtypid where t.typname='order_status';")
  if ($enumCount -ne 7) { throw "order_status enum count expected=7 actual=$enumCount" }

  $uidIsNull = PsqlScalar "select auth.uid() is null;"
  if ($uidIsNull -ne 't') { throw 'auth.uid() did not return null' }
  $authUsers = [int](PsqlScalar "select count(*) from auth.users;")
  if ($authUsers -ne 0) { throw "auth.users should be empty in this test actual=$authUsers" }

  Write-Output ("RESTORE_OK " + (Split-Path -Leaf $BackupSet))
  Write-Output ("public_counts_verified=" + $publicCountNames.Count + " fks=" + $actualFk)
  if ($meta.schema) {
    Write-Output ("schema_verified tables=" + $meta.schema.tables + " policies=" + $meta.schema.policies + " triggers=" + $meta.schema.triggers + " functions=" + $meta.schema.functions + " views=" + $meta.schema.views + " sequences=" + $meta.schema.sequences)
  }
} catch {
  Write-Output ("RESTORE_FAILED " + $_.Exception.Message)
  throw
} finally {
  Remove-Item Env:\GIFTO_BACKUP_KEY -ErrorAction SilentlyContinue
  if ($containerStarted -and -not $KeepContainer) {
    docker rm -f $container *> $null
  } elseif ($containerStarted -and $KeepContainer) {
    Write-Output ("container_kept=" + $container)
  }
  if (-not $KeepFiles -and (Test-Path -LiteralPath $tempRoot)) {
    Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
  } elseif ($KeepFiles) {
    Write-Output ("files_kept=" + $tempRoot)
  }
}
