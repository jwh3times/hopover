# Pester 6 tests for the Hopover mark: ui\favicon.svg is its one source, the page carries it inline
# as its favicon (its Content-Security-Policy allows only data: images) and in its header, and
# ui\icons\Render-Icons.ps1 renders the PNG set and favicon.ico from it.

BeforeAll {
    $root = Split-Path -Parent $PSScriptRoot
    $icons = Join-Path $root 'ui\icons'
    $source = Get-Content -LiteralPath (Join-Path $root 'ui\favicon.svg') -Raw

    # A PNG's width and height, from its IHDR chunk (big-endian, after the 8-byte signature).
    function Get-PngSize([byte[]]$Bytes) {
        $be = { param($o) ([int]$Bytes[$o] -shl 24) -bor ([int]$Bytes[$o + 1] -shl 16) -bor ([int]$Bytes[$o + 2] -shl 8) -bor [int]$Bytes[$o + 3] }
        @((& $be 16), (& $be 20))
    }
    $pngSignature = [byte[]](0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A)
}

Describe 'The page''s favicon' {
    It 'is ui\favicon.svg, inline as a data: URI' {
        $page = Get-Content -LiteralPath (Join-Path $root 'ui\index.html') -Raw
        $inline = (($source -replace '>\s+<', '><').Trim()).Replace('#', '%23')
        $page.Contains("<link rel=`"icon`" type=`"image/svg+xml`" href=`"data:image/svg+xml,$inline`">") | Should -BeTrue -Because 'the page carries the source as it is, one line, # escaped'
    }

    It 'is the mark the header shows, tile corner and hare' {
        $page = Get-Content -LiteralPath (Join-Path $root 'ui\index.html') -Raw
        $page -match '<svg class="logo"[^>]*><rect [^>]*rx="([^"]+)"/><path [^>]*\bd="([^"]+)"/></svg>' | Should -BeTrue -Because 'the header carries the mark as an inline svg.logo'
        $corner, $hare = $Matches[1], $Matches[2]
        $source -match "<rect class='t'[^>]*rx='([^']+)'" | Should -BeTrue
        $corner | Should -Be $Matches[1]
        $source -match "<path class='f'[^>]*\bd='([^']+)'" | Should -BeTrue
        $hare | Should -Be $Matches[1]
    }

    It 'has a source that needs no escaping but #' {
        $source | Should -Not -Match '["%]' -Because 'a double quote would end the href, and a % would start an escape'
        $source | Should -Match 'prefers-color-scheme:dark' -Because 'the mark switches with the theme'
    }
}

Describe 'The icon set' {
    It 'has <name> at <size> px' -ForEach @(
        @{ name = 'favicon-16.png'; size = 16 }
        @{ name = 'favicon-32.png'; size = 32 }
        @{ name = 'favicon-48.png'; size = 48 }
        @{ name = 'apple-touch-icon.png'; size = 180 }
        @{ name = 'icon-192.png'; size = 192 }
        @{ name = 'icon-512.png'; size = 512 }
        @{ name = 'icon-maskable-512.png'; size = 512 }
    ) {
        $bytes = [IO.File]::ReadAllBytes((Join-Path $icons $name))
        (Compare-Object $pngSignature $bytes[0..7] -SyncWindow 0) | Should -BeNullOrEmpty -Because "$name is a PNG"
        (Get-PngSize $bytes) | Should -Be @($size, $size)
    }

    It 'packs the 16, 32 and 48 px PNGs into favicon.ico' {
        $ico = [IO.File]::ReadAllBytes((Join-Path $icons 'favicon.ico'))
        [BitConverter]::ToUInt16($ico, 2) | Should -Be 1 -Because 'type 1 is an icon'
        [BitConverter]::ToUInt16($ico, 4) | Should -Be 3
        $i = 0
        foreach ($size in 16, 32, 48) {
            $entry = 6 + 16 * $i
            $ico[$entry] | Should -Be $size
            $ico[$entry + 1] | Should -Be $size
            $length = [BitConverter]::ToUInt32($ico, $entry + 8)
            $offset = [BitConverter]::ToUInt32($ico, $entry + 12)
            $png = [IO.File]::ReadAllBytes((Join-Path $icons "favicon-$size.png"))
            $length | Should -Be $png.Length
            (Compare-Object $png $ico[$offset..($offset + $length - 1)] -SyncWindow 0) | Should -BeNullOrEmpty -Because "favicon.ico holds favicon-$size.png as it is"
            $i++
        }
    }
}
