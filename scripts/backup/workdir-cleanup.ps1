function Get-GiftoProductionWorkTargets {
  param(
    [Parameter(Mandatory)]
    [string]$WorkDir
  )

  if (-not (Test-Path -LiteralPath $WorkDir -PathType Container)) {
    return @()
  }

  $resolved = (Resolve-Path -LiteralPath $WorkDir).Path
  $root = [IO.Path]::GetPathRoot($resolved)
  if ($resolved.TrimEnd('\') -eq $root.TrimEnd('\')) {
    throw "refusing to clean a filesystem root: $resolved"
  }
  if ($env:USERPROFILE -and $resolved.TrimEnd('\') -eq $env:USERPROFILE.TrimEnd('\')) {
    throw "refusing to clean the user profile: $resolved"
  }

  $targets = @()
  $targets += @(Get-ChildItem -LiteralPath $resolved -File -Filter 'prod-*' -Force -ErrorAction Stop)
  $targets += @(Get-ChildItem -LiteralPath $resolved -Directory -Filter 'prod-storage' -Force -ErrorAction Stop)
  $targets += @(Get-ChildItem -LiteralPath $resolved -Directory -Filter '.verify-*' -Force -ErrorAction Stop)
  $targets += @(Get-ChildItem -LiteralPath $resolved -Directory -Filter '.download-*' -Force -ErrorAction Stop)
  $targets += @(Get-ChildItem -LiteralPath $resolved -File -Filter '.backup-*.tar' -Force -ErrorAction Stop)
  foreach ($legacyName in @('schema-dump.log')) {
    $legacyPath = Join-Path $resolved $legacyName
    if (Test-Path -LiteralPath $legacyPath) { $targets += Get-Item -LiteralPath $legacyPath -Force }
  }

  return @($targets | Sort-Object -Property FullName -Unique)
}

function Remove-GiftoProductionWorkArtifacts {
  [CmdletBinding(SupportsShouldProcess = $true)]
  param(
    [Parameter(Mandatory)]
    [string]$WorkDir
  )

  if (-not (Test-Path -LiteralPath $WorkDir -PathType Container)) {
    Write-Output "CLEANUP_OK removed=0 workdir=$WorkDir (missing)"
    return
  }

  $targets = @(Get-GiftoProductionWorkTargets -WorkDir $WorkDir)
  $removed = 0

  foreach ($target in $targets) {
    if ($PSCmdlet.ShouldProcess($target.FullName, 'Remove production plaintext artifact')) {
      Remove-Item -LiteralPath $target.FullName -Recurse -Force -ErrorAction Stop
      $removed++
    }
  }

  if (-not $WhatIfPreference) {
    $remaining = @(Get-GiftoProductionWorkTargets -WorkDir $WorkDir)
    if ($remaining.Count -gt 0) {
      $names = ($remaining | ForEach-Object { $_.Name }) -join ', '
      throw "cleanup incomplete; remaining production artifacts: $names"
    }
  }

  Write-Output ("CLEANUP_OK removed=$removed workdir=" + (Resolve-Path -LiteralPath $WorkDir).Path)
}
