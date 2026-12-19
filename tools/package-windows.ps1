#Requires -Version 7.0
param(
    [ValidateSet('x64', 'arm64')]
    [string]$Architecture = 'x64',
    [string]$VcRedistDirectory,
    [string]$OutputDirectory,
    [string]$FfmpegDirectory,
    [string]$SigningKeyPath = (Join-Path $env:LOCALAPPDATA 'BeatPeckPublisher\windows.key')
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
$version = (Get-Item (Join-Path $release 'BeatPeck.exe')).VersionInfo.FileVersion.Split('+')[0]
if ($version -notmatch '^\d+\.\d+\.\d+$') { throw 'Invalid BeatPeck executable version.' }
$key = [Security.Cryptography.RSA]::Create(3072)
$scope = [Security.Cryptography.DataProtectionScope]::CurrentUser
$SigningKeyPath = [IO.Path]::GetFullPath($SigningKeyPath)
if (Test-Path -LiteralPath $SigningKeyPath) {
    $protected = [IO.File]::ReadAllBytes($SigningKeyPath)
    $private = [Security.Cryptography.ProtectedData]::Unprotect($protected, $null, $scope)
    $key.FromXmlString([Text.Encoding]::UTF8.GetString($private))
} else {
    $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($SigningKeyPath))
    $private = [Text.Encoding]::UTF8.GetBytes($key.ToXmlString($true))
    $protected = [Security.Cryptography.ProtectedData]::Protect($private, $null, $scope)
    $stream = [IO.File]::Open($SigningKeyPath, [IO.FileMode]::CreateNew)
    try { $stream.Write($protected) } finally { $stream.Dispose() }
    Write-Host "New publisher key protected for this Windows account: $SigningKeyPath"
}
if ($key.KeySize -ne 3072) { throw 'Expected an RSA-3072 publisher key.' }
$work = [IO.Directory]::CreateTempSubdirectory('BeatPeckPublisher-').FullName
$publicKey = Join-Path $work 'publisher.xml'
$updater = Join-Path $work 'Updater.exe'
$temporaryZip = Join-Path $output.FullName ('.' + [guid]::NewGuid().ToString('N') + '.zip')
try {
    [IO.File]::WriteAllText($publicKey, $key.ToXmlString($false))
    $compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
    $source = Join-Path $repoRoot 'windows\updater\Updater.cs'
    & $compiler /nologo /target:winexe /platform:anycpu /optimize+ /codepage:65001 /reference:System.IO.Compression.dll "/resource:$publicKey,publisher.xml" "/out:$updater" $source
    if ($LASTEXITCODE -ne 0) { throw 'Could not compile Updater.exe.' }
    $files = [Collections.Generic.List[string]]::new()
    function Add-PackageFile([string]$Path, [string]$Name) {
        $files.Add($Name)
        $null = [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $Path, "BeatPeck/$Name")
    }
    $archive = [IO.Compression.ZipFile]::Open($temporaryZip, [IO.Compression.ZipArchiveMode]::Create)
    try {
        Add-PackageFile $updater 'Updater.exe'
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
            Add-PackageFile $file.FullName $relativePath
        }
        foreach ($file in $crtFiles) {
            Add-PackageFile $file.FullName $file.Name
        }
        if ($FfmpegDirectory) {
            foreach ($file in (Get-ChildItem -LiteralPath $FfmpegDirectory -Recurse -File)) {
                $relativePath = [IO.Path]::GetRelativePath($FfmpegDirectory, $file.FullName).Replace('\', '/')
                Add-PackageFile $file.FullName "data/ffmpeg/$relativePath"
            }
        }
        $files.Add('beatpeck.files')
        $writer = [IO.StreamWriter]::new($archive.CreateEntry('BeatPeck/beatpeck.files').Open())
        try { foreach ($name in $files) { $writer.WriteLine($name) } } finally { $writer.Dispose() }
    } finally {
        $archive.Dispose()
    }
    # The ZIP comment holds a signed identity followed by the fixed-length signature.
    $stream = [IO.File]::Open($temporaryZip, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite)
    try {
        $prefix = [Text.Encoding]::ASCII.GetBytes("BeatPeck/1 windows-$Architecture $version ")
        $stream.Position = $stream.Length - 2
        $stream.Write([BitConverter]::GetBytes([uint16]($prefix.Length + 512)))
        $stream.Write($prefix)
        $stream.Position = 0
        $signature = $key.SignData($stream, [Security.Cryptography.HashAlgorithmName]::SHA256,
            [Security.Cryptography.RSASignaturePadding]::Pkcs1)
        $stream.Write([Text.Encoding]::ASCII.GetBytes([Convert]::ToBase64String($signature)))
        if ($stream.Length -gt 512MB) { throw 'Package exceeds the server limit of 512 MiB.' }
    } finally { $stream.Dispose() }
    Move-Item -LiteralPath $temporaryZip -Destination $zip -Force
    Write-Host "Windows $Architecture $version signed ZIP: $zip"
} finally {
    $key.Dispose()
    foreach ($file in @($updater, $publicKey)) {
        if (Test-Path -LiteralPath $file) { Remove-Item -LiteralPath $file -Force }
    }
    [IO.Directory]::Delete($work)
    if (Test-Path -LiteralPath $temporaryZip) { Remove-Item -LiteralPath $temporaryZip -Force }
}
