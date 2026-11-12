param([string]$OutputRoot = '', [switch]$CoversOnly)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
if (!$OutputRoot) { $OutputRoot = Join-Path $repoRoot 'docs/promo' }
$frameRoot = Join-Path $OutputRoot 'assets/frames'
[IO.Directory]::CreateDirectory($frameRoot) | Out-Null

function Color([string]$hex) { [Drawing.ColorTranslator]::FromHtml($hex) }
function Fill($g, [string]$hex, [float]$x, [float]$y, [float]$w, [float]$h) {
    $brush = [Drawing.SolidBrush]::new((Color $hex))
    $g.FillRectangle($brush, $x, $y, $w, $h)
    $brush.Dispose()
}
function Label($g, [string]$text, [float]$size, [string]$hex, [float]$x, [float]$y, [float]$w, [float]$h, [bool]$bold = $false) {
    $style = if ($bold) { [Drawing.FontStyle]::Bold } else { [Drawing.FontStyle]::Regular }
    $font = [Drawing.Font]::new('Microsoft YaHei UI', $size, $style, [Drawing.GraphicsUnit]::Pixel)
    $brush = [Drawing.SolidBrush]::new((Color $hex))
    $format = [Drawing.StringFormat]::new()
    $format.Trimming = [Drawing.StringTrimming]::EllipsisCharacter
    $format.FormatFlags = [Drawing.StringFormatFlags]::LineLimit
    $g.DrawString($text, $font, $brush, [Drawing.RectangleF]::new($x,$y,$w,$h), $format)
    $format.Dispose(); $brush.Dispose(); $font.Dispose()
}
function BeatArt($g, [float]$x, [float]$y, [float]$w, [float]$h, [string]$kind) {
    Fill $g '#142A42' $x $y $w $h
    $pen = [Drawing.Pen]::new((Color '#2D4B62'), 2)
    $mid = $y + $h * .48
    $g.DrawLine($pen, $x + 35, $mid, $x + $w - 35, $mid)
    for ($i=0; $i -lt 8; $i++) {
        $px = $x + 55 + $i * ($w-110)/7
        $g.DrawLine($pen,$px,$y+35,$px,$y+$h-60)
        $offset = if ($kind -eq 'caught' -and $i%2) { -25 } else { 0 }
        $col = if ($offset) { '#FF7C91' } else { '#5DE5D0' }
        $wavePen = [Drawing.Pen]::new((Color $col), 4)
        for ($n=-16; $n -le 24; $n++) {
            $amp = [Math]::Exp(-[Math]::Abs($n)/9) * ($h*.3)
            $v = [Math]::Sin($n*1.1)*$amp
            $g.DrawLine($wavePen,($px+$n+$offset),$mid,($px+$n+$offset),($mid+$v))
        }
        $wavePen.Dispose()
    }
    $pen.Dispose()
    Label $g '拍点 / 击弦时机示意' 22 '#87A4BB' ($x+30) ($y+$h-46) ($w-60) 36
}
function Screenshot($g, [string]$path, [float]$x, [float]$y, [float]$w, [float]$h, [bool]$crop) {
    if (!(Test-Path -LiteralPath $path)) { throw "Screenshot missing: $path" }
    $pic = [Drawing.Image]::FromFile($path)
    Fill $g '#EAF0FA' $x $y $w $h
    if ($crop) {
        # Center workspace, excluding the library pane and device footer.
        $source = [Drawing.RectangleF]::new(350,105,1535,910)
        $g.DrawImage($pic, [Drawing.RectangleF]::new($x,$y,$w,$h), $source, [Drawing.GraphicsUnit]::Pixel)
    } else {
        $scale = [Math]::Min($w/$pic.Width,$h/$pic.Height)
        $dw = [float]($pic.Width*$scale); $dh = [float]($pic.Height*$scale)
        $g.DrawImage($pic, [Drawing.RectangleF]::new($x+($w-$dw)/2,$y+($h-$dh)/2,$dw,$dh))
    }
    $pic.Dispose()
}

$mappingPath = Join-Path $OutputRoot 'assets/ui-map.json'
if (!(Test-Path $mappingPath)) { throw 'Create assets/ui-map.json before rendering.' }
$mapping = Get-Content -LiteralPath $mappingPath -Raw -Encoding UTF8 | ConvertFrom-Json
$editions = if ($CoversOnly) { @() } else { @('promo-45s','feature-demo-150s') }
foreach ($edition in $editions) {
    $vertical = $edition -eq 'promo-45s'
    $width = if ($vertical) {1080} else {1920}
    $height = if ($vertical) {1920} else {1080}
    $scenes = @(Get-Content -LiteralPath (Join-Path $OutputRoot "$edition-timeline.json") -Raw -Encoding UTF8 | ConvertFrom-Json)
    $i = 0
    foreach ($scene in $scenes) {
        $bmp = [Drawing.Bitmap]::new($width,$height)
        $g = [Drawing.Graphics]::FromImage($bmp)
        $g.SmoothingMode = [Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $g.InterpolationMode = [Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $g.TextRenderingHint = [Drawing.Text.TextRenderingHint]::AntiAliasGridFit
        $g.Clear((Color '#0A1728'))
        Fill $g '#5DE5D0' 0 0 $width 10
        if ($vertical) {
            Label $g 'RHYTHM / COP' 32 '#5DE5D0' 88 98 700 60 $true
            Label $g '吉他节奏训练  /  WINDOWS' 23 '#87A4BB' 88 162 840 50
            Label $g $scene.title 76 '#F1F5FA' 82 295 910 290 $true
            if ($scene.ui) {
                $file = Join-Path $OutputRoot ('assets/ui/' + $mapping.($scene.ui))
                Screenshot $g $file 80 660 920 545 ($scene.ui -in @('analysis','practice'))
                Label $g '当前应用界面 · 测试环境生成' 24 '#87A4BB' 85 1228 900 45
            } else {
                BeatArt $g 80 660 920 480 $scene.kind
                if ($scene.kind -eq 'caught') {
                    Label $g '「这一拍，你抢跑了。」' 38 '#FF7C91' 100 1170 900 75 $true
                } elseif ($scene.kind -eq 'timing') {
                    Label $g '偏早      准时      偏晚' 39 '#5DE5D0' 120 1180 850 80 $true
                } elseif ($scene.kind -eq 'end') {
                    Label $g '你更容易抢拍，还是拖拍？' 36 '#5DE5D0' 100 1180 900 90 $true
                }
            }
            Label $g $scene.detail 42 '#CEDCE8' 84 1340 910 230
            Fill $g '#20364E' 88 1635 904 4
            Fill $g '#5DE5D0' 88 1635 (904*($i+1)/$scenes.Count) 4
            Label $g ('{0:00} / {1:00}' -f ($i+1),$scenes.Count) 24 '#87A4BB' 88 1665 240 50
            Label $g '分镜预览 · 合成音频与演示数据' 23 '#87A4BB' 88 1730 900 50
            Label $g '评分针对击弦时机，不判断音高' 23 '#87A4BB' 88 1776 900 50
        } else {
            Label $g 'RHYTHM / COP' 26 '#5DE5D0' 80 45 650 50 $true
            Label $g '功能演示分镜预览 · 合成数据' 25 '#87A4BB' 1310 45 550 50
            Label $g $scene.title 59 '#F1F5FA' 75 118 1770 115 $true
            if ($scene.ui) {
                $file = Join-Path $OutputRoot ('assets/ui/' + $mapping.($scene.ui))
                Screenshot $g $file 590 280 1250 703 $false
            } else {
                BeatArt $g 590 300 1250 630 $scene.kind
            }
            Label $g ('{0:00}' -f ($i+1)) 112 '#5DE5D0' 80 286 450 155 $true
            $detail = $scene.detail.Replace(' → ',"`n→ ")
            Label $g $detail 35 '#CEDCE8' 82 480 458 420
            Fill $g '#20364E' 80 1025 1760 4
            Fill $g '#5DE5D0' 80 1025 (1760*($i+1)/$scenes.Count) 4
            Label $g '当前界面截图 / 非连续操作录屏' 21 '#87A4BB' 80 958 490 48
        }
        $name = '{0}-{1:00}.png' -f $edition,$i
        $bmp.Save((Join-Path $frameRoot $name),[Drawing.Imaging.ImageFormat]::Png)
        $g.Dispose(); $bmp.Dispose()
        $i++
    }
}
# Covers reuse the established visual language and work at thumbnail size.
foreach ($vertical in @($true,$false)) {
    $w = if ($vertical) {1080} else {1920}; $h = if ($vertical) {1440} else {1080}
    $bmp = [Drawing.Bitmap]::new($w,$h); $g = [Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.TextRenderingHint = [Drawing.Text.TextRenderingHint]::AntiAliasGridFit
    $g.Clear((Color '#0A1728'))
    Fill $g '#5DE5D0' 0 0 $w 12
    Label $g 'RHYTHM / COP' 34 '#5DE5D0' 80 80 ($w-160) 80 $true
    if ($vertical) {
        Label $g "我以为`n自己很稳" 115 '#F1F5FA' 72 260 950 400 $true
        Label $g '直到它来查拍。' 65 '#FF7C91' 80 710 940 110 $true
        BeatArt $g 80 930 920 280 'caught'
        Label $g '吉他节奏训练工具 / Windows' 30 '#87A4BB' 80 1290 940 80
        $file = 'cover-vertical.png'
    } else {
        Label $g "我以为自己很稳" 118 '#F1F5FA' 72 250 1780 200 $true
        Label $g '直到节奏警察来查拍。' 77 '#FF7C91' 80 490 1750 130 $true
        BeatArt $g 80 720 1760 210 'caught'
        Label $g '吉他节奏训练工具 / Windows / 功能演示' 29 '#87A4BB' 80 970 1760 70
        $file = 'cover-landscape.png'
    }
    $bmp.Save((Join-Path $OutputRoot $file),[Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
}
Write-Output "Rendered video frames and covers to $OutputRoot"
