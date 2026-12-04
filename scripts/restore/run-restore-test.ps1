param(
  [string]$BackupRoot = 'C:\Users\bodyo\OneDrive\GiftoBackups',
  [string]$SecretsDir = 'C:\Users\bodyo\GiftoBackups\.secrets'
)

$ErrorActionPreference = 'Stop'
$stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ')
$logDir = Join-Path $BackupRoot 'logs'
if (-not (Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
$logPath = Join-Path $logDir "restore-$stamp.log"
$statusPath = Join-Path $logDir 'last-restore-run.json'
$runStarted = (Get-Date).ToUniversalTime().ToString('o')
$transcriptStarted = $false
$latestSet = $null

function Write-GiftoRestoreRunStatus {
  param(
    [string]$Status,
    [hashtable]$Data = @{}
  )
  $payload = [ordered]@{
    status = $Status
    updated_at = (Get-Date).ToUniversalTime().ToString('o')
  }
  foreach ($key in $Data.Keys) { $payload[$key] = $Data[$key] }
  $tmp = "$statusPath.tmp"
  $payload | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $tmp -Encoding utf8
  Move-Item -LiteralPath $tmp -Destination $statusPath -Force
}

try {
  Write-GiftoRestoreRunStatus -Status 'running' -Data @{ started_at = $runStarted; pid = $PID; log = $logPath }
} catch {
  Write-Output ('WARN status write failed: ' + $_.Exception.Message)
}

try {
  Start-Transcript -Path $logPath | Out-Null
  $transcriptStarted = $true
} catch {
  Write-Output ('WARN transcript failed: ' + $_.Exception.Message)
}

try {
  $setsDir = Join-Path $BackupRoot 'sets'
  if (-not (Test-Path -LiteralPath $setsDir)) { throw "missing $setsDir" }
  $latestSet = Get-ChildItem -LiteralPath $setsDir -Directory |
    Where-Object { $_.Name -match '^\d{8}T\d{6}Z(-\d+)?$' } |
    Sort-Object Name -Descending |
    Select-Object -First 1
  if (-not $latestSet) { throw 'no backup sets found' }

  & (Join-Path $PSScriptRoot 'restore-verify.ps1') -BackupSet $latestSet.FullName -BackupRoot $BackupRoot -SecretsDir $SecretsDir
  Write-Output 'RESTORE_TEST_OK'
  try {
    Write-GiftoRestoreRunStatus -Status 'success' -Data @{
      started_at = $runStarted
      completed_at = (Get-Date).ToUniversalTime().ToString('o')
      pid = $PID
      log = $logPath
      backup_set = $latestSet.FullName
    }
  } catch {
    Write-Output ('WARN status write failed: ' + $_.Exception.Message)
  }
} catch {
  Write-Output ('RESTORE_TEST_FAILED ' + $_.Exception.Message)
  try {
    $failureData = @{
      started_at = $runStarted
      completed_at = (Get-Date).ToUniversalTime().ToString('o')
      pid = $PID
      log = $logPath
      error = $_.Exception.Message
    }
    if ($latestSet) { $failureData.backup_set = $latestSet.FullName }
    Write-GiftoRestoreRunStatus -Status 'failed' -Data $failureData
  } catch {
    Write-Output ('WARN status write failed: ' + $_.Exception.Message)
  }
  throw
} finally {
  if ($transcriptStarted) { Stop-Transcript | Out-Null }
}
