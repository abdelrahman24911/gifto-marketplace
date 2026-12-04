$ErrorActionPreference = 'Stop'
$script:Total = 0
$script:Failures = 0
$repoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))
$commonScript = Join-Path $repoRoot 'scripts\backup\scheduled-run-common.ps1'
$dockerScript = Join-Path $repoRoot 'scripts\backup\docker-readiness.ps1'
$backupWrapper = Join-Path $repoRoot 'scripts\backup\invoke-scheduled-backup.ps1'
$restoreWrapper = Join-Path $repoRoot 'scripts\restore\invoke-scheduled-restore.ps1'
$testRoot = Join-Path ([IO.Path]::GetTempPath()) ('gifto-phase2-tests-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $testRoot -Force | Out-Null
. $commonScript
. $dockerScript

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

function Assert-NotContains {
  param([string]$Text, [string]$Needle, [string]$Message)
  if ($Text -like "*$Needle*") { throw "$Message unexpectedly contains [$Needle]" }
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

function New-Fixture {
  param([string]$Name)
  $root = Join-Path $testRoot $Name
  $backup = Join-Path $root 'backups'
  $logs = Join-Path $backup 'logs'
  $work = Join-Path $root 'work'
  $secrets = Join-Path $root 'secrets'
  New-Item -ItemType Directory -Path $logs, $work, $secrets -Force | Out-Null
  return [pscustomobject]@{
    Root = $root
    Backup = $backup
    Logs = $logs
    Work = $work
    Secrets = $secrets
  }
}

function New-FakeDocker {
  param(
    [string]$Root,
    [ValidateSet('ready', 'cli-start', 'no-cli', 'never-ready')]
    [string]$Mode
  )

  $ready = Join-Path $Root 'ready.flag'
  $calls = Join-Path $Root 'docker-calls.log'
  $template = if ($Mode -eq 'ready') {
@'
@echo off
echo %* >>"__CALLS__"
if "%1"=="version" (echo 29.6.1 & exit /b 0)
exit /b 1
'@
  } elseif ($Mode -eq 'cli-start') {
@'
@echo off
echo %* >>"__CALLS__"
if "%1"=="version" (
  if exist "__READY__" (echo 29.6.1 & exit /b 0)
  echo failed to connect to the docker API 1>&2
  exit /b 1
)
if "%1"=="desktop" (
  if "%2"=="start" (
    if "%3"=="--help" (echo Usage: docker desktop start & exit /b 0)
    echo ready>"__READY__"
    exit /b 0
  )
)
exit /b 1
'@
  } elseif ($Mode -eq 'no-cli') {
@'
@echo off
echo %* >>"__CALLS__"
if "%1"=="version" (
  if exist "__READY__" (echo 29.6.1 & exit /b 0)
  echo failed to connect to the docker API 1>&2
  exit /b 1
)
if "%1"=="desktop" (echo unknown command: docker desktop 1>&2 & exit /b 1)
exit /b 1
'@
  } else {
@'
@echo off
echo %* >>"__CALLS__"
if "%1"=="version" (echo failed to connect to the docker API 1>&2 & exit /b 1)
if "%1"=="desktop" (if "%2"=="start" (if "%3"=="--help" (echo Usage & exit /b 0))) 
exit /b 0
'@
  }

  $path = Join-Path $Root 'docker.cmd'
  $content = $template.Replace('__CALLS__', $calls).Replace('__READY__', $ready)
  Set-Content -LiteralPath $path -Value $content -Encoding ascii
  return [pscustomobject]@{ Path = $path; Ready = $ready; Calls = $calls }
}

function New-FakeDesktopExe {
  param([string]$Root, [string]$ReadyPath)
  $path = Join-Path $Root 'Docker Desktop.cmd'
  $content = @'
@echo off
echo ready>"__READY__"
exit /b 0
'@.Replace('__READY__', $ReadyPath)
  Set-Content -LiteralPath $path -Value $content -Encoding ascii
  return $path
}

function New-FakeRunScript {
  param(
    [string]$Root,
    [string]$BackupRoot,
    [ValidateSet('success', 'fail', 'transient')]
    [string]$Mode,
    [string]$ErrorText = 'synthetic failure'
  )

  $calls = Join-Path $Root 'run-calls.log'
  $counter = Join-Path $Root 'run-counter.txt'
  $template = @'
param([string]$WorkDir,[string]$BackupRoot,[string]$SecretsDir,[string]$ProdRef)
$count = 0
if (Test-Path -LiteralPath '__COUNTER__') { $count = [int](Get-Content -LiteralPath '__COUNTER__' -Raw) }
$count++
Set-Content -LiteralPath '__COUNTER__' -Value $count -Encoding ascii
Add-Content -LiteralPath '__CALLS__' -Value ("attempt=" + $count) -Encoding utf8
$mode = '__MODE__'
if ($mode -eq 'transient' -and $count -lt 2) { $mode = 'fail' }
$logDir = Join-Path $BackupRoot 'logs'
if (-not (Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
if ($mode -eq 'fail') {
  [ordered]@{ status='failed'; updated_at=(Get-Date).ToUniversalTime().ToString('o'); error='__ERROR__'; pid=$PID } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $logDir 'last-backup-run.json') -Encoding utf8
  Write-Output 'BACKUP_PIPELINE_FAILED synthetic'
  exit 7
}
[ordered]@{ status='success'; updated_at=(Get-Date).ToUniversalTime().ToString('o'); completed_at=(Get-Date).ToUniversalTime().ToString('o'); backup_set=(Join-Path $BackupRoot 'sets\20261127T000000Z'); pid=$PID } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $logDir 'last-backup-run.json') -Encoding utf8
Write-Output 'BACKUP_PIPELINE_OK fake'
exit 0
'@
  $path = Join-Path $Root 'fake-run.ps1'
  $content = $template.Replace('__COUNTER__', $counter).Replace('__CALLS__', $calls).Replace('__MODE__', $Mode).Replace('__ERROR__', $ErrorText)
  Set-Content -LiteralPath $path -Value $content -Encoding utf8
  return [pscustomobject]@{ Path = $path; Calls = $calls; Counter = $counter }
}

function New-FakeRestoreScript {
  param(
    [string]$Root,
    [string]$BackupRoot,
    [ValidateSet('success', 'fail')]
    [string]$Mode
  )

  $calls = Join-Path $Root 'restore-calls.log'
  $template = @'
param([string]$BackupRoot,[string]$SecretsDir)
Add-Content -LiteralPath '__CALLS__' -Value 'restore-attempt' -Encoding utf8
$logDir = Join-Path $BackupRoot 'logs'
if (-not (Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
if ('__MODE__' -eq 'fail') {
  [ordered]@{ status='failed'; updated_at=(Get-Date).ToUniversalTime().ToString('o'); error='synthetic restore failure'; pid=$PID } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $logDir 'last-restore-run.json') -Encoding utf8
  Write-Output 'RESTORE_TEST_FAILED synthetic'
  exit 9
}
[ordered]@{ status='success'; updated_at=(Get-Date).ToUniversalTime().ToString('o'); completed_at=(Get-Date).ToUniversalTime().ToString('o'); backup_set=(Join-Path $BackupRoot 'sets\20261127T000000Z'); pid=$PID } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $logDir 'last-restore-run.json') -Encoding utf8
Write-Output 'RESTORE_TEST_OK fake'
exit 0
'@
  $path = Join-Path $Root 'fake-restore.ps1'
  $content = $template.Replace('__CALLS__', $calls).Replace('__MODE__', $Mode)
  Set-Content -LiteralPath $path -Value $content -Encoding utf8
  return [pscustomobject]@{ Path = $path; Calls = $calls }
}

function Write-SuccessStatus {
  param(
    [string]$StatusPath,
    [datetime]$CompletedLocal,
    [string]$SetPath = 'C:\fake\set'
  )
  [ordered]@{ status='success'; updated_at=$CompletedLocal.ToUniversalTime().ToString('o'); completed_at=$CompletedLocal.ToUniversalTime().ToString('o'); backup_set=$SetPath } |
    ConvertTo-Json | Set-Content -LiteralPath $StatusPath -Encoding utf8
}

function Invoke-BackupWrapper {
  param([string[]]$Arguments)
  $output = & pwsh -NoProfile -ExecutionPolicy Bypass -File $backupWrapper @Arguments 2>&1
  return [pscustomobject]@{ ExitCode = $LASTEXITCODE; Output = ($output | Out-String) }
}

function Invoke-RestoreWrapper {
  param([string[]]$Arguments)
  $output = & pwsh -NoProfile -ExecutionPolicy Bypass -File $restoreWrapper @Arguments 2>&1
  return [pscustomobject]@{ ExitCode = $LASTEXITCODE; Output = ($output | Out-String) }
}

function Get-JournalText {
  param([string]$Path)
  if (-not (Test-Path -LiteralPath $Path)) { return '' }
  return (Get-Content -LiteralPath $Path -Raw)
}

try {
  Invoke-Test 'ensure-docker skips start when daemon is already ready' {
    $fixture = New-Fixture 'docker-ready'
    $docker = New-FakeDocker -Root $fixture.Root -Mode ready
    $result = Invoke-GiftoDockerReadiness -DockerCommand $docker.Path -TimeoutSeconds 5 -PollIntervalSeconds 1
    Assert-True $result.Ready 'docker should be ready'
    Assert-Equal $false $result.Started 'docker should not be started'
    Assert-Equal 'already-running' $result.Method 'method'
    $calls = Get-Content -LiteralPath $docker.Calls -Raw
    Assert-Contains $calls 'version' 'version check'
    Assert-NotContains $calls 'desktop start' 'no start command'
  }

  Invoke-Test 'ensure-docker starts via CLI and waits for daemon readiness' {
    $fixture = New-Fixture 'docker-cli-start'
    $docker = New-FakeDocker -Root $fixture.Root -Mode cli-start
    $result = Invoke-GiftoDockerReadiness -DockerCommand $docker.Path -TimeoutSeconds 10 -PollIntervalSeconds 1
    Assert-True $result.Ready 'docker should become ready'
    Assert-True $result.Started 'docker should be started'
    Assert-Equal 'docker-desktop-cli' $result.Method 'method'
    $calls = Get-Content -LiteralPath $docker.Calls -Raw
    Assert-Contains $calls 'desktop start --timeout' 'CLI start command'
  }

  Invoke-Test 'ensure-docker falls back to Docker Desktop exe when CLI start is unavailable' {
    $fixture = New-Fixture 'docker-exe-start'
    $docker = New-FakeDocker -Root $fixture.Root -Mode no-cli
    $desktop = New-FakeDesktopExe -Root $fixture.Root -ReadyPath $docker.Ready
    $result = Invoke-GiftoDockerReadiness -DockerCommand $docker.Path -DockerDesktopPath $desktop -TimeoutSeconds 10 -PollIntervalSeconds 1
    Assert-True $result.Ready 'docker should become ready'
    Assert-Equal 'docker-desktop-exe' $result.Method 'method'
    Assert-True (Test-Path -LiteralPath $docker.Ready) 'ready flag should exist'
  }

  Invoke-Test 'ensure-docker fails clearly on timeout' {
    $fixture = New-Fixture 'docker-timeout'
    $docker = New-FakeDocker -Root $fixture.Root -Mode never-ready
    $message = ''
    try {
      Invoke-GiftoDockerReadiness -DockerCommand $docker.Path -TimeoutSeconds 1 -PollIntervalSeconds 1 -DockerDesktopPath (Join-Path $fixture.Root 'missing.exe') | Out-Null
    } catch {
      $message = $_.Exception.Message
    }
    Assert-Contains $message 'did not become ready' 'timeout message'
  }

  Invoke-Test 'ensure-docker does not start when NoStart is set' {
    $fixture = New-Fixture 'docker-no-start'
    $docker = New-FakeDocker -Root $fixture.Root -Mode never-ready
    $message = ''
    try {
      Invoke-GiftoDockerReadiness -DockerCommand $docker.Path -NoStart -TimeoutSeconds 1 -PollIntervalSeconds 1 | Out-Null
    } catch {
      $message = $_.Exception.Message
    }
    Assert-Contains $message 'start was not attempted' 'NoStart message'
    $calls = Get-Content -LiteralPath $docker.Calls -Raw
    Assert-NotContains $calls 'desktop start' 'no start command'
  }

  Invoke-Test 'daily occurrence before 02:00 uses yesterday' {
    $now = [datetime]::new(2026, 11, 27, 1, 0, 0, [DateTimeKind]::Local)
    $occurrence = Get-GiftoDailyOccurrence -NowLocal $now -ScheduledTimeLocal '02:00'
    Assert-Equal '2026-11-26 02:00:00' $occurrence.ToString('yyyy-MM-dd HH:mm:ss') 'occurrence'
  }

  Invoke-Test 'daily occurrence after 02:00 uses today' {
    $now = [datetime]::new(2026, 11, 27, 3, 0, 0, [DateTimeKind]::Local)
    $occurrence = Get-GiftoDailyOccurrence -NowLocal $now -ScheduledTimeLocal '02:00'
    Assert-Equal '2026-11-27 02:00:00' $occurrence.ToString('yyyy-MM-dd HH:mm:ss') 'occurrence'
  }

  Invoke-Test 'monthly occurrence before day 1 03:00 uses previous month' {
    $now = [datetime]::new(2026, 11, 1, 2, 0, 0, [DateTimeKind]::Local)
    $occurrence = Get-GiftoMonthlyOccurrence -NowLocal $now -ScheduledTimeLocal '03:00'
    Assert-Equal '2026-10-01 03:00:00' $occurrence.ToString('yyyy-MM-dd HH:mm:ss') 'occurrence'
  }

  Invoke-Test 'due check skips a success after the scheduled occurrence' {
    $fixture = New-Fixture 'due-skip'
    $now = Get-Date
    $occurrence = Get-GiftoDailyOccurrence -NowLocal $now -ScheduledTimeLocal '02:00'
    Write-SuccessStatus -StatusPath (Join-Path $fixture.Logs 'last-backup-run.json') -CompletedLocal $occurrence.AddMinutes(1)
    $due = Test-GiftoScheduledRunDue -StatusPath (Join-Path $fixture.Logs 'last-backup-run.json') -NowLocal $now -ScheduledTimeLocal '02:00' -Cadence Daily
    Assert-Equal $false $due.Due 'should not be due'
    Assert-Equal 'success-since-scheduled-occurrence' $due.Reason 'reason'
  }

  Invoke-Test 'due check treats a run near the scheduled boundary as the current occurrence' {
    $fixture = New-Fixture 'due-boundary'
    $now = [datetime]::new(2026, 11, 27, 1, 58, 0, [DateTimeKind]::Local)
    $lastSuccess = [datetime]::new(2026, 11, 26, 2, 1, 0, [DateTimeKind]::Local)
    Write-SuccessStatus -StatusPath (Join-Path $fixture.Logs 'last-backup-run.json') -CompletedLocal $lastSuccess
    $due = Test-GiftoScheduledRunDue -StatusPath (Join-Path $fixture.Logs 'last-backup-run.json') -NowLocal $now -ScheduledTimeLocal '02:00' -Cadence Daily
    Assert-Equal $true $due.Due 'near-boundary run should be due'
    Assert-Equal '2026-11-27 02:00:00' $due.OccurrenceLocal.ToString('yyyy-MM-dd HH:mm:ss') 'occurrence'
  }

  Invoke-Test 'due check runs a success before the scheduled occurrence' {
    $fixture = New-Fixture 'due-run'
    $now = Get-Date
    $occurrence = Get-GiftoDailyOccurrence -NowLocal $now -ScheduledTimeLocal '02:00'
    Write-SuccessStatus -StatusPath (Join-Path $fixture.Logs 'last-backup-run.json') -CompletedLocal $occurrence.AddMinutes(-1)
    $due = Test-GiftoScheduledRunDue -StatusPath (Join-Path $fixture.Logs 'last-backup-run.json') -NowLocal $now -ScheduledTimeLocal '02:00' -Cadence Daily
    Assert-Equal $true $due.Due 'should be due'
    Assert-Equal 'last-success-before-scheduled-occurrence' $due.Reason 'reason'
  }

  Invoke-Test 'force bypasses a recent success' {
    $fixture = New-Fixture 'due-force'
    $now = Get-Date
    $occurrence = Get-GiftoDailyOccurrence -NowLocal $now -ScheduledTimeLocal '02:00'
    Write-SuccessStatus -StatusPath (Join-Path $fixture.Logs 'last-backup-run.json') -CompletedLocal $occurrence.AddMinutes(1)
    $due = Test-GiftoScheduledRunDue -StatusPath (Join-Path $fixture.Logs 'last-backup-run.json') -NowLocal $now -ScheduledTimeLocal '02:00' -Cadence Daily -Force
    Assert-Equal $true $due.Due 'force should be due'
    Assert-Equal 'force' $due.Reason 'reason'
  }

  Invoke-Test 'stale lock with a dead PID is replaced' {
    $fixture = New-Fixture 'lock-stale'
    $lockPath = Join-Path $fixture.Logs '.backup.lock'
    [ordered]@{ run_id='dead'; pid=999999; process_started_at=$null; started_at=(Get-Date).ToUniversalTime().ToString('o') } |
      ConvertTo-Json | Set-Content -LiteralPath $lockPath -Encoding utf8
    $lock = Enter-GiftoRunLock -LockPath $lockPath -RunId 'new' -RunStartedAt (Get-Date).ToUniversalTime().ToString('o')
    try {
      Assert-True $lock.Acquired 'stale lock should be replaced'
    } finally {
      Exit-GiftoRunLock -Lock $lock
    }
    Assert-True (-not (Test-Path -LiteralPath $lockPath)) 'lock should be removed'
  }

  Invoke-Test 'live lock is not removed' {
    $fixture = New-Fixture 'lock-live'
    $lockPath = Join-Path $fixture.Logs '.backup.lock'
    $first = Enter-GiftoRunLock -LockPath $lockPath -RunId 'first' -RunStartedAt (Get-Date).ToUniversalTime().ToString('o')
    try {
      $second = Enter-GiftoRunLock -LockPath $lockPath -RunId 'second' -RunStartedAt (Get-Date).ToUniversalTime().ToString('o')
      Assert-Equal $false $second.Acquired 'second lock should fail'
      Assert-Equal 'lock-held' $second.Reason 'reason'
    } finally {
      Exit-GiftoRunLock -Lock $first
    }
  }

  Invoke-Test 'fresh corrupt lock is not removed' {
    $fixture = New-Fixture 'lock-corrupt'
    $lockPath = Join-Path $fixture.Logs '.backup.lock'
    Set-Content -LiteralPath $lockPath -Value '{not-json' -Encoding utf8
    $lock = Enter-GiftoRunLock -LockPath $lockPath -RunId 'new' -RunStartedAt (Get-Date).ToUniversalTime().ToString('o')
    Assert-Equal $false $lock.Acquired 'corrupt fresh lock should be respected'
    Assert-True (Test-Path -LiteralPath $lockPath) 'corrupt fresh lock should remain'
  }

  Invoke-Test 'stale running journal record is recovered without claiming success' {
    $fixture = New-Fixture 'journal-stale'
    $journal = Join-Path $fixture.Logs 'backup-runs.jsonl'
    [ordered]@{ run_id='stale-run'; status='started'; recorded_at=(Get-Date).ToUniversalTime().AddHours(-1).ToString('o'); started_at=(Get-Date).ToUniversalTime().AddHours(-1).ToString('o'); pid=999999 } |
      ConvertTo-Json -Compress | Add-Content -LiteralPath $journal -Encoding utf8
    $stale = @(Get-GiftoStaleRunningRecords -JournalPath $journal)
    Assert-Equal 1 $stale.Count 'stale count'
    Assert-Equal 'stale-run' $stale[0].run_id 'stale run id'
  }

  Invoke-Test 'backup wrapper runs once and journals success' {
    $fixture = New-Fixture 'wrapper-success'
    $docker = New-FakeDocker -Root $fixture.Root -Mode ready
    $run = New-FakeRunScript -Root $fixture.Root -BackupRoot $fixture.Backup -Mode success
    $result = Invoke-BackupWrapper -Arguments @(
      '-BackupRoot', $fixture.Backup,
      '-WorkDir', $fixture.Work,
      '-SecretsDir', $fixture.Secrets,
      '-RunScriptPath', $run.Path,
      '-DockerCommand', $docker.Path,
      '-RetryDelaySeconds', '0',
      '-SkipEventLog'
    )
    Assert-Equal 0 $result.ExitCode "wrapper exit; output=$($result.Output)"
    Assert-Equal 'attempt=1' (Get-Content -LiteralPath $run.Calls -Raw).Trim() 'run count'
    $journal = Get-JournalText (Join-Path $fixture.Logs 'backup-runs.jsonl')
    Assert-Contains $journal '"status":"started"' 'started record'
    Assert-Contains $journal '"status":"success"' 'success record'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $fixture.Logs '.backup.lock'))) 'lock should be removed'
  }

  Invoke-Test 'backup wrapper skips when a success already satisfies the schedule' {
    $fixture = New-Fixture 'wrapper-skip'
    $docker = New-FakeDocker -Root $fixture.Root -Mode ready
    $run = New-FakeRunScript -Root $fixture.Root -BackupRoot $fixture.Backup -Mode success
    $occurrence = Get-GiftoDailyOccurrence -NowLocal (Get-Date) -ScheduledTimeLocal '02:00'
    Write-SuccessStatus -StatusPath (Join-Path $fixture.Logs 'last-backup-run.json') -CompletedLocal $occurrence.AddMinutes(1)
    $result = Invoke-BackupWrapper -Arguments @(
      '-BackupRoot', $fixture.Backup,
      '-WorkDir', $fixture.Work,
      '-SecretsDir', $fixture.Secrets,
      '-RunScriptPath', $run.Path,
      '-DockerCommand', $docker.Path,
      '-SkipEventLog'
    )
    Assert-Equal 0 $result.ExitCode "wrapper exit; output=$($result.Output)"
    Assert-True (-not (Test-Path -LiteralPath $run.Calls)) 'run script should not be called'
    $journal = Get-JournalText (Join-Path $fixture.Logs 'backup-runs.jsonl')
    Assert-Contains $journal '"status":"skipped"' 'skipped record'
    Assert-Contains $journal '"reason":"not-due"' 'not-due reason'
  }

  Invoke-Test 'backup wrapper dry-run does not lock or run backup' {
    $fixture = New-Fixture 'wrapper-dry-run'
    $docker = New-FakeDocker -Root $fixture.Root -Mode ready
    $run = New-FakeRunScript -Root $fixture.Root -BackupRoot $fixture.Backup -Mode success
    $result = Invoke-BackupWrapper -Arguments @(
      '-BackupRoot', $fixture.Backup,
      '-WorkDir', $fixture.Work,
      '-SecretsDir', $fixture.Secrets,
      '-RunScriptPath', $run.Path,
      '-DockerCommand', $docker.Path,
      '-DryRun',
      '-SkipEventLog'
    )
    Assert-Equal 0 $result.ExitCode "wrapper exit; output=$($result.Output)"
    Assert-True (-not (Test-Path -LiteralPath $run.Calls)) 'run script should not be called'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $fixture.Logs '.backup.lock'))) 'no lock'
    $journal = Get-JournalText (Join-Path $fixture.Logs 'backup-runs.jsonl')
    Assert-Contains $journal '"reason":"dry-run"' 'dry-run reason'
  }

  Invoke-Test 'backup wrapper preserves failure exit code and sanitizes errors' {
    $fixture = New-Fixture 'wrapper-failure'
    $docker = New-FakeDocker -Root $fixture.Root -Mode ready
    $run = New-FakeRunScript -Root $fixture.Root -BackupRoot $fixture.Backup -Mode fail -ErrorText 'synthetic failure token=supersecret'
    $result = Invoke-BackupWrapper -Arguments @(
      '-BackupRoot', $fixture.Backup,
      '-WorkDir', $fixture.Work,
      '-SecretsDir', $fixture.Secrets,
      '-RunScriptPath', $run.Path,
      '-DockerCommand', $docker.Path,
      '-MaxAttempts', '1',
      '-RetryDelaySeconds', '0',
      '-SkipEventLog'
    )
    Assert-Equal 7 $result.ExitCode "wrapper exit; output=$($result.Output)"
    $journal = Get-JournalText (Join-Path $fixture.Logs 'backup-runs.jsonl')
    Assert-Contains $journal '"status":"failed"' 'failed record'
    Assert-NotContains $journal 'supersecret' 'secret must not leak'
  }

  Invoke-Test 'backup wrapper Docker failure skips the backup pipeline' {
    $fixture = New-Fixture 'wrapper-docker-failure'
    $docker = New-FakeDocker -Root $fixture.Root -Mode never-ready
    $run = New-FakeRunScript -Root $fixture.Root -BackupRoot $fixture.Backup -Mode success
    $result = Invoke-BackupWrapper -Arguments @(
      '-BackupRoot', $fixture.Backup,
      '-WorkDir', $fixture.Work,
      '-SecretsDir', $fixture.Secrets,
      '-RunScriptPath', $run.Path,
      '-DockerCommand', $docker.Path,
      '-DockerDesktopPath', (Join-Path $fixture.Root 'missing.exe'),
      '-DockerTimeoutSeconds', '1',
      '-MaxAttempts', '1',
      '-RetryDelaySeconds', '0',
      '-SkipEventLog'
    )
    Assert-Equal 1 $result.ExitCode "wrapper exit; output=$($result.Output)"
    Assert-True (-not (Test-Path -LiteralPath $run.Calls)) 'run script should not be called'
    $journal = Get-JournalText (Join-Path $fixture.Logs 'backup-runs.jsonl')
    Assert-Contains $journal '"error_category":"docker"' 'docker category'
  }

  Invoke-Test 'backup wrapper skips when another live instance holds the lock' {
    $fixture = New-Fixture 'wrapper-lock'
    $docker = New-FakeDocker -Root $fixture.Root -Mode ready
    $run = New-FakeRunScript -Root $fixture.Root -BackupRoot $fixture.Backup -Mode success
    $lockPath = Join-Path $fixture.Logs '.backup.lock'
    $held = Enter-GiftoRunLock -LockPath $lockPath -RunId 'held' -RunStartedAt (Get-Date).ToUniversalTime().ToString('o')
    try {
      $result = Invoke-BackupWrapper -Arguments @(
        '-BackupRoot', $fixture.Backup,
        '-WorkDir', $fixture.Work,
        '-SecretsDir', $fixture.Secrets,
        '-RunScriptPath', $run.Path,
        '-DockerCommand', $docker.Path,
        '-Force',
        '-SkipEventLog'
      )
    } finally {
      Exit-GiftoRunLock -Lock $held
    }
    Assert-Equal 0 $result.ExitCode "wrapper exit; output=$($result.Output)"
    Assert-True (-not (Test-Path -LiteralPath $run.Calls)) 'run script should not be called'
    $journal = Get-JournalText (Join-Path $fixture.Logs 'backup-runs.jsonl')
    Assert-Contains $journal '"reason":"lock-held"' 'lock-held reason'
  }

  Invoke-Test 'backup wrapper retries a transient failure then succeeds' {
    $fixture = New-Fixture 'wrapper-retry'
    $docker = New-FakeDocker -Root $fixture.Root -Mode ready
    $run = New-FakeRunScript -Root $fixture.Root -BackupRoot $fixture.Backup -Mode transient
    $result = Invoke-BackupWrapper -Arguments @(
      '-BackupRoot', $fixture.Backup,
      '-WorkDir', $fixture.Work,
      '-SecretsDir', $fixture.Secrets,
      '-RunScriptPath', $run.Path,
      '-DockerCommand', $docker.Path,
      '-MaxAttempts', '2',
      '-RetryDelaySeconds', '0',
      '-SkipEventLog'
    )
    Assert-Equal 0 $result.ExitCode "wrapper exit; output=$($result.Output)"
    $calls = Get-Content -LiteralPath $run.Calls
    Assert-Equal 2 $calls.Count 'attempt count'
    $journal = Get-JournalText (Join-Path $fixture.Logs 'backup-runs.jsonl')
    Assert-Contains $journal '"attempts":2' 'attempts field'
  }

  Invoke-Test 'restore wrapper runs monthly restore and journals success' {
    $fixture = New-Fixture 'restore-success'
    $docker = New-FakeDocker -Root $fixture.Root -Mode ready
    $run = New-FakeRestoreScript -Root $fixture.Root -BackupRoot $fixture.Backup -Mode success
    $result = Invoke-RestoreWrapper -Arguments @(
      '-BackupRoot', $fixture.Backup,
      '-SecretsDir', $fixture.Secrets,
      '-RunScriptPath', $run.Path,
      '-DockerCommand', $docker.Path,
      '-RetryDelaySeconds', '0',
      '-SkipEventLog'
    )
    Assert-Equal 0 $result.ExitCode "wrapper exit; output=$($result.Output)"
    Assert-Equal 'restore-attempt' (Get-Content -LiteralPath $run.Calls -Raw).Trim() 'restore count'
    $journal = Get-JournalText (Join-Path $fixture.Logs 'restore-runs.jsonl')
    Assert-Contains $journal '"status":"success"' 'restore success record'
  }

  Invoke-Test 'restore wrapper skips when the monthly success already occurred' {
    $fixture = New-Fixture 'restore-skip'
    $docker = New-FakeDocker -Root $fixture.Root -Mode ready
    $run = New-FakeRestoreScript -Root $fixture.Root -BackupRoot $fixture.Backup -Mode success
    $occurrence = Get-GiftoMonthlyOccurrence -NowLocal (Get-Date) -ScheduledTimeLocal '03:00'
    Write-SuccessStatus -StatusPath (Join-Path $fixture.Logs 'last-restore-run.json') -CompletedLocal $occurrence.AddMinutes(1)
    $result = Invoke-RestoreWrapper -Arguments @(
      '-BackupRoot', $fixture.Backup,
      '-SecretsDir', $fixture.Secrets,
      '-RunScriptPath', $run.Path,
      '-DockerCommand', $docker.Path,
      '-SkipEventLog'
    )
    Assert-Equal 0 $result.ExitCode "wrapper exit; output=$($result.Output)"
    Assert-True (-not (Test-Path -LiteralPath $run.Calls)) 'restore script should not be called'
    $journal = Get-JournalText (Join-Path $fixture.Logs 'restore-runs.jsonl')
    Assert-Contains $journal '"reason":"not-due"' 'restore not-due reason'
  }

  Invoke-Test 'restore wrapper Docker failure prevents the restore script' {
    $fixture = New-Fixture 'restore-docker-failure'
    $docker = New-FakeDocker -Root $fixture.Root -Mode never-ready
    $run = New-FakeRestoreScript -Root $fixture.Root -BackupRoot $fixture.Backup -Mode success
    $result = Invoke-RestoreWrapper -Arguments @(
      '-BackupRoot', $fixture.Backup,
      '-SecretsDir', $fixture.Secrets,
      '-RunScriptPath', $run.Path,
      '-DockerCommand', $docker.Path,
      '-DockerDesktopPath', (Join-Path $fixture.Root 'missing.exe'),
      '-DockerTimeoutSeconds', '1',
      '-MaxAttempts', '1',
      '-RetryDelaySeconds', '0',
      '-SkipEventLog'
    )
    Assert-Equal 1 $result.ExitCode "wrapper exit; output=$($result.Output)"
    Assert-True (-not (Test-Path -LiteralPath $run.Calls)) 'restore script should not be called'
    $journal = Get-JournalText (Join-Path $fixture.Logs 'restore-runs.jsonl')
    Assert-Contains $journal '"error_category":"docker"' 'restore docker category'
  }
} finally {
  if (Test-Path -LiteralPath $testRoot) {
    Remove-Item -LiteralPath $testRoot -Recurse -Force -ErrorAction SilentlyContinue
  }
}

Write-Output "TESTS total=$($script:Total) failed=$($script:Failures)"
if ($script:Failures -gt 0) { exit 1 }
