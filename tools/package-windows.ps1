#Requires -Version 7.0
param(
    [ValidateSet('x64', 'arm64')]
    [string]$Architecture = 'x64',
    [string]$VcRedistDirectory,
    [string]$OutputDirectory,
    [string]$FfmpegDirectory
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$release = Join-Path $repoRoot "build\windows\$Architecture\runner\Release"
if (-not $OutputDirectory) { $OutputDirectory = Join-Path $repoRoot 'build\distribution' }

function Get-PeMachine([string]$Path) {
    $reader = [IO.BinaryReader]::new([IO.File]::OpenRead($Path))
    try {
        if ($reader.ReadUInt16() -ne 0x5a4d) { throw "Invalid PE file: $Path" }
        $reader.BaseStream.Position = 0x3c
        $reader.BaseStream.Position = $reader.ReadUInt32()
        if ($reader.ReadUInt32() -ne 0x4550) { throw "Invalid PE header: $Path" }
        $reader.ReadUInt16()
    } finally {
        $reader.Dispose()
    }
}

$machine = if ($Architecture -eq 'arm64') { 0xaa64 } else { 0x8664 }
foreach ($name in @('BeatPeck.exe', 'audio_core.dll', 'flutter_windows.dll')) {
    $path = Join-Path $release $name
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Build the Windows $Architecture Release first. Missing $path." }
    if ((Get-PeMachine $path) -ne $machine) { throw "Unexpected architecture in $path." }
}
foreach ($name in @('data\app.so', 'data\icudtl.dat', 'data\flutter_assets')) {
    if (-not (Test-Path -LiteralPath (Join-Path $release $name))) { throw "Incomplete Flutter bundle. Missing $name." }
}
if ($FfmpegDirectory) {
    $FfmpegDirectory = (Resolve-Path -LiteralPath $FfmpegDirectory).ProviderPath
    $encoder = Join-Path $FfmpegDirectory 'ffmpeg.exe'
    if (-not (Test-Path -LiteralPath $encoder -PathType Leaf) -or (Get-PeMachine $encoder) -ne $machine) {
        throw "Expected a Windows $Architecture ffmpeg.exe in $FfmpegDirectory."
    }
}

if (-not $VcRedistDirectory) {
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    if (-not (Test-Path -LiteralPath $vswhere -PathType Leaf)) {
        throw 'Visual Studio was not found. Pass -VcRedistDirectory with the target Microsoft.VC*.CRT directory.'
    }
    $install = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Redist.14.Latest -property installationPath
    if ($LASTEXITCODE -ne 0 -or -not $install) { throw 'Install the Visual Studio VC++ Redistributable build component or pass -VcRedistDirectory.' }
    $VcRedistDirectory = Get-ChildItem -LiteralPath (Join-Path $install 'VC\Redist\MSVC') -Directory |
        Where-Object { $_.Name -match '^\d+(\.\d+)+$' } |
        Sort-Object { [version]$_.Name } -Descending |
        ForEach-Object { Get-ChildItem -LiteralPath (Join-Path $_.FullName $Architecture) -Directory -Filter 'Microsoft.VC*.CRT' -ErrorAction SilentlyContinue } |
        Select-Object -First 1 -ExpandProperty FullName
    if (-not $VcRedistDirectory) { throw "The $Architecture VC++ CRT directory was not found." }
}

$crtFiles = @(Get-ChildItem -LiteralPath $VcRedistDirectory -File -Filter '*.dll')
$requiredCrt = @('msvcp140.dll', 'vcruntime140.dll')
if ($Architecture -eq 'x64') { $requiredCrt += 'vcruntime140_1.dll' }
foreach ($name in $requiredCrt) {
    $path = Join-Path $VcRedistDirectory $name
    if ($name -notin $crtFiles.Name) { throw "Missing redistributable $path." }
    if ((Get-PeMachine $path) -ne $machine) { throw "Expected the $Architecture redistributable at $path." }
}

$output = New-Item -ItemType Directory -Path $OutputDirectory -Force
if (($output.FullName.TrimEnd('\') + '\').StartsWith($release + '\', [StringComparison]::OrdinalIgnoreCase)) {
    throw 'Choose an output directory outside the Release bundle.'
}
$zip = Join-Path $output.FullName "BeatPeck-Windows-$Architecture.zip"
$temporaryZip = Join-Path $output.FullName ('.' + [guid]::NewGuid().ToString('N') + '.zip')
try {
    $archive = [IO.Compression.ZipFile]::Open($temporaryZip, [IO.Compression.ZipArchiveMode]::Create)
    try {
        $runtimeFiles = Get-ChildItem -LiteralPath $release -File | Where-Object {
            $_.Name -in @('BeatPeck.exe', 'native_assets.json') -or
                ($_.Extension -eq '.dll' -and $_.Name -notin $crtFiles.Name)
        }
        $dataFiles = Get-ChildItem -LiteralPath (Join-Path $release 'data') -Recurse -File | Where-Object {
            $_.Extension -notin @('.pdb', '.symbols') -and
                (-not $FfmpegDirectory -or -not $_.FullName.StartsWith(
                    (Join-Path $release 'data\ffmpeg\'), [StringComparison]::OrdinalIgnoreCase))
        }
        foreach ($file in @($runtimeFiles) + @($dataFiles)) {
            $relativePath = [IO.Path]::GetRelativePath($release, $file.FullName).Replace('\', '/')
            $null = [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $file.FullName, "BeatPeck/$relativePath")
        }
        foreach ($file in $crtFiles) {
            $null = [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $file.FullName, "BeatPeck/$($file.Name)")
        }
        if ($FfmpegDirectory) {
            foreach ($file in (Get-ChildItem -LiteralPath $FfmpegDirectory -Recurse -File)) {
                $relativePath = [IO.Path]::GetRelativePath($FfmpegDirectory, $file.FullName).Replace('\', '/')
                $null = [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $file.FullName, "BeatPeck/data/ffmpeg/$relativePath")
            }
        }
    } finally {
        $archive.Dispose()
    }
    Move-Item -LiteralPath $temporaryZip -Destination $zip -Force
    Write-Host "Windows $Architecture ZIP: $zip"
} finally {
    if (Test-Path -LiteralPath $temporaryZip) { Remove-Item -LiteralPath $temporaryZip -Force }
}
