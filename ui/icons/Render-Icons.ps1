<#
.SYNOPSIS
    Render Hopover's PNG icons and favicon.ico from ui\favicon.svg.

.DESCRIPTION
    ui\favicon.svg is the one source of the Hopover mark. The page carries it inline (its
    Content-Security-Policy allows only data: images), and tests\Icons.Tests.ps1 checks that copy
    matches. This script renders the PNG set beside it, in the light theme, with Microsoft Edge
    headless, and packs the 16, 32 and 48 px PNGs into favicon.ico:

        favicon-16.png, favicon-32.png, favicon-48.png, favicon.ico
        apple-touch-icon.png    180 px, full bleed: iOS rounds the corners itself
        icon-192.png, icon-512.png
        icon-maskable-512.png   full bleed, the mark inside the 80% safe zone

    Run it after changing ui\favicon.svg, and commit what it writes. Windows only.

.PARAMETER EdgePath
    msedge.exe, when it isn't in Program Files.
#>
[CmdletBinding(PositionalBinding = $false)]
param(
    [string]$EdgePath
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

$outDir = $PSScriptRoot
$source = Join-Path (Split-Path -Parent $PSScriptRoot) 'favicon.svg'

if (-not $EdgePath) {
    $EdgePath = @(
        (Join-Path ${env:ProgramFiles(x86)} 'Microsoft\Edge\Application\msedge.exe'),
        (Join-Path $env:ProgramFiles 'Microsoft\Edge\Application\msedge.exe')
    ) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
}
if (-not $EdgePath -or -not (Test-Path -LiteralPath $EdgePath)) { throw 'Microsoft Edge was not found; pass -EdgePath.' }

# The same one-line form the page carries inline.
$svg = ((Get-Content -LiteralPath $source -Raw) -replace '>\s+<', '><').Trim()
$tileAnchor = "(<rect class='t'[^>]*/>)"
if ($svg -notmatch $tileAnchor) { throw "ui\favicon.svg has no <rect class='t' .../> tile." }
$tileCorner = "rx='[0-9.]+'"
if ($svg -notmatch $tileCorner) { throw "ui\favicon.svg's tile has no rx='...'." }

function Get-FullBleedSvg([string]$Svg, [double]$Scale) {
    # A square tile, and the mark shrunk about the centre so the platform's mask can't clip it.
    $s = $Scale.ToString([Globalization.CultureInfo]::InvariantCulture)
    $Svg = $Svg -replace $tileCorner, "rx='0'"
    $Svg = $Svg -replace $tileAnchor, "`$1<g transform='translate(16 16) scale($s) translate(-16 -16)'>"
    $Svg -replace '</svg>$', '</g></svg>'
}

$icons = @(
    @{ Name = 'favicon-16.png'; Size = 16; Svg = $svg }
    @{ Name = 'favicon-32.png'; Size = 32; Svg = $svg }
    @{ Name = 'favicon-48.png'; Size = 48; Svg = $svg }
    @{ Name = 'apple-touch-icon.png'; Size = 180; Svg = (Get-FullBleedSvg $svg 0.9) }
    @{ Name = 'icon-192.png'; Size = 192; Svg = $svg }
    @{ Name = 'icon-512.png'; Size = 512; Svg = $svg }
    @{ Name = 'icon-maskable-512.png'; Size = 512; Svg = (Get-FullBleedSvg $svg 0.78) }
)

$work = Join-Path ([IO.Path]::GetTempPath()) "hopover-icons-$PID"
$null = New-Item -ItemType Directory -Force -Path $work
try {
    foreach ($icon in $icons) {
        $page = Join-Path $work 'icon.html'
        $shot = Join-Path $work 'shot.png'
        Remove-Item -LiteralPath $shot -Force -ErrorAction SilentlyContinue
        $uri = 'data:image/svg+xml,' + $icon.Svg.Replace('#', '%23')
        $html = '<!doctype html><html><head><meta charset="utf-8"><style>html,body{margin:0;background:transparent}</style></head>' +
            "<body><img src=`"$uri`" width=`"$($icon.Size)`" height=`"$($icon.Size)`" style=`"display:block`"></body></html>"
        [IO.File]::WriteAllText($page, $html, [Text.UTF8Encoding]::new($false))

        $edgeArgs = @(
            '--headless=new', '--disable-gpu', '--hide-scrollbars', '--no-first-run',
            "--user-data-dir=$(Join-Path $work 'profile')",
            '--force-device-scale-factor=1', '--default-background-color=00000000',
            '--blink-settings=preferredColorScheme=1', '--window-size=600,600',
            "--screenshot=$shot", ([Uri]$page).AbsoluteUri
        )
        $edge = Start-Process -FilePath $EdgePath -ArgumentList $edgeArgs -PassThru -WindowStyle Hidden
        $deadline = (Get-Date).AddSeconds(30)
        while (-not (Test-Path -LiteralPath $shot) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 200 }
        $null = $edge.WaitForExit(10000)
        if (-not (Test-Path -LiteralPath $shot)) { throw "Edge wrote no screenshot for $($icon.Name)." }
        Start-Sleep -Milliseconds 300

        $full = [Drawing.Bitmap]::new($shot)
        try {
            $crop = $full.Clone([Drawing.Rectangle]::new(0, 0, $icon.Size, $icon.Size), [Drawing.Imaging.PixelFormat]::Format32bppArgb)
            try { $crop.Save((Join-Path $outDir $icon.Name), [Drawing.Imaging.ImageFormat]::Png) } finally { $crop.Dispose() }
        } finally { $full.Dispose() }
        Write-Host "Wrote $($icon.Name) ($($icon.Size) px)"
    }
} finally {
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}

# favicon.ico: an icon directory whose images are the 16, 32 and 48 px PNGs as they are.
$layers = @(16, 32, 48 | ForEach-Object { , [IO.File]::ReadAllBytes((Join-Path $outDir "favicon-$_.png")) })
$sizes = @(16, 32, 48)
$stream = [IO.MemoryStream]::new()
$w = [IO.BinaryWriter]::new($stream)
$w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]$layers.Count)
$offset = 6 + 16 * $layers.Count
for ($i = 0; $i -lt $layers.Count; $i++) {
    $w.Write([byte]$sizes[$i]); $w.Write([byte]$sizes[$i]); $w.Write([byte]0); $w.Write([byte]0)
    $w.Write([uint16]1); $w.Write([uint16]32)
    $w.Write([uint32]$layers[$i].Length); $w.Write([uint32]$offset)
    $offset += $layers[$i].Length
}
foreach ($bytes in $layers) { $w.Write($bytes) }
$w.Flush()
[IO.File]::WriteAllBytes((Join-Path $outDir 'favicon.ico'), $stream.ToArray())
$w.Dispose()
Write-Host 'Wrote favicon.ico (16, 32, 48 px)'
