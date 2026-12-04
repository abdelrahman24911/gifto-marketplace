param(
  [string]$WorkDir = 'C:\Users\bodyo\AppData\Local\Temp\opencode\gifto-backup-work',
  [string]$BackupRoot = 'C:\Users\bodyo\OneDrive\GiftoBackups',
  [string]$SecretsDir = 'C:\Users\bodyo\GiftoBackups\.secrets',
  [string]$ProdRef = 'hqusykdyjpruysxezsrn',
  [switch]$SkipDumps,
  [switch]$SkipStorage,
  [switch]$RunRestoreTest,
  [switch]$KeepWorkDir
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'secrets.ps1')
. (Join-Path $PSScriptRoot 'workdir-cleanup.ps1')
$repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ')
$logDir = Join-Path $BackupRoot 'logs'
if (-not (Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
$logPath = Join-Path $logDir "backup-$stamp.log"
$statusPath = Join-Path $logDir 'last-backup-run.json'
$runStarted = (Get-Date).ToUniversalTime().ToString('o')
$transcriptStarted = $false
$locationPushed = $false

function Write-GiftoBackupRunStatus {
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

function Get-GiftoSafeBackupError {
  param([string]$Message)

  $safe = [string]$Message
  $safe = $safe -replace '(?i)postgres(?:ql)?://[^\s''"]+', 'postgres://***'
  $safe = $safe -replace '(?i)\b(password|passwd|pwd|apikey|api[_-]?key|token|secret|authorization)\b\s*[:=]\s*[^\s,;]+', '$1=***'
  $safe = $safe -replace '(?i)\bBearer\s+[A-Za-z0-9._~+/\-=]+', 'Bearer ***'
  $safe = $safe -replace '(?i)eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}', '***JWT***'
  $safe = ($safe -replace '\s+', ' ').Trim()
  if ([string]::IsNullOrWhiteSpace($safe)) { $safe = 'backup failed' }
  if ($safe.Length -gt 500) { $safe = $safe.Substring(0, 500) + '...' }
  return $safe
}

function Invoke-Dump([string]$label, [string[]]$arguments) {
  Write-Output "dump_start $label"
  $output = & $supabase @arguments 2>&1
  $code = $LASTEXITCODE
  if ($code -ne 0) {
    $safe = (($output | Out-String) -replace '(?i)(password|apikey|token)\s*=\s*\S+', '$1=***')
    Write-Output $safe
    throw "dump_failed $label exit=$code"
  }
  Write-Output "dump_ok $label"
}

try {
  Write-GiftoBackupRunStatus -Status 'running' -Data @{ started_at = $runStarted; pid = $PID; log = $logPath; work_dir = $WorkDir }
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
  $env:SUPABASE_ACCESS_TOKEN = Read-GiftoPat $SecretsDir

  $supabaseCmd = Get-Command supabase -ErrorAction SilentlyContinue
  $supabase = if ($supabaseCmd) { $supabaseCmd.Source } else { Join-Path $env:APPDATA 'npm\supabase.ps1' }
  if (-not (Test-Path -LiteralPath $supabase)) { throw 'supabase CLI not found' }

  $docker = Get-Command docker -ErrorAction SilentlyContinue
  if (-not $docker) { throw 'docker CLI not found' }
  $dockerVersion = & $docker.Source version --format '{{.Server.Version}}' 2>&1
  if ($LASTEXITCODE -ne 0) { throw 'Docker daemon is not running; start Docker Desktop and retry.' }

  Push-Location $repoRoot
  $locationPushed = $true

  if (-not $SkipDumps) {
    $schemaPath = Join-Path $WorkDir 'prod-public-schema.sql'
    $dataPath = Join-Path $WorkDir 'prod-public-data.sql'
    $authPath = Join-Path $WorkDir 'prod-auth-data.sql'
    $storagePath = Join-Path $WorkDir 'prod-storage-data.sql'
    Invoke-Dump 'public-schema' @('db','dump','--project-ref',$ProdRef,'-f',$schemaPath)
    Invoke-Dump 'public-data' @('db','dump','--project-ref',$ProdRef,'--data-only','--schema','public','-f',$dataPath)
    Invoke-Dump 'auth-data' @('db','dump','--project-ref',$ProdRef,'--data-only','--schema','auth','-f',$authPath)
    Invoke-Dump 'storage-data' @('db','dump','--project-ref',$ProdRef,'--data-only','--schema','storage','-f',$storagePath)
    foreach ($p in @($schemaPath,$dataPath,$authPath,$storagePath)) {
      if (-not (Test-Path -LiteralPath $p)) { throw "dump missing $p" }
      if ((Get-Item -LiteralPath $p).Length -le 0) { throw "dump empty $p" }
    }
  }

  if (-not $SkipStorage) {
    & (Join-Path $PSScriptRoot 'download-prod-storage.ps1') -WorkDir $WorkDir -SecretsDir $SecretsDir -ProdRef $ProdRef
  }

  & (Join-Path $PSScriptRoot 'backup-production.ps1') -WorkDir $WorkDir -BackupRoot $BackupRoot -SecretsDir $SecretsDir -ProdRef $ProdRef -KeepWorkDir:$KeepWorkDir

  $latestSet = Get-ChildItem -LiteralPath (Join-Path $BackupRoot 'sets') -Directory |
    Where-Object { $_.Name -notlike '.*' } |
    Sort-Object Name -Descending |
    Select-Object -First 1
  if (-not $latestSet) { throw 'no backup set found after backup' }

  if ($RunRestoreTest) {
    & (Join-Path $repoRoot 'scripts\restore\restore-verify.ps1') -BackupSet $latestSet.FullName -BackupRoot $BackupRoot -SecretsDir $SecretsDir
  }

  Write-Output ("BACKUP_PIPELINE_OK " + $latestSet.FullName)
  try {
    Write-GiftoBackupRunStatus -Status 'success' -Data @{
      started_at = $runStarted
      completed_at = (Get-Date).ToUniversalTime().ToString('o')
      pid = $PID
      log = $logPath
      backup_set = $latestSet.FullName
      restore_test = [bool]$RunRestoreTest
    }
  } catch {
    Write-Output ('WARN status write failed: ' + $_.Exception.Message)
  }
} catch {
  $safeError = Get-GiftoSafeBackupError $_.Exception.Message
  Write-Output ("BACKUP_PIPELINE_FAILED " + $safeError)
  try {
    Write-GiftoBackupRunStatus -Status 'failed' -Data @{
      started_at = $runStarted
      completed_at = (Get-Date).ToUniversalTime().ToString('o')
      pid = $PID
      log = $logPath
      error = $safeError
    }
  } catch {
    Write-Output ('WARN status write failed: ' + $_.Exception.Message)
  }
  throw
} finally {
  if ($locationPushed) { Pop-Location }
  Remove-Item Env:\SUPABASE_ACCESS_TOKEN -ErrorAction SilentlyContinue
  if (-not $KeepWorkDir) {
    try {
      Remove-GiftoProductionWorkArtifacts -WorkDir $WorkDir
    } catch {
      Write-Output ("CLEANUP_FAILED " + $_.Exception.Message)
    }
  }
  if ($transcriptStarted) { Stop-Transcript | Out-Null }
}
