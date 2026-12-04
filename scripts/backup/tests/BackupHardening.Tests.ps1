$ErrorActionPreference = 'Stop'
$script:Total = 0
$script:Failures = 0
$repoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))
$retentionScript = Join-Path $repoRoot 'scripts\backup\retention-dry-run.ps1'
$runScript = Join-Path $repoRoot 'scripts\backup\run-production-backup.ps1'
$secretsScript = Join-Path $repoRoot 'scripts\backup\secrets.ps1'
$cleanupScript = Join-Path $repoRoot 'scripts\backup\workdir-cleanup.ps1'
$testRoot = Join-Path ([IO.Path]::GetTempPath()) ('gifto-backup-tests-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $testRoot -Force | Out-Null

function Assert-True {
  param([bool]$Condition, [string]$Message)
  if (-not $Condition) { throw $Message }
}

function Assert-Equal {
  param($Expected, $Actual, [string]$Message)
  if ($Expected -ne $Actual) { throw "$Message expected=[$Expected] actual=[$Actual]" }
}

function Assert-Contains {
  param([string]$Text, [string]$Needle, [string]$Message)
  if ($Text -notlike "*$Needle*") { throw "$Message missing [$Needle]" }
}

function Invoke-Test {
  param([string]$Name, [scriptblock]$Body)
  $script:Total++
  try {
    & $Body
    Write-Output "TEST_OK $Name"
  } catch {
    $script:Failures++
    Write-Output "TEST_FAILED $Name :: $($_.Exception.Message)"
  }
}

function Get-TestTimestamp {
  param([string]$Name)
  try {
    return [DateTime]::ParseExact(
      $Name.Substring(0, 16),
      "yyyyMMdd'T'HHmmss'Z'",
      [Globalization.CultureInfo]::InvariantCulture,
      [Globalization.DateTimeStyles]::AssumeUniversal -bor [Globalization.DateTimeStyles]::AdjustToUniversal
    )
  } catch {
    return [DateTime]::SpecifyKind([DateTime]::new(2026, 11, 27, 0, 0, 0), [DateTimeKind]::Utc)
  }
}

function New-TestBackupRoot {
  param([string]$Name)
  $root = Join-Path $testRoot $Name
  New-Item -ItemType Directory -Path (Join-Path $root 'sets') -Force | Out-Null
  New-Item -ItemType Directory -Path (Join-Path $root 'logs') -Force | Out-Null
  return $root
}

function New-TestManifest {
  param([string]$BackupRoot, [string[]]$Names)
  $entries = @($Names | ForEach-Object { [ordered]@{ name = $_; reason = 'test' } })
  $payload = [ordered]@{
    format = 'gifto-retention-protected-v1'
    created_at = '2026-11-27T00:00:00Z'
    policy = [ordered]@{ daily_window_days = 90; monthly_window_months = 12 }
    sets = $entries
  }
  $payload | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $BackupRoot 'retention-protected.json') -Encoding utf8
}

function New-TestSet {
  param(
    [string]$BackupRoot,
    [string]$Name,
    [ValidateSet('complete', 'legacy')]
    [string]$Status = 'complete',
    [switch]$BadHash
  )

  $setPath = Join-Path (Join-Path $BackupRoot 'sets') $Name
  New-Item -ItemType Directory -Path (Join-Path $setPath 'manifests') -Force | Out-Null
  $created = Get-TestTimestamp $Name
  Set-Content -LiteralPath (Join-Path $setPath 'payload.txt') -Value "payload-$Name" -Encoding utf8

  $metadata = [ordered]@{
    format = 'gifto-backup-v1'
    created_at = $created.ToString('o')
  }
  if ($Status -eq 'complete') { $metadata.status = 'complete' }
  $metadata | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $setPath 'manifests\backup-set.json') -Encoding utf8

  if ($Status -eq 'complete') {
    $complete = @(
      'format=gifto-backup-v1',
      "backup=$Name",
      "completed_at=$($created.ToString('o'))"
    )
    Set-Content -LiteralPath (Join-Path $setPath 'COMPLETE') -Value $complete -Encoding ascii
  }

  $lines = @()
  $files = @(Get-ChildItem -LiteralPath $setPath -Recurse -File -Force | Sort-Object FullName)
  foreach ($file in $files) {
    $relative = $file.FullName.Substring($setPath.Length + 1).Replace('\', '/')
    $hash = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($BadHash -and $file.Name -eq 'payload.txt') { $hash = ('0' * 64) }
    $lines += "$hash  $relative"
  }
  Set-Content -LiteralPath (Join-Path $setPath 'SHA256SUMS') -Value $lines -Encoding ascii
}

function New-TestRestoreLog {
  param([string]$BackupRoot, [string]$SetName, [string]$Stamp)
  $content = @(
    "RESTORE_OK $SetName",
    'RESTORE_TEST_OK'
  )
  Set-Content -LiteralPath (Join-Path (Join-Path $BackupRoot 'logs') "restore-$Stamp.log") -Value $content -Encoding utf8
}

function Invoke-Retention {
  param([string]$BackupRoot, [string[]]$ExtraArgs = @())
  $arguments = @(
    '-NoProfile',
    '-ExecutionPolicy',
    'Bypass',
    '-File',
    $retentionScript,
    '-BackupRoot',
    $BackupRoot
  ) + $ExtraArgs
  $output = & pwsh @arguments 2>&1
  return [pscustomobject]@{
    ExitCode = $LASTEXITCODE
    Output = ($output | Out-String)
  }
}

function Get-ReportSet {
  param($Report, [string]$Name)
  $matches = @($Report.sets | Where-Object { $_.name -eq $Name })
  if ($matches.Count -ne 1) { throw "expected one report set $Name, got $($matches.Count)" }
  return $matches[0]
}

function Assert-Reason {
  param($Set, [string]$Reason)
  Assert-True (@($Set.reasons) -contains $Reason) "set $($Set.name) missing reason $Reason; got $($Set.reasons -join ',')"
}

function New-PreflightFixture {
  param([string]$Name, [switch]$DockerAvailable)

  $root = Join-Path $testRoot $Name
  $repo = Join-Path $root 'repo'
  $backupDir = Join-Path $repo 'scripts\backup'
  $fakeBin = Join-Path $root 'bin'
  $secrets = Join-Path $root 'secrets'
  $backupRoot = Join-Path $root 'backups'
  $work = Join-Path $root 'work'
  New-Item -ItemType Directory -Path $backupDir -Force | Out-Null
  New-Item -ItemType Directory -Path $fakeBin -Force | Out-Null
  New-Item -ItemType Directory -Path $secrets -Force | Out-Null
  New-Item -ItemType Directory -Path (Join-Path $backupRoot 'sets') -Force | Out-Null
  New-Item -ItemType Directory -Path (Join-Path $backupRoot 'logs') -Force | Out-Null
  New-Item -ItemType Directory -Path $work -Force | Out-Null
  Copy-Item -LiteralPath $runScript -Destination $backupDir
  Copy-Item -LiteralPath $secretsScript -Destination $backupDir
  Copy-Item -LiteralPath $cleanupScript -Destination $backupDir
  Set-Content -LiteralPath (Join-Path $secrets 'supabase-access-token.txt') -Value 'test-token' -Encoding ascii

  if ($DockerAvailable) {
    Set-Content -LiteralPath (Join-Path $fakeBin 'docker.cmd') -Value @('@echo off', 'echo 29.6.1', 'exit /b 0') -Encoding ascii
    $fakeBackup = @'
param(
  [string]$WorkDir,
  [string]$BackupRoot,
  [string]$SecretsDir,
  [string]$ProdRef,
  [switch]$KeepWorkDir
)
$set = Join-Path $BackupRoot 'sets\20261127T000000Z'
New-Item -ItemType Directory -Path $set -Force | Out-Null
Set-Content -LiteralPath (Join-Path $set 'COMPLETE') -Value @('format=gifto-backup-v1', 'backup=20261127T000000Z') -Encoding ascii
'@
    Set-Content -LiteralPath (Join-Path $backupDir 'backup-production.ps1') -Value $fakeBackup -Encoding utf8
  } else {
    Set-Content -LiteralPath (Join-Path $fakeBin 'docker.cmd') -Value @('@echo off', 'exit /b 1') -Encoding ascii
  }

  Set-Content -LiteralPath (Join-Path $fakeBin 'supabase.cmd') -Value @('@echo off', 'exit /b 0') -Encoding ascii

  return [pscustomobject]@{
    Repo = $repo
    RunScript = Join-Path $backupDir 'run-production-backup.ps1'
    FakeBin = $fakeBin
    Secrets = $secrets
    BackupRoot = $backupRoot
    WorkDir = $work
  }
}

try {
  Invoke-Test 'retention uses 90 inclusive UTC calendar days' {
    $root = New-TestBackupRoot 'daily-window'
    New-TestManifest $root @()
    New-TestSet $root '20260830T120000Z'
    New-TestSet $root '20260829T120000Z'
    New-TestSet $root '20261127T120000Z'
    $reportPath = Join-Path $root 'report.json'
    $result = Invoke-Retention $root @('-NowUtc', '2026-11-27T12:00:00Z', '-DailyWindowDays', '90', '-MonthlyWindowMonths', '1', '-ReportPath', $reportPath)
    Assert-Equal 0 $result.ExitCode "retention exit code; output=$($result.Output)"
    $report = Get-Content -LiteralPath $reportPath -Raw | ConvertFrom-Json
    Assert-Equal '2026-08-30' $report.summary.window_start_day 'daily window start'
    Assert-Reason (Get-ReportSet $report '20260830T120000Z') 'daily-window'
    Assert-Equal 'ELIGIBLE' (Get-ReportSet $report '20260829T120000Z').decision 'outside daily window'
    Assert-Equal 1 $report.summary.eligible 'eligible count'
    Assert-Equal 0 $report.summary.deleted 'deleted count'
  }

  Invoke-Test 'multiple sets on one UTC day consume one daily slot' {
    $root = New-TestBackupRoot 'same-day'
    New-TestManifest $root @()
    New-TestSet $root '20261127T090000Z'
    New-TestSet $root '20261127T120000Z'
    New-TestSet $root '20261126T120000Z'
    $reportPath = Join-Path $root 'report.json'
    $result = Invoke-Retention $root @('-NowUtc', '2026-11-27T12:00:00Z', '-DailyWindowDays', '90', '-MonthlyWindowMonths', '1', '-ReportPath', $reportPath)
    Assert-Equal 0 $result.ExitCode "retention exit code; output=$($result.Output)"
    $report = Get-Content -LiteralPath $reportPath -Raw | ConvertFrom-Json
    Assert-Reason (Get-ReportSet $report '20261127T120000Z') 'daily-window'
    Assert-Reason (Get-ReportSet $report '20261126T120000Z') 'daily-window'
    Assert-Equal 'ELIGIBLE' (Get-ReportSet $report '20261127T090000Z').decision 'older same-day set'
    Assert-Equal 1 $report.summary.eligible 'eligible count'
  }

  Invoke-Test 'monthly window uses 12 inclusive UTC calendar months' {
    $root = New-TestBackupRoot 'monthly-window'
    New-TestManifest $root @()
    New-TestSet $root '20251201T120000Z'
    New-TestSet $root '20251130T120000Z'
    New-TestSet $root '20261127T120000Z'
    $reportPath = Join-Path $root 'report.json'
    $result = Invoke-Retention $root @('-NowUtc', '2026-11-27T12:00:00Z', '-DailyWindowDays', '1', '-MonthlyWindowMonths', '12', '-ReportPath', $reportPath)
    Assert-Equal 0 $result.ExitCode "retention exit code; output=$($result.Output)"
    $report = Get-Content -LiteralPath $reportPath -Raw | ConvertFrom-Json
    Assert-Equal '2025-12' $report.summary.window_start_month 'monthly window start'
    Assert-Reason (Get-ReportSet $report '20251201T120000Z') 'monthly-window'
    Assert-Equal 'ELIGIBLE' (Get-ReportSet $report '20251130T120000Z').decision 'outside monthly window'
    Assert-Equal 1 $report.summary.eligible 'eligible count'
  }

  Invoke-Test 'missing months do not shift the monthly window' {
    $root = New-TestBackupRoot 'missing-months'
    New-TestManifest $root @()
    New-TestSet $root '20251231T120000Z'
    New-TestSet $root '20251031T120000Z'
    New-TestSet $root '20261127T120000Z'
    $reportPath = Join-Path $root 'report.json'
    $result = Invoke-Retention $root @('-NowUtc', '2026-11-27T12:00:00Z', '-DailyWindowDays', '1', '-MonthlyWindowMonths', '12', '-ReportPath', $reportPath)
    Assert-Equal 0 $result.ExitCode "retention exit code; output=$($result.Output)"
    $report = Get-Content -LiteralPath $reportPath -Raw | ConvertFrom-Json
    Assert-Reason (Get-ReportSet $report '20251231T120000Z') 'monthly-window'
    Assert-Equal 'ELIGIBLE' (Get-ReportSet $report '20251031T120000Z').decision 'missing-month set'
  }

  Invoke-Test 'invalid hashes are retained and never eligible' {
    $root = New-TestBackupRoot 'invalid-hash'
    New-TestManifest $root @()
    New-TestSet $root '20261127T110000Z'
    New-TestSet $root '20261127T120000Z' -BadHash
    $reportPath = Join-Path $root 'report.json'
    $result = Invoke-Retention $root @('-NowUtc', '2026-11-27T12:00:00Z', '-DailyWindowDays', '1', '-MonthlyWindowMonths', '1', '-ReportPath', $reportPath)
    Assert-Equal 0 $result.ExitCode "retention exit code; output=$($result.Output)"
    $report = Get-Content -LiteralPath $reportPath -Raw | ConvertFrom-Json
    $bad = Get-ReportSet $report '20261127T120000Z'
    Assert-Equal 'invalid' $bad.status 'invalid set status'
    Assert-Equal 'KEEP' $bad.decision 'invalid set decision'
    Assert-Reason $bad 'status-invalid'
    Assert-Equal 1 $report.summary.invalid 'invalid count'
  }

  Invoke-Test 'latest complete set is retained outside both windows' {
    $root = New-TestBackupRoot 'latest-complete'
    New-TestManifest $root @()
    New-TestSet $root '20200101T120000Z'
    $reportPath = Join-Path $root 'report.json'
    $result = Invoke-Retention $root @('-NowUtc', '2026-11-27T12:00:00Z', '-DailyWindowDays', '1', '-MonthlyWindowMonths', '1', '-ReportPath', $reportPath)
    Assert-Equal 0 $result.ExitCode "retention exit code; output=$($result.Output)"
    $report = Get-Content -LiteralPath $reportPath -Raw | ConvertFrom-Json
    $set = Get-ReportSet $report '20200101T120000Z'
    Assert-Equal 'KEEP' $set.decision 'latest complete decision'
    Assert-Reason $set 'latest-complete-set'
    Assert-Equal 0 $report.summary.eligible 'eligible count'
  }

  Invoke-Test 'invalid UTC timestamp is retained' {
    $root = New-TestBackupRoot 'invalid-timestamp'
    New-TestManifest $root @()
    New-TestSet $root '20261301T000000Z'
    $reportPath = Join-Path $root 'report.json'
    $result = Invoke-Retention $root @('-NowUtc', '2026-11-27T12:00:00Z', '-DailyWindowDays', '1', '-MonthlyWindowMonths', '1', '-ReportPath', $reportPath)
    Assert-Equal 0 $result.ExitCode "retention exit code; output=$($result.Output)"
    $report = Get-Content -LiteralPath $reportPath -Raw | ConvertFrom-Json
    $set = Get-ReportSet $report '20261301T000000Z'
    Assert-Equal 'invalid' $set.status 'invalid timestamp status'
    Assert-Equal 'KEEP' $set.decision 'invalid timestamp decision'
    Assert-Reason $set 'status-invalid'
  }

  Invoke-Test 'legacy and unexpected directories are retained' {
    $root = New-TestBackupRoot 'retained-statuses'
    New-TestManifest $root @()
    New-TestSet $root '20261127T120000Z' -Status legacy
    New-Item -ItemType Directory -Path (Join-Path (Join-Path $root 'sets') 'notes') -Force | Out-Null
    Set-Content -LiteralPath (Join-Path (Join-Path (Join-Path $root 'sets') 'notes') 'readme.txt') -Value 'unexpected' -Encoding utf8
    $reportPath = Join-Path $root 'report.json'
    $result = Invoke-Retention $root @('-NowUtc', '2026-11-27T12:00:00Z', '-DailyWindowDays', '1', '-MonthlyWindowMonths', '1', '-ReportPath', $reportPath)
    Assert-Equal 0 $result.ExitCode "retention exit code; output=$($result.Output)"
    $report = Get-Content -LiteralPath $reportPath -Raw | ConvertFrom-Json
    $legacy = Get-ReportSet $report '20261127T120000Z'
    Assert-Equal 'legacy' $legacy.status 'legacy status'
    Assert-Equal 'KEEP' $legacy.decision 'legacy decision'
    Assert-Reason $legacy 'status-legacy'
    $unexpected = Get-ReportSet $report 'notes'
    Assert-Equal 'KEEP' $unexpected.decision 'unexpected decision'
    Assert-Reason $unexpected 'unexpected-directory'
    Assert-Equal 1 $report.summary.unexpected 'unexpected count'
  }

  Invoke-Test 'future timestamps are retained' {
    $root = New-TestBackupRoot 'future-set'
    New-TestManifest $root @()
    New-TestSet $root '20261127T120000Z'
    New-TestSet $root '20261201T120000Z'
    $reportPath = Join-Path $root 'report.json'
    $result = Invoke-Retention $root @('-NowUtc', '2026-11-27T12:00:00Z', '-DailyWindowDays', '1', '-MonthlyWindowMonths', '1', '-ReportPath', $reportPath)
    Assert-Equal 0 $result.ExitCode "retention exit code; output=$($result.Output)"
    $report = Get-Content -LiteralPath $reportPath -Raw | ConvertFrom-Json
    $future = Get-ReportSet $report '20261201T120000Z'
    Assert-Equal 'KEEP' $future.decision 'future decision'
    Assert-Reason $future 'future-timestamp'
    Assert-Equal 'KEEP' (Get-ReportSet $report '20261127T120000Z').decision 'current set decision'
  }

  Invoke-Test 'protected manifest entries are retained outside both windows' {
    $root = New-TestBackupRoot 'manifest-protection'
    New-TestManifest $root @('20260101T120000Z')
    New-TestSet $root '20260101T120000Z'
    New-TestSet $root '20261127T120000Z'
    $reportPath = Join-Path $root 'report.json'
    $result = Invoke-Retention $root @('-NowUtc', '2026-11-27T12:00:00Z', '-DailyWindowDays', '1', '-MonthlyWindowMonths', '1', '-ReportPath', $reportPath)
    Assert-Equal 0 $result.ExitCode "retention exit code; output=$($result.Output)"
    $report = Get-Content -LiteralPath $reportPath -Raw | ConvertFrom-Json
    $old = Get-ReportSet $report '20260101T120000Z'
    Assert-Equal 'KEEP' $old.decision 'manifest set decision'
    Assert-Reason $old 'protected-manifest'
    Assert-Equal 0 $report.summary.eligible 'eligible count'
  }

  Invoke-Test 'all successful restore evidence is retained and latest is marked' {
    $root = New-TestBackupRoot 'restore-evidence'
    New-TestManifest $root @()
    New-TestSet $root '20260101T120000Z'
    New-TestSet $root '20260201T120000Z'
    New-TestSet $root '20261127T120000Z'
    New-TestRestoreLog $root '20260101T120000Z' '20261120T120000Z'
    New-TestRestoreLog $root '20260201T120000Z' '20261121T120000Z'
    $reportPath = Join-Path $root 'report.json'
    $result = Invoke-Retention $root @('-NowUtc', '2026-11-27T12:00:00Z', '-DailyWindowDays', '1', '-MonthlyWindowMonths', '1', '-ReportPath', $reportPath)
    Assert-Equal 0 $result.ExitCode "retention exit code; output=$($result.Output)"
    $report = Get-Content -LiteralPath $reportPath -Raw | ConvertFrom-Json
    $older = Get-ReportSet $report '20260101T120000Z'
    $latest = Get-ReportSet $report '20260201T120000Z'
    Assert-Reason $older 'restore-evidence'
    Assert-Reason $latest 'restore-evidence'
    Assert-Reason $latest 'latest-restore-evidence'
    Assert-Equal '20260201T120000Z' $report.summary.latest_restore_evidence 'latest restore evidence'
  }

  Invoke-Test 'missing protected manifest protects every directory' {
    $root = New-TestBackupRoot 'manifest-missing'
    New-TestSet $root '20260101T120000Z'
    $reportPath = Join-Path $root 'report.json'
    $result = Invoke-Retention $root @('-NowUtc', '2026-11-27T12:00:00Z', '-DailyWindowDays', '1', '-MonthlyWindowMonths', '1', '-ReportPath', $reportPath)
    Assert-Equal 0 $result.ExitCode "retention exit code; output=$($result.Output)"
    $report = Get-Content -LiteralPath $reportPath -Raw | ConvertFrom-Json
    $set = Get-ReportSet $report '20260101T120000Z'
    Assert-Equal 'KEEP' $set.decision 'missing manifest decision'
    Assert-Reason $set 'manifest-missing'
    Assert-Equal 0 $report.summary.eligible 'eligible count'
  }

  Invoke-Test 'apply is refused and deletes nothing' {
    $root = New-TestBackupRoot 'apply-refused'
    New-TestManifest $root @()
    New-TestSet $root '20261127T120000Z'
    $result = Invoke-Retention $root @('-Apply')
    Assert-True ($result.ExitCode -ne 0) 'apply should fail'
    Assert-Contains $result.Output 'disabled' 'apply refusal message'
    Assert-True (Test-Path -LiteralPath (Join-Path (Join-Path $root 'sets') '20261127T120000Z')) 'set should still exist'
  }

  Invoke-Test 'preflight Docker failure writes failed status and no set' {
    $fixture = New-PreflightFixture 'preflight-failure'
    $oldPath = $env:PATH
    try {
      $env:PATH = "$($fixture.FakeBin);$oldPath"
      $arguments = @(
        '-NoProfile',
        '-ExecutionPolicy',
        'Bypass',
        '-File',
        $fixture.RunScript,
        '-WorkDir',
        $fixture.WorkDir,
        '-BackupRoot',
        $fixture.BackupRoot,
        '-SecretsDir',
        $fixture.Secrets,
        '-ProdRef',
        'test-ref',
        '-SkipDumps',
        '-SkipStorage'
      )
      $output = & pwsh @arguments 2>&1
      $exitCode = $LASTEXITCODE
    } finally {
      $env:PATH = $oldPath
    }
    $text = $output | Out-String
    Assert-True ($exitCode -ne 0) 'preflight failure should exit nonzero'
    Assert-Contains $text 'BACKUP_PIPELINE_FAILED' 'failure marker'
    Assert-Contains $text 'Docker daemon is not running' 'safe Docker error'
    $statusPath = Join-Path (Join-Path $fixture.BackupRoot 'logs') 'last-backup-run.json'
    Assert-True (Test-Path -LiteralPath $statusPath) 'status file should exist'
    $status = Get-Content -LiteralPath $statusPath -Raw | ConvertFrom-Json
    Assert-Equal 'failed' $status.status 'status should be failed'
    Assert-True (-not $status.backup_set) 'failed status should not include a backup set'
    Assert-True ($status.error -like '*Docker daemon is not running*') 'safe error in status'
    Assert-True (-not (Get-ChildItem -LiteralPath (Join-Path $fixture.BackupRoot 'sets') -Force)) 'no set should be created'
    Assert-True (-not ((Get-Content -LiteralPath $statusPath -Raw) -like '*test-token*')) 'token must not leak to status'
  }

  Invoke-Test 'preflight success preserves success status and marker' {
    $fixture = New-PreflightFixture 'preflight-success' -DockerAvailable
    $oldPath = $env:PATH
    try {
      $env:PATH = "$($fixture.FakeBin);$oldPath"
      $arguments = @(
        '-NoProfile',
        '-ExecutionPolicy',
        'Bypass',
        '-File',
        $fixture.RunScript,
        '-WorkDir',
        $fixture.WorkDir,
        '-BackupRoot',
        $fixture.BackupRoot,
        '-SecretsDir',
        $fixture.Secrets,
        '-ProdRef',
        'test-ref',
        '-SkipDumps',
        '-SkipStorage'
      )
      $output = & pwsh @arguments 2>&1
      $exitCode = $LASTEXITCODE
    } finally {
      $env:PATH = $oldPath
    }
    $text = $output | Out-String
    Assert-Equal 0 $exitCode "preflight success exit code; output=$text"
    Assert-Contains $text 'BACKUP_PIPELINE_OK' 'success marker'
    $statusPath = Join-Path (Join-Path $fixture.BackupRoot 'logs') 'last-backup-run.json'
    $status = Get-Content -LiteralPath $statusPath -Raw | ConvertFrom-Json
    Assert-Equal 'success' $status.status 'success status'
    Assert-True ($status.backup_set -like '*20261127T000000Z*') 'backup set path'
  }
} finally {
  if (Test-Path -LiteralPath $testRoot) {
    Remove-Item -LiteralPath $testRoot -Recurse -Force -ErrorAction SilentlyContinue
  }
}

Write-Output "TESTS total=$($script:Total) failed=$($script:Failures)"
if ($script:Failures -gt 0) { exit 1 }
