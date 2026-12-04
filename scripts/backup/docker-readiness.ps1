function Resolve-GiftoDockerCli {
  param([string]$Command)

  if (Test-Path -LiteralPath $Command -PathType Leaf) {
    return (Resolve-Path -LiteralPath $Command).Path
  }

  $resolved = Get-Command $Command -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($resolved) { return $resolved.Source }

  $fallback = 'C:\Program Files\Docker\Docker\resources\bin\docker.exe'
  if (Test-Path -LiteralPath $fallback -PathType Leaf) { return $fallback }

  throw 'docker CLI not found'
}

function Test-GiftoDockerDaemon {
  param([string]$DockerPath)

  $output = & $DockerPath version --format '{{.Server.Version}}' 2>&1
  $exitCode = $LASTEXITCODE
  $text = ($output | Out-String).Trim()
  $ready = ($exitCode -eq 0 -and $text -notmatch '(?i)failed to connect|error during connect|is the docker daemon running')
  return [pscustomobject]@{
    Ready = $ready
    ExitCode = $exitCode
    Output = $text
  }
}

function Test-GiftoDockerDesktopCli {
  param([string]$DockerPath)

  $output = & $DockerPath desktop start --help 2>&1
  $exitCode = $LASTEXITCODE
  $text = ($output | Out-String).Trim()
  $available = ($exitCode -eq 0 -and $text -notmatch '(?i)unknown command|not a docker command|unrecognized|is not a docker command')
  return [pscustomobject]@{
    Available = $available
    ExitCode = $exitCode
    Output = $text
  }
}

function Wait-GiftoDockerReady {
  param(
    [string]$DockerPath,
    [int]$TimeoutSeconds,
    [int]$PollIntervalSeconds,
    [datetime]$Deadline
  )

  $last = Test-GiftoDockerDaemon -DockerPath $DockerPath
  if ($last.Ready) { return $last }

  while ([datetime]::UtcNow -lt $Deadline) {
    Start-Sleep -Seconds ([math]::Max(1, $PollIntervalSeconds))
    $last = Test-GiftoDockerDaemon -DockerPath $DockerPath
    if ($last.Ready) { return $last }
  }

  throw ("Docker daemon did not become ready within $TimeoutSeconds seconds; last_error=" + $last.Output)
}

function Invoke-GiftoDockerReadiness {
  param(
    [string]$DockerCommand = 'docker',
    [string]$DockerDesktopPath = 'C:\Program Files\Docker\Docker\Docker Desktop.exe',
    [int]$TimeoutSeconds = 300,
    [int]$PollIntervalSeconds = 5,
    [int]$StartupTimeoutSeconds = 300,
    [switch]$NoStart,
    [switch]$DryRun
  )

  $dockerPath = Resolve-GiftoDockerCli -Command $DockerCommand
  $initial = Test-GiftoDockerDaemon -DockerPath $dockerPath
  if ($initial.Ready) {
    return [pscustomobject]@{
      Ready = $true
      Started = $false
      Method = 'already-running'
      DockerPath = $dockerPath
      ServerVersion = $initial.Output
    }
  }

  if ($NoStart -or $DryRun) {
    throw ("Docker daemon is not running; start was not attempted; last_error=" + $initial.Output)
  }

  $deadline = [datetime]::UtcNow.AddSeconds([math]::Max(1, $TimeoutSeconds))
  $cli = Test-GiftoDockerDesktopCli -DockerPath $dockerPath
  $method = ''

  if ($cli.Available) {
    $method = 'docker-desktop-cli'
    $startupTimeout = [math]::Max(1, [math]::Min($StartupTimeoutSeconds, $TimeoutSeconds))
    Write-Output "DOCKER_START_METHOD=$method timeout_seconds=$startupTimeout"
    $startOutput = & $dockerPath desktop start --timeout $startupTimeout 2>&1
    $startExit = $LASTEXITCODE
    $startText = ($startOutput | Out-String).Trim()
    if ($startExit -ne 0) {
      Write-Output ("DOCKER_START_CLI_EXIT=$startExit output=" + $startText)
    }
  } else {
    if (-not (Test-Path -LiteralPath $DockerDesktopPath -PathType Leaf)) {
      throw ("Docker Desktop CLI start is unavailable and Docker Desktop.exe was not found at $DockerDesktopPath")
    }
    $method = 'docker-desktop-exe'
    Write-Output "DOCKER_START_METHOD=$method path=$DockerDesktopPath"
    Start-Process -FilePath $DockerDesktopPath | Out-Null
  }

  $ready = Wait-GiftoDockerReady -DockerPath $dockerPath -TimeoutSeconds $TimeoutSeconds -PollIntervalSeconds $PollIntervalSeconds -Deadline $deadline
  return [pscustomobject]@{
    Ready = $true
    Started = $true
    Method = $method
    DockerPath = $dockerPath
    ServerVersion = $ready.Output
  }
}
