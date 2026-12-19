param(
    [string]$BaseUrl = 'http://127.0.0.1:8080',
    [ValidateSet('EMAIL', 'SMS')][string]$Channel = 'EMAIL',
    [string]$MfaSecret = $env:RHYTHM_TEST_MFA_SECRET,
    [string[]]$ScoreFiles = @(),
    [switch]$CheckSecurityLimits
)

$ErrorActionPreference = 'Stop'
if (-not $env:RHYTHM_ADMIN_PASSWORD) { throw 'Set RHYTHM_ADMIN_PASSWORD to the running test server password.' }
$suffix = Get-Random -Minimum 10000000 -Maximum 99999999
$contact = if ($Channel -eq 'EMAIL') { "smoke-$suffix@example.test" } else { "+86138$suffix" }
$password = 'Test-account-2026!'

function Invoke-Json([string]$Method, [string]$Path, $Body, [hashtable]$Headers = @{}) {
    $parameters = @{ Uri = "$BaseUrl$Path"; Method = $Method; Headers = $Headers }
    if ($null -ne $Body) {
        $parameters.ContentType = 'application/json'
        $parameters.Body = ConvertTo-Json -InputObject $Body -Compress
    }
    Invoke-RestMethod @parameters
}

function Get-Totp([string]$Secret) {
    $alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567'
    $bytes = [System.Collections.Generic.List[byte]]::new()
    $bits = 0
    $buffer = 0
    foreach ($character in $Secret.ToCharArray()) {
        $buffer = ($buffer -shl 5) -bor $alphabet.IndexOf($character)
        $bits += 5
        if ($bits -ge 8) {
            $bits -= 8
            $bytes.Add([byte](($buffer -shr $bits) -band 255))
            $buffer = $buffer -band ((1 -shl $bits) - 1)
        }
    }
    $counter = [long][Math]::Floor([DateTimeOffset]::UtcNow.ToUnixTimeSeconds() / 30)
    $message = [BitConverter]::GetBytes($counter)
    if ([BitConverter]::IsLittleEndian) { [Array]::Reverse($message) }
    $mac = [System.Security.Cryptography.HMACSHA1]::new($bytes.ToArray())
    try { $digest = $mac.ComputeHash($message) } finally { $mac.Dispose() }
    $offset = $digest[-1] -band 15
    $value = (([int]$digest[$offset] -band 127) -shl 24) -bor ([int]$digest[$offset+1] -shl 16) -bor ([int]$digest[$offset+2] -shl 8) -bor [int]$digest[$offset+3]
    '{0:D6}' -f ($value % 1000000)
}

function Submit-Admin([string]$Path, [hashtable]$Data, [string]$Method = 'POST') {
    $csrf = Invoke-RestMethod "$BaseUrl/admin/csrf" -WebSession $browser
    $headers = @{ $csrf.header = $csrf.token }
    $parameters = @{ Method = $Method; WebSession = $browser; Headers = $headers }
    if ($null -ne $Data) {
        $parameters.ContentType = 'application/json'
        $parameters.Body = ConvertTo-Json -InputObject $Data -Compress
    }
    Invoke-RestMethod "$BaseUrl$Path" @parameters
}

$csrf = Invoke-RestMethod "$BaseUrl/admin/csrf" -SessionVariable browser
$null = Invoke-WebRequest "$BaseUrl/login" -Method Post -WebSession $browser -Headers @{ $csrf.header = $csrf.token } -Body @{
    username = 'admin'
    password = $env:RHYTHM_ADMIN_PASSWORD
}
$preMfa = Invoke-WebRequest "$BaseUrl/admin/api/dashboard" -WebSession $browser -SkipHttpErrorCheck
$mfaStatus = Invoke-RestMethod "$BaseUrl/admin/mfa/status" -WebSession $browser
if ($mfaStatus.verified) {
    if ($preMfa.StatusCode -ne 200) { throw 'Password login did not grant dashboard access' }
    Write-Output 'PASS password-only administrator login'
} else {
    if ($preMfa.StatusCode -ne 403) { throw 'Dashboard accessible without MFA' }
    if (-not $mfaStatus.enrolled) {
        if (-not $env:RHYTHM_MFA_BOOTSTRAP_TOKEN) { throw 'Set RHYTHM_MFA_BOOTSTRAP_TOKEN for initial MFA enrollment.' }
        $csrf = Invoke-RestMethod "$BaseUrl/admin/csrf" -WebSession $browser
        $blocked = Invoke-WebRequest "$BaseUrl/admin/mfa/enroll" -Method Post -WebSession $browser -Headers @{ $csrf.header = $csrf.token } -ContentType 'application/json' -Body '{}' -SkipHttpErrorCheck
        if ($blocked.StatusCode -ne 403) { throw 'MFA could be enrolled with only the password' }
        $MfaSecret = (Submit-Admin '/admin/mfa/enroll' @{ bootstrapToken = $env:RHYTHM_MFA_BOOTSTRAP_TOKEN }).secret
    } elseif (-not $MfaSecret) { throw 'Set RHYTHM_TEST_MFA_SECRET for an already enrolled test administrator.' }
    $null = Submit-Admin '/admin/mfa/verify' @{ code = (Get-Totp $MfaSecret) }
    Write-Output 'PASS administrator MFA'
}
$reg = Invoke-Json POST '/v1/registrations' @{ channel = $Channel; contact = $contact; password = $password }
if ($reg.state -ne 'PENDING_REVIEW' -or $reg.registrationToken) { throw 'Expected a pending account without a ticket' }
$loginBody = ConvertTo-Json @{ channel = $Channel; identifier = $contact; password = $password }
function Assert-ReviewBlocked([string]$Expected) {
    $blocked = Invoke-WebRequest "$BaseUrl/v1/sessions" -Method Post -ContentType 'application/json' -Body $loginBody -SkipHttpErrorCheck
    if ($blocked.StatusCode -ne 403 -or ([Text.Encoding]::UTF8.GetString([byte[]]$blocked.Content) | ConvertFrom-Json).code -ne $Expected) { throw "Expected $Expected at login" }
}
Assert-ReviewBlocked 'PENDING_REVIEW'
$dashboard = Invoke-RestMethod "$BaseUrl/admin/api/dashboard" -WebSession $browser
$row = $dashboard.registrations | Where-Object { $_.id -eq $reg.id }
if ($Channel -eq 'EMAIL' -and $row.contact -ne $contact) { throw 'Admin email incomplete' }
$review = "/admin/api/registrations/$($reg.id)/review"
$null = Submit-Admin $review @{ approve = $false }
Assert-ReviewBlocked 'REGISTRATION_REJECTED'
$null = Submit-Admin $review @{ approve = $true }
$tokens = Invoke-Json POST '/v1/sessions' @{ channel = $Channel; identifier = $contact; password = $password }
$oldAccess = @{ Authorization = "Bearer $($tokens.accessToken)" }
$workspace = Invoke-Json GET '/v1/session' $null $oldAccess
if ($workspace.workspaceValidForSeconds -ne 180) { throw 'Unexpected lease' }
$user = $workspace.accountId
$assetPath = '/v1/assets/progress/smoke-test/session-test.json'
$assetPayload = [Text.Encoding]::UTF8.GetBytes('{"durationMs":90000}')
$asset = Invoke-RestMethod "$BaseUrl$assetPath" -Method Put -Headers $oldAccess -ContentType 'application/octet-stream' -Body $assetPayload
$assetRepeat = Invoke-RestMethod "$BaseUrl$assetPath" -Method Put -Headers $oldAccess -ContentType 'application/octet-stream' -Body $assetPayload
if ($asset.size -ne $assetPayload.Length -or $asset.digest -ne $assetRepeat.digest) { throw 'Unexpected asset digest' }
$assetList = Invoke-Json GET '/v1/assets/progress/smoke-test' $null $oldAccess
if ($assetList.entries.Count -ne 1 -or $assetList.entries[0].digest -ne $asset.digest) { throw 'Asset listing did not match upload' }
$assetConflict = Invoke-WebRequest "$BaseUrl$assetPath" -Method Put -Headers $oldAccess -ContentType 'application/octet-stream' -Body '{}' -SkipHttpErrorCheck
if ($assetConflict.StatusCode -ne 409) { throw 'Immutable progress was overwritten' }
$library = Invoke-Json GET '/v1/library' $null $oldAccess
if ($library.revision -ne 0 -or $library.projects.Count -ne 0) { throw 'Unexpected initial library' }
$projectId = "project-$([guid]::NewGuid().ToString('N'))"
$itemId = "item-$([guid]::NewGuid().ToString('N'))"
$libraryInput = @{
    revision = 0
    projects = @(@{ id = $projectId; name = 'Project'; currentBpm = 80; targetBpm = 120; archived = $false; deleted = $false; pinned = $false })
    items = @(@{ id = $itemId; projectId = $projectId; name = 'Exercise'; archived = $false; deleted = $false; pinned = $false })
    documents = @{ "$itemId/settings.json" = @{ enabled = $false } }
}
$savedLibrary = Invoke-RestMethod "$BaseUrl/v1/library" -Method Put -Headers $oldAccess -ContentType 'application/json' -Body (ConvertTo-Json $libraryInput -Depth 10 -Compress)
$otherDevice = Invoke-Json POST '/v1/sessions' @{ channel = $Channel; identifier = $contact; password = $password }
$otherHeaders = @{ Authorization = "Bearer $($otherDevice.accessToken)" }
$sharedLibrary = Invoke-Json GET '/v1/library' $null $otherHeaders
if ($sharedLibrary.revision -ne $savedLibrary.revision -or $sharedLibrary.items[0].id -ne $itemId -or $sharedLibrary.documents."$itemId/settings.json".enabled -ne $false) {
    throw 'Library and calendar did not sync across sessions'
}
$conflict = Invoke-WebRequest "$BaseUrl/v1/library" -Method Put -Headers $oldAccess -ContentType 'application/json' -Body (ConvertTo-Json $libraryInput -Depth 10 -Compress) -SkipHttpErrorCheck
if ($conflict.StatusCode -ne 409) { throw 'Stale library write was not rejected' }
$practice = @{
    id = [guid]::NewGuid().ToString()
    endedAt = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    durationMs = 90000
    label = 'Smoke practice'
    hits = 12
    onTime = 9
}
$denied = Invoke-WebRequest "$BaseUrl/v1/history/practices" -Headers $oldAccess -SkipHttpErrorCheck
if ($denied.StatusCode -ne 403) { throw 'Cloud history accessible without entitlement' }
$null = Submit-Admin "/admin/api/users/$user/entitlements" @{ capability = 'history.sync'; enabled = $true; days = 1 }
$null = Submit-Admin "/admin/api/users/$user/entitlements" @{ capability = 'statistics.advanced'; enabled = $true; days = 1 }
$null = Submit-Admin "/admin/api/users/$user/quotas/history.sync" @{ dailyLimit = 1 } 'PUT'
$null = Invoke-Json POST '/v1/history/practices' $practice $oldAccess
$null = Invoke-Json POST '/v1/history/practices' $practice $oldAccess
$practice.id = [guid]::NewGuid().ToString()
$limited = Invoke-WebRequest "$BaseUrl/v1/history/practices" -Method Post -Headers $oldAccess -ContentType 'application/json' -Body (ConvertTo-Json $practice -Compress) -SkipHttpErrorCheck
if ($limited.StatusCode -ne 429) { throw 'Cloud practice write exceeded quota' }
$history = Invoke-Json GET '/v1/history/practices' $null $oldAccess
if ($history.entries.Count -ne 1 -or $history.entries[0].label -ne 'Smoke practice') { throw 'Unexpected cloud history' }
$statistics = Invoke-Json GET '/v1/statistics/practices' $null $oldAccess
if ($statistics.sessions -ne 1 -or $statistics.durationMs -ne 90000 -or $statistics.hits -ne 12 -or $statistics.onTime -ne 9) { throw 'Unexpected cloud statistics' }
$group = Submit-Admin '/admin/api/groups' @{ name = "Smoke $suffix" }
$null = Submit-Admin "/admin/api/groups/$($group.id)/rules/score.parse" @{ enabled = $true; dailyLimit = 10 } 'PUT'
$null = Submit-Admin "/admin/api/users/$user/group" @{ groupId = $group.id } 'PUT'
$workspace = Invoke-Json GET '/v1/session' $null $oldAccess
if (-not $workspace.capabilities.'score.parse'.enabled -or $workspace.capabilities.'score.parse'.remainingToday -ne 10) { throw 'Group quota not visible' }
$null = Submit-Admin "/admin/api/users/$user/quotas/score.parse" @{ dailyLimit = 3 } 'PUT'
$workspace = Invoke-Json GET '/v1/session' $null $oldAccess
if ($workspace.capabilities.'score.parse'.remainingToday -ne 3) { throw 'User quota did not override group' }
$null = Submit-Admin "/admin/api/users/$user/quotas/score.parse" @{ dailyLimit = $null } 'PUT'
$null = Submit-Admin "/admin/api/groups/$($group.id)" $null 'DELETE'
$null = Submit-Admin "/admin/api/users/$user/entitlements" @{ capability = 'score.parse'; enabled = $true; days = 1 }
$workspace = Invoke-Json GET '/v1/session' $null $oldAccess
if (-not $workspace.capabilities.'score.parse'.enabled) { throw 'Grant not visible' }
if ($ScoreFiles.Count -gt 0) {
    $null = Submit-Admin "/admin/api/users/$user/quotas/score.parse" @{ dailyLimit = $ScoreFiles.Count } 'PUT'
    $scoreUrl = "$BaseUrl/v1/scores/parse/musicxml"
    $invalid = Invoke-WebRequest $scoreUrl -Method Post -Headers $oldAccess -ContentType 'application/octet-stream' -Body 'invalid score' -SkipHttpErrorCheck
    if ($invalid.StatusCode -ne 422) { throw "Invalid score returned $($invalid.StatusCode)" }
    foreach ($scoreFile in $ScoreFiles) {
        $format = [IO.Path]::GetExtension($scoreFile).TrimStart('.').ToLowerInvariant()
        $scoreResult = Invoke-RestMethod "$BaseUrl/v1/scores/parse/$format" -Method Post -Headers $oldAccess -ContentType 'application/octet-stream' -InFile $scoreFile
        if (-not $scoreResult.tracks[0].id -or -not $scoreResult.tracks[0].score.measures) {
            throw 'Score parser returned no rhythm track'
        }
    }
    $limited = Invoke-WebRequest $scoreUrl -Method Post -Headers $oldAccess -ContentType 'application/octet-stream' -Body 'invalid score' -SkipHttpErrorCheck
    if ($limited.StatusCode -ne 429) { throw 'Score quota was not enforced' }
    $null = Submit-Admin "/admin/api/users/$user/quotas/score.parse" @{ dailyLimit = $null } 'PUT'
    Write-Output "PASS cloud score parsing ($($ScoreFiles.Count) formats), invalid input and quota"
}
$null = Submit-Admin "/admin/api/users/$user/entitlements/score.parse" $null 'DELETE'
$workspace = Invoke-Json GET '/v1/session' $null $oldAccess
if ($workspace.capabilities.'score.parse'.enabled) { throw 'Reset did not restore default' }
if ($ScoreFiles.Count -gt 0) {
    $denied = Invoke-WebRequest "$BaseUrl/v1/scores/parse/musicxml" -Method Post -Headers $oldAccess -ContentType 'application/octet-stream' -Body 'invalid score' -SkipHttpErrorCheck
    if ($denied.StatusCode -ne 403) { throw 'Score parser accessible without entitlement' }
}
$refreshed = Invoke-Json POST '/v1/sessions/refresh' @{ refreshToken = $tokens.refreshToken }
$oldResponse = Invoke-WebRequest "$BaseUrl/v1/session" -Headers $oldAccess -SkipHttpErrorCheck
if ($oldResponse.StatusCode -ne 401) { throw 'Old access token still valid after refresh' }
$null = Submit-Admin "/admin/api/users/$user/status" @{ enabled = $false }
$dashboard = Invoke-RestMethod "$BaseUrl/admin/api/dashboard" -WebSession $browser
if (-not ($dashboard.audit | Where-Object { $_.action -eq 'DISABLE_ACCOUNT' -and $_.target -eq $user })) { throw 'Disable audit entry missing' }
$revoked = Invoke-WebRequest "$BaseUrl/v1/session" -Headers @{ Authorization = "Bearer $($refreshed.accessToken)" } -SkipHttpErrorCheck
if ($revoked.StatusCode -ne 401) { throw 'Disabled account retained access' }
if ($CheckSecurityLimits) {
    $csrf = Invoke-RestMethod "$BaseUrl/admin/csrf" -SessionVariable limiterBrowser
    for ($i = 0; $i -lt 8; $i++) {
        $attempt = Invoke-WebRequest "$BaseUrl/login" -Method Post -WebSession $limiterBrowser -Headers @{ $csrf.header = $csrf.token } -Body @{ username = 'admin'; password = 'wrong-test-password' } -SkipHttpErrorCheck
        if ($attempt.StatusCode -eq 429) { break }
        if ($attempt.StatusCode -ne 401) { throw 'Unexpected password login response' }
    }
    if ($attempt.StatusCode -ne 429) { throw 'Password login limit not enforced' }
    Write-Output 'PASS administrator password throttling'
}
Write-Output "PASS $Channel registration, review, login, groups, quota, entitlement, cloud library, calendar, assets, history, statistics, refresh and revocation"
