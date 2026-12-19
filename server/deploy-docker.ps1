#Requires -Version 7.0
param(
    [switch]$FullImage,
    [switch]$PackageOnly,
    [string]$PackagePath,
    [string]$Jar,
    [ValidateSet('linux/amd64', 'linux/arm64')]
    [string]$Platform
)

$ErrorActionPreference = 'Stop'

function Invoke-Checked {
    param([string]$Command, [string[]]$Arguments)
    & $Command @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "$Command exited with code $LASTEXITCODE."
    }
}

$target = 'root@47.93.227.43'
$deploymentId = [guid]::NewGuid().ToString('N')
$work = New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) "beatpeck-$deploymentId")
$objects = (New-Item -ItemType Directory -Path (Join-Path $work.FullName 'objects')).FullName
$manifest = Join-Path $work.FullName 'manifest.tsv'
$archive = Join-Path $work.FullName 'objects.tar'
$list = Join-Path $work.FullName 'missing.txt'
$compose = Join-Path $PSScriptRoot 'compose.yaml'
$applyRelease = Join-Path $PSScriptRoot 'apply-docker-release.sh'
$remote = "/tmp/beatpeck-$deploymentId"
$image = "beatpeck-server:$deploymentId"
$remoteCreated = $false

try {
    if (!$Jar) {
        Invoke-Checked mvn @('-B', '-f', (Join-Path $PSScriptRoot 'pom.xml'), 'clean', 'package')
        $jars = @(Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot 'target') -File -Filter 'beatpeck-server-*.jar')
        if ($jars.Count -ne 1) { throw 'Expected exactly one server JAR.' }
        $Jar = $jars[0].FullName
    }
    $jarFile = Get-Item -LiteralPath $Jar
    $jarArchive = [IO.Compression.ZipFile]::OpenRead($jarFile.FullName)
    try {
        $entries = foreach ($entry in $jarArchive.Entries) {
            if (!$entry.Name) { continue }
            $path = $entry.FullName
            if ($path -notmatch '^[A-Za-z0-9_.$+@/-]+$' -or $path.StartsWith('/') -or $path -match '(^|/)\.{1,2}(/|$)') {
                throw "Unsupported JAR entry: $path"
            }
            $stream = $entry.Open()
            try { $hash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($stream)).ToLowerInvariant() }
            finally { $stream.Dispose() }
            $object = Join-Path $objects $hash
            if (!(Test-Path -LiteralPath $object)) {
                [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $object)
            }
            "$hash`t$path"
        }
    }
    finally { $jarArchive.Dispose() }
    [IO.File]::WriteAllText($manifest, ($entries -join "`n") + "`n")

    if ($PackageOnly) {
        if (!$PackagePath) { $PackagePath = Join-Path (Get-Location) 'beatpeck-server-install.tar.gz' }
        $PackagePath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($PackagePath)
        $allObjects = Get-ChildItem -LiteralPath $objects -Name
        [IO.File]::WriteAllText($list, ($allObjects -join "`n") + "`n")
        Invoke-Checked tar @('-cf', $archive, '-C', $objects, '-T', $list)
        foreach ($name in @('Dockerfile', '.dockerignore', 'compose.yaml', 'nginx.conf.example')) {
            Copy-Item -LiteralPath (Join-Path $PSScriptRoot $name) -Destination $work.FullName
        }
        foreach ($name in @('install-docker.sh', 'apply-docker-release.sh')) {
            $script = [IO.File]::ReadAllText((Join-Path $PSScriptRoot $name)) -replace "`r`n", "`n"
            [IO.File]::WriteAllText((Join-Path $work.FullName $name), $script)
        }
        Invoke-Checked tar @('-czf', $PackagePath, '-C', $work.FullName,
            'Dockerfile', '.dockerignore', 'compose.yaml', 'objects.tar', 'manifest.tsv',
            'install-docker.sh', 'apply-docker-release.sh', 'nginx.conf.example')
        Write-Host "Installer package: $PackagePath"
        return
    }

    $cached = ssh -p 22 $target "if test -d /srv/beatpeck/objects; then ls -1 /srv/beatpeck/objects; fi"
    if ($LASTEXITCODE -ne 0) { throw 'Could not read remote object inventory.' }
    $known = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($hash in $cached) { $null = $known.Add($hash) }
    $missing = @(Get-ChildItem -LiteralPath $objects -Name | Where-Object { !$known.Contains($_) })
    $files = @($manifest, $compose)
    if ($missing.Count) {
        [IO.File]::WriteAllText($list, ($missing -join "`n") + "`n")
        Invoke-Checked tar @('-cf', $archive, '-C', $objects, '-T', $list)
        $files += $archive
    }
    Write-Host "Uploading $($missing.Count) new or changed objects."
    if ($FullImage) {
        $files += @((Join-Path $PSScriptRoot 'Dockerfile'), (Join-Path $PSScriptRoot '.dockerignore'))
    }
    Invoke-Checked ssh @('-p', '22', $target, "umask 077; mkdir -- '$remote'")
    $remoteCreated = $true
    Invoke-Checked scp (@('-P', '22') + $files + @("${target}:$remote/"))

    $deploy = [IO.File]::ReadAllText($applyRelease) -replace "`r`n", "`n"
    $deploy | ssh -p 22 $target "mkdir -p /srv/beatpeck && bash -s -- '$remote' '$image' '$Platform' '$deploymentId'"
    if ($LASTEXITCODE -ne 0) {
        throw "Remote deployment failed. Check docker compose logs in /srv/beatpeck."
    }
    Write-Host 'Container healthy. Local endpoint on server: http://127.0.0.1:18083/healthz'
}
finally {
    Remove-Item -LiteralPath $work.FullName -Recurse -Force -ErrorAction SilentlyContinue
    if ($remoteCreated) {
        & ssh -p 22 $target "rm -rf -- '$remote'"
        if ($LASTEXITCODE -ne 0) { Write-Warning "Remote staging may remain at $remote" }
    }
}
