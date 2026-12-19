#Requires -Version 7.0
param(
    [Parameter(Mandatory)]
    [ValidatePattern('^[a-zA-Z0-9_][a-zA-Z0-9_.-]*$')]
    [string]$User,
    [ValidatePattern('^[a-zA-Z0-9][a-zA-Z0-9.-]*$')]
    [string]$Server = '47.93.227.43',
    [ValidateRange(1, 65535)]
    [int]$Port = 22,
    [string]$IdentityFile,
    [string]$Jar
)

$ErrorActionPreference = 'Stop'

function Invoke-Checked {
    param([string]$Command, [string[]]$Arguments)
    & $Command @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "$Command exited with code $LASTEXITCODE."
    }
}

$sshOptions = @()
if ($IdentityFile) {
    $keyPath = (Get-Item -LiteralPath $IdentityFile).FullName
    $sshOptions += @('-i', $keyPath, '-o', 'IdentitiesOnly=yes')
}

if (!$Jar) {
    Invoke-Checked mvn @('-f', (Join-Path $PSScriptRoot 'pom.xml'), 'clean', 'package')
    $artifacts = @(Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot 'target') -File -Filter 'beatpeck-server-*.jar')
    if ($artifacts.Count -ne 1) {
        throw 'Expected one BeatPeck server JAR in server/target. Specify -Jar explicitly.'
    }
    $Jar = $artifacts[0].FullName
}
$jarFile = Get-Item -LiteralPath $Jar
if ($jarFile.PSIsContainer -or $jarFile.Length -eq 0) {
    throw "JAR missing or empty: $Jar"
}

$destination = "$User@$Server"
$ssh = @('-p', "$Port") + $sshOptions
$scp = @('-P', "$Port") + $sshOptions
$remoteDir = "/tmp/beatpeck-upload-$([guid]::NewGuid().ToString('N'))"
$created = $false
try {
    Invoke-Checked ssh ($ssh + @($destination, "mkdir -m 700 -- '$remoteDir'"))
    $created = $true
    Invoke-Checked scp ($scp + @((Join-Path $PSScriptRoot 'deploy.sh'), "${destination}:$remoteDir/deploy.sh"))
    Invoke-Checked scp ($scp + @($jarFile.FullName, "${destination}:$remoteDir/beatpeck-server.jar"))
    $deploy = "sed -i 's/\r$//' '$remoteDir/deploy.sh' && sudo bash '$remoteDir/deploy.sh' '$remoteDir/beatpeck-server.jar'"
    Invoke-Checked ssh ($ssh + @('-t', $destination, $deploy))
}
finally {
    if ($created) {
        & ssh @ssh $destination "rm -f -- '$remoteDir/deploy.sh' '$remoteDir/beatpeck-server.jar' && rmdir -- '$remoteDir'"
        if ($LASTEXITCODE -ne 0) {
            Write-Warning "Could not remove remote staging directory: $remoteDir"
        }
    }
}
