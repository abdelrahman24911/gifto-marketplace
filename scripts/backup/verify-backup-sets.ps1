param(
  [string]$BackupRoot = 'C:\Users\bodyo\OneDrive\GiftoBackups'
)

$ErrorActionPreference = 'Stop'
$setsDir = Join-Path $BackupRoot 'sets'
if (-not (Test-Path -LiteralPath $setsDir -PathType Container)) { throw "missing $setsDir" }

$sets = @(Get-ChildItem -LiteralPath $setsDir -Directory | Where-Object { $_.Name -match '^\d{8}T\d{6}Z(-\d+)?$' } | Sort-Object Name)
$staging = @(Get-ChildItem -LiteralPath $setsDir -Directory -Force | Where-Object { $_.Name -like '.staging-*' })
if ($sets.Count -eq 0) { throw 'no backup sets found' }

$ok = 0
$legacy = 0
$failed = 0

foreach ($set in $sets) {
  try {
    $sumsPath = Join-Path $set.FullName 'SHA256SUMS'
    if (-not (Test-Path -LiteralPath $sumsPath)) { throw 'missing SHA256SUMS' }
    $lines = @(Get-Content -LiteralPath $sumsPath)
    if ($lines.Count -eq 0) { throw 'SHA256SUMS is empty' }

    $listed = @()
    foreach ($line in $lines) {
      if ($line -notmatch '^([0-9a-f]{64})  (.+)$') { throw "bad SHA256SUMS line: $line" }
      $expected = $Matches[1]
      $rel = $Matches[2]
      $listed += $rel
      $path = Join-Path $set.FullName ($rel.Replace('/', '\'))
      if (-not (Test-Path -LiteralPath $path)) { throw "missing file $rel" }
      $actual = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
      if ($actual -ne $expected) { throw "hash mismatch $rel" }
    }

    $actualFiles = @(Get-ChildItem -LiteralPath $set.FullName -Recurse -File -Force | Where-Object { $_.Name -ne 'SHA256SUMS' } | ForEach-Object { $_.FullName.Substring($set.FullName.Length + 1).Replace('\', '/') } | Sort-Object)
    $listedFiles = @($listed | Sort-Object -Unique)
    $missingFromSums = @(Compare-Object -ReferenceObject $actualFiles -DifferenceObject $listedFiles | Where-Object { $_.SideIndicator -eq '<=' })
    $extraInSums = @(Compare-Object -ReferenceObject $actualFiles -DifferenceObject $listedFiles | Where-Object { $_.SideIndicator -eq '=>' })
    if ($missingFromSums.Count -gt 0) { throw "files not covered by SHA256SUMS: $($missingFromSums.Count)" }
    if ($extraInSums.Count -gt 0) { throw "SHA256SUMS references missing files: $($extraInSums.Count)" }

    $metaPath = Join-Path $set.FullName 'manifests\backup-set.json'
    if (-not (Test-Path -LiteralPath $metaPath)) { throw 'missing manifests/backup-set.json' }
    $meta = Get-Content -LiteralPath $metaPath -Raw | ConvertFrom-Json
    if ($meta.format -ne 'gifto-backup-v1') { throw "unexpected format $($meta.format)" }

    $completePath = Join-Path $set.FullName 'COMPLETE'
    if (Test-Path -LiteralPath $completePath) {
      $complete = Get-Content -LiteralPath $completePath -Raw
      if ($complete -notmatch '(?m)^format=gifto-backup-v1\r?$') { throw 'bad COMPLETE format' }
      if ($complete -notmatch ('(?m)^backup=' + [regex]::Escape($set.Name) + '\r?$')) { throw 'COMPLETE backup name mismatch' }
      if (-not ($lines | Where-Object { $_ -match '^[0-9a-f]{64}  COMPLETE$' })) { throw 'COMPLETE is not covered by SHA256SUMS' }
      if ($meta.status -ne 'complete') { throw 'COMPLETE marker but metadata status is not complete' }
      Write-Output "SET_OK $($set.Name) files=$($lines.Count) complete=yes"
      $ok++
    } else {
      if ($meta.status -eq 'complete') { throw 'metadata status complete but COMPLETE marker is missing' }
      Write-Output "SET_OK_LEGACY $($set.Name) files=$($lines.Count) complete=no"
      $legacy++
    }
  } catch {
    Write-Output "SET_FAILED $($set.Name) error=$($_.Exception.Message)"
    $failed++
  }
}

foreach ($dir in $staging) {
  Write-Output "INCOMPLETE_STAGING $($dir.Name)"
}

Write-Output "SUMMARY total=$($sets.Count) ok=$ok legacy=$legacy failed=$failed staging=$($staging.Count)"
if ($failed -gt 0 -or $staging.Count -gt 0) { exit 1 }
