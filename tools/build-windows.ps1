param(
    [Parameter(Position = 0)]
    [string]$ApiBaseUrl = $env:RHYTHM_API_BASE_URL,
    [switch]$WithLocalScorePreview
)

$ErrorActionPreference = 'Stop'

if ($env:OS -ne 'Windows_NT') {
    throw 'Run this script on Windows with Flutter and Visual Studio C++ desktop tools installed.'
}

$flutter = (Get-Command flutter.bat -CommandType Application).Source
$rustup = (Get-Command rustup.exe -CommandType Application).Source
$null = Get-Command cargo.exe -CommandType Application

function Invoke-BuildCommand {
    param([string]$Program, [string[]]$Arguments)

    & $Program @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "$(Split-Path -Leaf $Program) exited with code $LASTEXITCODE."
    }
}

$repoRoot = Split-Path -Parent $PSScriptRoot
Push-Location -LiteralPath $repoRoot
try {
    # Flutter selects the Windows target from its bundled Dart runtime's ABI.
    $dart = Join-Path (Split-Path -Parent $flutter) 'cache\dart-sdk\bin\dart.exe'
    if (-not (Test-Path -LiteralPath $dart -PathType Leaf)) {
        Invoke-BuildCommand $flutter @('--version')
    }
    $dartVersion = Invoke-BuildCommand $dart @('--version')
    if ($dartVersion -notmatch '"windows_(x64|arm64)"') {
        throw "Could not determine the Flutter SDK architecture: $dartVersion"
    }
    $architecture = $Matches[1]
    $rustArchitecture = if ($architecture -eq 'arm64') { 'aarch64' } else { 'x86_64' }
    Invoke-BuildCommand $rustup @('target', 'add', "$rustArchitecture-pc-windows-msvc")

    if ($WithLocalScorePreview) {
        $npm = (Get-Command npm.cmd -CommandType Application).Source
        Invoke-BuildCommand $npm @('ci', '--prefix', 'tools/score_import')
    }

    $buildId = [guid]::NewGuid().ToString('N')
    $symbols = Join-Path $repoRoot "build\symbols\windows-$architecture\$buildId"
    $null = New-Item -ItemType Directory -Path $symbols -Force
    $buildArguments = @('build', 'windows', '--release', '--obfuscate', "--split-debug-info=$symbols")
    if (-not $WithLocalScorePreview) {
        $buildArguments += '--dart-define=BEATPECK_CLOUD_SCORE_RENDER=true'
    }
    if ($ApiBaseUrl) {
        $buildArguments += "--dart-define=RHYTHM_API_BASE_URL=$ApiBaseUrl"
    }
    Invoke-BuildCommand $flutter $buildArguments

    $output = Join-Path $repoRoot "build\windows\$architecture\runner\Release"
    foreach ($file in @('BeatPeck.exe', 'audio_core.dll')) {
        if (-not (Test-Path -LiteralPath (Join-Path $output $file) -PathType Leaf)) {
            throw "Build output is missing $file in $output."
        }
    }
    Write-Host "Windows $architecture Release: $output"
    Write-Host "Private Dart symbols: $symbols"
} finally {
    Pop-Location
}
