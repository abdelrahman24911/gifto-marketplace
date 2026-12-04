param(
  [string]$BackupRoot = 'C:\Users\bodyo\OneDrive\GiftoBackups',
  [ValidateRange(1, 3660)]
  [int]$DailyWindowDays = 90,
  [ValidateRange(1, 120)]
  [int]$MonthlyWindowMonths = 12,
  [string]$ProtectedManifest = '',
  [datetime]$NowUtc = [datetime]::UtcNow,
  [switch]$Apply,
  [switch]$ConfirmDelete,
  [string]$ReportPath = ''
)

$ErrorActionPreference = 'Stop'
if ($Apply) { throw 'Retention deletion is disabled in Phase 1; this script is dry-run only.' }
if ($ConfirmDelete) { throw 'Retention deletion is disabled in Phase 1; -ConfirmDelete is not accepted.' }

$now = if ($NowUtc.Kind -eq [DateTimeKind]::Utc) {
  $NowUtc
} elseif ($NowUtc.Kind -eq [DateTimeKind]::Local) {
  $NowUtc.ToUniversalTime()
} else {
  [DateTime]::SpecifyKind($NowUtc, [DateTimeKind]::Utc)
}
$windowStartDay = $now.Date.AddDays(-1 * ($DailyWindowDays - 1))
$currentMonthStart = [DateTime]::new($now.Year, $now.Month, 1, 0, 0, 0, [DateTimeKind]::Utc)
$windowStartMonth = $currentMonthStart.AddMonths(-1 * ($MonthlyWindowMonths - 1))

$setsDir = Join-Path $BackupRoot 'sets'
if (-not (Test-Path -LiteralPath $setsDir -PathType Container)) { throw "missing $setsDir" }
if ([string]::IsNullOrWhiteSpace($ProtectedManifest)) {
  $ProtectedManifest = Join-Path $BackupRoot 'retention-protected.json'
}

function Get-GiftoSetTimestamp {
  param([string]$Name)

  $match = [regex]::Match($Name, '^(\d{8})T(\d{6})Z(?:-\d+)?$')
  if (-not $match.Success) { return $null }
  $value = $match.Groups[1].Value + 'T' + $match.Groups[2].Value + 'Z'
  try {
    return [DateTime]::ParseExact(
      $value,
      "yyyyMMdd'T'HHmmss'Z'",
      [Globalization.CultureInfo]::InvariantCulture,
      [Globalization.DateTimeStyles]::AssumeUniversal -bor [Globalization.DateTimeStyles]::AdjustToUniversal
    )
  } catch {
    return $null
  }
}

function Test-BackupSetHashes {
  param(
    [string]$SetPath,
    [string]$SetName,
    [switch]$RequireComplete
  )

  $sumsPath = Join-Path $SetPath 'SHA256SUMS'
  if (-not (Test-Path -LiteralPath $sumsPath)) { throw 'missing SHA256SUMS' }
  $lines = @(Get-Content -LiteralPath $sumsPath)
  if ($lines.Count -eq 0) { throw 'SHA256SUMS is empty' }

  $listed = @()
  foreach ($line in $lines) {
    if ([string]::IsNullOrWhiteSpace($line)) { continue }
    if ($line -notmatch '^([0-9a-f]{64})  (.+)$') { throw "bad SHA256SUMS line: $line" }
    $expected = $Matches[1]
    $relative = $Matches[2]
    $listed += $relative
    $path = Join-Path $SetPath ($relative.Replace('/', '\'))
    if (-not (Test-Path -LiteralPath $path)) { throw "missing file $relative" }
    $actual = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actual -ne $expected) { throw "hash mismatch $relative" }
  }

  if ($RequireComplete -and -not ($listed | Where-Object { $_ -eq 'COMPLETE' })) {
    throw 'COMPLETE is not covered by SHA256SUMS'
  }

  $actualFiles = @(
    Get-ChildItem -LiteralPath $SetPath -Recurse -File -Force |
      Where-Object { $_.Name -ne 'SHA256SUMS' } |
      ForEach-Object { $_.FullName.Substring($SetPath.Length + 1).Replace('\', '/') } |
      Sort-Object
  )
  $listedFiles = @($listed | Sort-Object -Unique)
  $unlisted = @(Compare-Object -ReferenceObject $actualFiles -DifferenceObject $listedFiles | Where-Object { $_.SideIndicator -eq '<=' })
  $missing = @(Compare-Object -ReferenceObject $actualFiles -DifferenceObject $listedFiles | Where-Object { $_.SideIndicator -eq '=>' })
  if ($unlisted.Count -gt 0) { throw "files not covered by SHA256SUMS: $($unlisted.Count)" }
  if ($missing.Count -gt 0) { throw "SHA256SUMS references missing files: $($missing.Count)" }

  if ($RequireComplete) {
    $completePath = Join-Path $SetPath 'COMPLETE'
    $complete = Get-Content -LiteralPath $completePath -Raw
    if ($complete -notmatch '(?m)^format=gifto-backup-v1\r?$') { throw 'bad COMPLETE format' }
    if ($complete -notmatch ('(?m)^backup=' + [regex]::Escape($SetName) + '\r?$')) { throw 'COMPLETE backup name mismatch' }
  }
  return $true
}

function Get-SetStatus {
  param(
    [System.IO.DirectoryInfo]$Directory
  )

  $completePath = Join-Path $Directory.FullName 'COMPLETE'
  $metadataPath = Join-Path $Directory.FullName 'manifests\backup-set.json'
  $hasComplete = Test-Path -LiteralPath $completePath
  $metadata = $null
  $metadataError = $null

  if (Test-Path -LiteralPath $metadataPath) {
    try {
      $metadata = Get-Content -LiteralPath $metadataPath -Raw | ConvertFrom-Json
    } catch {
      $metadataError = $_.Exception.Message
    }
  }

  $status = 'legacy'
  $detail = 'no COMPLETE marker'
  if ($hasComplete) {
    if (-not $metadata) {
      $status = 'invalid'
      $detail = if ($metadataError) { "unreadable metadata: $metadataError" } else { 'missing metadata' }
    } elseif ($metadata.format -ne 'gifto-backup-v1') {
      $status = 'invalid'
      $detail = "unexpected metadata format: $($metadata.format)"
    } elseif ($metadata.status -ne 'complete') {
      $status = 'invalid'
      $detail = "COMPLETE marker with metadata status $($metadata.status)"
    } else {
      $status = 'complete'
      $detail = 'complete marker and metadata'
    }
  } elseif ($metadata -and $metadata.status -eq 'complete') {
    $status = 'invalid'
    $detail = 'metadata says complete but COMPLETE marker is missing'
  } elseif ($metadataError) {
    $status = 'invalid'
    $detail = "unreadable metadata: $metadataError"
  }

  $hashVerified = $false
  if ($status -ne 'invalid') {
    try {
      $hashVerified = Test-BackupSetHashes -SetPath $Directory.FullName -SetName $Directory.Name -RequireComplete:($status -eq 'complete')
    } catch {
      $status = 'invalid'
      $detail = $_.Exception.Message
      $hashVerified = $false
    }
  }

  return [pscustomobject]@{
    Status = $status
    Detail = $detail
    HashVerified = $hashVerified
  }
}

function Get-GiftoRestoreEvidence {
  param([string]$BackupRoot)

  $evidence = @{}
  $logsDir = Join-Path $BackupRoot 'logs'
  if (Test-Path -LiteralPath $logsDir -PathType Container) {
    foreach ($file in @(Get-ChildItem -LiteralPath $logsDir -File -Filter 'restore-*.log' -Force)) {
      $content = Get-Content -LiteralPath $file.FullName -Raw
      if ([string]::IsNullOrEmpty($content)) { continue }
      $ok = [regex]::Match($content, '(?m)^RESTORE_OK\s+(\d{8}T\d{6}Z(?:-\d+)?)\s*$')
      if (-not $ok.Success) { continue }
      if ($content -notmatch '(?m)^RESTORE_TEST_OK\s*$') { continue }

      $name = $ok.Groups[1].Value
      $stamp = [regex]::Match($file.BaseName, '^restore-(\d{8}T\d{6}Z(?:-\d+)?)$')
      $timestamp = if ($stamp.Success) { Get-GiftoSetTimestamp $stamp.Groups[1].Value } else { $null }
      if (-not $timestamp) { $timestamp = $file.LastWriteTimeUtc }
      $item = [pscustomobject]@{
        SetName = $name
        TimestampUtc = $timestamp
        Source = $file.FullName
      }
      if (-not $evidence.ContainsKey($name) -or $evidence[$name].TimestampUtc -lt $timestamp) {
        $evidence[$name] = $item
      }
    }
  }

  $statusPath = Join-Path $BackupRoot 'logs\last-restore-run.json'
  if (Test-Path -LiteralPath $statusPath) {
    try {
      $restoreStatus = Get-Content -LiteralPath $statusPath -Raw | ConvertFrom-Json
      if ($restoreStatus.status -eq 'success' -and $restoreStatus.backup_set) {
        $name = Split-Path -Path $restoreStatus.backup_set -Leaf
        $timestamp = $null
        foreach ($property in @('completed_at', 'updated_at')) {
          if ($restoreStatus.$property) {
            try {
              $timestamp = [DateTime]::Parse($restoreStatus.$property, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind).ToUniversalTime()
              break
            } catch {
              $timestamp = $null
            }
          }
        }
        if (-not $timestamp) { $timestamp = (Get-Item -LiteralPath $statusPath).LastWriteTimeUtc }
        $item = [pscustomobject]@{
          SetName = $name
          TimestampUtc = $timestamp
          Source = $statusPath
        }
        if (-not $evidence.ContainsKey($name) -or $evidence[$name].TimestampUtc -lt $timestamp) {
          $evidence[$name] = $item
        }
      }
    } catch {
      Write-Output "WARN could not read restore evidence: $($_.Exception.Message)"
    }
  }

  return @($evidence.Values | Sort-Object TimestampUtc -Descending)
}

$protected = @{}
$manifestLoaded = $false
$manifestNames = @()
$manifestUnknown = @()
if (Test-Path -LiteralPath $ProtectedManifest) {
  $manifest = Get-Content -LiteralPath $ProtectedManifest -Raw | ConvertFrom-Json
  if ($manifest.format -ne 'gifto-retention-protected-v1') {
    throw "unexpected protected manifest format: $($manifest.format)"
  }
  foreach ($entry in @($manifest.sets)) {
    $name = if ($entry -is [string]) { $entry } else { $entry.name }
    if ([string]::IsNullOrWhiteSpace($name)) { throw 'protected manifest entry without a name' }
    $manifestNames += $name
    if (-not $protected.ContainsKey($name)) { $protected[$name] = [System.Collections.Generic.List[string]]::new() }
    if (-not $protected[$name].Contains('protected-manifest')) { $protected[$name].Add('protected-manifest') }
  }
  $manifestLoaded = $true
} else {
  Write-Output "WARN protected manifest missing; all sets will be protected: $ProtectedManifest"
}

$directories = @(Get-ChildItem -LiteralPath $setsDir -Directory -Force | Sort-Object Name)
if ($directories.Count -eq 0) { throw 'no backup sets found' }

$records = @()
foreach ($directory in $directories) {
  $timestamp = Get-GiftoSetTimestamp $directory.Name
  $isSetName = $directory.Name -match '^(\d{8})T(\d{6})Z(-\d+)?$'
  $status = 'unexpected'
  $detail = 'unexpected directory name'
  $hashVerified = $false
  if ($isSetName -and $timestamp) {
    $result = Get-SetStatus -Directory $directory
    $status = $result.Status
    $detail = $result.Detail
    $hashVerified = $result.HashVerified
  } elseif ($isSetName) {
    $status = 'invalid'
    $detail = 'invalid UTC timestamp in set name'
  }

  $files = @(Get-ChildItem -LiteralPath $directory.FullName -Recurse -File -Force)
  $bytes = ($files | Measure-Object -Property Length -Sum).Sum
  if (-not $bytes) { $bytes = 0 }

  $records += [pscustomobject]@{
    Name = $directory.Name
    Path = $directory.FullName
    IsSetName = $isSetName
    TimestampUtc = $timestamp
    UtcDay = if ($timestamp) { $timestamp.ToString('yyyy-MM-dd') } else { $null }
    UtcMonth = if ($timestamp) { $timestamp.ToString('yyyy-MM') } else { $null }
    Status = $status
    Detail = $detail
    HashVerified = $hashVerified
    Bytes = [int64]$bytes
    FileCount = $files.Count
  }
}

$setRecords = @($records | Where-Object { $_.IsSetName })
$timestampedRecords = @($setRecords | Where-Object { $_.TimestampUtc })
$completeRecords = @($timestampedRecords | Where-Object { $_.Status -eq 'complete' } | Sort-Object TimestampUtc -Descending)
$latestRecord = @($timestampedRecords | Sort-Object TimestampUtc -Descending | Select-Object -First 1)
$latestComplete = @($completeRecords | Select-Object -First 1)

$completeInDailyWindow = @(
  $completeRecords |
    Where-Object { $_.TimestampUtc -ge $windowStartDay -and $_.TimestampUtc -le $now }
)
$dailyProtected = @(
  $completeInDailyWindow |
    Group-Object { $_.UtcDay } |
    ForEach-Object { $_.Group | Sort-Object TimestampUtc -Descending | Select-Object -First 1 }
)

$completeInMonthlyWindow = @(
  $completeRecords |
    Where-Object { $_.TimestampUtc -ge $windowStartMonth -and $_.TimestampUtc -le $now }
)
$monthlyProtected = @(
  $completeInMonthlyWindow |
    Group-Object { $_.UtcMonth } |
    ForEach-Object { $_.Group | Sort-Object TimestampUtc -Descending | Select-Object -First 1 }
)

$futureRecords = @($completeRecords | Where-Object { $_.TimestampUtc -gt $now })
$restoreEvidence = @(Get-GiftoRestoreEvidence -BackupRoot $BackupRoot)
$restoreEvidenceUnknown = @(
  $restoreEvidence |
    Where-Object {
      $evidenceName = $_.SetName
      -not ($setRecords | Where-Object { $_.Name -eq $evidenceName })
    } |
    ForEach-Object { $_.SetName }
)

if (-not $manifestLoaded) {
  foreach ($record in $records) {
    if (-not $protected.ContainsKey($record.Name)) { $protected[$record.Name] = [System.Collections.Generic.List[string]]::new() }
    if (-not $protected[$record.Name].Contains('manifest-missing')) { $protected[$record.Name].Add('manifest-missing') }
  }
}

foreach ($record in $records) {
  if (-not $record.IsSetName -or $record.Status -ne 'complete') {
    if (-not $protected.ContainsKey($record.Name)) { $protected[$record.Name] = [System.Collections.Generic.List[string]]::new() }
    $reason = if ($record.IsSetName) { "status-$($record.Status)" } else { 'unexpected-directory' }
    if (-not $protected[$record.Name].Contains($reason)) { $protected[$record.Name].Add($reason) }
  }
}

foreach ($record in $latestRecord) {
  if (-not $protected.ContainsKey($record.Name)) { $protected[$record.Name] = [System.Collections.Generic.List[string]]::new() }
  if (-not $protected[$record.Name].Contains('latest-set')) { $protected[$record.Name].Add('latest-set') }
}
foreach ($record in $latestComplete) {
  if (-not $protected.ContainsKey($record.Name)) { $protected[$record.Name] = [System.Collections.Generic.List[string]]::new() }
  if (-not $protected[$record.Name].Contains('latest-complete-set')) { $protected[$record.Name].Add('latest-complete-set') }
}
foreach ($record in $dailyProtected) {
  if (-not $protected.ContainsKey($record.Name)) { $protected[$record.Name] = [System.Collections.Generic.List[string]]::new() }
  if (-not $protected[$record.Name].Contains('daily-window')) { $protected[$record.Name].Add('daily-window') }
}
foreach ($record in $monthlyProtected) {
  if (-not $protected.ContainsKey($record.Name)) { $protected[$record.Name] = [System.Collections.Generic.List[string]]::new() }
  if (-not $protected[$record.Name].Contains('monthly-window')) { $protected[$record.Name].Add('monthly-window') }
}
foreach ($record in $futureRecords) {
  if (-not $protected.ContainsKey($record.Name)) { $protected[$record.Name] = [System.Collections.Generic.List[string]]::new() }
  if (-not $protected[$record.Name].Contains('future-timestamp')) { $protected[$record.Name].Add('future-timestamp') }
}
foreach ($evidence in $restoreEvidence) {
  $record = @($setRecords | Where-Object { $_.Name -eq $evidence.SetName } | Select-Object -First 1)
  if ($record.Count -eq 0) { continue }
  if (-not $protected.ContainsKey($record[0].Name)) { $protected[$record[0].Name] = [System.Collections.Generic.List[string]]::new() }
  if (-not $protected[$record[0].Name].Contains('restore-evidence')) { $protected[$record[0].Name].Add('restore-evidence') }
}
$latestRestoreEvidence = @($restoreEvidence | Select-Object -First 1)
foreach ($evidence in $latestRestoreEvidence) {
  $record = @($setRecords | Where-Object { $_.Name -eq $evidence.SetName } | Select-Object -First 1)
  if ($record.Count -eq 0) { continue }
  if (-not $protected.ContainsKey($record[0].Name)) { $protected[$record[0].Name] = [System.Collections.Generic.List[string]]::new() }
  if (-not $protected[$record[0].Name].Contains('latest-restore-evidence')) { $protected[$record[0].Name].Add('latest-restore-evidence') }
}

$manifestUnknown = @(
  $manifestNames |
    Where-Object {
      $manifestName = $_
      -not ($records | Where-Object { $_.Name -eq $manifestName })
    } |
    Sort-Object -Unique
)

$reportRecords = @()
$eligible = @()
foreach ($record in $records) {
  $reasons = @()
  if ($protected.ContainsKey($record.Name)) { $reasons = @($protected[$record.Name]) }
  $decision = if ($reasons.Count -gt 0) { 'KEEP' } elseif ($record.Status -eq 'complete') { 'ELIGIBLE' } else { 'RETAIN' }
  if ($decision -eq 'ELIGIBLE') { $eligible += $record }
  $reportRecords += [pscustomobject]@{
    name = $record.Name
    status = $record.Status
    detail = $record.Detail
    hash_verified = $record.HashVerified
    timestamp_utc = if ($record.TimestampUtc) { $record.TimestampUtc.ToString('o') } else { $null }
    utc_day = $record.UtcDay
    utc_month = $record.UtcMonth
    bytes = $record.Bytes
    files = $record.FileCount
    decision = $decision
    reasons = $reasons
  }
}

$eligible = @($eligible | Sort-Object Name)
$deleted = @()

$summary = [ordered]@{
  sets = $records.Count
  complete = $completeRecords.Count
  legacy = @($setRecords | Where-Object { $_.Status -eq 'legacy' }).Count
  invalid = @($setRecords | Where-Object { $_.Status -eq 'invalid' }).Count
  unexpected = @($records | Where-Object { -not $_.IsSetName }).Count
  protected = @($reportRecords | Where-Object { $_.decision -eq 'KEEP' }).Count
  eligible = $eligible.Count
  deleted = $deleted.Count
  manifest_loaded = $manifestLoaded
  manifest_unknown = @($manifestUnknown | Sort-Object -Unique).Count
  latest_set = if ($latestRecord.Count -gt 0) { $latestRecord[0].Name } else { $null }
  latest_complete_set = if ($latestComplete.Count -gt 0) { $latestComplete[0].Name } else { $null }
  latest_restore_evidence = if ($latestRestoreEvidence.Count -gt 0) { $latestRestoreEvidence[0].SetName } else { $null }
  restore_evidence_unknown = @($restoreEvidenceUnknown | Sort-Object -Unique).Count
  daily_window_days = $DailyWindowDays
  monthly_window_months = $MonthlyWindowMonths
  window_start_day = $windowStartDay.ToString('yyyy-MM-dd')
  window_start_month = $windowStartMonth.ToString('yyyy-MM')
  now_utc = $now.ToString('o')
  hash_verification = $true
  apply_available = $false
}

$report = [ordered]@{
  format = 'gifto-retention-report-v1'
  generated_at = $now.ToString('o')
  mode = 'dry-run'
  backup_root = $BackupRoot
  protected_manifest = $ProtectedManifest
  policy = [ordered]@{
    daily_window_days = $DailyWindowDays
    monthly_window_months = $MonthlyWindowMonths
    utc_calendar_days = $true
    utc_calendar_months = $true
    hash_verification = $true
    apply_available = $false
  }
  summary = $summary
  sets = $reportRecords
  manifest_unknown = @($manifestUnknown | Sort-Object -Unique)
  restore_evidence = @($restoreEvidence | ForEach-Object {
    [pscustomobject]@{
      set = $_.SetName
      timestamp_utc = $_.TimestampUtc.ToString('o')
      source = $_.Source
    }
  })
  deleted = $deleted
}

Write-Output 'RETENTION_MODE dry-run'
Write-Output ("RETENTION_POLICY daily_days={0} monthly_months={1} hash_verification=True utc=True apply_available=False" -f $DailyWindowDays, $MonthlyWindowMonths)
Write-Output ("RETENTION_WINDOW daily_start={0} monthly_start={1} now_utc={2}" -f $summary.window_start_day, $summary.window_start_month, $summary.now_utc)
foreach ($record in $reportRecords) {
  $reasonText = if ($record.reasons.Count -gt 0) { $record.reasons -join ',' } else { 'none' }
  Write-Output ("SET {0} status={1} hash={2} decision={3} reasons={4} bytes={5}" -f $record.name, $record.status, $record.hash_verified, $record.decision, $reasonText, $record.bytes)
}
Write-Output ("SUMMARY sets={0} complete={1} legacy={2} invalid={3} unexpected={4} protected={5} eligible={6} deleted={7} manifest_loaded={8} manifest_unknown={9} daily_days={10} monthly_months={11}" -f $summary.sets, $summary.complete, $summary.legacy, $summary.invalid, $summary.unexpected, $summary.protected, $summary.eligible, $summary.deleted, $summary.manifest_loaded, $summary.manifest_unknown, $summary.daily_window_days, $summary.monthly_window_months)

if ($ReportPath) {
  $reportDir = Split-Path -Parent $ReportPath
  if ($reportDir -and -not (Test-Path -LiteralPath $reportDir)) { New-Item -ItemType Directory -Path $reportDir -Force | Out-Null }
  $report | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $ReportPath -Encoding utf8
  Write-Output "REPORT_WRITTEN $ReportPath"
}
