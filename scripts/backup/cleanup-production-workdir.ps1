[CmdletBinding(SupportsShouldProcess = $true)]
param(
  [string]$WorkDir = 'C:\Users\bodyo\AppData\Local\Temp\opencode\gifto-backup-work'
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'workdir-cleanup.ps1')
Remove-GiftoProductionWorkArtifacts -WorkDir $WorkDir
