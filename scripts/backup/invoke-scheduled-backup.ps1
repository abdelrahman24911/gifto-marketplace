param(
  [string]$BackupRoot = 'C:\Users\bodyo\OneDrive\GiftoBackups',
  [string]$WorkDir = 'C:\Users\bodyo\AppData\Local\Temp\opencode\gifto-backup-work',
  [string]$SecretsDir = 'C:\Users\bodyo\GiftoBackups\.secrets',
  [string]$ProdRef = 'hqusykdyjpruysxezsrn',
  [string]$ScheduledTimeLocal = '02:00',
  [int]$MaxAttempts = 3,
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
. (Join-Path $PSScriptRoot 'scheduled-run-common.ps1')
. (Join-Path $PSScriptRoot 'docker-readiness.ps1')

if (-not $RunScriptPath) { $RunScriptPath = Join-Path $PSScriptRoot 'run-production-backup.ps1' }
$logDir = Join-Path $BackupRoot 'logs'
if (-not $LockPath) { $LockPath = Join-Path $logDir '.backup.lock' }
if (-not $JournalPath) { $JournalPath = Join-Path $logDir 'backup-runs.jsonl' }
if (-not $StatusPath) { $StatusPath = Join-Path $logDir 'last-backup-run.json' }

$runId = [guid]::NewGuid().ToString('N')
$nowLocal = Get-Date
$nowUtc = $nowLocal.ToUniversalTime().ToString('o')
$trigger = if ($Force) { 'manual' } elseif ($DryRun) { 'dry-run' } else { 'task-scheduler' }
$mode = if ($Force) { 'force' } elseif ($DryRun) { 'dry-run' } else { 'scheduled' }
$attempts = 0
$exitCode = 0
$lock = $null

function Write-BackupJournal {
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
      error = 'prior scheduled run did not record a terminal status'
      original_started_at = $stale.started_at
      original_pid = $stale.pid
    }
    Write-GiftoJournalRecord -Path $JournalPath -Record $recovery
  }

  $due = Test-GiftoScheduledRunDue -StatusPath $StatusPath -NowLocal $nowLocal -ScheduledTimeLocal $ScheduledTimeLocal -Cadence Daily -Force:$Force

  if ($DryRun) {
    Write-BackupJournal -Status 'skipped' -Extra @{
      reason = 'dry-run'
      due = [bool]$due.Due
      due_reason = $due.Reason
      occurrence_local = $due.OccurrenceLocal.ToString('o')
    }
    Write-Output ("BACKUP_DRY_RUN due=$($due.Due) reason=$($due.Reason) occurrence=$($due.OccurrenceLocal.ToString('o'))")
  } elseif (-not $due.Due) {
    Write-BackupJournal -Status 'skipped' -Extra @{
      reason = 'not-due'
      due_reason = $due.Reason
      occurrence_local = $due.OccurrenceLocal.ToString('o')
      last_success_local = if ($due.LastSuccessLocal) { $due.LastSuccessLocal.ToString('o') } else { $null }
    }
    Write-Output ("BACKUP_SKIPPED_NOT_DUE reason=$($due.Reason) occurrence=$($due.OccurrenceLocal.ToString('o'))")
  } else {
    $lock = Enter-GiftoRunLock -LockPath $LockPath -RunId $runId -RunStartedAt $nowUtc
    if (-not $lock.Acquired) {
      Write-BackupJournal -Status 'skipped' -Extra @{
        reason = 'lock-held'
        lock_reason = $lock.Reason
      }
      Write-GiftoAutomationEvent -EventId 1002 -EntryType Warning -Message 'Scheduled backup skipped because another instance holds the lock.' -SkipEventLog:$SkipEventLog | Out-Null
      Write-Output ("BACKUP_SKIPPED_LOCK reason=" + $lock.Reason)
    } else {
      Write-BackupJournal -Status 'started'
      try {
        $docker = Invoke-GiftoDockerReadiness -DockerCommand $DockerCommand -DockerDesktopPath $DockerDesktopPath -TimeoutSeconds $DockerTimeoutSeconds
        Write-Output ("DOCKER_READY method=" + $docker.Method + " version=" + $docker.ServerVersion)

        if (-not (Test-Path -LiteralPath $RunScriptPath -PathType Leaf)) {
          throw "backup run script not found: $RunScriptPath"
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
            '-WorkDir',
            $WorkDir,
            '-BackupRoot',
            $BackupRoot,
            '-SecretsDir',
            $SecretsDir,
            '-ProdRef',
            $ProdRef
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
          Write-BackupJournal -Status 'success' -Extra @{
            completed_at = (Get-Date).ToUniversalTime().ToString('o')
            backup_set = $backupSet
            exit_code = 0
          }
          Write-GiftoAutomationEvent -EventId 1000 -EntryType Information -Message ("Scheduled backup succeeded. set=" + $backupSet) -SkipEventLog:$SkipEventLog | Out-Null
          Write-Output ("BACKUP_SCHEDULED_OK set=" + $backupSet)
        } else {
          $safeError = if ($finalStatus -and $finalStatus.error) { Get-GiftoSafeErrorMessage $finalStatus.error } else { "backup run exited with code $exitCode" }
          $eventId = if ($safeError -match '(?i)network|ENOTFOUND|ETIMEDOUT|ECONN|connection refused|temporary failure') { 1004 } else { 1001 }
          Write-BackupJournal -Status 'failed' -Extra @{
            completed_at = (Get-Date).ToUniversalTime().ToString('o')
            exit_code = $exitCode
            error_category = if ($eventId -eq 1004) { 'network' } else { 'backup' }
            error = $safeError
            event_id = $eventId
          }
          Write-GiftoAutomationEvent -EventId $eventId -EntryType Error -Message ("Scheduled backup failed: " + $safeError) -SkipEventLog:$SkipEventLog | Out-Null
          Write-Output ("BACKUP_SCHEDULED_FAILED exit=$exitCode error=" + $safeError)
        }
      } catch {
        $safeError = Get-GiftoSafeErrorMessage $_.Exception.Message
        $dockerFailure = ($safeError -match '(?i)docker')
        $eventId = if ($dockerFailure) { 1003 } else { 1001 }
        Write-BackupJournal -Status 'failed' -Extra @{
          completed_at = (Get-Date).ToUniversalTime().ToString('o')
          exit_code = 1
          error_category = if ($dockerFailure) { 'docker' } else { 'backup' }
          error = $safeError
          event_id = $eventId
        }
        Write-GiftoAutomationEvent -EventId $eventId -EntryType Error -Message ("Scheduled backup failed: " + $safeError) -SkipEventLog:$SkipEventLog | Out-Null
        Write-Output ("BACKUP_SCHEDULED_FAILED error=" + $safeError)
        $exitCode = 1
      }
    }
  }
} catch {
  $safeError = Get-GiftoSafeErrorMessage $_.Exception.Message
  try {
    Write-BackupJournal -Status 'failed' -Extra @{
      completed_at = (Get-Date).ToUniversalTime().ToString('o')
      exit_code = 1
      error_category = 'unexpected'
      error = $safeError
    }
  } catch {
    Write-Output ("WARN journal write failed: " + (Get-GiftoSafeErrorMessage $_.Exception.Message))
  }
  Write-GiftoAutomationEvent -EventId 1001 -EntryType Error -Message ("Scheduled backup failed: " + $safeError) -SkipEventLog:$SkipEventLog | Out-Null
  Write-Output ("BACKUP_SCHEDULED_FAILED error=" + $safeError)
  $exitCode = 1
} finally {
  Exit-GiftoRunLock -Lock $lock
}

exit $exitCode
