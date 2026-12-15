# lib\Browsers.ps1: browser bookmarks and extension lists (#29). A Back up takes, for each Chrome,
# Edge and Firefox profile, only its bookmarks and the list of its extensions: a Chromium profile's
# Bookmarks file, and for every profile a bookmarks.html every browser imports and an
# extensions.html linking each extension to its store, made here. Never history, passwords,
# cookies or sign-ins. Dot-source it after lib\Common.ps1.

# The Chromium browsers among them ($BrowserNames in lib\Common.ps1 names them all).
$ChromiumBrowsers = @('chrome', 'edge')

# Where each browser keeps its profiles on Windows: a Chromium browser's user data folder, and
# the Firefox folder holding profiles.ini.
function Get-BrowserRoots {
    @{
        chrome  = Join-Path $env:LOCALAPPDATA 'Google\Chrome\User Data'
        edge    = Join-Path $env:LOCALAPPDATA 'Microsoft\Edge\User Data'
        firefox = Join-Path $env:APPDATA 'Mozilla\Firefox'
    }
}

# Firefox's compressed JSON (a .jsonlz4 file): "mozLz40" and a NUL, the size unpacked (32 bits,
# little-endian), then one LZ4 block. Returns the text.
function Read-MozLz4([string]$Path) {
    $src = [IO.File]::ReadAllBytes($Path)
    if ($src.Length -lt 12 -or [Text.Encoding]::ASCII.GetString($src, 0, 8) -ne "mozLz40`0") { throw "$Path isn't a mozLz4 file." }
    $size = [BitConverter]::ToUInt32($src, 8)
    $out = New-Object byte[] $size
    $ip = 12; $op = 0; $end = $src.Length
    while ($ip -lt $end) {
        $token = $src[$ip]; $ip++
        $lit = $token -shr 4
        if ($lit -eq 15) { do { $b = $src[$ip]; $ip++; $lit += $b } while ($b -eq 255) }
        if ($lit) { [Array]::Copy($src, $ip, $out, $op, $lit); $ip += $lit; $op += $lit }
        if ($ip -ge $end) { break }
        $offset = $src[$ip] + 256 * $src[$ip + 1]; $ip += 2
        $len = $token -band 15
        if ($len -eq 15) { do { $b = $src[$ip]; $ip++; $len += $b } while ($b -eq 255) }
        $len += 4
        $from = $op - $offset
        if ($offset -ge $len) { [Array]::Copy($out, $from, $out, $op, $len); $op += $len }
        # An overlapping match repeats what it has just written: one byte at a time.
        else { for ($k = 0; $k -lt $len; $k++) { $out[$op] = $out[$from + $k]; $op++ } }
    }
    $Utf8.GetString($out, 0, $op)
}

# A bookmark tree both browsers' files turn into: folders (Title, Children, Toolbar) and
# bookmarks (Title, Url, Added in seconds since 1970).
function New-BookmarkFolder([string]$Title, [object[]]$Children, [switch]$Toolbar) {
    [pscustomobject]@{ Title = $Title; Url = $null; Added = $null; Toolbar = [bool]$Toolbar; Children = @($Children) }
}

# A Chromium Bookmarks file's tree: the bar, Other bookmarks and Mobile bookmarks, each with
# anything in it. Its dates count microseconds from 1601.
function Get-ChromiumBookmarks([string]$Path) {
    $roots = (Read-JsonFile $Path).roots
    function ConvertFrom-Node($Node) {
        if ($Node.type -eq 'url') {
            $added = $null
            if ($Node.date_added) { $s = [long]([decimal]$Node.date_added / 1000000) - 11644473600; if ($s -gt 0) { $added = $s } }
            return [pscustomobject]@{ Title = [string]$Node.name; Url = [string]$Node.url; Added = $added; Toolbar = $false; Children = @() }
        }
        New-BookmarkFolder ([string]$Node.name) @(foreach ($c in @($Node.children)) { if ($c) { ConvertFrom-Node $c } })
    }
    $top = foreach ($name in 'bookmark_bar', 'other', 'synced') {
        $r = $roots.$name
        if (-not $r -or -not @($r.children).Count) { continue }
        $folder = ConvertFrom-Node $r
        $folder.Toolbar = ($name -eq 'bookmark_bar')
        $folder
    }
    New-BookmarkFolder 'Bookmarks' @($top)
}

# A Firefox bookmark backup's tree (Read-MozLz4's JSON): the menu, the toolbar, Other bookmarks
# and Mobile bookmarks. Queries Firefox makes itself (place: links) and separators are left out.
# Its dates count microseconds from 1970.
function Get-FirefoxBookmarks([string]$Json) {
    $titles = @{ bookmarksMenuFolder = 'Bookmarks Menu'; toolbarFolder = 'Bookmarks Toolbar'; unfiledBookmarksFolder = 'Other Bookmarks'; mobileFolder = 'Mobile Bookmarks' }
    function ConvertFrom-Node($Node) {
        if ($Node.type -eq 'text/x-moz-place') {
            if ([string]$Node.uri -like 'place:*') { return }
            $added = if ($Node.dateAdded) { [long]([decimal]$Node.dateAdded / 1000000) } else { $null }
            return [pscustomobject]@{ Title = [string]$Node.title; Url = [string]$Node.uri; Added = $added; Toolbar = $false; Children = @() }
        }
        if ($Node.type -ne 'text/x-moz-place-container') { return }
        $title = if ($Node.root -and $titles.ContainsKey([string]$Node.root)) { $titles[[string]$Node.root] } else { [string]$Node.title }
        $folder = New-BookmarkFolder $title @(foreach ($c in @($Node.children)) { if ($c) { ConvertFrom-Node $c } })
        $folder.Toolbar = ($Node.root -eq 'toolbarFolder')
        $folder
    }
    $root = $Json | ConvertFrom-Json
    $top = foreach ($c in @($root.children)) { $f = ConvertFrom-Node $c; if ($f -and @($f.Children).Count) { $f } }
    New-BookmarkFolder 'Bookmarks' @($top)
}

function Get-BookmarkCount($Tree) {
    $n = 0
    foreach ($c in @($Tree.Children)) { if ($c.Url) { $n++ } else { $n += Get-BookmarkCount $c } }
    $n
}

function ConvertTo-HtmlText([string]$Text) { [Net.WebUtility]::HtmlEncode($Text) }

# The Netscape bookmark file Chrome, Edge and Firefox all import (Import bookmarks from an HTML
# file): each top folder a heading, the bar marked as the toolbar.
function ConvertTo-BookmarksHtml($Tree) {
    $sb = New-Object Text.StringBuilder
    [void]$sb.Append("<!DOCTYPE NETSCAPE-Bookmark-file-1>`n<!-- Saved by Hopover from your old PC. Import it in your browser. -->`n")
    [void]$sb.Append("<META HTTP-EQUIV=`"Content-Type`" CONTENT=`"text/html; charset=UTF-8`">`n<TITLE>Bookmarks</TITLE>`n<H1>Bookmarks</H1>`n")
    function Add-Folder($Folder, [string]$Indent) {
        [void]$sb.Append("$Indent<DL><p>`n")
        foreach ($c in @($Folder.Children)) {
            if ($c.Url) {
                $date = if ($c.Added) { " ADD_DATE=`"$($c.Added)`"" } else { '' }
                [void]$sb.Append("$Indent    <DT><A HREF=`"$(ConvertTo-HtmlText $c.Url)`"$date>$(ConvertTo-HtmlText $c.Title)</A>`n")
            } else {
                $bar = if ($c.Toolbar) { ' PERSONAL_TOOLBAR_FOLDER="true"' } else { '' }
                [void]$sb.Append("$Indent    <DT><H3$bar>$(ConvertTo-HtmlText $c.Title)</H3>`n")
                Add-Folder $c "$Indent    "
            }
        }
        [void]$sb.Append("$Indent</DL><p>`n")
    }
    Add-Folder $Tree ''
    $sb.ToString()
}

# A Chromium extension's name: its manifest's, or the one its default language's messages give
# for a __MSG_name__ placeholder.
function Get-ChromiumExtensionName([string]$Dir, $Manifest) {
    $name = [string]$Manifest.name
    if ($name -notmatch '^__MSG_(.+)__$') { return $name }
    $key = $Matches[1]
    $locale = if ($Manifest.default_locale) { [string]$Manifest.default_locale } else { 'en' }
    $messages = Read-JsonFile (Join-Path $Dir "_locales\$locale\messages.json")
    if ($messages) {
        foreach ($p in $messages.PSObject.Properties) { if ($p.Name -eq $key -and $p.Value.message) { return [string]$p.Value.message } }
    }
    $key
}

# The extensions installed in a Chromium profile ({ Name; Link }), from its Extensions folder,
# leaving out those the browser or the PC's maker put there themselves. A link goes to the store
# the extension updates from, none for one installed from a folder.
function Get-ChromiumExtensions([string]$Profile) {
    $settings = @{}
    foreach ($f in 'Secure Preferences', 'Preferences') {
        $prefs = $null
        try { $prefs = Read-JsonFile (Join-Path $Profile $f) } catch { }
        if (-not $prefs -or -not $prefs.extensions -or -not $prefs.extensions.settings) { continue }
        foreach ($p in $prefs.extensions.settings.PSObject.Properties) { $settings[$p.Name] = $p.Value }
    }
    $list = foreach ($ext in @(Get-ChildItem -LiteralPath (Join-Path $Profile 'Extensions') -Directory -ErrorAction SilentlyContinue)) {
        $s = $settings[$ext.Name]
        if ($s -and ($s.was_installed_by_default -or $s.was_installed_by_oem -or $s.location -in 5, 10)) { continue }
        $dir = @(Get-ChildItem -LiteralPath $ext.FullName -Directory | Sort-Object { [regex]::Replace($_.Name, '\d+', { $args[0].Value.PadLeft(10, '0') }) })[-1]
        if (-not $dir) { continue }
        $manifest = $null
        try { $manifest = Read-JsonFile (Join-Path $dir.FullName 'manifest.json') } catch { }
        if (-not $manifest) { continue }
        $update = [string]$manifest.update_url
        $link = if ($update -match 'edge\.microsoft\.com') { "https://microsoftedge.microsoft.com/addons/detail/$($ext.Name)" }
        elseif ($update -match '\.google\.com') { "https://chromewebstore.google.com/detail/$($ext.Name)" }
        else { $null }
        [pscustomobject]@{ Name = (Get-ChromiumExtensionName $dir.FullName $manifest); Link = $link }
    }
    @($list | Sort-Object Name)
}

# The add-ons (extensions and themes) a Firefox profile's user installed, from extensions.json,
# each linked to its page on addons.mozilla.org, which finds one by its id.
function Get-FirefoxExtensions([string]$Profile) {
    $json = $null
    try { $json = Read-JsonFile (Join-Path $Profile 'extensions.json') } catch { }
    if (-not $json) { return @() }
    $list = foreach ($a in @($json.addons)) {
        if (-not $a -or $a.location -ne 'app-profile' -or $a.type -notin 'extension', 'theme') { continue }
        $name = if ($a.defaultLocale -and $a.defaultLocale.name) { [string]$a.defaultLocale.name } else { [string]$a.id }
        [pscustomobject]@{ Name = $name; Link = "https://addons.mozilla.org/firefox/addon/$([Uri]::EscapeDataString([string]$a.id))/" }
    }
    @($list | Sort-Object Name)
}

# A page listing a profile's extensions, each linked to where it can be installed again.
function ConvertTo-ExtensionsHtml([string]$Title, [object[]]$Extensions) {
    $sb = New-Object Text.StringBuilder
    [void]$sb.Append("<!DOCTYPE html>`n<html><head><meta charset=`"utf-8`"><title>$(ConvertTo-HtmlText $Title)</title></head><body>`n")
    [void]$sb.Append("<h1>$(ConvertTo-HtmlText $Title)</h1>`n<p>Saved by Hopover from your old PC. Open each link to install the extension again.</p>`n<ul>`n")
    foreach ($e in $Extensions) {
        $text = ConvertTo-HtmlText $e.Name
        if ($e.Link) { [void]$sb.Append("<li><a href=`"$(ConvertTo-HtmlText $e.Link)`">$text</a></li>`n") }
        else { [void]$sb.Append("<li>$text (not from a store: install it again the way you did before)</li>`n") }
    }
    [void]$sb.Append("</ul>`n</body></html>`n")
    $sb.ToString()
}

# Every Chrome, Edge and Firefox profile under $Roots (Get-BrowserRoots by default):
# { Key ('chrome/Default'); Browser; Profile (its folder, or Firefox's profile name); Name (the
# name the browser shows); Path; Folder (its folder in a Back up's browsers archive) }.
function Get-BrowserProfiles($Roots = (Get-BrowserRoots)) {
    foreach ($browser in $ChromiumBrowsers) {
        $userData = [string]$Roots[$browser]
        if (-not $userData -or -not (Test-Path -LiteralPath $userData -PathType Container)) { continue }
        $names = @{}
        $state = $null
        try { $state = Read-JsonFile (Join-Path $userData 'Local State') } catch { }
        if ($state -and $state.profile -and $state.profile.info_cache) { foreach ($p in $state.profile.info_cache.PSObject.Properties) { $names[$p.Name] = [string]$p.Value.name } }
        $dirs = @(Get-ChildItem -LiteralPath $userData -Directory | Where-Object { $_.Name -eq 'Default' -or $_.Name -match '^Profile \d+$' } | Sort-Object { if ($_.Name -eq 'Default') { '' } else { $_.Name } })
        foreach ($d in $dirs) {
            $name = if ($names[$d.Name]) { $names[$d.Name] } else { $d.Name }
            [pscustomobject]@{ Key = "$browser/$($d.Name)"; Browser = $browser; Profile = $d.Name; Name = $name; Path = $d.FullName; Folder = "$browser-$($d.Name)" }
        }
    }
    $firefox = [string]$Roots['firefox']
    $ini = if ($firefox) { Join-Path $firefox 'profiles.ini' } else { $null }
    if ($ini -and (Test-Path -LiteralPath $ini -PathType Leaf)) {
        $section = $null
        $found = @()
        foreach ($line in [IO.File]::ReadAllLines($ini, $Utf8)) {
            if ($line -match '^\[(Profile\d+)\]') { $section = @{}; $found += $section; continue }
            if ($line -match '^\[') { $section = $null; continue }
            if ($null -ne $section -and $line -match '^([^=]+)=(.*)$') { $section[$Matches[1].Trim()] = $Matches[2].Trim() }
        }
        foreach ($s in $found) {
            if (-not $s.Name -or -not $s.Path) { continue }
            $path = if ($s.IsRelative -eq '1') { Join-Path $firefox $s.Path.Replace('/', '\') } else { $s.Path }
            if (-not (Test-Path -LiteralPath $path -PathType Container)) { continue }
            $safe = $s.Name -replace '[\\/:*?"<>|]', '_'
            [pscustomobject]@{ Key = "firefox/$($s.Name)"; Browser = 'firefox'; Profile = $s.Name; Name = $s.Name; Path = $path; Folder = "firefox-$safe" }
        }
    }
}

# What a Back up takes from one profile, written into $Into (its Folder in the archive) unless
# -ListOnly: Chromium's Bookmarks file, and bookmarks.html and extensions.html. Returns the
# counts, Firefox's backup date (AsOf), the files written and their size.
function Export-BrowserProfile($Profile, [string]$Into, [switch]$ListOnly) {
    $tree = $null; $asOf = $null; $raw = $null
    if ($Profile.Browser -eq 'firefox') {
        $newest = @(Get-ChildItem -LiteralPath (Join-Path $Profile.Path 'bookmarkbackups') -File -Filter '*.jsonlz4' -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -match '^bookmarks-(\d{4}-\d{2}-\d{2})' } | Sort-Object { ($_.Name -replace '^bookmarks-(\d{4}-\d{2}-\d{2}).*', '$1') }, Name)
        if ($newest.Count) {
            $file = $newest[-1]
            $asOf = $file.Name -replace '^bookmarks-(\d{4}-\d{2}-\d{2}).*', '$1'
            $tree = Get-FirefoxBookmarks (Read-MozLz4 $file.FullName)
        }
    } else {
        $raw = Join-Path $Profile.Path 'Bookmarks'
        if (Test-Path -LiteralPath $raw -PathType Leaf) { $tree = Get-ChromiumBookmarks $raw } else { $raw = $null }
    }
    $extensions = @(if ($Profile.Browser -eq 'firefox') { Get-FirefoxExtensions $Profile.Path } else { Get-ChromiumExtensions $Profile.Path })
    $count = if ($tree) { Get-BookmarkCount $tree } else { 0 }
    $files = @(); $bytes = [long]0
    if ($count -and $raw) { $bytes += (Get-Item -LiteralPath $raw).Length }
    if (-not $ListOnly) {
        New-Item -ItemType Directory -Path $Into -Force | Out-Null
        $title = "$($BrowserNames[$Profile.Browser]): $($Profile.Name)"
        if ($count) {
            if ($raw) { Copy-Item -LiteralPath $raw -Destination (Join-Path $Into 'Bookmarks'); $files += 'Bookmarks' }
            [IO.File]::WriteAllText((Join-Path $Into 'bookmarks.html'), (ConvertTo-BookmarksHtml $tree), $Utf8); $files += 'bookmarks.html'
        }
        if ($extensions.Count) {
            [IO.File]::WriteAllText((Join-Path $Into 'extensions.html'), (ConvertTo-ExtensionsHtml "$title extensions" $extensions), $Utf8); $files += 'extensions.html'
        }
        $bytes = [long](@($files | ForEach-Object { (Get-Item -LiteralPath (Join-Path $Into $_)).Length }) | Measure-Object -Sum).Sum
    }
    [pscustomobject]@{ Bookmarks = [int]$count; Extensions = $extensions.Count; AsOf = $asOf; Files = $files; Bytes = $bytes }
}

# How the browsers look on this PC to a restore: for Chrome and Edge, whether each is installed,
# whether it's running (its bookmarks can't be written while it is), and its user data folder.
function Get-BrowserState {
    $roots = Get-BrowserRoots
    $exe = @{ chrome = 'chrome.exe'; edge = 'msedge.exe' }
    $process = @{ chrome = 'chrome'; edge = 'msedge' }
    $state = @{}
    foreach ($b in $ChromiumBrowsers) {
        $installed = $false
        foreach ($hive in 'HKLM:', 'HKCU:') {
            if (Test-Path -LiteralPath "$hive\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\$($exe[$b])") { $installed = $true }
        }
        $state[$b] = @{ Installed = $installed; Running = [bool](Get-Process -Name $process[$b] -ErrorAction SilentlyContinue); UserData = $roots[$b] }
    }
    $state
}

# Whether a Chromium profile's Bookmarks file holds no bookmark: there is none yet, or its folders
# are empty. A file that can't be read counts as holding some, so it's never replaced.
function Test-BookmarksEmpty([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $true }
    try { return (Get-BookmarkCount (Get-ChromiumBookmarks $Path)) -eq 0 } catch { return $false }
}

# Puts a Back up's browser profiles back ($Profiles, the browsers item's list, from its archive
# $Zip), leaving out those $Skip names. The old PC's main Chrome or Edge profile (Default) goes
# into the new one when that browser ($State, Get-BrowserState's) is installed and closed and its
# profile holds no bookmarks. Every profile's bookmarks.html and extensions.html are saved in
# their own folder under $SaveTo, keeping any file already there. Returns the profiles imported,
# the files written and kept, and the to-do items: the bookmarks to import by hand, the
# extensions to install again, and each browser's sync to turn on.
function Restore-BrowserProfiles([string]$Zip, $Profiles, [string]$SaveTo, $State, [string[]]$Skip = @(), [switch]$DryRun) {
    $wanted = @(@($Profiles) | Where-Object { $_ -and -not $_.LeftOut -and $Skip -notcontains [string]$_.Key })
    $result = [pscustomobject]@{ Imported = @(); Written = 0; Kept = 0; Todos = @() }
    if (-not $wanted.Count) { return $result }
    $work = Join-Path ([IO.Path]::GetTempPath()) "hopover-browsers-$([guid]::NewGuid().ToString('N'))"
    try {
        if (-not $DryRun -and (Test-Path -LiteralPath $Zip -PathType Leaf)) { [void](Expand-FolderZip $Zip $work) }
        $browsers = @()
        foreach ($p in $wanted) {
            $browser = $BrowserNames[[string]$p.Browser]
            if (-not $browser) { continue }
            if ($browsers -notcontains $browser) { $browsers += $browser }
            $imported = $false
            $s = if ($State) { $State[[string]$p.Browser] } else { $null }
            if ($ChromiumBrowsers -contains $p.Browser -and $p.Profile -eq 'Default' -and $p.Bookmarks -and $s -and $s.Installed -and -not $s.Running -and $s.UserData) {
                $into = Join-Path $s.UserData 'Default'
                $file = Join-Path $into 'Bookmarks'
                if (Test-BookmarksEmpty $file) {
                    if ($DryRun) { Write-Host "  would: import $browser's bookmarks ($($p.Name)) into $into" -ForegroundColor DarkCyan }
                    else {
                        Write-Host "  import $browser's bookmarks ($($p.Name)) into $into" -ForegroundColor Gray
                        New-Item -ItemType Directory -Path $into -Force | Out-Null
                        Copy-Item -LiteralPath (Join-Path $work "$($p.Folder)\Bookmarks") -Destination $file -Force
                    }
                    $imported = $true
                    $result.Imported += [string]$p.Key
                }
            }
            # Two profiles a browser shows by the same name get their own folders.
            $same = @($wanted | Where-Object { $_.Browser -eq $p.Browser -and $_.Name -eq $p.Name }).Count -gt 1
            $leaf = "$browser - $($p.Name)" + $(if ($same) { " ($($p.Profile))" } else { '' })
            $dest = Join-Path $SaveTo ($leaf -replace '[\\/:*?"<>|]', '_')
            $files = @($(if ($p.Bookmarks) { 'bookmarks.html' }), $(if ($p.Extensions) { 'extensions.html' }) | Where-Object { $_ })
            foreach ($f in $files) {
                $target = Join-Path $dest $f
                if (Test-Path -LiteralPath $target) { $result.Kept++; continue }
                if ($DryRun) { Write-Host "  would: save $target" -ForegroundColor DarkCyan }
                else {
                    Write-Host "  save $target" -ForegroundColor Gray
                    New-Item -ItemType Directory -Path $dest -Force | Out-Null
                    Copy-Item -LiteralPath (Join-Path $work "$($p.Folder)\$f") -Destination $target
                }
                $result.Written++
            }
            if ($p.Bookmarks -and -not $imported) {
                $path = Join-Path $dest 'bookmarks.html'
                $result.Todos += [pscustomobject]@{ Code = 'todo-browser-bookmarks'; Details = [ordered]@{ browser = $browser; profile = [string]$p.Name; path = $path }
                    Text = "${browser}: import your bookmarks ($($p.Name)) from $path" }
            }
            if ($p.Extensions) {
                $path = Join-Path $dest 'extensions.html'
                $result.Todos += [pscustomobject]@{ Code = 'todo-browser-extensions'; Details = [ordered]@{ browser = $browser; profile = [string]$p.Name; count = [int]$p.Extensions; path = $path }
                    Text = "${browser}: install your $($p.Extensions) extension(s) ($($p.Name)) again, from the links in $path" }
            }
        }
        foreach ($b in $browsers) {
            $result.Todos += [pscustomobject]@{ Code = 'todo-browser-sync'; Details = [ordered]@{ browser = $b }; Text = "${b}: sign in and turn on sync, to bring back your passwords, history and open tabs" }
        }
    } finally {
        Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
    }
    $result
}
