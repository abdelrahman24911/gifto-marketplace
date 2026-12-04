param(
  [string]$BackupRoot = 'C:\Users\bodyo\OneDrive\GiftoBackups',
  [string]$SecretsDir = 'C:\Users\bodyo\GiftoBackups\.secrets',
  [string]$ScheduledTimeLocal = '03:00',
  [int]$MaxAttempts = 2,
  [int]$RetryDelaySeconds = 60,
  [int]$DockerTimeoutSeconds = 300,
  [string]$DockerCommand = 'docker',
  [string]$DockerDesktopPath = 'C:\Program Files\Docker\Docker\Docker Desktop.exe',
  [string]$RunScriptPath = '',
  [string]$LockPath = '',
  [string]$JournalPath = '',
  [string]$StatusPath = '',
  [switch]$Force,
  [switch]$DryRun,
  [switch]$SkipEventLog
)

$ErrorActionPreference = 'Stop'
$backupScripts = Join-Path (Split-Path -Parent $PSScriptRoot) 'backup'
. (Join-Path $backupScripts 'scheduled-run-common.ps1')
. (Join-Path $backupScripts 'docker-readiness.ps1')

if (-not $RunScriptPath) { $RunScriptPath = Join-Path $PSScriptRoot 'run-restore-test.ps1' }
$logDir = Join-Path $BackupRoot 'logs'
if (-not $LockPath) { $LockPath = Join-Path $logDir '.restore.lock' }
if (-not $JournalPath) { $JournalPath = Join-Path $logDir 'restore-runs.jsonl' }
if (-not $StatusPath) { $StatusPath = Join-Path $logDir 'last-restore-run.json' }

$runId = [guid]::NewGuid().ToString('N')
$nowLocal = Get-Date
$nowUtc = $nowLocal.ToUniversalTime().ToString('o')
$trigger = if ($Force) { 'manual' } elseif ($DryRun) { 'dry-run' } else { 'task-scheduler' }
$mode = if ($Force) { 'force' } elseif ($DryRun) { 'dry-run' } else { 'scheduled' }
$attempts = 0
$exitCode = 0
$lock = $null

function Write-RestoreJournal {
  param(
    [string]$Status,
    [hashtable]$Extra = @{}
  )

  $record = [ordered]@{
    run_id = $runId
    status = $Status
    recorded_at = (Get-Date).ToUniversalTime().ToString('o')
    started_at = $nowUtc
    trigger = $trigger
    mode = $mode
    scheduled_time_local = $ScheduledTimeLocal
    pid = $PID
    attempts = $attempts
  }
  foreach ($key in $Extra.Keys) { $record[$key] = $Extra[$key] }
  Write-GiftoJournalRecord -Path $JournalPath -Record $record
}

try {
  foreach ($stale in @(Get-GiftoStaleRunningRecords -JournalPath $JournalPath)) {
    $recovery = [ordered]@{
      run_id = [string]$stale.run_id
      status = 'failed'
      recorded_at = (Get-Date).ToUniversalTime().ToString('o')
      recovered = $true
      error_category = 'interrupted'
      error = 'prior scheduled restore did not record a terminal status'
      original_started_at = $stale.started_at
      original_pid = $stale.pid
    }
    Write-GiftoJournalRecord -Path $JournalPath -Record $recovery
  }

  $due = Test-GiftoScheduledRunDue -StatusPath $StatusPath -NowLocal $nowLocal -ScheduledTimeLocal $ScheduledTimeLocal -Cadence Monthly -Force:$Force

  if ($DryRun) {
    Write-RestoreJournal -Status 'skipped' -Extra @{
      reason = 'dry-run'
      due = [bool]$due.Due
      due_reason = $due.Reason
      occurrence_local = $due.OccurrenceLocal.ToString('o')
    }
    Write-Output ("RESTORE_DRY_RUN due=$($due.Due) reason=$($due.Reason) occurrence=$($due.OccurrenceLocal.ToString('o'))")
  } elseif (-not $due.Due) {
    Write-RestoreJournal -Status 'skipped' -Extra @{
      reason = 'not-due'
      due_reason = $due.Reason
      occurrence_local = $due.OccurrenceLocal.ToString('o')
      last_success_local = if ($due.LastSuccessLocal) { $due.LastSuccessLocal.ToString('o') } else { $null }
    }
    Write-Output ("RESTORE_SKIPPED_NOT_DUE reason=$($due.Reason) occurrence=$($due.OccurrenceLocal.ToString('o'))")
  } else {
    $lock = Enter-GiftoRunLock -LockPath $LockPath -RunId $runId -RunStartedAt $nowUtc
    if (-not $lock.Acquired) {
      Write-RestoreJournal -Status 'skipped' -Extra @{
        reason = 'lock-held'
        lock_reason = $lock.Reason
      }
      Write-Output ("RESTORE_SKIPPED_LOCK reason=" + $lock.Reason)
    } else {
      Write-RestoreJournal -Status 'started'
      try {
        $docker = Invoke-GiftoDockerReadiness -DockerCommand $DockerCommand -DockerDesktopPath $DockerDesktopPath -TimeoutSeconds $DockerTimeoutSeconds
        Write-Output ("DOCKER_READY method=" + $docker.Method + " version=" + $docker.ServerVersion)

        if (-not (Test-Path -LiteralPath $RunScriptPath -PathType Leaf)) {
          throw "restore run script not found: $RunScriptPath"
        }

        $pwshPath = Join-Path $PSHOME 'pwsh.exe'
        if (-not (Test-Path -LiteralPath $pwshPath -PathType Leaf)) {
          $pwshPath = (Get-Command pwsh -ErrorAction Stop).Source
        }

        $maxAttempts = [math]::Max(1, $MaxAttempts)
        for ($attempt = 1; $attempt -le $maxAttempts; $attempt++) {
          $attempts = $attempt
          $arguments = @(
            '-NoProfile',
            '-ExecutionPolicy',
            'Bypass',
            '-File',
            $RunScriptPath,
            '-BackupRoot',
            $BackupRoot,
            '-SecretsDir',
            $SecretsDir
          )
          $output = & $pwshPath @arguments 2>&1
          $exitCode = if ($null -eq $LASTEXITCODE) { 1 } else { [int]$LASTEXITCODE }
          Write-Output ($output | Out-String)
          if ($exitCode -eq 0) { break }

          $statusAfter = Read-GiftoJsonFile $StatusPath
          if ($statusAfter -and [string]$statusAfter.status -eq 'success') {
            $exitCode = 0
            break
          }

          if ($attempt -lt $maxAttempts) {
            Start-Sleep -Seconds ([math]::Max(0, $RetryDelaySeconds))
          }
        }

        $finalStatus = Read-GiftoJsonFile $StatusPath
        if ($exitCode -eq 0) {
          $backupSet = if ($finalStatus -and $finalStatus.backup_set) { $finalStatus.backup_set } else { $null }
          Write-RestoreJournal -Status 'success' -Extra @{
            completed_at = (Get-Date).ToUniversalTime().ToString('o')
            backup_set = $backupSet
            exit_code = 0
          }
          Write-GiftoAutomationEvent -EventId 1010 -EntryType Information -Message ("Scheduled restore test succeeded. set=" + $backupSet) -SkipEventLog:$SkipEventLog | Out-Null
          Write-Output ("RESTORE_SCHEDULED_OK set=" + $backupSet)
        } else {
          $safeError = if ($finalStatus -and $finalStatus.error) { Get-GiftoSafeErrorMessage $finalStatus.error } else { "restore run exited with code $exitCode" }
          Write-RestoreJournal -Status 'failed' -Extra @{
            completed_at = (Get-Date).ToUniversalTime().ToString('o')
            exit_code = $exitCode
            error_category = 'restore'
            error = $safeError
            event_id = 1011
          }
          Write-GiftoAutomationEvent -EventId 1011 -EntryType Error -Message ("Scheduled restore test failed: " + $safeError) -SkipEventLog:$SkipEventLog | Out-Null
          Write-Output ("RESTORE_SCHEDULED_FAILED exit=$exitCode error=" + $safeError)
        }
      } catch {
        $safeError = Get-GiftoSafeErrorMessage $_.Exception.Message
        $dockerFailure = ($safeError -match '(?i)docker')
        Write-RestoreJournal -Status 'failed' -Extra @{
          completed_at = (Get-Date).ToUniversalTime().ToString('o')
          exit_code = 1
          error_category = if ($dockerFailure) { 'docker' } else { 'restore' }
          error = $safeError
          event_id = 1011
        }
        Write-GiftoAutomationEvent -EventId 1011 -EntryType Error -Message ("Scheduled restore test failed: " + $safeError) -SkipEventLog:$SkipEventLog | Out-Null
        Write-Output ("RESTORE_SCHEDULED_FAILED error=" + $safeError)
        $exitCode = 1
      }
    }
  }
} catch {
  $safeError = Get-GiftoSafeErrorMessage $_.Exception.Message
  try {
    Write-RestoreJournal -Status 'failed' -Extra @{
      completed_at = (Get-Date).ToUniversalTime().ToString('o')
      exit_code = 1
      error_category = 'unexpected'
      error = $safeError
    }
  } catch {
    Write-Output ("WARN journal write failed: " + (Get-GiftoSafeErrorMessage $_.Exception.Message))
  }
  Write-GiftoAutomationEvent -EventId 1011 -EntryType Error -Message ("Scheduled restore test failed: " + $safeError) -SkipEventLog:$SkipEventLog | Out-Null
  Write-Output ("RESTORE_SCHEDULED_FAILED error=" + $safeError)
  $exitCode = 1
} finally {
  Exit-GiftoRunLock -Lock $lock
}

exit $exitCode
