#requires -Version 7.0
param(
  [string]$SecretsDir = 'C:\Users\bodyo\GiftoBackups\.secrets',
  [Parameter(Mandatory)]
  [string]$OutputPath,
  [switch]$Force
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'key-recovery.ps1')

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$resolvedOutput = [IO.Path]::GetFullPath($OutputPath)
$repoPrefix = $repoRoot + [IO.Path]::DirectorySeparatorChar
if ($resolvedOutput.Equals($repoRoot, [StringComparison]::OrdinalIgnoreCase) -or
    $resolvedOutput.StartsWith($repoPrefix, [StringComparison]::OrdinalIgnoreCase)) {
  throw 'refusing to write the backup-key recovery file inside the repository; use offline media outside the repository'
}

$keyPath = Join-Path $SecretsDir 'backup-encryption-key.dpapi'
$fingerprintPath = Join-Path $SecretsDir 'backup-key-fingerprint.txt'
$keyBytes = $null
try {
  $keyBytes = Unprotect-GiftoKeyWithDpapi -KeyPath $keyPath
  $fingerprint = Get-GiftoKeyFingerprint -KeyBytes $keyBytes
  if (Test-Path -LiteralPath $fingerprintPath) {
    $stored = (Get-Content -LiteralPath $fingerprintPath -Raw).Trim()
    if ($stored -ne $fingerprint) { throw 'backup key fingerprint does not match the stored fingerprint' }
  }

  $first = Read-Host -AsSecureString -Prompt 'Enter a new backup-key recovery passphrase (at least 16 characters)'
  $second = Read-Host -AsSecureString -Prompt 'Confirm the recovery passphrase'
  $firstPlain = ConvertFrom-GiftoSecureString -SecureString $first
  $secondPlain = ConvertFrom-GiftoSecureString -SecureString $second
  try {
    if ($firstPlain -cne $secondPlain) { throw 'recovery passphrases do not match' }
    if ($firstPlain.Length -lt 16) { throw 'recovery passphrase must be at least 16 characters' }
  } finally {
    $firstPlain = $null
    $secondPlain = $null
  }

  Export-GiftoKeyRecovery -KeyBytes $keyBytes -Passphrase $first -OutputPath $OutputPath -Force:$Force
  Write-Output ("key_fingerprint=" + $fingerprint)
  Write-Output 'Store this file offline. Do not keep the only copy in OneDrive, Git, chat, or email.'
} finally {
  if ($keyBytes) { [Array]::Clear($keyBytes, 0, $keyBytes.Length) }
}
