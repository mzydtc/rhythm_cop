# Package the approved PNG into platform icon sizes without changing its design.
# Run from the repository: powershell -File tools/branding/generate-icons.ps1
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$sourcePath = Join-Path $repoRoot 'assets\branding\beatpeck.png'
$sourceImage = [Drawing.Image]::FromFile($sourcePath)

function ConvertTo-IconPng([int]$size) {
    $bitmap = [Drawing.Bitmap]::new($size, $size)
    $graphics = [Drawing.Graphics]::FromImage($bitmap)
    $stream = [IO.MemoryStream]::new()
    try {
        $graphics.InterpolationMode = [Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $graphics.PixelOffsetMode = [Drawing.Drawing2D.PixelOffsetMode]::HighQuality
        $graphics.DrawImage($sourceImage, [Drawing.Rectangle]::new(0, 0, $size, $size))
        $bitmap.Save($stream, [Drawing.Imaging.ImageFormat]::Png)
        return ,$stream.ToArray()
    } finally {
        $stream.Dispose()
        $graphics.Dispose()
        $bitmap.Dispose()
    }
}

try {
    $macIcons = Join-Path $repoRoot 'macos\Runner\Assets.xcassets\AppIcon.appiconset'
    foreach ($size in @(16, 32, 64, 128, 256, 512, 1024)) {
        [IO.File]::WriteAllBytes((Join-Path $macIcons "app_icon_$size.png"), (ConvertTo-IconPng $size))
    }

    $frames = @(foreach ($size in @(16, 20, 24, 32, 40, 48, 64, 128, 256)) {
        @{ Size = $size; Bytes = (ConvertTo-IconPng $size) }
    })
    $icoPath = Join-Path $repoRoot 'windows\runner\resources\app_icon.ico'
    $outputStream = [IO.File]::Create($icoPath)
    $writer = [IO.BinaryWriter]::new($outputStream)
    try {
        $writer.Write([uint16]0)
        $writer.Write([uint16]1)
        $writer.Write([uint16]$frames.Count)
        $offset = 6 + 16 * $frames.Count
        foreach ($frame in $frames) {
            $dimension = if ($frame.Size -eq 256) { 0 } else { $frame.Size }
            $writer.Write([byte]$dimension)
            $writer.Write([byte]$dimension)
            $writer.Write([byte]0)
            $writer.Write([byte]0)
            $writer.Write([uint16]1)
            $writer.Write([uint16]32)
            $writer.Write([uint32]$frame.Bytes.Length)
            $writer.Write([uint32]$offset)
            $offset += $frame.Bytes.Length
        }
        foreach ($frame in $frames) { $writer.Write([byte[]]$frame.Bytes) }
    } finally {
        $writer.Dispose()
        $outputStream.Dispose()
    }

    $adminPublic = Join-Path $repoRoot 'server\admin-ui\public'
    [IO.Directory]::CreateDirectory($adminPublic) | Out-Null
    [IO.File]::WriteAllBytes((Join-Path $adminPublic 'beatpeck.png'), (ConvertTo-IconPng 256))
    Write-Output 'Generated Windows ICO, macOS icon set and admin PNG from assets/branding/beatpeck.png.'
} finally {
    $sourceImage.Dispose()
}
