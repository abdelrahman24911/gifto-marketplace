param(
  [string]$WorkDir = 'C:\Users\bodyo\AppData\Local\Temp\opencode\gifto-backup-work',
  [string]$SecretsDir = 'C:\Users\bodyo\GiftoBackups\.secrets',
  [string]$ProdRef = 'hqusykdyjpruysxezsrn'
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'secrets.ps1')
$entropy = [Text.Encoding]::UTF8.GetBytes('gifto-backups-v2')
$storageRoot = Join-Path $WorkDir 'prod-storage'
$manifestPath = Join-Path $WorkDir 'prod-storage-manifest.json'

function Read-Secret($name) {
  $path = Join-Path $SecretsDir $name
  if (-not (Test-Path -LiteralPath $path)) { throw "missing secret $path" }
  $bytes = [IO.File]::ReadAllBytes($path)
  $plain = [Security.Cryptography.ProtectedData]::Unprotect($bytes, $entropy, [Security.Cryptography.DataProtectionScope]::CurrentUser)
  return [Text.Encoding]::UTF8.GetString($plain)
}

$service = Read-Secret 'prod-service_role.dpapi'
$prodUrl = "https://$ProdRef.supabase.co"
$pat = Read-GiftoPat $SecretsDir
$mgmtHeaders = @{ Authorization = "Bearer $pat"; 'Content-Type' = 'application/json' }

function MgmtQuery($sql) {
  $body = @{ query = $sql } | ConvertTo-Json -Depth 10
  return Invoke-RestMethod -Uri "https://api.supabase.com/v1/projects/$ProdRef/database/query" -Headers $mgmtHeaders -Method Post -Body $body
}

if (-not (Test-Path -LiteralPath $storageRoot)) { New-Item -ItemType Directory -Path $storageRoot -Force | Out-Null }
$buckets = MgmtQuery "select id, name, public from storage.buckets order by name;"
$objects = MgmtQuery "select bucket_id, name, coalesce((metadata->>'size')::bigint, 0) as size, metadata->>'mimetype' as mimetype from storage.objects order by bucket_id, name;"
Write-Output ("buckets=" + (($buckets | ForEach-Object { $_.name + '(' + $_.id + ',public=' + $_.public + ')' }) -join ', '))
Write-Output ("objects=" + $objects.Count)

$storageHeaders = @{ apikey = $service; Authorization = "Bearer $service" }
$downloadTmpDir = Join-Path $WorkDir ('.download-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $downloadTmpDir -Force | Out-Null
try {
$manifest = @()
$errors = @()
$totalBytes = [long]0
$downloaded = 0
$reused = 0
foreach ($obj in $objects) {
  $bucket = $obj.bucket_id
  $name = $obj.name
  $expectedSize = [long]$obj.size
  $segments = $name -split '/'
  $encoded = ($segments | ForEach-Object { [uri]::EscapeDataString($_) }) -join '/'
  $uri = "$prodUrl/storage/v1/object/$bucket/$encoded"
  $bucketDir = Join-Path $storageRoot $bucket
  if (-not (Test-Path -LiteralPath $bucketDir)) { New-Item -ItemType Directory -Path $bucketDir -Force | Out-Null }
  $tmp = Join-Path $downloadTmpDir ("gifto-dl-" + [guid]::NewGuid().ToString('N') + '.bin')
  try {
    $attempt = 0
    while ($true) {
      $attempt++
      try {
        Invoke-WebRequest -Uri $uri -Headers $storageHeaders -Method Get -OutFile $tmp -ErrorAction Stop | Out-Null
        break
      } catch {
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
        if ($attempt -ge 3) { throw }
        Start-Sleep -Seconds 2
      }
    }
    $actualSize = (Get-Item -LiteralPath $tmp).Length
    if ($expectedSize -gt 0 -and $actualSize -ne $expectedSize) {
      throw "size mismatch expected=$expectedSize actual=$actualSize"
    }
    $sha = (Get-FileHash -LiteralPath $tmp -Algorithm SHA256).Hash.ToLowerInvariant()
    $dest = Join-Path $bucketDir $sha
    if (Test-Path -LiteralPath $dest) {
      $existing = (Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash.ToLowerInvariant()
      if ($existing -ne $sha) { throw "existing file hash mismatch for $sha" }
      Remove-Item -LiteralPath $tmp -Force
      $reused++
    } else {
      Move-Item -LiteralPath $tmp -Destination $dest
      $downloaded++
    }
    $totalBytes += $actualSize
    $manifest += [pscustomobject]@{
      bucket_id = $bucket
      name = $name
      size = $actualSize
      mimetype = $obj.mimetype
      sha256 = $sha
      local_path = "prod-storage/$bucket/$sha"
    }
  } catch {
    if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
    $errors += [pscustomobject]@{ bucket_id = $bucket; name = $name; error = $_.Exception.Message }
    Write-Output ("OBJECT_FAILED bucket=$bucket name=$name error=" + $_.Exception.Message)
  }
}

$summary = [pscustomobject]@{
  generated_at = (Get-Date).ToUniversalTime().ToString('o')
  project_ref = $ProdRef
  bucket_count = $buckets.Count
  object_count = $objects.Count
  downloaded_new = $downloaded
  reused_existing = $reused
  error_count = $errors.Count
  total_bytes = $totalBytes
  buckets = $buckets
  errors = $errors
}
$summary | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $WorkDir 'prod-storage-summary.json') -Encoding utf8
$manifest | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $manifestPath -Encoding utf8
Write-Output ("summary: objects=$($objects.Count) downloaded=$downloaded reused=$reused errors=$($errors.Count) total_bytes=$totalBytes")
if ($errors.Count -gt 0) { throw "storage download had $($errors.Count) errors; see prod-storage-summary.json" }
} finally {
  if (Test-Path -LiteralPath $downloadTmpDir) {
    Remove-Item -LiteralPath $downloadTmpDir -Recurse -Force -ErrorAction SilentlyContinue
  }
}
