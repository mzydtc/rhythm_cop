# Starts the local API and admin UI using persistent development credentials.
$ErrorActionPreference = 'Stop'
$credentialPath = Join-Path $PSScriptRoot 'target/local-test-credentials.json'
if (-not (Test-Path -LiteralPath $credentialPath)) {
    New-Item -ItemType Directory -Force -Path (Split-Path $credentialPath) | Out-Null
    function New-LocalSecret {
        [Convert]::ToBase64String([Security.Cryptography.RandomNumberGenerator]::GetBytes(32)).TrimEnd('=').Replace('+', '-').Replace('/', '_')
    }
    @{
        adminUsername = 'admin'
        adminPassword = New-LocalSecret
        bootstrapToken = New-LocalSecret
        testEmail = 'tester@example.test'
        testPassword = New-LocalSecret
    } | ConvertTo-Json | Set-Content -LiteralPath $credentialPath -Encoding utf8
}
$credentials = Get-Content -Raw -LiteralPath $credentialPath | ConvertFrom-Json
$env:RHYTHM_ADMIN_PASSWORD = $credentials.adminPassword
$env:RHYTHM_MFA_BOOTSTRAP_TOKEN = $credentials.bootstrapToken
& (Join-Path $PSScriptRoot 'start-local.ps1') -ApiProxyTarget 'http://127.0.0.1:8080'
Write-Host "本地测试凭据：$credentialPath"
Write-Host '创建或补齐测试数据：python server/seed-local-test-data.py'
