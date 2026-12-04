#requires -Version 7.0
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'key-recovery.ps1')

function Test-GiftoBytesEqual {
  param(
    [Parameter(Mandatory)]
    [byte[]]$Left,
    [Parameter(Mandatory)]
    [byte[]]$Right
  )

  if ($Left.Length -ne $Right.Length) { return $false }
  for ($i = 0; $i -lt $Left.Length; $i++) {
    if ($Left[$i] -ne $Right[$i]) { return $false }
  }
  return $true
}

$testRoot = Join-Path $env:TEMP ('gifto-key-recovery-test-' + [guid]::NewGuid().ToString('N'))
$testKey = $null
$importedKey = $null
$restoredKey = $null
try {
  $secretsDir = Join-Path $testRoot 'secrets'
  $restoredDir = Join-Path $testRoot 'restored'
  New-Item -ItemType Directory -Path $secretsDir -Force | Out-Null
  New-Item -ItemType Directory -Path $restoredDir -Force | Out-Null

  $testKey = [byte[]]::new(32)
  [Security.Cryptography.RandomNumberGenerator]::Fill($testKey)
  $testFingerprint = Get-GiftoKeyFingerprint -KeyBytes $testKey
  $dpapiPath = Protect-GiftoKeyWithDpapi -KeyBytes $testKey -OutputPath (Join-Path $secretsDir 'backup-encryption-key.dpapi')

  $dpapiRead = Unprotect-GiftoKeyWithDpapi -KeyPath $dpapiPath
  try {
    if (-not (Test-GiftoBytesEqual -Left $testKey -Right $dpapiRead)) { throw 'test DPAPI round trip failed' }
  } finally {
    [Array]::Clear($dpapiRead, 0, $dpapiRead.Length)
  }

  $passphraseText = [Convert]::ToBase64String([Security.Cryptography.RandomNumberGenerator]::GetBytes(24))
  $passphrase = ConvertTo-SecureString -String $passphraseText -AsPlainText -Force
  $recoveryPath = Join-Path $testRoot 'backup-key-recovery.json'
  Export-GiftoKeyRecovery -KeyBytes $testKey -Passphrase $passphrase -OutputPath $recoveryPath

  $record = Get-Content -LiteralPath $recoveryPath -Raw | ConvertFrom-Json
  if ($record.format -ne $script:GiftoKeyRecoveryFormat) { throw 'unexpected recovery format' }
  if ($record.key_fingerprint -ne $testFingerprint) { throw 'recovery fingerprint mismatch' }
  if ($record.ciphertext -eq [Convert]::ToBase64String($testKey)) { throw 'recovery file contains plaintext key' }

  Remove-Item -LiteralPath $dpapiPath -Force
  $importedKey = Import-GiftoKeyRecovery -RecoveryPath $recoveryPath -Passphrase $passphrase
  if (-not (Test-GiftoBytesEqual -Left $testKey -Right $importedKey)) { throw 'recovered key does not match the test key' }

  $restoredPath = Protect-GiftoKeyWithDpapi -KeyBytes $importedKey -OutputPath (Join-Path $restoredDir 'backup-encryption-key.dpapi')
  $restoredKey = Unprotect-GiftoKeyWithDpapi -KeyPath $restoredPath
  if (-not (Test-GiftoBytesEqual -Left $testKey -Right $restoredKey)) { throw 'restored DPAPI key does not match the test key' }
  if ((Get-GiftoKeyFingerprint -KeyBytes $restoredKey) -ne $testFingerprint) { throw 'restored fingerprint mismatch' }

  $wrongPassphrase = ConvertTo-SecureString -String ('wrong-' + [guid]::NewGuid().ToString('N')) -AsPlainText -Force
  $wrongAccepted = $false
  try {
    $wrongKey = Import-GiftoKeyRecovery -RecoveryPath $recoveryPath -Passphrase $wrongPassphrase
    [Array]::Clear($wrongKey, 0, $wrongKey.Length)
    $wrongAccepted = $true
  } catch {
    if ($_.Exception.Message -notmatch 'incorrect|corrupt') { throw }
  }
  if ($wrongAccepted) { throw 'wrong recovery passphrase was accepted' }

  $tamperedCiphertext = [Convert]::FromBase64String($record.ciphertext)
  $tamperedCiphertext[0] = $tamperedCiphertext[0] -bxor 0xFF
  $record.ciphertext = [Convert]::ToBase64String($tamperedCiphertext)
  $record | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $recoveryPath -Encoding utf8
  $tamperAccepted = $false
  try {
    $tamperedKey = Import-GiftoKeyRecovery -RecoveryPath $recoveryPath -Passphrase $passphrase
    [Array]::Clear($tamperedKey, 0, $tamperedKey.Length)
    $tamperAccepted = $true
  } catch {
    if ($_.Exception.Message -notmatch 'incorrect|corrupt') { throw }
  }
  if ($tamperAccepted) { throw 'tampered recovery file was accepted' }

  Write-Output 'KEY_RECOVERY_TEST_OK'
  Write-Output ("key_fingerprint=" + $testFingerprint)
} finally {
  if ($testKey) { [Array]::Clear($testKey, 0, $testKey.Length) }
  if ($importedKey) { [Array]::Clear($importedKey, 0, $importedKey.Length) }
  if ($restoredKey) { [Array]::Clear($restoredKey, 0, $restoredKey.Length) }
  if (Test-Path -LiteralPath $testRoot) { Remove-Item -LiteralPath $testRoot -Recurse -Force -ErrorAction SilentlyContinue }
}
