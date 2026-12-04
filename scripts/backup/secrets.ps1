$script:GiftoSecretsEntropy = [Text.Encoding]::UTF8.GetBytes('gifto-backups-v2')

function Read-GiftoSecret([string]$SecretsDir, [string]$Name) {
  $path = Join-Path $SecretsDir $Name
  if (-not (Test-Path -LiteralPath $path)) { throw "missing secret $path" }
  $blob = [IO.File]::ReadAllBytes($path)
  $plain = [Security.Cryptography.ProtectedData]::Unprotect($blob, $script:GiftoSecretsEntropy, [Security.Cryptography.DataProtectionScope]::CurrentUser)
  return [Text.Encoding]::UTF8.GetString($plain)
}

function Read-GiftoPat([string]$SecretsDir) {
  $dpapi = Join-Path $SecretsDir 'supabase-access-token.dpapi'
  if (Test-Path -LiteralPath $dpapi) { return (Read-GiftoSecret $SecretsDir 'supabase-access-token.dpapi').Trim() }
  $txt = Join-Path $SecretsDir 'supabase-access-token.txt'
  if (Test-Path -LiteralPath $txt) { return (Get-Content -LiteralPath $txt -Raw).Trim() }
  throw 'missing Supabase access token (supabase-access-token.dpapi or supabase-access-token.txt)'
}
