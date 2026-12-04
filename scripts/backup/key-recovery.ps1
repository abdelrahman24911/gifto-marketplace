$script:GiftoKeyRecoveryFormat = 'gifto-key-recovery-v1'
$script:GiftoKeyRecoveryKdf = 'PBKDF2-HMAC-SHA256'
$script:GiftoKeyRecoveryIterations = 600000
$script:GiftoKeyRecoveryEntropy = [Text.Encoding]::UTF8.GetBytes('gifto-backups-v2')

function Get-GiftoKeyFingerprint {
  param(
    [Parameter(Mandatory)]
    [byte[]]$KeyBytes
  )

  if ($KeyBytes.Length -ne 32) { throw 'backup key is not 32 bytes' }
  $hash = [Security.Cryptography.SHA256]::HashData($KeyBytes)
  return (($hash[0..7] | ForEach-Object { $_.ToString('x2') }) -join '')
}

function ConvertTo-GiftoSecureStringBytes {
  param(
    [Parameter(Mandatory)]
    [Security.SecureString]$SecureString
  )

  $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($SecureString)
  try {
    $plain = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
    return ,([Text.Encoding]::UTF8.GetBytes($plain))
  } finally {
    [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
  }
}

function ConvertFrom-GiftoSecureString {
  param(
    [Parameter(Mandatory)]
    [Security.SecureString]$SecureString
  )

  $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($SecureString)
  try {
    return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
  } finally {
    [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
  }
}

function Protect-GiftoKeyWithDpapi {
  param(
    [Parameter(Mandatory)]
    [byte[]]$KeyBytes,
    [Parameter(Mandatory)]
    [string]$OutputPath,
    [switch]$Force
  )

  if ($KeyBytes.Length -ne 32) { throw 'backup key is not 32 bytes' }
  $fullPath = [IO.Path]::GetFullPath($OutputPath)
  if ((Test-Path -LiteralPath $fullPath) -and -not $Force) {
    throw "refusing to overwrite existing DPAPI key: $fullPath"
  }
  $parent = Split-Path -Parent $fullPath
  if (-not (Test-Path -LiteralPath $parent -PathType Container)) {
    throw "DPAPI key directory does not exist: $parent"
  }

  $plain = [Text.Encoding]::UTF8.GetBytes([Convert]::ToBase64String($KeyBytes))
  $tmp = Join-Path $parent ('.' + (Split-Path -Leaf $fullPath) + '.' + [guid]::NewGuid().ToString('N') + '.tmp')
  try {
    $blob = [Security.Cryptography.ProtectedData]::Protect(
      $plain,
      $script:GiftoKeyRecoveryEntropy,
      [Security.Cryptography.DataProtectionScope]::CurrentUser
    )
    [IO.File]::WriteAllBytes($tmp, $blob)
    Move-Item -LiteralPath $tmp -Destination $fullPath -Force
  } finally {
    [Array]::Clear($plain, 0, $plain.Length)
    if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
  }

  return $fullPath
}

function Unprotect-GiftoKeyWithDpapi {
  param(
    [Parameter(Mandatory)]
    [string]$KeyPath
  )

  $fullPath = [IO.Path]::GetFullPath($KeyPath)
  if (-not (Test-Path -LiteralPath $fullPath)) { throw "missing DPAPI key: $fullPath" }
  $blob = [IO.File]::ReadAllBytes($fullPath)
  $plain = [Security.Cryptography.ProtectedData]::Unprotect(
    $blob,
    $script:GiftoKeyRecoveryEntropy,
    [Security.Cryptography.DataProtectionScope]::CurrentUser
  )
  try {
    $key = [Convert]::FromBase64String([Text.Encoding]::UTF8.GetString($plain).Trim())
    if ($key.Length -ne 32) { throw 'backup key is not 32 bytes' }
    return ,$key
  } finally {
    [Array]::Clear($plain, 0, $plain.Length)
  }
}

function Export-GiftoKeyRecovery {
  param(
    [Parameter(Mandatory)]
    [byte[]]$KeyBytes,
    [Parameter(Mandatory)]
    [Security.SecureString]$Passphrase,
    [Parameter(Mandatory)]
    [string]$OutputPath,
    [switch]$Force
  )

  if ($KeyBytes.Length -ne 32) { throw 'backup key is not 32 bytes' }
  if ($Passphrase.Length -lt 16) { throw 'recovery passphrase must be at least 16 characters' }
  $fullPath = [IO.Path]::GetFullPath($OutputPath)
  if ((Test-Path -LiteralPath $fullPath) -and -not $Force) {
    throw "refusing to overwrite existing recovery file: $fullPath"
  }
  $parent = Split-Path -Parent $fullPath
  if (-not (Test-Path -LiteralPath $parent -PathType Container)) {
    throw "recovery file directory does not exist: $parent"
  }

  $salt = [byte[]]::new(16)
  $nonce = [byte[]]::new(12)
  $tag = [byte[]]::new(16)
  $ciphertext = [byte[]]::new(32)
  [Security.Cryptography.RandomNumberGenerator]::Fill($salt)
  [Security.Cryptography.RandomNumberGenerator]::Fill($nonce)

  $passBytes = ConvertTo-GiftoSecureStringBytes -SecureString $Passphrase
  $derived = $null
  $aes = $null
  try {
    $kdf = [Security.Cryptography.Rfc2898DeriveBytes]::new(
      $passBytes,
      $salt,
      $script:GiftoKeyRecoveryIterations,
      [Security.Cryptography.HashAlgorithmName]::SHA256
    )
    try {
      $derived = $kdf.GetBytes(32)
    } finally {
      $kdf.Dispose()
    }

    $aes = [Security.Cryptography.AesGcm]::new($derived)
    $aes.Encrypt($nonce, $KeyBytes, $ciphertext, $tag)

    $record = [ordered]@{
      format = $script:GiftoKeyRecoveryFormat
      created_at = [DateTime]::UtcNow.ToString('o')
      key_fingerprint = (Get-GiftoKeyFingerprint -KeyBytes $KeyBytes)
      key_bytes = 32
      kdf = $script:GiftoKeyRecoveryKdf
      iterations = $script:GiftoKeyRecoveryIterations
      salt = [Convert]::ToBase64String($salt)
      nonce = [Convert]::ToBase64String($nonce)
      ciphertext = [Convert]::ToBase64String($ciphertext)
      tag = [Convert]::ToBase64String($tag)
    }
    $json = $record | ConvertTo-Json -Depth 4
    [IO.File]::WriteAllText($fullPath, $json + [Environment]::NewLine, [Text.UTF8Encoding]::new($false))
  } finally {
    [Array]::Clear($passBytes, 0, $passBytes.Length)
    if ($derived) { [Array]::Clear($derived, 0, $derived.Length) }
    if ($aes) { $aes.Dispose() }
    [Array]::Clear($ciphertext, 0, $ciphertext.Length)
  }

  Write-Output ("RECOVERY_FILE_WRITTEN " + $fullPath)
  Write-Output ("key_fingerprint=" + (Get-GiftoKeyFingerprint -KeyBytes $KeyBytes))
}

function Import-GiftoKeyRecovery {
  param(
    [Parameter(Mandatory)]
    [string]$RecoveryPath,
    [Parameter(Mandatory)]
    [Security.SecureString]$Passphrase
  )

  $fullPath = [IO.Path]::GetFullPath($RecoveryPath)
  if (-not (Test-Path -LiteralPath $fullPath)) { throw "missing recovery file: $fullPath" }
  $record = Get-Content -LiteralPath $fullPath -Raw | ConvertFrom-Json
  if ($record.format -ne $script:GiftoKeyRecoveryFormat) { throw 'unsupported recovery file format' }
  if ($record.kdf -ne $script:GiftoKeyRecoveryKdf) { throw 'unsupported recovery KDF' }
  $iterations = [int]$record.iterations
  if ($iterations -lt 100000 -or $iterations -gt 10000000) { throw 'unexpected recovery KDF iteration count' }

  $salt = [Convert]::FromBase64String($record.salt)
  $nonce = [Convert]::FromBase64String($record.nonce)
  $ciphertext = [Convert]::FromBase64String($record.ciphertext)
  $tag = [Convert]::FromBase64String($record.tag)
  if ($salt.Length -ne 16 -or $nonce.Length -ne 12 -or $ciphertext.Length -ne 32 -or $tag.Length -ne 16) {
    throw 'invalid recovery file fields'
  }

  $passBytes = ConvertTo-GiftoSecureStringBytes -SecureString $Passphrase
  $derived = $null
  $aes = $null
  $plain = [byte[]]::new(32)
  try {
    $kdf = [Security.Cryptography.Rfc2898DeriveBytes]::new(
      $passBytes,
      $salt,
      $iterations,
      [Security.Cryptography.HashAlgorithmName]::SHA256
    )
    try {
      $derived = $kdf.GetBytes(32)
    } finally {
      $kdf.Dispose()
    }

    $aes = [Security.Cryptography.AesGcm]::new($derived)
    try {
      $aes.Decrypt($nonce, $ciphertext, $tag, $plain)
    } catch {
      throw 'recovery passphrase is incorrect or the recovery file is corrupt'
    }
  } finally {
    [Array]::Clear($passBytes, 0, $passBytes.Length)
    if ($derived) { [Array]::Clear($derived, 0, $derived.Length) }
    if ($aes) { $aes.Dispose() }
  }

  $fingerprint = Get-GiftoKeyFingerprint -KeyBytes $plain
  if ($record.key_fingerprint -and $record.key_fingerprint -ne $fingerprint) {
    [Array]::Clear($plain, 0, $plain.Length)
    throw 'recovered key fingerprint does not match the recovery file'
  }

  return ,$plain
}
