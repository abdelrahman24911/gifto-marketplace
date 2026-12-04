param(
  [string]$DockerCommand = 'docker',
  [string]$DockerDesktopPath = 'C:\Program Files\Docker\Docker\Docker Desktop.exe',
  [int]$TimeoutSeconds = 300,
  [int]$PollIntervalSeconds = 5,
  [int]$StartupTimeoutSeconds = 300,
  [switch]$NoStart,
  [switch]$DryRun
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'docker-readiness.ps1')

if ($MyInvocation.InvocationName -ne '.') {
  try {
    $result = Invoke-GiftoDockerReadiness -DockerCommand $DockerCommand -DockerDesktopPath $DockerDesktopPath -TimeoutSeconds $TimeoutSeconds -PollIntervalSeconds $PollIntervalSeconds -StartupTimeoutSeconds $StartupTimeoutSeconds -NoStart:$NoStart -DryRun:$DryRun
    Write-Output ("DOCKER_READY method=" + $result.Method + " version=" + $result.ServerVersion)
    exit 0
  } catch {
    Write-Output ("DOCKER_NOT_READY " + $_.Exception.Message)
    exit 1
  }
}
