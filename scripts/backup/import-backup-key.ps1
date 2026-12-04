#requires -Version 7.0
param(
  [Parameter(Mandatory)]
  [string]$RecoveryPath,
  [string]$SecretsDir = 'C:\Users\bodyo\GiftoBackups\.secrets',
  [switch]$Force
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'key-recovery.ps1')

$keyPath = Join-Path $SecretsDir 'backup-encryption-key.dpapi'
$fingerprintPath = Join-Path $SecretsDir 'backup-key-fingerprint.txt'
if (((Test-Path -LiteralPath $keyPath) -or (Test-Path -LiteralPath $fingerprintPath)) -and -not $Force) {
  throw "a backup key already exists at $keyPath; refusing to overwrite it without -Force"
}

$passphrase = Read-Host -AsSecureString -Prompt 'Enter the backup-key recovery passphrase'
$keyBytes = $null
try {
  $keyBytes = Import-GiftoKeyRecovery -RecoveryPath $RecoveryPath -Passphrase $passphrase
  $fingerprint = Get-GiftoKeyFingerprint -KeyBytes $keyBytes
  $written = Protect-GiftoKeyWithDpapi -KeyBytes $keyBytes -OutputPath $keyPath -Force:$Force
  Set-Content -LiteralPath $fingerprintPath -Value $fingerprint -Encoding ascii

  $check = Unprotect-GiftoKeyWithDpapi -KeyPath $written
  try {
    $checkFingerprint = Get-GiftoKeyFingerprint -KeyBytes $check
    if ($checkFingerprint -ne $fingerprint) { throw 'restored DPAPI key failed verification' }
  } finally {
    [Array]::Clear($check, 0, $check.Length)
  }

  Write-Output ("KEY_RESTORED " + $written)
  Write-Output ("key_fingerprint=" + $fingerprint)
} finally {
  if ($keyBytes) { [Array]::Clear($keyBytes, 0, $keyBytes.Length) }
}
