function Get-GiftoSafeErrorMessage {
  param([string]$Message)

  $safe = [string]$Message
  $safe = $safe -replace '(?i)postgres(?:ql)?://[^\s''"]+', 'postgres://***'
  $safe = $safe -replace '(?i)\b(password|passwd|pwd|apikey|api[_-]?key|token|secret|authorization)\b\s*[:=]\s*[^\s,;]+', '$1=***'
  $safe = $safe -replace '(?i)\bBearer\s+[A-Za-z0-9._~+/\-=]+', 'Bearer ***'
  $safe = $safe -replace '(?i)eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}', '***JWT***'
  $safe = ($safe -replace '\s+', ' ').Trim()
  if ([string]::IsNullOrWhiteSpace($safe)) { $safe = 'scheduled run failed' }
  if ($safe.Length -gt 500) { $safe = $safe.Substring(0, 500) + '...' }
  return $safe
}

function Read-GiftoJsonFile {
  param([string]$Path)
  if (-not (Test-Path -LiteralPath $Path)) { return $null }
  try {
    return (Get-Content -LiteralPath $Path -Raw -ErrorAction Stop | ConvertFrom-Json)
  } catch {
    return $null
  }
}

function ConvertTo-GiftoLocalDateTime {
  param($Value)
  if ($null -eq $Value) { return $null }
  if ($Value -is [datetime]) {
    if ($Value.Kind -eq [DateTimeKind]::Utc) { return $Value.ToLocalTime() }
    return $Value
  }
  try {
    return ([datetimeoffset]::Parse([string]$Value, [Globalization.CultureInfo]::InvariantCulture)).LocalDateTime
  } catch {
    return $null
  }
}

function Get-GiftoDailyOccurrence {
  param(
    [datetime]$NowLocal,
    [string]$ScheduledTimeLocal
  )

  $time = [datetime]::ParseExact($ScheduledTimeLocal, 'HH:mm', [Globalization.CultureInfo]::InvariantCulture)
  $candidate = [datetime]::new($NowLocal.Year, $NowLocal.Month, $NowLocal.Day, $time.Hour, $time.Minute, 0, $NowLocal.Kind)
  if ($NowLocal -lt $candidate) { $candidate = $candidate.AddDays(-1) }
  return $candidate
}

function Get-GiftoMonthlyOccurrence {
  param(
    [datetime]$NowLocal,
    [string]$ScheduledTimeLocal
  )

  $time = [datetime]::ParseExact($ScheduledTimeLocal, 'HH:mm', [Globalization.CultureInfo]::InvariantCulture)
  $candidate = [datetime]::new($NowLocal.Year, $NowLocal.Month, 1, $time.Hour, $time.Minute, 0, $NowLocal.Kind)
  if ($NowLocal -lt $candidate) { $candidate = $candidate.AddMonths(-1) }
  return $candidate
}

function Test-GiftoScheduledRunDue {
  param(
    [string]$StatusPath,
    [datetime]$NowLocal,
    [string]$ScheduledTimeLocal,
    [ValidateSet('Daily', 'Monthly')]
    [string]$Cadence = 'Daily',
    [int]$OccurrenceGraceMinutes = 5,
    [switch]$Force
  )

  $occurrenceBase = $NowLocal.AddMinutes([math]::Max(0, $OccurrenceGraceMinutes))
  $occurrence = if ($Cadence -eq 'Monthly') {
    Get-GiftoMonthlyOccurrence -NowLocal $occurrenceBase -ScheduledTimeLocal $ScheduledTimeLocal
  } else {
    Get-GiftoDailyOccurrence -NowLocal $occurrenceBase -ScheduledTimeLocal $ScheduledTimeLocal
  }

  if ($Force) {
    return [pscustomobject]@{
      Due = $true
      Reason = 'force'
      OccurrenceLocal = $occurrence
      LastSuccessLocal = $null
    }
  }

  $status = Read-GiftoJsonFile $StatusPath
  $lastSuccess = $null
  if ($status -and [string]$status.status -eq 'success') {
    $stamp = if ($status.completed_at) { $status.completed_at } else { $status.updated_at }
    $lastSuccess = ConvertTo-GiftoLocalDateTime $stamp
    if ($lastSuccess -and $lastSuccess -ge $occurrence) {
      return [pscustomobject]@{
        Due = $false
        Reason = 'success-since-scheduled-occurrence'
        OccurrenceLocal = $occurrence
        LastSuccessLocal = $lastSuccess
      }
    }
  }

  return [pscustomobject]@{
    Due = $true
    Reason = if ($lastSuccess) { 'last-success-before-scheduled-occurrence' } else { 'no-success-recorded' }
    OccurrenceLocal = $occurrence
    LastSuccessLocal = $lastSuccess
  }
}

function Get-GiftoJournalRecords {
  param([string]$Path)

  if (-not (Test-Path -LiteralPath $Path)) { return @() }
  $records = @()
  foreach ($line in Get-Content -LiteralPath $Path -ErrorAction SilentlyContinue) {
    if ([string]::IsNullOrWhiteSpace($line)) { continue }
    try {
      $records += ($line | ConvertFrom-Json)
    } catch {
    }
  }
  return @($records)
}

function Write-GiftoJournalRecord {
  param(
    [string]$Path,
    [System.Collections.IDictionary]$Record
  )

  $directory = Split-Path -Parent $Path
  if ($directory -and -not (Test-Path -LiteralPath $directory)) {
    New-Item -ItemType Directory -Path $directory -Force | Out-Null
  }
  $json = ($Record | ConvertTo-Json -Compress -Depth 6)
  $encoding = [Text.UTF8Encoding]::new($false)
  [IO.File]::AppendAllText($Path, $json + "`n", $encoding)
}

function Get-GiftoProcessStartTime {
  param([int]$ProcessId)
  try {
    $process = Get-Process -Id $ProcessId -ErrorAction Stop
    return $process.StartTime.ToUniversalTime()
  } catch {
    return $null
  }
}

function Test-GiftoRecordedProcessAlive {
  param($Record)

  $recordedPid = 0
  if (-not [int]::TryParse([string]$Record.pid, [ref]$recordedPid) -or $recordedPid -le 0) {
    return $false
  }

  $process = Get-Process -Id $recordedPid -ErrorAction SilentlyContinue
  if (-not $process) { return $false }

  if ($Record.process_started_at) {
    $recordedStart = ConvertTo-GiftoLocalDateTime $Record.process_started_at
    try {
      $actualStart = $process.StartTime
    } catch {
      return $true
    }
    if ($recordedStart) {
      $delta = [math]::Abs(($actualStart - $recordedStart).TotalSeconds)
      return ($delta -le 5)
    }
  }

  return $true
}

function Get-GiftoStaleRunningRecords {
  param(
    [string]$JournalPath,
    [int]$StaleRunHours = 4
  )

  $records = @(Get-GiftoJournalRecords -Path $JournalPath)
  $open = @{}
  foreach ($record in $records) {
    if (-not $record.run_id) { continue }
    $runId = [string]$record.run_id
    if ([string]$record.status -eq 'started') {
      $open[$runId] = $record
    } elseif (@('success', 'failed', 'skipped') -contains [string]$record.status) {
      $open.Remove($runId)
    }
  }

  $stale = @()
  foreach ($record in $open.Values) {
    if (Test-GiftoRecordedProcessAlive $record) { continue }
    $started = ConvertTo-GiftoLocalDateTime $record.started_at
    if (-not $record.pid -and $started -and ((Get-Date) - $started).TotalHours -lt $StaleRunHours) { continue }
    $stale += $record
  }
  return @($stale)
}

function Enter-GiftoRunLock {
  param(
    [string]$LockPath,
    [string]$RunId,
    [string]$RunStartedAt,
    [int]$StaleMinutes = 10
  )

  $directory = Split-Path -Parent $LockPath
  if ($directory -and -not (Test-Path -LiteralPath $directory)) {
    New-Item -ItemType Directory -Path $directory -Force | Out-Null
  }

  $processStart = Get-GiftoProcessStartTime -ProcessId $PID
  $payload = [ordered]@{
    run_id = $RunId
    pid = $PID
    process_started_at = if ($processStart) { $processStart.ToString('o') } else { $null }
    started_at = $RunStartedAt
    host = $env:COMPUTERNAME
  }
  $json = $payload | ConvertTo-Json -Compress

  for ($attempt = 0; $attempt -lt 2; $attempt++) {
    try {
      $stream = [IO.File]::Open($LockPath, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
      $bytes = [Text.Encoding]::UTF8.GetBytes($json)
      $stream.Write($bytes, 0, $bytes.Length)
      $stream.Flush()
      return [pscustomobject]@{
        Acquired = $true
        Reason = 'acquired'
        LockPath = $LockPath
        RunId = $RunId
        Stream = $stream
      }
    } catch [IO.IOException] {
      $raw = $null
      try {
        $raw = [IO.File]::ReadAllText($LockPath)
      } catch {
        return [pscustomobject]@{ Acquired = $false; Reason = 'lock-held'; LockPath = $LockPath; RunId = $RunId; Stream = $null }
      }

      $existing = $null
      if (-not [string]::IsNullOrWhiteSpace($raw)) {
        try { $existing = $raw | ConvertFrom-Json } catch { }
      }

      if ($existing -and (Test-GiftoRecordedProcessAlive $existing)) {
        return [pscustomobject]@{ Acquired = $false; Reason = 'lock-held'; LockPath = $LockPath; RunId = $RunId; Stream = $null }
      }

      $ageMinutes = 0
      try { $ageMinutes = ((Get-Date) - (Get-Item -LiteralPath $LockPath).LastWriteTime).TotalMinutes } catch { }
      if (-not $existing -and $ageMinutes -lt $StaleMinutes) {
        return [pscustomobject]@{ Acquired = $false; Reason = 'lock-held'; LockPath = $LockPath; RunId = $RunId; Stream = $null }
      }

      try {
        Remove-Item -LiteralPath $LockPath -Force -ErrorAction Stop
      } catch {
        return [pscustomobject]@{ Acquired = $false; Reason = 'lock-remove-failed'; LockPath = $LockPath; RunId = $RunId; Stream = $null }
      }
    } catch {
      return [pscustomobject]@{ Acquired = $false; Reason = 'lock-error'; LockPath = $LockPath; RunId = $RunId; Stream = $null }
    }
  }

  return [pscustomobject]@{ Acquired = $false; Reason = 'lock-held'; LockPath = $LockPath; RunId = $RunId; Stream = $null }
}

function Exit-GiftoRunLock {
  param($Lock)

  if (-not $Lock -or -not $Lock.Acquired -or -not $Lock.Stream) { return }
  try { $Lock.Stream.Dispose() } catch { }
  try {
    $raw = [IO.File]::ReadAllText($Lock.LockPath)
    $existing = $raw | ConvertFrom-Json
    if ([string]$existing.run_id -eq [string]$Lock.RunId) {
      Remove-Item -LiteralPath $Lock.LockPath -Force -ErrorAction Stop
    }
  } catch {
  }
}

function Write-GiftoAutomationEvent {
  param(
    [int]$EventId,
    [string]$Message,
    [ValidateSet('Information', 'Warning', 'Error')]
    [string]$EntryType = 'Information',
    [string]$Source = 'GiftoBackup',
    [switch]$SkipEventLog
  )

  if ($SkipEventLog) {
    Write-Output "EVENTLOG_SKIPPED disabled event_id=$EventId"
    return $false
  }

  $sourceKey = "HKLM:\SYSTEM\CurrentControlSet\Services\EventLog\Application\$Source"
  if (-not (Test-Path -LiteralPath $sourceKey)) {
    Write-Output "EVENTLOG_SKIPPED source-missing source=$Source event_id=$EventId"
    return $false
  }

  try {
    Write-EventLog -LogName Application -Source $Source -EventId $EventId -EntryType $EntryType -Message $Message -ErrorAction Stop
    return $true
  } catch {
    Write-Output "EVENTLOG_FAILED event_id=$EventId error=$(Get-GiftoSafeErrorMessage $_.Exception.Message)"
    return $false
  }
}
