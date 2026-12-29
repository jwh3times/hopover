# Pester 6 tests for browser bookmarks and extension lists, and printers (#29): captured by a Back
# up (Backup-Extras.ps1 with lib\Browsers.ps1; Export-Settings.ps1's printers.json), listed in
# Customize (lib\Plan.ps1), and put back by the Windows restore (Restore.ps1's browsers and
# printers steps). Every browser folder is a scratch one under TestDrive, handed in through
# -BrowserRoots, and the restore's view of the browsers through -BrowserState, so no test touches
# this PC's browsers. CI runs them in Windows PowerShell 5.1 and PowerShell 7.

BeforeDiscovery {
    # -Skip is read while Pester discovers the tests, before any BeforeAll runs.
    . (Join-Path (Split-Path -Parent $PSScriptRoot) 'lib\Common.ps1')
    $ElevatedAtDiscovery = Test-IsAdmin
}

BeforeAll {
    $root = Split-Path -Parent $PSScriptRoot
    . (Join-Path $root 'lib\Common.ps1')
    . (Join-Path $root 'lib\Plan.ps1')
    . (Join-Path $root 'lib\Browsers.ps1')

    function Write-Text([string]$Path, [string]$Text) {
        New-Item -ItemType Directory -Path (Split-Path -Parent $Path) -Force | Out-Null
        [IO.File]::WriteAllText($Path, $Text, $Utf8)
    }
    function Write-Json([string]$Path, $Value) { Write-Text $Path (ConvertTo-Json -Depth 30 -InputObject $Value) }

    # Firefox's own compressed JSON (mozLz40): its magic, the size unpacked, then one LZ4 block of
    # literals only, which every LZ4 reader reads.
    function ConvertTo-MozLz4([string]$Json) {
        $data = $Utf8.GetBytes($Json)
        $out = New-Object System.Collections.Generic.List[byte]
        $out.AddRange([byte[]][char[]]"mozLz40")
        $out.Add(0)
        $out.AddRange([BitConverter]::GetBytes([uint32]$data.Length))
        if ($data.Length -lt 15) { $out.Add([byte]($data.Length -shl 4)) } else {
            $out.Add(0xF0)
            $rest = $data.Length - 15
            while ($rest -ge 255) { $out.Add(255); $rest -= 255 }
            $out.Add([byte]$rest)
        }
        $out.AddRange($data)
        , $out.ToArray()
    }

    # A Chromium bookmarks file: two on the bar (one in a folder), one in Other bookmarks.
    $script:ChromeBookmarks = [ordered]@{
        checksum = '0123456789abcdef'
        roots    = [ordered]@{
            bookmark_bar = [ordered]@{ type = 'folder'; name = 'Bookmarks bar'; children = @(
                    [ordered]@{ type = 'url'; name = 'Docs & <more>'; url = 'https://example.com/docs?a=1&b=2'; date_added = '13300000000000000' }
                    [ordered]@{ type = 'folder'; name = 'Work'; children = @([ordered]@{ type = 'url'; name = 'Tracker'; url = 'https://example.org/t' }) }) }
            other        = [ordered]@{ type = 'folder'; name = 'Other bookmarks'; children = @([ordered]@{ type = 'url'; name = 'Recipe'; url = 'https://example.net/r' }) }
            synced       = [ordered]@{ type = 'folder'; name = 'Mobile bookmarks'; children = @() }
        }
        version  = 1
    }
    # Firefox's backup: one in the menu, a query Firefox makes itself (left out), and two on the
    # toolbar, one in a folder.
    $script:FirefoxBookmarks = [ordered]@{
        guid = 'root________'; title = ''; type = 'text/x-moz-place-container'; children = @(
            [ordered]@{ guid = 'menu________'; root = 'bookmarksMenuFolder'; title = 'menu'; type = 'text/x-moz-place-container'; children = @(
                    [ordered]@{ type = 'text/x-moz-place'; title = 'Mozilla'; uri = 'https://www.mozilla.org/'; dateAdded = 1700000000000000 }
                    [ordered]@{ type = 'text/x-moz-place-separator' }
                    [ordered]@{ type = 'text/x-moz-place'; title = 'Recent Tags'; uri = 'place:type=6&sort=14&maxResults=10' }) }
            [ordered]@{ guid = 'toolbar_____'; root = 'toolbarFolder'; title = 'toolbar'; type = 'text/x-moz-place-container'; children = @(
                    [ordered]@{ type = 'text/x-moz-place'; title = 'News'; uri = 'https://news.example/' }
                    [ordered]@{ type = 'text/x-moz-place-container'; title = 'Shops'; children = @([ordered]@{ type = 'text/x-moz-place'; title = 'Hardware'; uri = 'https://shop.example/' }) }) }
            [ordered]@{ guid = 'unfiled_____'; root = 'unfiledBookmarksFolder'; title = 'unfiled'; type = 'text/x-moz-place-container'; children = @() })
    }

    # A Chromium browser's user data folder with a profile: its name in Local State, its bookmarks,
    # and its extensions. Each extension is @{ Id; Name; Store ('chrome', 'edge' or ''); Locale
    # (a name looked up in _locales); Default (installed by the browser itself) }. The profile also
    # holds what a Back up must never take.
    function New-ChromiumProfile([string]$UserData, [string]$Dir, [string]$Name, $Bookmarks = $script:ChromeBookmarks, [object[]]$Extensions = @()) {
        $state = Join-Path $UserData 'Local State'
        $local = if (Test-Path -LiteralPath $state) { Read-JsonFile $state } else { [pscustomobject]@{ profile = [pscustomobject]@{ info_cache = [pscustomobject]@{} } } }
        $local.profile.info_cache | Add-Member -NotePropertyName $Dir -NotePropertyValue ([pscustomobject]@{ name = $Name }) -Force
        Write-Json $state $local
        $profileDir = Join-Path $UserData $Dir
        if ($Bookmarks) { Write-Json (Join-Path $profileDir 'Bookmarks') $Bookmarks }
        foreach ($f in 'Cookies', 'Login Data', 'History', 'Web Data') { Write-Text (Join-Path $profileDir $f) 'never in a Backup' }
        $settings = [ordered]@{}
        foreach ($e in $Extensions) {
            $manifest = [ordered]@{ manifest_version = 3; version = '1.2.3'; name = $e.Name }
            if ($e.Store -eq 'chrome') { $manifest.update_url = 'https://clients2.google.com/service/update2/crx' }
            if ($e.Store -eq 'edge') { $manifest.update_url = 'https://edge.microsoft.com/extensionwebstorebase/v1/crx' }
            $dir = Join-Path $profileDir "Extensions\$($e.Id)\1.2.3_0"
            if ($e.Locale) {
                $manifest.name = '__MSG_appName__'
                $manifest.default_locale = 'en'
                Write-Json (Join-Path $dir '_locales\en\messages.json') @{ appName = @{ message = $e.Locale } }
            }
            Write-Json (Join-Path $dir 'manifest.json') $manifest
            $settings[$e.Id] = [ordered]@{ location = 1; from_webstore = ($e.Store -eq 'chrome'); was_installed_by_default = [bool]$e.Default }
        }
        Write-Json (Join-Path $profileDir 'Secure Preferences') @{ extensions = @{ settings = $settings } }
    }

    # A Firefox folder (profiles.ini beside Profiles\) with a profile: its daily bookmark backups
    # (newest last) and its add-ons, @{ Id; Name; Location ('app-profile' for one the user
    # installed); Type }.
    function New-FirefoxProfile([string]$Firefox, [string]$Name, $Bookmarks = $script:FirefoxBookmarks, [string[]]$BackupDates = @('2026-12-14'), [object[]]$Addons = @()) {
        $ini = Join-Path $Firefox 'profiles.ini'
        $text = if (Test-Path -LiteralPath $ini) { [IO.File]::ReadAllText($ini) } else { "[General]`r`nStartWithLastProfile=1`r`n" }
        $n = ([regex]::Matches($text, '(?m)^\[Profile\d+\]')).Count
        $rel = "Profiles/x$n.$Name"
        $text += "`r`n[Profile$n]`r`nName=$Name`r`nIsRelative=1`r`nPath=$rel`r`n"
        Write-Text $ini $text
        $profileDir = Join-Path $Firefox $rel.Replace('/', '\')
        New-Item -ItemType Directory -Path (Join-Path $profileDir 'bookmarkbackups') -Force | Out-Null
        foreach ($d in $BackupDates) {
            $json = ConvertTo-Json -Depth 30 -Compress -InputObject $Bookmarks
            [IO.File]::WriteAllBytes((Join-Path $profileDir "bookmarkbackups\bookmarks-$($d)_3_abcdef==.jsonlz4"), (ConvertTo-MozLz4 $json))
        }
        $list = @(foreach ($a in $Addons) {
                [ordered]@{ id = $a.Id; type = $(if ($a.Type) { $a.Type } else { 'extension' }); location = $a.Location; defaultLocale = [ordered]@{ name = $a.Name } }
            })
        Write-Json (Join-Path $profileDir 'extensions.json') ([ordered]@{ schemaVersion = 36; addons = $list })
        foreach ($f in 'cookies.sqlite', 'logins.json', 'key4.db', 'places.sqlite') { Write-Text (Join-Path $profileDir $f) 'never in a Backup' }
    }

    function New-Pc {
        $pc = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $roots = @{ chrome = (Join-Path $pc 'Chrome\User Data'); edge = (Join-Path $pc 'Edge\User Data'); firefox = (Join-Path $pc 'Mozilla\Firefox') }
        [pscustomobject]@{ Folder = $pc; Roots = $roots }
    }
    function Invoke-BrowsersBackup($Pc, $Plan = @{ SkipSteps = @(); Skip = @{} }, [switch]$ListOnly, [switch]$NoPasswordsAndKeys) {
        $data = Join-Path $Pc.Folder 'data'
        New-Item -ItemType Directory -Path (Join-Path $data 'settings') -Force | Out-Null
        $config = [ordered]@{ devRoot = (Join-Path $Pc.Folder 'no-dev'); excludedTypeRoots = @(); appData = [ordered]@{ custom = @() } }
        Write-Json (Join-Path $data 'config.json') $config
        Write-Json (Join-Path $data 'restore-plan.json') $Plan
        $out = Join-Path $Pc.Folder 'extras'
        $printed = & (Join-Path $root 'Backup-Extras.ps1') -DataDir $data -Destination $out -Only 'browsers' -BrowserRoots $Pc.Roots -UserFolders @{} -SyncedFolders @() -ListOnly:$ListOnly -NoPasswordsAndKeys:$NoPasswordsAndKeys *>&1 | Out-String -Width 4096
        $item = @((Read-JsonFile (Join-Path $out 'manifest.json')).Items | Where-Object Name -EQ 'browsers')[0]
        [pscustomobject]@{ Item = $item; Folder = $out; Out = $printed }
    }
    # What a Back up's browsers archive holds: its file names, and a way to read one.
    function Get-ArchivedFiles([string]$Zip) {
        $into = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        [void](Expand-FolderZip $Zip $into)
        [pscustomobject]@{ Folder = $into; Files = @(Get-ChildItem -LiteralPath $into -Recurse -File | ForEach-Object { $_.FullName.Substring($into.Length + 1) } | Sort-Object) }
    }
    function Get-Profile($Item, [string]$Key) { @($Item.Profiles | Where-Object Key -EQ $Key)[0] }
}

Describe 'Reading a Firefox bookmark backup' {
    It 'unpacks an LZ4 block with a match that repeats bytes it has just written' {
        # "abc", then 9 bytes copied from 3 back, then "xyz".
        $block = [byte[]](0x35, 0x61, 0x62, 0x63, 0x03, 0x00, 0x30, 0x78, 0x79, 0x7A)
        $file = [byte[]]([byte[]][char[]]'mozLz40' + [byte[]](0) + [BitConverter]::GetBytes([uint32]15) + $block)
        $path = Join-Path $TestDrive 'match.jsonlz4'
        [IO.File]::WriteAllBytes($path, $file)
        Read-MozLz4 $path | Should -Be 'abcabcabcabcxyz'
    }

    It 'refuses a file that isn''t one' {
        $path = Join-Path $TestDrive 'not.jsonlz4'
        [IO.File]::WriteAllText($path, 'plain text')
        { Read-MozLz4 $path } | Should -Throw '*mozLz4*'
    }
}

Describe 'Browser bookmarks and extensions in a Back up' {

    It 'carries each Chrome, Edge and Firefox profile, and nothing else from it' {
        $pc = New-Pc
        # Edge's profile has no extensions, so no list.
        New-ChromiumProfile $pc.Roots.chrome 'Default' 'Person 1' -Extensions @(@{ Id = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'; Name = 'Tab Tamer'; Store = 'chrome' })
        New-ChromiumProfile $pc.Roots.edge 'Profile 1' 'Work'
        New-FirefoxProfile $pc.Roots.firefox 'default-release' -Addons @(@{ Id = 'blocker@example.org'; Name = 'Ad Blocker'; Location = 'app-profile' })
        $r = Invoke-BrowsersBackup $pc
        $r.Item.Status | Should -Be 'ok'
        @($r.Item.Profiles | Sort-Object Key | ForEach-Object { "$($_.Key)|$($_.Browser)|$($_.Name)|$($_.Bookmarks)" }) |
            Should -Be @('chrome/Default|chrome|Person 1|3', 'edge/Profile 1|edge|Work|3', 'firefox/default-release|firefox|default-release|3')
        (Get-ArchivedFiles (Join-Path $r.Folder $r.Item.File)).Files | Should -Be @(
            'chrome-Default\Bookmarks', 'chrome-Default\bookmarks.html', 'chrome-Default\extensions.html',
            'edge-Profile 1\Bookmarks', 'edge-Profile 1\bookmarks.html',
            'firefox-default-release\bookmarks.html', 'firefox-default-release\extensions.html')
    }

    It 'writes a bookmarks.html every browser imports, with the folders, the bar and the names as they were' {
        $pc = New-Pc
        New-ChromiumProfile $pc.Roots.chrome 'Default' 'Person 1'
        New-FirefoxProfile $pc.Roots.firefox 'default-release'
        $r = Invoke-BrowsersBackup $pc
        $a = Get-ArchivedFiles (Join-Path $r.Folder $r.Item.File)
        $chrome = [IO.File]::ReadAllText((Join-Path $a.Folder 'chrome-Default\bookmarks.html'))
        $chrome | Should -Match '^<!DOCTYPE NETSCAPE-Bookmark-file-1>'
        $chrome | Should -Match '<H3 PERSONAL_TOOLBAR_FOLDER="true">Bookmarks bar</H3>'
        $chrome | Should -Match ([regex]::Escape('<A HREF="https://example.com/docs?a=1&amp;b=2" ADD_DATE="1655526400">Docs &amp; &lt;more&gt;</A>'))
        $chrome | Should -Match '(?s)<H3>Work</H3>\s*<DL><p>\s*<DT><A HREF="https://example.org/t">Tracker</A>'
        $chrome | Should -Match '<H3>Other bookmarks</H3>'
        $firefox = [IO.File]::ReadAllText((Join-Path $a.Folder 'firefox-default-release\bookmarks.html'))
        $firefox | Should -Match '<H3 PERSONAL_TOOLBAR_FOLDER="true">Bookmarks Toolbar</H3>'
        $firefox | Should -Match ([regex]::Escape('<A HREF="https://www.mozilla.org/" ADD_DATE="1700000000">Mozilla</A>'))
        $firefox | Should -Match '(?s)<H3>Shops</H3>\s*<DL><p>\s*<DT><A HREF="https://shop.example/">Hardware</A>'
        $firefox | Should -Not -Match 'place:'
    }

    It 'lists the extensions by name, each linked to its store, and leaves out the browser''s own' {
        $pc = New-Pc
        New-ChromiumProfile $pc.Roots.chrome 'Default' 'Person 1' -Extensions @(
            @{ Id = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'; Name = 'Tab Tamer'; Store = 'chrome' }
            @{ Id = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb'; Name = 'x'; Locale = 'Read & Later'; Store = 'edge' }
            @{ Id = 'cccccccccccccccccccccccccccccccc'; Name = 'My Own Tool'; Store = '' }
            @{ Id = 'dddddddddddddddddddddddddddddddd'; Name = 'Shopping helper'; Store = 'chrome'; Default = $true })
        New-FirefoxProfile $pc.Roots.firefox 'default-release' -Addons @(
            @{ Id = 'blocker@example.org'; Name = 'Ad Blocker'; Location = 'app-profile' }
            @{ Id = 'theme@example.org'; Name = 'Night Theme'; Location = 'app-profile'; Type = 'theme' }
            @{ Id = 'screenshots@mozilla.org'; Name = 'Screenshots'; Location = 'app-builtin' })
        $r = Invoke-BrowsersBackup $pc
        (Get-Profile $r.Item 'chrome/Default').Extensions | Should -Be 3
        (Get-Profile $r.Item 'firefox/default-release').Extensions | Should -Be 2
        $a = Get-ArchivedFiles (Join-Path $r.Folder $r.Item.File)
        $chrome = [IO.File]::ReadAllText((Join-Path $a.Folder 'chrome-Default\extensions.html'))
        $chrome | Should -Match ([regex]::Escape('<a href="https://chromewebstore.google.com/detail/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa">Tab Tamer</a>'))
        $chrome | Should -Match ([regex]::Escape('<a href="https://microsoftedge.microsoft.com/addons/detail/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb">Read &amp; Later</a>'))
        $chrome | Should -Match 'My Own Tool \(not from a store'
        $chrome | Should -Not -Match 'Shopping helper'
        $firefox = [IO.File]::ReadAllText((Join-Path $a.Folder 'firefox-default-release\extensions.html'))
        $firefox | Should -Match ([regex]::Escape('<a href="https://addons.mozilla.org/firefox/addon/blocker%40example.org/">Ad Blocker</a>'))
        $firefox | Should -Match 'Night Theme'
        $firefox | Should -Not -Match 'Screenshots'
    }

    It 'takes Firefox''s newest bookmark backup, and records its date' {
        $pc = New-Pc
        New-FirefoxProfile $pc.Roots.firefox 'default-release' -BackupDates @('2026-11-30', '2026-12-14', '2026-12-02')
        $r = Invoke-BrowsersBackup $pc
        (Get-Profile $r.Item 'firefox/default-release').AsOf | Should -Be '2026-12-14'
    }

    It 'leaves out a profile the plan unticks' {
        $pc = New-Pc
        New-ChromiumProfile $pc.Roots.chrome 'Default' 'Person 1'
        New-FirefoxProfile $pc.Roots.firefox 'default-release'
        $r = Invoke-BrowsersBackup $pc @{ SkipSteps = @(); Skip = @{ browsers = @('firefox/default-release') } }
        @($r.Item.Profiles | Where-Object LeftOut | ForEach-Object Key) | Should -Be @('firefox/default-release')
        (Get-ArchivedFiles (Join-Path $r.Folder $r.Item.File)).Files | Should -Not -Match '^firefox'
    }

    It 'takes the bookmarks of an account signed in without sync too, and never Chrome''s sync record' {
        $pc = New-Pc
        $own = [ordered]@{ checksum = 'x'; roots = $script:ChromeBookmarks.roots; sync_metadata = 'Q2hyb21lIHN5bmMgc3RhdGU='; version = 1 }
        New-ChromiumProfile $pc.Roots.chrome 'Default' 'Person 1' -Bookmarks $own
        Write-Json (Join-Path $pc.Roots.chrome 'Default\AccountBookmarks') ([ordered]@{ roots = [ordered]@{ bookmark_bar = [ordered]@{ type = 'folder'; name = 'Bookmarks bar'; children = @(
                            [ordered]@{ type = 'url'; name = 'Account only'; url = 'https://account.example/' }) } } })
        # A second profile signed in with its bookmarks only in the account: nothing to import as it is.
        New-ChromiumProfile $pc.Roots.chrome 'Profile 2' 'Account' -Bookmarks $null
        Write-Json (Join-Path $pc.Roots.chrome 'Profile 2\AccountBookmarks') ([ordered]@{ roots = [ordered]@{ other = [ordered]@{ type = 'folder'; name = 'Other bookmarks'; children = @(
                            [ordered]@{ type = 'url'; name = 'Elsewhere'; url = 'https://elsewhere.example/' }) } } })
        $r = Invoke-BrowsersBackup $pc
        @($r.Item.Profiles | Sort-Object Key | ForEach-Object { "$($_.Key)|$($_.Bookmarks)|$($_.Importable)" }) |
            Should -Be @('chrome/Default|4|True', 'chrome/Profile 2|1|False')
        $a = Get-ArchivedFiles (Join-Path $r.Folder $r.Item.File)
        $a.Files | Should -Be @('chrome-Default\Bookmarks', 'chrome-Default\bookmarks.html', 'chrome-Profile 2\bookmarks.html')
        $kept = [IO.File]::ReadAllText((Join-Path $a.Folder 'chrome-Default\Bookmarks'))
        $kept | Should -Not -Match 'sync_metadata|Q2hyb21lIHN5bmMgc3RhdGU='
        @((ConvertFrom-Json $kept).roots.bookmark_bar.children | ForEach-Object name) | Should -Be @('Docs & <more>', 'Work')
        $html = [IO.File]::ReadAllText((Join-Path $a.Folder 'chrome-Default\bookmarks.html'))
        $html | Should -Match '<H3[^>]*>Bookmarks in your account</H3>'
        $html | Should -Match 'HREF="https://account.example/"'
        [IO.File]::ReadAllText((Join-Path $a.Folder 'chrome-Profile 2\bookmarks.html')) | Should -Match 'HREF="https://elsewhere.example/"'
    }

    It 'still lists the extensions of a profile whose bookmarks can''t be read, and says so' {
        $pc = New-Pc
        New-ChromiumProfile $pc.Roots.chrome 'Default' 'Person 1' -Extensions @(@{ Id = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'; Name = 'Tab Tamer'; Store = 'chrome' })
        Write-Text (Join-Path $pc.Roots.chrome 'Default\Bookmarks') '{ not json'
        $r = Invoke-BrowsersBackup $pc
        @($r.Item.Profiles | ForEach-Object { "$($_.Key)|$($_.Bookmarks)|$($_.Importable)|$($_.Extensions)" }) | Should -Be @('chrome/Default|0|False|1')
        (Get-ArchivedFiles (Join-Path $r.Folder $r.Item.File)).Files | Should -Be @('chrome-Default\extensions.html')
        $r.Out | Should -Match "chrome/Default: couldn't read its bookmarks"
    }

    It 'estimates a scan''s size from the bookmarks it would write, Firefox''s too' {
        $pc = New-Pc
        New-FirefoxProfile $pc.Roots.firefox 'default-release'
        $r = Invoke-BrowsersBackup $pc -ListOnly
        $r.Item.Bytes | Should -BeGreaterThan 0
    }

    It 'lists the profiles in a scan, and archives nothing' {
        $pc = New-Pc
        New-ChromiumProfile $pc.Roots.chrome 'Default' 'Person 1'
        $r = Invoke-BrowsersBackup $pc -ListOnly
        $r.Item.Status | Should -Be 'listed'
        @($r.Item.Profiles | ForEach-Object { "$($_.Key)|$($_.Bookmarks)" }) | Should -Be @('chrome/Default|3')
        Test-Path -LiteralPath (Join-Path $r.Folder 'browsers.zip') | Should -BeFalse
    }

    It 'carries them in a Backup without passwords and keys too' {
        $pc = New-Pc
        New-ChromiumProfile $pc.Roots.chrome 'Default' 'Person 1'
        $r = Invoke-BrowsersBackup $pc -NoPasswordsAndKeys
        $r.Item.Status | Should -Be 'ok'
    }

    It 'says so when no browser has a profile' {
        $r = Invoke-BrowsersBackup (New-Pc)
        $r.Item.Status | Should -Be 'skipped'
        $r.Item.Note | Should -Match 'no Chrome, Edge or Firefox profile'
    }

    It 'archives nothing once the browsers step is off in both restores' {
        $pc = New-Pc
        New-ChromiumProfile $pc.Roots.chrome 'Default' 'Person 1'
        $r = Invoke-BrowsersBackup $pc @{ SkipSteps = @('browsers'); LinuxSkipSteps = @('browsers'); Skip = @{} }
        $r.Item.Status | Should -Be 'skipped'
        Test-Path -LiteralPath (Join-Path $r.Folder 'browsers.zip') | Should -BeFalse
    }
}

Describe 'Printers in the settings export' {
    It 'lists each printer with its driver and port, and how to reach a shared one, leaving out Windows'' own' {
        $printers = @(
            [pscustomobject]@{ Name = 'Office Laser'; DriverName = 'HP Universal Printing PCL 6'; PortName = '192.168.1.40'; Type = 'Local' }
            [pscustomobject]@{ Name = '\\server\Upstairs'; DriverName = 'Brother Laser Type1 Class Driver'; PortName = '\\server\Upstairs'; Type = 'Connection' }
            [pscustomobject]@{ Name = 'Microsoft Print to PDF'; DriverName = 'Microsoft Print To PDF'; PortName = 'PORTPROMPT:'; Type = 'Local' }
            [pscustomobject]@{ Name = 'Microsoft XPS Document Writer'; DriverName = 'Microsoft XPS Document Writer v4'; PortName = 'PORTPROMPT:'; Type = 'Local' }
            [pscustomobject]@{ Name = 'OneNote (Desktop)'; DriverName = 'Send to Microsoft OneNote 16 Driver'; PortName = 'nul:'; Type = 'Local' }
            [pscustomobject]@{ Name = 'OneNote for Windows 10'; DriverName = 'Microsoft Software Printer Driver'; PortName = 'Microsoft.Office.OneNote_16001.14326.21802.0_x64__8wekyb3d8bbwe_microsoft.onenoteim_S-1-5-21'; Type = 'Local' }
            [pscustomobject]@{ Name = 'OneNote (Desktop) - Protected'; DriverName = 'Microsoft Virtual Print Class Driver'; PortName = 'Microsoft.Office.OneNoteVirtualPrinter_8wekyb3d8bbwe_onenote-psa:print-to-onenote_S-1-5-21'; Type = 'Local' }
            [pscustomobject]@{ Name = 'Fax'; DriverName = 'Microsoft Shared Fax Driver'; PortName = 'SHRFAX:'; Type = 'Local' })
        @(ConvertTo-PrinterList $printers | ForEach-Object { "$($_.name)|$($_.driver)|$($_.port)|$($_.shared)" }) |
            Should -Be @('\\server\Upstairs|Brother Laser Type1 Class Driver|\\server\Upstairs|\\server\Upstairs', 'Office Laser|HP Universal Printing PCL 6|192.168.1.40|')
    }
}

Describe 'Browsers and printers put back by the Windows restore' {
    BeforeAll {
        # An old PC with Chrome (main profile, one extension), Edge (a second profile) and Firefox
        # (one add-on), backed up; then a new PC's Documents and its browsers.
        # -AccountOnly: Chrome's main profile keeps its bookmarks only in its account's file.
        function New-Restore([switch]$AccountOnly) {
            $old = New-Pc
            $own = if ($AccountOnly) { $null } else { $script:ChromeBookmarks }
            New-ChromiumProfile $old.Roots.chrome 'Default' 'Person 1' -Bookmarks $own -Extensions @(@{ Id = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'; Name = 'Tab Tamer'; Store = 'chrome' })
            if ($AccountOnly) { Write-Json (Join-Path $old.Roots.chrome 'Default\AccountBookmarks') $script:ChromeBookmarks }
            New-ChromiumProfile $old.Roots.edge 'Profile 1' 'Work'
            New-FirefoxProfile $old.Roots.firefox 'default-release' -Addons @(@{ Id = 'blocker@example.org'; Name = 'Ad Blocker'; Location = 'app-profile' })
            $null = Invoke-BrowsersBackup $old
            $new = Join-Path $old.Folder 'new-pc'
            $docs = Join-Path $new 'Documents'
            New-Item -ItemType Directory -Path $docs -Force | Out-Null
            [pscustomobject]@{ Old = $old; New = $new; Documents = $docs; Saved = (Join-Path $docs 'Bookmarks from your old PC')
                Chrome = (Join-Path $new 'Chrome\User Data'); Edge = (Join-Path $new 'Edge\User Data') }
        }
        # The new PC's browsers as the restore sees them: Chrome installed and closed, Edge running.
        function New-State($R, [switch]$ChromeRunning, [switch]$NoChrome) {
            $state = @{
                chrome = @{ Installed = (-not $NoChrome); Running = [bool]$ChromeRunning; UserData = $R.Chrome }
                edge   = @{ Installed = $true; Running = $true; UserData = $R.Edge }
            }
            { $state }.GetNewClosure()
        }
        function Invoke-Restore($R, [string]$Steps = 'browsers', $State = (New-State $R), $Plan, [switch]$DryRun) {
            $todo = Join-Path $R.New 'todo.json'
            Remove-Item -LiteralPath $todo -ErrorAction SilentlyContinue
            $planArgs = if ($Plan) {
                $file = Join-Path $R.New 'plan.json'
                Write-Json $file $Plan
                @{ Plan = $file }
            } else { @{ IgnorePlan = $true } }
            $out = & (Join-Path $root 'Restore.ps1') -LogDir $TestDrive -Steps $Steps -DataDir (Join-Path $R.Old.Folder 'data') -MigrationRoot $R.Old.Folder -DevRoot (Join-Path $R.Old.Folder 'no-dev') `
                -UserFolders @{ Documents = $R.Documents } -BrowserState $State -TodoFile $todo -DryRun:$DryRun @planArgs *>&1 | Out-String -Width 4096
            [pscustomobject]@{ Out = $out; Todo = @(Read-JsonList $todo) }
        }
        function Get-Codes($Todo) { @($Todo | ForEach-Object { "$($_.code)|$($_.details.browser)" } | Sort-Object) }
    }

    # browsers and printers are steps of the normal pass, which an elevated prompt (GitHub's
    # runners) leaves for a normal one.
    It 'leaves both to the normal prompt when run elevated, and writes nothing' -Skip:(-not $ElevatedAtDiscovery) {
        $r = New-Restore
        $result = Invoke-Restore $r -Steps 'browsers,printers'
        Test-Path -LiteralPath $r.Saved | Should -BeFalse
        Test-Path -LiteralPath $r.Chrome | Should -BeFalse
        $result.Out | Should -Match 'Run again from a normal \(non-elevated\) prompt for: browsers, printers'
    }

    It 'leaves the browsers alone when the Backup''s archive isn''t there, and says so' -Skip:$ElevatedAtDiscovery {
        $r = New-Restore
        Remove-Item -LiteralPath (Join-Path $r.Old.Folder 'extras\browsers.zip')
        $result = Invoke-Restore $r
        $result.Out | Should -Match "browsers\s+skipped: .*browsers\.zip isn't there"
        Test-Path -LiteralPath $r.Saved | Should -BeFalse
        Test-Path -LiteralPath $r.Chrome | Should -BeFalse
        $result.Todo.Count | Should -Be 0
    }

    It 'imports the old main profile''s bookmarks into a Chrome that has none, and saves the rest as files with to-do items' -Skip:$ElevatedAtDiscovery {
        $r = New-Restore
        $result = Invoke-Restore $r
        $result.Out | Should -Match 'browsers\s+imported 1 profile'
        (Get-FileHash -LiteralPath (Join-Path $r.Chrome 'Default\Bookmarks')).Hash |
            Should -Be (Get-FileHash -LiteralPath (Join-Path $r.Old.Roots.chrome 'Default\Bookmarks')).Hash
        @(Get-ChildItem -LiteralPath $r.Saved -Recurse -File | ForEach-Object { $_.FullName.Substring($r.Saved.Length + 1) } | Sort-Object) | Should -Be @(
            'Chrome - Person 1\bookmarks.html', 'Chrome - Person 1\extensions.html', 'Edge - Work\bookmarks.html',
            'Firefox - default-release\bookmarks.html', 'Firefox - default-release\extensions.html')
        Get-Codes $result.Todo | Should -Be @(
            'todo-browser-bookmarks|Edge', 'todo-browser-bookmarks|Firefox',
            'todo-browser-extensions|Chrome', 'todo-browser-extensions|Firefox',
            'todo-browser-sync|Chrome', 'todo-browser-sync|Edge', 'todo-browser-sync|Firefox')
        $ff = @($result.Todo | Where-Object { $_.code -eq 'todo-browser-bookmarks' -and $_.details.browser -eq 'Firefox' })[0]
        $ff.details.path | Should -Be (Join-Path $r.Saved 'Firefox - default-release\bookmarks.html')
        $ext = @($result.Todo | Where-Object { $_.code -eq 'todo-browser-extensions' -and $_.details.browser -eq 'Chrome' })[0]
        "$($ext.details.profile)|$($ext.details.count)" | Should -Be 'Person 1|1'
    }

    It 'never replaces the bookmarks a browser already has' -Skip:$ElevatedAtDiscovery {
        $r = New-Restore
        $mine = Join-Path $r.Chrome 'Default\Bookmarks'
        $have = [ordered]@{ roots = [ordered]@{ bookmark_bar = [ordered]@{ type = 'folder'; name = 'Bookmarks bar'; children = @([ordered]@{ type = 'url'; name = 'Mine'; url = 'https://mine.example/' }) } } }
        Write-Json $mine $have
        $before = (Get-FileHash -LiteralPath $mine).Hash
        $result = Invoke-Restore $r
        (Get-FileHash -LiteralPath $mine).Hash | Should -Be $before
        Get-Codes $result.Todo | Should -Contain 'todo-browser-bookmarks|Chrome'
    }

    It 'imports no profile whose bookmarks are only in its account, and saves them as a file' -Skip:$ElevatedAtDiscovery {
        $r = New-Restore -AccountOnly
        $result = Invoke-Restore $r
        Test-Path -LiteralPath (Join-Path $r.Chrome 'Default\Bookmarks') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $r.Saved 'Chrome - Person 1\bookmarks.html') | Should -BeTrue
        Get-Codes $result.Todo | Should -Contain 'todo-browser-bookmarks|Chrome'
        $result.Out | Should -Match 'browsers\s+imported 0 profile'
    }

    It 'imports into a profile that has no bookmarks yet' -Skip:$ElevatedAtDiscovery {
        $r = New-Restore
        Write-Json (Join-Path $r.Chrome 'Default\Bookmarks') ([ordered]@{ roots = [ordered]@{ bookmark_bar = [ordered]@{ type = 'folder'; name = 'Bookmarks bar'; children = @() } } })
        $result = Invoke-Restore $r
        (Get-FileHash -LiteralPath (Join-Path $r.Chrome 'Default\Bookmarks')).Hash |
            Should -Be (Get-FileHash -LiteralPath (Join-Path $r.Old.Roots.chrome 'Default\Bookmarks')).Hash
        Get-Codes $result.Todo | Should -Not -Contain 'todo-browser-bookmarks|Chrome'
    }

    It 'leaves a running browser, or one not installed, alone and saves its bookmarks as a file' -Skip:$ElevatedAtDiscovery {
        foreach ($state in @{ ChromeRunning = $true }, @{ NoChrome = $true }) {
            $r = New-Restore
            $result = Invoke-Restore $r -State (New-State $r @state)
            Test-Path -LiteralPath $r.Chrome | Should -BeFalse
            Get-Codes $result.Todo | Should -Contain 'todo-browser-bookmarks|Chrome'
            Test-Path -LiteralPath (Join-Path $r.Saved 'Chrome - Person 1\bookmarks.html') | Should -BeTrue
        }
    }

    It 'keeps a file already in Documents, and counts it' -Skip:$ElevatedAtDiscovery {
        $r = New-Restore
        $file = Join-Path $r.Saved 'Firefox - default-release\bookmarks.html'
        Write-Text $file 'mine'
        $result = Invoke-Restore $r
        [IO.File]::ReadAllText($file) | Should -Be 'mine'
        $result.Out | Should -Match '1 already there, kept'
    }

    It 'leaves out a profile the plan unticks, and asks no sync for a browser it leaves out' -Skip:$ElevatedAtDiscovery {
        $r = New-Restore
        $result = Invoke-Restore $r -Plan @{ SkipSteps = @(); Skip = @{ browsers = @('firefox/default-release') } }
        Test-Path -LiteralPath (Join-Path $r.Saved 'Firefox - default-release') | Should -BeFalse
        Get-Codes $result.Todo | Should -Not -Match 'Firefox'
    }

    It 'says what it would do in a dry run, and writes nothing' -Skip:$ElevatedAtDiscovery {
        $r = New-Restore
        $result = Invoke-Restore $r -DryRun
        $result.Out | Should -Match ([regex]::Escape("would: import Chrome's bookmarks (Person 1) into $(Join-Path $r.Chrome 'Default')"))
        $result.Out | Should -Match ([regex]::Escape("would: save $(Join-Path $r.Saved 'Edge - Work\bookmarks.html')"))
        Test-Path -LiteralPath $r.Chrome | Should -BeFalse
        Test-Path -LiteralPath $r.Saved | Should -BeFalse
    }

    It 'puts each printer on the to-do list, never installing one, and leaves out one the plan unticks' -Skip:$ElevatedAtDiscovery {
        $r = New-Restore
        $list = @([ordered]@{ name = 'Office Laser'; driver = 'HP Universal Printing PCL 6'; port = '192.168.1.40'; shared = '' }
            [ordered]@{ name = 'Old Inkjet'; driver = 'Canon Inkjet'; port = 'USB001'; shared = '' })
        Write-Json (Join-Path $r.Old.Folder 'data\settings\windows\printers.json') $list
        $result = Invoke-Restore $r -Steps 'printers' -Plan @{ SkipSteps = @(); Skip = @{ printers = @('Old Inkjet') } }
        $result.Out | Should -Match 'printers\s+1 printer\(s\) on the to-do list'
        @($result.Todo | ForEach-Object { "$($_.code)|$($_.details.name)|$($_.details.driver)|$($_.details.port)" }) | Should -Be @('todo-printer|Office Laser|HP Universal Printing PCL 6|192.168.1.40')
    }

    It 'runs both as the user, in the Settings group, after Your files' {
        $steps = @((& (Join-Path $root 'Restore.ps1') -List -AsJson) | ConvertFrom-Json | ForEach-Object { $_ })
        $names = @($steps | ForEach-Object name)
        foreach ($n in 'browsers', 'printers') {
            $s = @($steps | Where-Object name -EQ $n)[0]
            "$n|$($s.admin)|$($s.group)" | Should -Be "$n|False|settings"
            $names.IndexOf($n) | Should -BeGreaterThan $names.IndexOf('your-files')
        }
    }
}

Describe 'Browsers and printers in Customize' {
    It 'lists each browser profile with its counts, and Firefox''s backup date' {
        $pc = New-Pc
        New-ChromiumProfile $pc.Roots.chrome 'Default' 'Person 1' -Extensions @(@{ Id = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'; Name = 'Tab Tamer'; Store = 'chrome' })
        New-FirefoxProfile $pc.Roots.firefox 'default-release'
        $null = Invoke-BrowsersBackup $pc -ListOnly
        $catalog = Get-PlanCatalog -DataDir (Join-Path $pc.Folder 'data') -MigrationRoot $pc.Folder -DevRoot (Join-Path $pc.Folder 'no-dev')
        $step = @($catalog.steps | Where-Object name -EQ 'browsers')[0]
        $step.group | Should -Be 'settings'
        @($step.groups | Where-Object id -EQ 'browsers' | ForEach-Object { $_.items } | ForEach-Object { "$($_.key)|$($_.label)|$($_.detail)" }) | Should -Be @(
            'chrome/Default|Chrome: Person 1|3 bookmark(s), 1 extension(s)',
            'firefox/default-release|Firefox: default-release|3 bookmark(s), 0 extension(s); bookmarks as of 2026-12-14')
    }

    It 'lists each printer the settings export found' {
        $pc = New-Pc
        $null = Invoke-BrowsersBackup $pc -ListOnly
        Write-Json (Join-Path $pc.Folder 'data\settings\windows\printers.json') @([ordered]@{ name = 'Office Laser'; driver = 'HP Universal Printing PCL 6'; port = '192.168.1.40'; shared = '' })
        $catalog = Get-PlanCatalog -DataDir (Join-Path $pc.Folder 'data') -MigrationRoot $pc.Folder -DevRoot (Join-Path $pc.Folder 'no-dev')
        $step = @($catalog.steps | Where-Object name -EQ 'printers')[0]
        $step.group | Should -Be 'settings'
        @($step.groups | Where-Object id -EQ 'printers' | ForEach-Object { $_.items } | ForEach-Object { "$($_.key)|$($_.label)|$($_.detail)" }) |
            Should -Be @('Office Laser|Office Laser|HP Universal Printing PCL 6, on 192.168.1.40')
    }
}
