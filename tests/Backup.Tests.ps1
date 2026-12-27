# Pester 6 tests for lib\Backup.ps1, the Backup module (seam 1 of spec #12). They use the real,
# pinned 7zr.exe, downloaded into each run's TestDrive like Hopover downloads it, so every run
# needs the network.

BeforeAll {
    $root = Split-Path -Parent $PSScriptRoot
    . (Join-Path $root 'lib\Common.ps1')
    . (Join-Path $root 'lib\Backup.ps1')
    $pinFile = Join-Path $root 'lib\7zip.json'
    $Pin = Get-Content -LiteralPath $pinFile -Raw | ConvertFrom-Json
    $SevenZip = Get-SevenZip -CacheDir (Join-Path $TestDrive 'bin') -BundleDir $TestDrive

    # A password as the module takes it, without ConvertTo-SecureString -AsPlainText.
    function New-TestPassword([string]$Text) { (New-Object System.Net.NetworkCredential('', $Text)).SecurePassword }

    # A staging tree like the one the Backup command builds: data\ (the exports) and extras\.
    function New-TestStaging {
        $dir = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path (Join-Path $dir 'data\settings\dev'), (Join-Path $dir 'data\settings\windows'), (Join-Path $dir 'extras') | Out-Null
        Set-Content -LiteralPath (Join-Path $dir 'data\settings\windows\hosts') -Value '127.0.0.1 secret-project.local' -Encoding UTF8
        Set-Content -LiteralPath (Join-Path $dir 'extras\manifest.json') -Value '{ "Items": [] }' -Encoding UTF8
        return $dir
    }
    function New-TestDestination { $d = Join-Path $TestDrive ([guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $d | Out-Null; $d }

    # linux/backup.py, run with uv's Python and the pinned 7zr.exe, the password on its standard
    # input the way Invoke-SevenZip gives one to any program; its last JSON line, parsed. On Linux
    # the module runs the distro's 7-Zip; linux/tests/test_backup.py covers that.
    function Invoke-LinuxModule([string[]]$Arguments, [securestring]$Password) {
        $uv = (Get-Command uv -ErrorAction SilentlyContinue).Source
        if (-not $uv) { throw 'These tests run linux/backup.py with uv; install uv (https://docs.astral.sh/uv/).' }
        $module = Join-Path $root 'linux\backup.py'
        $r = Invoke-SevenZip -SevenZip $uv -Arguments (@('run', '--no-project', '--isolated', 'python', $module, '--seven-zip', $SevenZip) + $Arguments) -Password $Password -WorkingDirectory $root
        $last = @($r.Stdout -split "`r?`n" | Where-Object { $_.Trim() }) | Select-Object -Last 1
        if (-not $last) { throw "linux/backup.py printed nothing (exit $($r.ExitCode)): $($r.Output)" }
        return $last | ConvertFrom-Json
    }

    # Every file under a folder by its path relative to it, with its SHA-256.
    function Get-TreeHashes([string]$Folder) {
        $base = (Resolve-Path -LiteralPath $Folder).Path.TrimEnd('\') + '\'
        Get-ChildItem -LiteralPath $Folder -Recurse -File | Where-Object Name -ne '.hopover-unpacked.json' | Sort-Object FullName |
            ForEach-Object { '{0} {1}' -f $_.FullName.Substring($base.Length), (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash }
    }
}

Describe 'New-Backup and Test-Backup' {
    It 'makes a .hopover.7z named by the user that opens with its password and refuses any other' {
        $out = New-TestDestination
        $made = New-Backup -Source (New-TestStaging) -Destination $out -Name 'Test PC 2026-11-26' -Password (New-TestPassword 'correct horse battery') -SevenZip $SevenZip
        $made.Path | Should -Be (Join-Path $out 'Test PC 2026-11-26.hopover.7z')
        $made.Path | Should -Exist

        (Test-Backup -Path $made.Path -Password (New-TestPassword 'correct horse battery') -SevenZip $SevenZip).Result | Should -Be 'ok'
        (Test-Backup -Path $made.Path -Password (New-TestPassword 'wrong horse battery') -SevenZip $SevenZip).Result | Should -Be 'wrong-password'
        (Test-Backup -Path $made.Path -SevenZip $SevenZip).Result | Should -Be 'password-needed'
    }

    It 'hides the file names of an encrypted Backup from anyone without the password' {
        $made = New-Backup -Source (New-TestStaging) -Destination (New-TestDestination) -Name 'names' -Password (New-TestPassword 'correct horse battery') -SevenZip $SevenZip
        $listing = cmd /c "`"$SevenZip`" l `"$($made.Path)`" < nul 2>&1" | Out-String
        $listing | Should -Not -Match 'hosts'
        $listing | Should -Not -Match 'settings'
    }

    It 'makes an unprotected Backup only when asked, which opens with no password' {
        $made = New-Backup -Source (New-TestStaging) -Destination (New-TestDestination) -Name 'open' -NoEncryption -SevenZip $SevenZip
        $made.Encrypted | Should -BeFalse
        (Test-Backup -Path $made.Path -SevenZip $SevenZip).Result | Should -Be 'ok'
        (cmd /c "`"$SevenZip`" l `"$($made.Path)`" < nul 2>&1" | Out-String) | Should -Match 'hosts'
    }

    It 'takes a password with accented and non-Latin letters' {
        $pw = "p$([char]0x00E4)ssw$([char]0x00F6)rd-$([char]0x65E5)$([char]0x672C)"
        $made = New-Backup -Source (New-TestStaging) -Destination (New-TestDestination) -Name 'unicode' -Password (New-TestPassword $pw) -SevenZip $SevenZip
        (Test-Backup -Path $made.Path -Password (New-TestPassword $pw) -SevenZip $SevenZip).Result | Should -Be 'ok'
        (Test-Backup -Path $made.Path -Password (New-TestPassword "passw$([char]0x00F6)rd-$([char]0x65E5)$([char]0x672C)") -SevenZip $SevenZip).Result | Should -Be 'wrong-password'
        # 7-Zip itself, given the same password the ordinary way, opens it too: the Backup isn't
        # locked to Hopover's way of passing the password.
        & $SevenZip t "-p$pw" $made.Path | Out-Null
        $LASTEXITCODE | Should -Be 0
    }

    It 'gives 7-Zip exactly the password typed when the console is UTF-8' {
        # Windows PowerShell 5.1's .NET writes the console input encoding's preamble into a
        # started process's standard input: under code page 65001, a UTF-8 BOM that 7-Zip would
        # take as the start of the password. GitHub's Windows runners have such a console.
        $saved = [Console]::InputEncoding
        try { [Console]::InputEncoding = [Text.Encoding]::UTF8 } catch { Set-ItResult -Skipped -Because 'this host has no console whose encoding can be set'; return }
        try {
            $made = New-Backup -Source (New-TestStaging) -Destination (New-TestDestination) -Name 'utf8 console' -Password (New-TestPassword 'correct horse battery') -SevenZip $SevenZip
        } finally { [Console]::InputEncoding = $saved }
        & $SevenZip t '-pcorrect horse battery' $made.Path | Out-Null
        $LASTEXITCODE | Should -Be 0
    }

    It 'refuses to make a Backup with no password unless -NoEncryption says so' {
        { New-Backup -Source (New-TestStaging) -Destination (New-TestDestination) -Name 'nopw' -SevenZip $SevenZip } | Should -Throw '*password*'
    }

    It 'splits a Backup into pieces of the given size that open as one' {
        $staging = New-TestStaging
        $bytes = New-Object byte[] 300000
        (New-Object Random 42).NextBytes($bytes)
        [IO.File]::WriteAllBytes((Join-Path $staging 'extras\big.bin'), $bytes)
        $out = New-TestDestination
        $pw = New-TestPassword 'correct horse battery'
        $made = New-Backup -Source $staging -Destination $out -Name 'split' -Password $pw -SplitBytes 65536 -SevenZip $SevenZip

        $made.Path | Should -Be (Join-Path $out 'split.hopover.7z.001')
        $pieces = @(Get-ChildItem -LiteralPath $out -File)
        $pieces.Count | Should -BeGreaterThan 3
        ($pieces | Where-Object Length -gt 65536).Count | Should -Be 0
        (Test-Backup -Path $made.Path -Password $pw -SevenZip $SevenZip).Result | Should -Be 'ok'

        $unpacked = New-TestDestination
        & $SevenZip x '-pcorrect horse battery' "-o$unpacked" $made.Path | Out-Null
        (Get-FileHash -LiteralPath (Join-Path $unpacked 'extras\big.bin')).Hash | Should -Be (Get-FileHash -LiteralPath (Join-Path $staging 'extras\big.bin')).Hash
    }

    It 'tells a missing Backup from a damaged one' {
        (Test-Backup -Path (Join-Path $TestDrive 'nowhere.hopover.7z') -SevenZip $SevenZip).Result | Should -Be 'missing'
        $junk = Join-Path (New-TestDestination) 'junk.hopover.7z'
        [IO.File]::WriteAllBytes($junk, [byte[]](1..200))
        (Test-Backup -Path $junk -Password (New-TestPassword 'correct horse battery') -SevenZip $SevenZip).Result | Should -Be 'damaged'
    }

    It 'refuses to overwrite a Backup that already has that name' {
        $out = New-TestDestination
        $pw = New-TestPassword 'correct horse battery'
        $first = New-Backup -Source (New-TestStaging) -Destination $out -Name 'same' -Password $pw -SevenZip $SevenZip
        $before = (Get-FileHash -LiteralPath $first.Path).Hash
        { New-Backup -Source (New-TestStaging) -Destination $out -Name 'same' -Password $pw -SevenZip $SevenZip } | Should -Throw '*already*'
        (Get-FileHash -LiteralPath $first.Path).Hash | Should -Be $before
    }
}

Describe 'hopover.json' {
    BeforeAll {
        $staging = New-TestStaging
        $winget = @{ Sources = @(@{ SourceDetails = @{ Name = 'winget' }; Packages = @(
            @{ PackageIdentifier = 'Git.Git' }, @{ PackageIdentifier = 'Microsoft.DotNet.SDK.8' },
            @{ PackageIdentifier = 'Microsoft.VCRedist.2015+.x64' }, @{ PackageIdentifier = 'Contoso.NotInCatalog' },
            # The catalog's JetBrains.* pattern matches ids that start with JetBrains., not ones that contain it.
            @{ PackageIdentifier = 'Contoso.JetBrains.Helper' }) }) }
        Set-Content -LiteralPath (Join-Path $staging 'data\winget-packages.json') -Value (ConvertTo-Json $winget -Depth 6) -Encoding UTF8
        Set-Content -LiteralPath (Join-Path $staging 'data\settings\dev\packages.json') -Value '{ "Choco": ["7zip", "contoso-tool"], "Npm": [] }' -Encoding UTF8
        $made = New-Backup -Source $staging -Destination (New-TestDestination) -Name 'manifest' -Password (New-TestPassword 'correct horse battery') -Captured 'catalog', 'settings' -SevenZip $SevenZip
        $unpacked = New-TestDestination
        & $SevenZip e '-pcorrect horse battery' "-o$unpacked" $made.Path 'hopover.json' | Out-Null
        $m = Get-Content -LiteralPath (Join-Path $unpacked 'hopover.json') -Raw | ConvertFrom-Json
    }

    It 'sits at the root of the Backup with the format version, where it came from and when' {
        $m.formatVersion | Should -Be 1
        $m.hopoverVersion | Should -Not -BeNullOrEmpty
        $m.sourceOs | Should -Be 'windows'
        $m.computerName | Should -Be $env:COMPUTERNAME
        ([datetime]$m.created).ToUniversalTime() | Should -BeGreaterThan (Get-Date).ToUniversalTime().AddMinutes(-10)
        @($m.captured) | Should -Be @('catalog', 'settings')
    }

    It 'says whether the Backup is encrypted and whether it holds passwords and keys' {
        $m.encrypted | Should -BeTrue
        $m.includesPasswordsAndKeys | Should -BeFalse
    }

    It 'lists the apps by catalog key, with their winget or Chocolatey ids' {
        $apps = @($m.apps)
        $apps.Count | Should -Be 7
        ($apps | Where-Object winget -eq 'Git.Git').catalogKey | Should -Be 'Git.Git'
        ($apps | Where-Object winget -eq 'Microsoft.DotNet.SDK.8').catalogKey | Should -Be 'dotnet-sdk'
        ($apps | Where-Object choco -eq '7zip').catalogKey | Should -Be '7zip.7zip'
    }

    It 'lists apps the catalog does not know, and Windows-only ones, by their source id alone' {
        $unknown = @($m.apps) | Where-Object { $_.winget -in 'Contoso.NotInCatalog', 'Contoso.JetBrains.Helper' -or $_.choco -eq 'contoso-tool' }
        @($unknown).Count | Should -Be 3
        @($unknown | Where-Object { $_.PSObject.Properties.Name -contains 'catalogKey' }).Count | Should -Be 0
        $vc = @($m.apps) | Where-Object winget -eq 'Microsoft.VCRedist.2015+.x64'
        $vc.windowsOnly | Should -BeTrue
        $vc.PSObject.Properties.Name | Should -Not -Contain 'catalogKey'
    }

    It 'names the groups the Backup holds, and only those' {
        @($m.groups) | Should -Be @('apps', 'settings')
    }

    It 'names Developer tools when the Backup holds a repo list' {
        $dev = New-TestStaging
        Set-Content -LiteralPath (Join-Path $dev 'data\settings\dev\repos.json') -Value '[]' -Encoding UTF8
        $made = New-Backup -Source $dev -Destination (New-TestDestination) -Name 'dev' -NoEncryption -SevenZip $SevenZip
        $unpacked = New-TestDestination
        & $SevenZip e "-o$unpacked" $made.Path 'hopover.json' | Out-Null
        @((Get-Content -LiteralPath (Join-Path $unpacked 'hopover.json') -Raw | ConvertFrom-Json).groups) | Should -Contain 'developer-tools'
    }

    It 'names Your files when the Backup holds one of the folders, which is what the Ready check reads' {
        $groupsOf = {
            param($Items)
            $s = New-TestStaging
            Set-Content -LiteralPath (Join-Path $s 'extras\manifest.json') -Value (ConvertTo-Json -Depth 4 -InputObject @{ Items = @($Items) }) -Encoding UTF8
            $made = New-Backup -Source $s -Destination (New-TestDestination) -Name 'files' -NoEncryption -SevenZip $SevenZip
            $unpacked = New-TestDestination
            & $SevenZip e "-o$unpacked" $made.Path 'hopover.json' | Out-Null
            @((Get-Content -LiteralPath (Join-Path $unpacked 'hopover.json') -Raw | ConvertFrom-Json).groups)
        }
        & $groupsOf @(@{ Name = 'files-documents'; File = 'files-documents.zip'; Status = 'ok' }) | Should -Contain 'your-files'
        & $groupsOf @(@{ Name = 'files-documents'; Status = 'skipped'; Synced = 'onedrive' }) | Should -Not -Contain 'your-files' -Because 'a synced folder left out isn''t in the Backup'
        & $groupsOf @(@{ Name = 'files-documents'; File = 'files-documents.zip'; Status = 'FAILED' }) | Should -Not -Contain 'your-files' -Because 'an archive that failed holds nothing to trust'
    }
}

Describe 'ConvertFrom-PipedPassword' {
    It 'drops the BOM Windows PowerShell 5.1 puts in front of piped text on a UTF-8 console' {
        $sec = ConvertFrom-PipedPassword ([string][char]0xFEFF + 'correct horse battery')
        # Compare ordinally: culture-aware comparison (Should -BeExactly included) ignores U+FEFF.
        $plain = (New-Object System.Net.NetworkCredential('', $sec)).Password
        $plain.Length | Should -Be 21
        [string]::Equals($plain, 'correct horse battery', [StringComparison]::Ordinal) | Should -BeTrue
    }

    It 'keeps every other character, and gives nothing for an empty line' {
        $sec = ConvertFrom-PipedPassword (' p' + [char]0x00E4 + 'ss ')
        (New-Object System.Net.NetworkCredential('', $sec)).Password | Should -BeExactly (' p' + [char]0x00E4 + 'ss ')
        ConvertFrom-PipedPassword '' | Should -BeNullOrEmpty
    }
}

Describe 'New-Backup.ps1 with the password piped in' {
    It 'uses the password piped in, without the BOM a UTF-8 console puts in front of it' {
        # Windows PowerShell 5.1 pipes into a PowerShell it starts with a UTF-8 BOM in front when the
        # console is UTF-8 (code page 65001, as on GitHub's Windows runners), and PowerShell 7 reads
        # it as the password's first character. The child's input here is those bytes, from a file,
        # on a UTF-8 console; it makes a Backup of no steps.
        $d = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        foreach ($sub in 'appdata\Hopover\bin', 'data', 'out', 'temp') { New-Item -ItemType Directory -Path (Join-Path $d $sub) | Out-Null }
        Copy-Item -LiteralPath $SevenZip -Destination (Join-Path $d 'appdata\Hopover\bin')
        $stdin = Join-Path $d 'stdin.txt'
        [IO.File]::WriteAllBytes($stdin, [byte[]](@(0xEF, 0xBB, 0xBF) + [Text.Encoding]::ASCII.GetBytes("correct horse battery`r`n")))
        $arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', """$(Join-Path $root 'New-Backup.ps1')""",
            '-Destination', """$(Join-Path $d 'out')""", '-Name', 'piped', '-Steps', ',', '-DataDir', """$(Join-Path $d 'data')""")
        $saved = @{ LOCALAPPDATA = $env:LOCALAPPDATA; TEMP = $env:TEMP; TMP = $env:TMP }
        $savedEncoding = [Console]::InputEncoding
        try { [Console]::InputEncoding = [Text.Encoding]::UTF8 } catch { Set-ItResult -Skipped -Because 'this host has no console whose encoding can be set'; return }
        try {
            $env:LOCALAPPDATA = Join-Path $d 'appdata'; $env:TEMP = Join-Path $d 'temp'; $env:TMP = $env:TEMP
            $child = Start-Process -FilePath (Get-Process -Id $PID).Path -ArgumentList $arguments -RedirectStandardInput $stdin `
                -RedirectStandardOutput (Join-Path $d 'stdout.txt') -RedirectStandardError (Join-Path $d 'stderr.txt') -NoNewWindow -Wait -PassThru
        } finally {
            [Console]::InputEncoding = $savedEncoding
            foreach ($k in $saved.Keys) { Set-Item -Path "env:$k" -Value $saved[$k] }
        }
        $child.ExitCode | Should -Be 0 -Because ((Get-Content -LiteralPath (Join-Path $d 'stdout.txt'), (Join-Path $d 'stderr.txt') -Raw) -join '')
        $made = Join-Path $d 'out\piped.hopover.7z'
        (Test-Backup -Path $made -Password (New-TestPassword 'correct horse battery') -SevenZip $SevenZip).Result | Should -Be 'ok'
    }
}

Describe 'Expand-Backup' {
    BeforeAll {
        $pw = New-TestPassword 'correct horse battery'
        $made = New-Backup -Source (New-TestStaging) -Destination (New-TestDestination) -Name 'Laptop 2026-11-27' -Password $pw -SevenZip $SevenZip
    }
    BeforeEach { $restoreRoot = New-TestDestination }

    It 'unpacks a Backup into a folder named after it' {
        $u = Expand-Backup -Path $made.Path -Password $pw -RestoreRoot $restoreRoot -SevenZip $SevenZip
        $u.Folder | Should -Be (Join-Path $restoreRoot 'Laptop 2026-11-27')
        $u.Reused | Should -BeFalse
        Join-Path $u.Folder 'data\settings\windows\hosts' | Should -Exist
        Join-Path $u.Folder 'extras\manifest.json' | Should -Exist
        $u.Manifest.formatVersion | Should -Be 1
    }

    It 'reuses the unpacked copy on a rerun instead of unpacking again' {
        $first = Expand-Backup -Path $made.Path -Password $pw -RestoreRoot $restoreRoot -SevenZip $SevenZip
        Remove-Item -LiteralPath (Join-Path $first.Folder 'data\settings\windows\hosts')
        $again = Expand-Backup -Path $made.Path -Password $pw -RestoreRoot $restoreRoot -SevenZip $SevenZip
        $again.Reused | Should -BeTrue
        $again.Folder | Should -Be $first.Folder
        Join-Path $again.Folder 'data\settings\windows\hosts' | Should -Not -Exist
    }

    It 'stops on a wrong password, in plain words, before unpacking anything' {
        { Expand-Backup -Path $made.Path -Password (New-TestPassword 'wrong horse battery') -RestoreRoot $restoreRoot -SevenZip $SevenZip } |
            Should -Throw "That password doesn't open the Backup ""Laptop 2026-11-27""."
        @(Get-ChildItem -LiteralPath $restoreRoot).Count | Should -Be 0
    }

    It 'says an encrypted Backup needs its password' {
        (Read-BackupManifest -Path $made.Path -SevenZip $SevenZip).Result | Should -Be 'password-needed'
    }

    It 'refuses a Backup made by a newer Hopover, before unpacking anything' {
        # A Backup from the future: formatVersion 2, packed the way any 7-Zip would.
        $future = New-TestStaging
        Set-Content -LiteralPath (Join-Path $future 'hopover.json') -Value '{ "formatVersion": 2, "computerName": "X", "created": "2030-01-01T00:00:00Z" }' -Encoding ASCII
        $file = Join-Path (New-TestDestination) 'Future.hopover.7z'
        Push-Location $future
        try { & $SevenZip a -t7z '-pcorrect horse battery' -mhe=on $file * | Out-Null } finally { Pop-Location }
        (Read-BackupManifest -Path $file -Password $pw -SevenZip $SevenZip).Result | Should -Be 'newer'
        { Expand-Backup -Path $file -Password $pw -RestoreRoot $restoreRoot -SevenZip $SevenZip } |
            Should -Throw 'This Backup was made by a newer Hopover; download the latest.'
        @(Get-ChildItem -LiteralPath $restoreRoot).Count | Should -Be 0
    }

    It 'tells two Backups apart even when they were made in the same second' {
        # Packed by hand: the same PC and name, created 0.6 s apart.
        $out = New-TestDestination
        foreach ($pair in @(@('a', '2026-11-27T10:00:00.1000000Z'), @('b', '2026-11-27T10:00:00.7000000Z'))) {
            $s = New-TestStaging
            Set-Content -LiteralPath (Join-Path $s 'hopover.json') -Value "{ ""formatVersion"": 1, ""computerName"": ""PC"", ""created"": ""$($pair[1])"" }" -Encoding ASCII
            Set-Content -LiteralPath (Join-Path $s "data\$($pair[0]).txt") -Value $pair[0] -Encoding ASCII
            New-Item -ItemType Directory -Path (Join-Path $out $pair[0]) | Out-Null
            Push-Location $s
            try { & $SevenZip a -t7z '-pcorrect horse battery' -mhe=on (Join-Path $out "$($pair[0])\Twin.hopover.7z") * | Out-Null } finally { Pop-Location }
        }
        $null = Expand-Backup -Path (Join-Path $out 'a\Twin.hopover.7z') -Password $pw -RestoreRoot $restoreRoot -SevenZip $SevenZip
        $u = Expand-Backup -Path (Join-Path $out 'b\Twin.hopover.7z') -Password $pw -RestoreRoot $restoreRoot -SevenZip $SevenZip
        $u.Reused | Should -BeFalse
        Join-Path $u.Folder 'data\b.txt' | Should -Exist
        Join-Path $u.Folder 'data\a.txt' | Should -Not -Exist
    }

    It 'never replaces a folder of that name that Hopover did not unpack, even one holding a hopover.json' {
        $mine = New-Item -ItemType Directory -Path (Join-Path $restoreRoot 'Laptop 2026-11-27') -Force
        Set-Content -LiteralPath (Join-Path $mine 'keep.txt') -Value 'mine' -Encoding ASCII
        Set-Content -LiteralPath (Join-Path $mine 'hopover.json') -Value '{}' -Encoding ASCII
        { Expand-Backup -Path $made.Path -Password $pw -RestoreRoot $restoreRoot -SevenZip $SevenZip } | Should -Throw '*in the way*'
        Join-Path $mine 'keep.txt' | Should -Exist
    }

    It 'unpacks again over its own copy that an earlier run left half-done' {
        $first = Expand-Backup -Path $made.Path -Password $pw -RestoreRoot $restoreRoot -SevenZip $SevenZip
        # As if that unpack had been stopped part-way: Hopover's marker, not yet marked complete.
        $marker = Join-Path $first.Folder '.hopover-unpacked.json'
        $m = Get-Content -LiteralPath $marker -Raw | ConvertFrom-Json
        $m.complete = $false
        Set-Content -LiteralPath $marker -Value (ConvertTo-Json $m) -Encoding UTF8
        Remove-Item -LiteralPath (Join-Path $first.Folder 'data\settings\windows\hosts')
        $again = Expand-Backup -Path $made.Path -Password $pw -RestoreRoot $restoreRoot -SevenZip $SevenZip
        $again.Reused | Should -BeFalse
        Join-Path $again.Folder 'data\settings\windows\hosts' | Should -Exist
    }

    It 'keeps the folder inside the restore root whatever the Backup file is called' {
        $odd = Join-Path (New-TestDestination) '..hopover.7z'
        Copy-Item -LiteralPath $made.Path -Destination $odd
        $u = Expand-Backup -Path $odd -Password $pw -RestoreRoot $restoreRoot -SevenZip $SevenZip
        (Split-Path -Parent $u.Folder) | Should -Be $restoreRoot
        (Split-Path -Leaf $u.Folder) | Should -Be 'Backup'
    }

    It 'names the folder of a renamed Backup after its file, less the extension' {
        Get-BackupName 'E:\old\renamed.7z' | Should -BeExactly 'renamed'
        Get-BackupName 'E:\old\pieces.7z.001' | Should -BeExactly 'pieces'
        Get-BackupName 'E:\Laptop.hopover.7z.001' | Should -BeExactly 'Laptop'
    }

    It 'calls a hopover.json whose formatVersion is not a number damaged' {
        $s = New-TestStaging
        Set-Content -LiteralPath (Join-Path $s 'hopover.json') -Value '{ "formatVersion": "two" }' -Encoding ASCII
        $file = Join-Path (New-TestDestination) 'Odd.hopover.7z'
        Push-Location $s
        try { & $SevenZip a -t7z $file * | Out-Null } finally { Pop-Location }
        (Read-BackupManifest -Path $file -SevenZip $SevenZip).Result | Should -Be 'damaged'
    }

    It 'removes what it unpacked when 7-Zip fails part-way' {
        # A stand-in 7-Zip that reads hopover.json like the real one, then fails to unpack.
        $failing = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $failing | Out-Null
        Set-Content -LiteralPath (Join-Path $failing 'hopover.json') -Value '{ "formatVersion": 1, "computerName": "PC", "created": "2026-11-27T10:00:00Z" }' -Encoding ASCII
        Set-Content -LiteralPath (Join-Path $failing '7z.cmd') -Encoding ASCII -Value @(
            '@echo off'
            'if "%1"=="e" ( type "%~dp0hopover.json" & exit /b 0 )'
            'exit /b 2'
        )
        { Expand-Backup -Path $made.Path -Password $pw -RestoreRoot $restoreRoot -SevenZip (Join-Path $failing '7z.cmd') } | Should -Throw "*couldn't unpack*"
        @(Get-ChildItem -LiteralPath $restoreRoot).Count | Should -Be 0
    }

    It 'unpacks afresh when a different Backup with the same name comes along' {
        $first = Expand-Backup -Path $made.Path -Password $pw -RestoreRoot $restoreRoot -SevenZip $SevenZip
        $other = New-TestStaging
        Set-Content -LiteralPath (Join-Path $other 'data\NOTES.md') -Value 'newer Backup' -Encoding UTF8
        $newer = New-Backup -Source $other -Destination (New-TestDestination) -Name 'Laptop 2026-11-27' -Password $pw -SevenZip $SevenZip
        $u = Expand-Backup -Path $newer.Path -Password $pw -RestoreRoot $restoreRoot -SevenZip $SevenZip
        $u.Reused | Should -BeFalse
        $u.Folder | Should -Be $first.Folder
        Join-Path $u.Folder 'data\NOTES.md' | Should -Exist
    }
}

Describe 'A Backup that 7-Zip fails to make' {
    It 'leaves none of its pieces behind' {
        # A stand-in 7-Zip that writes the first piece, then fails as 7-Zip does (exit 2).
        $failing = Join-Path $TestDrive 'failing'
        New-Item -ItemType Directory -Path $failing | Out-Null
        $cmd = @(
            '@echo off'
            'for %%a in (%*) do if /i "%%~xa"==".7z" type nul >"%%~a.001"'
            'exit /b 2'
        )
        Set-Content -LiteralPath (Join-Path $failing '7z.cmd') -Value $cmd -Encoding ASCII
        $out = New-TestDestination
        { New-Backup -Source (New-TestStaging) -Destination $out -Name 'broken' -Password (New-TestPassword 'correct horse battery') -SplitBytes 65536 -SevenZip (Join-Path $failing '7z.cmd') } |
            Should -Throw "*couldn't make the Backup*"
        @(Get-ChildItem -LiteralPath $out -File).Count | Should -Be 0
    }
}

Describe 'Passwords and keys in a staging tree' {
    # Backup-Extras archives gitignored .env files as dev-local-files, and .ssh as app-ssh, and the
    # settings export puts the secret environment variables' values and the originals of the files
    # it redacted in secrets\: an unprotected Backup must never carry them, nor one made without.
    BeforeAll {
        function New-SecretStaging {
            $s = New-TestStaging
            foreach ($n in 'dev-local-files', 'app-ssh', 'app-obs') { [IO.File]::WriteAllText((Join-Path $s "extras\$n.zip"), "contents of $n") }
            $items = @('dev-local-files', 'app-ssh', 'app-obs') | ForEach-Object { @{ Name = $_; File = "$_.zip"; Status = 'ok' } }
            Set-Content -LiteralPath (Join-Path $s 'extras\manifest.json') -Value (ConvertTo-Json @{ Items = $items } -Depth 4) -Encoding UTF8
            New-Item -ItemType Directory -Path (Join-Path $s 'secrets\settings\dev') | Out-Null
            Set-Content -LiteralPath (Join-Path $s 'secrets\env-user.json') -Value '{ "Variables": { "API_TOKEN": "a planted secret value" } }' -Encoding UTF8
            Set-Content -LiteralPath (Join-Path $s 'secrets\settings\dev\npmrc') -Value '//registry.npmjs.org/:_authToken=a planted token' -Encoding UTF8
            return $s
        }
        function Get-Unpacked($Made, [string]$Phrase) {
            $dir = New-TestDestination
            if ($Phrase) { & $SevenZip x "-p$Phrase" "-o$dir" $Made.Path | Out-Null } else { & $SevenZip x "-o$dir" $Made.Path | Out-Null }
            return $dir
        }
    }

    It 'leaves them out of an unprotected Backup, and its manifests say so' {
        $made = New-Backup -Source (New-SecretStaging) -Destination (New-TestDestination) -Name 'open' -NoEncryption -SevenZip $SevenZip
        $dir = Get-Unpacked $made
        Join-Path $dir 'extras\dev-local-files.zip' | Should -Not -Exist
        Join-Path $dir 'extras\app-ssh.zip' | Should -Not -Exist
        Join-Path $dir 'secrets' | Should -Not -Exist
        Join-Path $dir 'extras\app-obs.zip' | Should -Exist
        @((Get-Content -LiteralPath (Join-Path $dir 'extras\manifest.json') -Raw | ConvertFrom-Json).Items | ForEach-Object Name) | Should -Be @('app-obs')
        (Get-Content -LiteralPath (Join-Path $dir 'hopover.json') -Raw | ConvertFrom-Json).includesPasswordsAndKeys | Should -BeFalse
        @($made.LeftOut) | Should -Be @('dev-local-files', 'app-ssh', 'secrets')
    }

    It 'leaves them out of an encrypted Backup made without them' {
        $made = New-Backup -Source (New-SecretStaging) -Destination (New-TestDestination) -Name 'locked, without' -Password (New-TestPassword 'correct horse battery') `
            -NoPasswordsAndKeys -SevenZip $SevenZip
        $dir = Get-Unpacked $made 'correct horse battery'
        Join-Path $dir 'extras\dev-local-files.zip' | Should -Not -Exist
        Join-Path $dir 'extras\app-ssh.zip' | Should -Not -Exist
        Join-Path $dir 'secrets' | Should -Not -Exist
        Join-Path $dir 'extras\app-obs.zip' | Should -Exist
        $manifest = Get-Content -LiteralPath (Join-Path $dir 'hopover.json') -Raw | ConvertFrom-Json
        $manifest.encrypted | Should -BeTrue
        $manifest.includesPasswordsAndKeys | Should -BeFalse
    }

    It 'keeps them in an encrypted Backup, whose hopover.json says it holds passwords and keys' {
        $made = New-Backup -Source (New-SecretStaging) -Destination (New-TestDestination) -Name 'locked' -Password (New-TestPassword 'correct horse battery') -SevenZip $SevenZip
        $dir = Get-Unpacked $made 'correct horse battery'
        Join-Path $dir 'extras\dev-local-files.zip' | Should -Exist
        Join-Path $dir 'secrets\settings\dev\npmrc' | Should -Exist
        (Get-Content -LiteralPath (Join-Path $dir 'hopover.json') -Raw | ConvertFrom-Json).includesPasswordsAndKeys | Should -BeTrue
        @($made.LeftOut).Count | Should -Be 0
    }

    It 'says an encrypted Backup holds passwords and keys when only its secrets part has any' {
        $s = New-TestStaging
        New-Item -ItemType Directory -Path (Join-Path $s 'secrets') | Out-Null
        Set-Content -LiteralPath (Join-Path $s 'secrets\env-user.json') -Value '{ "Variables": { "API_TOKEN": "a planted secret value" } }' -Encoding UTF8
        $made = New-Backup -Source $s -Destination (New-TestDestination) -Name 'env only' -Password (New-TestPassword 'correct horse battery') -SevenZip $SevenZip
        $dir = Get-Unpacked $made 'correct horse battery'
        (Get-Content -LiteralPath (Join-Path $dir 'hopover.json') -Raw | ConvertFrom-Json).includesPasswordsAndKeys | Should -BeTrue
    }
}

Describe 'Passwords and keys from this PC' {
    # The settings export and the extras, run for real in a child PowerShell whose profile (the
    # per-user folders, the environment variables, a dev root with one repo) holds known secret
    # values, captured once as New-Backup.ps1 captures an encrypted Backup that includes them.
    # Each Backup is then made from a copy of that staging tree, and every file of it, each file
    # inside its zip archives included, is searched for the values.
    BeforeAll {
        $Planted = [ordered]@{
            env        = 'PlantedEnvTokenValue0123456789abcdef'
            npm        = 'npm_PlantedNpmToken0123456789abcdefghij'
            git        = 'PlantedGitPassw0rd'
            ssh        = 'PLANTEDSSHKEYMATERIAL0123456789'
            dotenv     = 'PlantedDotEnvValue0123456789'
            mcpEnv     = 'PlantedMcpEnvValue0123456789'
            mcpHeader  = 'PlantedMcpHeaderValue0123456789'
            wifi       = 'PlantedWifiKey0123456789'
        }
        # Sign-in sessions, credential stores and cookies: never in any Backup.
        $Never = [ordered]@{
            claude  = 'PlantedClaudeSession0123456789'
            codex   = 'PlantedCodexAuth0123456789'
            cookies = 'PlantedChromeCookie0123456789'
        }
        $p = Join-Path $TestDrive 'secret-profile'
        foreach ($sub in 'home\.ssh', 'home\.claude', 'home\.codex', 'roaming', 'local\Google\Chrome\User Data\Default', 'temp', 'dev\proj', 'staging\data', 'netsh') {
            New-Item -ItemType Directory -Path (Join-Path $p $sub) -Force | Out-Null
        }
        $homeDir = Join-Path $p 'home'
        Set-Content -LiteralPath (Join-Path $homeDir '.npmrc') -Value "registry=https://registry.npmjs.org/`n//registry.npmjs.org/:_authToken=$($Planted.npm)" -Encoding ASCII
        Set-Content -LiteralPath (Join-Path $homeDir '.gitconfig') -Value "[user]`n`tname = Planted User`n[url ""https://planted-user:$($Planted.git)@example.invalid/""]`n`tinsteadOf = https://example.invalid/" -Encoding ASCII
        Set-Content -LiteralPath (Join-Path $homeDir '.ssh\id_ed25519') -Value "-----BEGIN OPENSSH PRIVATE KEY-----`n$($Planted.ssh)`n-----END OPENSSH PRIVATE KEY-----" -Encoding ASCII
        # MCP servers in ~\.claude.json: one with an env value, one with a header value.
        Set-Content -LiteralPath (Join-Path $homeDir '.claude.json') -Encoding ASCII -Value (ConvertTo-Json -Depth 6 -InputObject ([ordered]@{
            mcpServers = [ordered]@{
                'planted-stdio' = [ordered]@{ type = 'stdio'; command = 'npx'; args = @('planted-server'); env = [ordered]@{ PLANTED_API_KEY = $Planted.mcpEnv } }
                'planted-http'  = [ordered]@{ type = 'http'; url = 'https://example.invalid/mcp'; headers = [ordered]@{ Authorization = "Bearer $($Planted.mcpHeader)" } }
            } }))
        Set-Content -LiteralPath (Join-Path $homeDir '.claude\.credentials.json') -Value "{ ""claudeAiOauth"": { ""accessToken"": ""$($Never.claude)"" } }" -Encoding ASCII
        Set-Content -LiteralPath (Join-Path $homeDir '.codex\auth.json') -Value "{ ""tokens"": { ""access_token"": ""$($Never.codex)"" } }" -Encoding ASCII
        Set-Content -LiteralPath (Join-Path $p 'local\Google\Chrome\User Data\Default\Cookies') -Value $Never.cookies -Encoding ASCII
        # Its bookmarks, which every Backup carries (the browsers item), beside those cookies.
        Set-Content -LiteralPath (Join-Path $p 'local\Google\Chrome\User Data\Default\Bookmarks') -Encoding ASCII -Value (ConvertTo-Json -Depth 6 -InputObject ([ordered]@{
            roots = [ordered]@{ bookmark_bar = [ordered]@{ type = 'folder'; name = 'Bookmarks bar'; children = @([ordered]@{ type = 'url'; name = 'Planted'; url = 'https://example.invalid/planted' }) } } }))
        # A secret the redaction can't see (a bare value, no key or token shape), which only the
        # leak scan catches: it takes the file out of the exports, and a Backup with passwords and
        # keys keeps it with them.
        Set-Content -LiteralPath (Join-Path $homeDir '.wslconfig') -Value "[wsl2]`n# $($Planted.env)`nmemory=8GB" -Encoding ASCII
        # A saved Wi-Fi network, which netsh's stand-in exports with its key.
        $netshStore = Join-Path $p 'netsh'
        Set-Content -LiteralPath (Join-Path $netshStore 'Home.xml') -Encoding ASCII -Value ('<?xml version="1.0"?><WLANProfile xmlns="http://www.microsoft.com/networking/WLAN/profile/v1"><name>Home</name>' +
            '<SSIDConfig><SSID><name>Home</name></SSID></SSIDConfig><MSM><security><authEncryption><authentication>WPA2PSK</authentication><encryption>AES</encryption><useOneX>false</useOneX></authEncryption>' +
            "<sharedKey><keyType>passPhrase</keyType><protected>false</protected><keyMaterial>$($Planted.wifi)</keyMaterial></sharedKey></security></MSM></WLANProfile>")
        $netsh = Join-Path $root 'tests\fixtures\Stub-Netsh.ps1'
        # A file of the dev root's own, an extras item that holds no secret.
        Set-Content -LiteralPath (Join-Path $p 'dev\notes.txt') -Value 'not a secret' -Encoding ASCII
        $repo = Join-Path $p 'dev\proj'
        git -C $repo init -q 2>$null | Out-Null
        Set-Content -LiteralPath (Join-Path $repo '.gitignore') -Value '.env*' -Encoding ASCII
        $localName = '.env.' + [char]0x65E5 + [char]0x672C
        Set-Content -LiteralPath (Join-Path $repo $localName) -Value "API_KEY=$($Planted.dotenv)" -Encoding ASCII
        $envFile = Join-Path $p 'environment.json'
        Set-Content -LiteralPath $envFile -Encoding ASCII -Value (ConvertTo-Json -Depth 4 -InputObject ([ordered]@{
            User = [ordered]@{ HOPOVER_API_TOKEN = $Planted.env; EDITOR = 'notepad'; Path = 'C:\Tools' }; Machine = [ordered]@{} }))

        $Staging = Join-Path $p 'staging'
        $data = Join-Path $Staging 'data'
        Set-Content -LiteralPath (Join-Path $data 'config.json') -Encoding ASCII -Value (ConvertTo-Json -InputObject ([ordered]@{
            devRoot = (Join-Path $p 'dev'); repoDepth = 1; excludedTypeRoots = @(); appData = @{ include = @() } }))
        $saved = @{}
        $names = 'USERPROFILE', 'HOME', 'APPDATA', 'LOCALAPPDATA', 'TEMP', 'TMP', 'HOPOVER_OPTIONS', 'HOPOVER_DATA', 'HOPOVER_STUB_NETSH', 'PATH', 'HOPOVER_STUB_DOCKER_HANGS', 'HOPOVER_STUB_DOCKER_LOG'
        foreach ($k in $names) { $saved[$k] = [Environment]::GetEnvironmentVariable($k) }
        $env:USERPROFILE = $homeDir; $env:HOME = $homeDir; $env:APPDATA = Join-Path $p 'roaming'; $env:LOCALAPPDATA = Join-Path $p 'local'
        $env:TEMP = Join-Path $p 'temp'; $env:TMP = $env:TEMP; $env:HOPOVER_OPTIONS = $null; $env:HOPOVER_DATA = $null; $env:HOPOVER_STUB_NETSH = $netshStore
        # A docker that never answers, whatever this PC's own does: the export must end all the same.
        $dockerDir = Join-Path $p 'docker'
        New-Item -ItemType Directory -Path $dockerDir | Out-Null
        Copy-Item -LiteralPath (Join-Path $root 'tests\fixtures\Stub-Docker.ps1') -Destination (Join-Path $dockerDir 'docker.ps1')
        $env:PATH = "$dockerDir;$env:PATH"; $env:HOPOVER_STUB_DOCKER_HANGS = 'info'
        $env:HOPOVER_STUB_DOCKER_LOG = Join-Path $dockerDir 'calls.log'
        $shell = (Get-Process -Id $PID).Path
        $ErrorActionPreference = 'Continue'
        try {
            # The profile has no Startup folder, which .NET reports as an empty path.
            $StartupSeen = & $shell -NoProfile -Command "[Environment]::GetFolderPath('Startup')"
            $Exported = & $shell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'Export-Settings.ps1') -DataDir $data -SecretsDir (Join-Path $Staging 'secrets') -EnvFile $envFile -DockerSeconds 2 2>&1 | Out-String
            $Captured = $Exported
            $Captured += & $shell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'Backup-Extras.ps1') -DataDir $data -Destination (Join-Path $Staging 'extras') `
                -Only 'app-ssh,dev-local-files,wifi,browsers' -Include ($SecretOptional -join ',') -Netsh $netsh 2>&1 | Out-String
            # As New-Backup.ps1 runs the extras for a Backup with passwords and keys (-Include
            # $SecretOptional), above, and for one made without them, here.
            $WithoutExtras = Join-Path $p 'extras-without'
            $Captured += & $shell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'Backup-Extras.ps1') -DataDir $data -Destination $WithoutExtras `
                -Only 'app-ssh,dev-local-files,dev-root-files,wifi,browsers' -Include 'app-ssh,wifi' -Netsh $netsh -NoPasswordsAndKeys 2>&1 | Out-String
        } finally {
            foreach ($k in $names) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) }
        }

        # Every value of $Values that is anywhere in the Backup, read whole: the files, and the
        # files inside each zip archive.
        function Get-Unpacked($Made, [string]$Phrase) {
            $dir = New-TestDestination
            if ($Phrase) { & $SevenZip x "-p$Phrase" "-o$dir" $Made.Path | Out-Null } else { & $SevenZip x "-o$dir" $Made.Path | Out-Null }
            return $dir
        }
        function Find-PlantedIn([string]$Dir, $Values) {
            $copy = New-TestDestination
            Copy-Item -Path (Join-Path $Dir '*') -Destination $copy -Recurse -Force
            foreach ($zip in @(Get-ChildItem -LiteralPath $copy -Recurse -File -Filter *.zip)) {
                $into = "$($zip.FullName).contents"
                New-Item -ItemType Directory -Path $into | Out-Null
                # tar can skip a planted value solely because its file name isn't ASCII.
                Add-Type -AssemblyName System.IO.Compression.FileSystem
                [IO.Compression.ZipFile]::ExtractToDirectory($zip.FullName, $into)
            }
            $texts = @(Get-ChildItem -LiteralPath $copy -Recurse -File -Force | Where-Object Extension -NE '.zip' | ForEach-Object { [IO.File]::ReadAllText($_.FullName) })
            return @(foreach ($k in @($Values.Keys)) { if (@($texts | Where-Object { $_.Contains($Values[$k]) }).Count) { $k } })
        }
        function Find-Planted($Made, [string]$Phrase, $Values) { Find-PlantedIn (Get-Unpacked $Made $Phrase) $Values }
        function Copy-Staging { $d = New-TestDestination; Copy-Item -Path (Join-Path $Staging '*') -Destination $d -Recurse; return $d }
    }

    It 'exports the settings when Docker never answers, and says so in its listing' {
        $listing = Join-Path $Staging 'data\settings\dev\wsl-docker.md'
        $listing | Should -Exist -Because $Captured
        [IO.File]::ReadAllText($listing) | Should -Match "Docker didn't answer"
        @(Read-TextLines (Join-Path $dockerDir 'calls.log')).Count | Should -Be 1 -Because 'each question more would wait again'
        Join-Path $Staging 'data\settings\README.md' | Should -Exist -Because 'the export writes it last'
    }

    It 'captures each kind of password and key for an encrypted Backup that includes them' {
        Join-Path $Staging 'secrets\env-user.json' | Should -Exist -Because $Captured
        Join-Path $Staging 'secrets\settings\dev\npmrc' | Should -Exist -Because $Captured
        Join-Path $Staging 'secrets\settings\claude\mcp-servers.json' | Should -Exist -Because $Captured
        Join-Path $Staging 'extras\app-ssh.zip' | Should -Exist -Because $Captured
        Join-Path $Staging 'extras\dev-local-files.zip' | Should -Exist -Because $Captured
        Join-Path $Staging 'extras\wifi.zip' | Should -Exist -Because $Captured
    }

    It 'carries the browser bookmarks in a Backup without passwords and keys too, and never the cookies beside them' {
        Join-Path $WithoutExtras 'browsers.zip' | Should -Exist -Because $Captured
        Join-Path $Staging 'extras\browsers.zip' | Should -Exist -Because $Captured
        @(Find-PlantedIn $WithoutExtras $Never) | Should -Be @()
    }

    It 'lists the startup folders without an error when the user has none' {
        "$StartupSeen" | Should -BeNullOrEmpty -Because 'the scratch profile has no Startup folder'
        ($Exported -replace '\s+', ' ') | Should -Not -Match "Cannot bind argument to parameter 'LiteralPath'"
    }

    It 'keeps a file only the leak scan caught with them, and out of the exports' {
        Join-Path $Staging 'data\settings\dev\wslconfig' | Should -Not -Exist -Because $Captured
        (Get-Content -LiteralPath (Join-Path $Staging 'secrets\settings\dev\wslconfig') -Raw) | Should -Match ([regex]::Escape($Planted.env))
    }

    It 'archives none of the extras that hold them when told to leave them out, and the rest as before' {
        @(Get-ChildItem -LiteralPath $WithoutExtras -Filter *.zip | ForEach-Object Name | Sort-Object) | Should -Be @('browsers.zip', 'dev-root-files.zip') -Because $Captured
        $items = @((Get-Content -LiteralPath (Join-Path $WithoutExtras 'manifest.json') -Raw | ConvertFrom-Json).Items)
        @($items | Where-Object { $_.File } | ForEach-Object Name | Sort-Object) | Should -Be @('browsers', 'dev-root-files')
        @($items | Where-Object { -not $_.File } | ForEach-Object Name | Sort-Object) | Should -Be @('app-ssh', 'dev-local-files', 'wifi')
    }

    It 'puts them in an encrypted Backup, apart from the exports, which stay redacted' {
        $made = New-Backup -Source (Copy-Staging) -Destination (New-TestDestination) -Name 'with' -Password (New-TestPassword 'correct horse battery') -SevenZip $SevenZip
        Find-Planted $made 'correct horse battery' $Planted | Should -Be @($Planted.Keys)
        $exports = Join-Path $Staging 'data'
        $texts = @(Get-ChildItem -LiteralPath $exports -Recurse -File | ForEach-Object { [IO.File]::ReadAllText($_.FullName) })
        foreach ($k in @($Planted.Keys)) { @($texts | Where-Object { $_.Contains($Planted[$k]) }).Count | Should -Be 0 -Because "the exports never hold $k" }
        (Get-Content -LiteralPath (Join-Path $exports 'settings\dev\npmrc') -Raw) | Should -Match '<redacted>'
    }

    It 'never puts any of them in an unprotected Backup' {
        # Made from a staging tree that holds every one of them.
        $source = Copy-Staging
        @(Find-PlantedIn $source $Planted) | Should -Be @($Planted.Keys) -Because $Captured
        $made = New-Backup -Source $source -Destination (New-TestDestination) -Name 'open' -NoEncryption -SevenZip $SevenZip
        @(Find-Planted $made $null $Planted) | Should -Be @()
        Join-Path (Get-Unpacked $made) 'data\settings\dev\npmrc' | Should -Exist -Because 'the redacted exports still go in'
    }

    It 'leaves them out of an encrypted Backup made without them' {
        $source = Copy-Staging
        @(Find-PlantedIn $source $Planted) | Should -Be @($Planted.Keys) -Because $Captured
        $made = New-Backup -Source $source -Destination (New-TestDestination) -Name 'without' -Password (New-TestPassword 'correct horse battery') `
            -NoPasswordsAndKeys -SevenZip $SevenZip
        @(Find-Planted $made 'correct horse battery' $Planted) | Should -Be @()
    }

    It 'never captures sign-in sessions, credential stores or browser cookies, even then' {
        $made = New-Backup -Source (Copy-Staging) -Destination (New-TestDestination) -Name 'sessions' -Password (New-TestPassword 'correct horse battery') -SevenZip $SevenZip
        # The same Backup holds every password and key planted: capture ran, and left these out.
        @(Find-Planted $made 'correct horse battery' $Planted) | Should -Be @($Planted.Keys)
        @(Find-Planted $made 'correct horse battery' $Never) | Should -Be @()
    }
}

Describe 'The password and 7-Zip''s command line' {
    # A stand-in 7-Zip that records its arguments and its standard input, and creates the .7z it
    # was asked for. Any program on the PC can read another's command line, but not its input.
    BeforeAll {
        $standIn = Join-Path $TestDrive 'standin'
        New-Item -ItemType Directory -Path $standIn | Out-Null
        $cmd = @(
            '@echo off'
            'echo %*>>"%~dp0args.txt"'
            'findstr "^" >>"%~dp0stdin.txt"'
            'for %%a in (%*) do if /i "%%~xa"==".7z" type nul >"%%~a"'
            'exit /b 0'
        )
        Set-Content -LiteralPath (Join-Path $standIn '7z.cmd') -Value $cmd -Encoding ASCII
        $secret = 'Tr0ub4dor-and-3'
        $made = New-Backup -Source (New-TestStaging) -Destination (New-TestDestination) -Name 'standin' -Password (New-TestPassword $secret) -SevenZip (Join-Path $standIn '7z.cmd')
        $null = Test-Backup -Path $made.Path -Password (New-TestPassword $secret) -SevenZip (Join-Path $standIn '7z.cmd')
    }

    It 'gives 7-Zip the password on standard input, when making and when testing a Backup' {
        @(Get-Content -LiteralPath (Join-Path $standIn 'stdin.txt') | Where-Object { $_ -eq $secret }).Count | Should -Be 2
    }

    It 'never puts the password on 7-Zip''s command line' {
        $args7z = Get-Content -LiteralPath (Join-Path $standIn 'args.txt') -Raw
        $args7z | Should -Match '\ba\b.*-mhe=on'
        $args7z | Should -Not -Match ([regex]::Escape($secret))
    }

    It 'passes no -p when testing a Backup, where a bare -p would mean an empty password' {
        $testLine = @(Get-Content -LiteralPath (Join-Path $standIn 'args.txt') | Where-Object { $_ -match '^t ' })
        $testLine.Count | Should -Be 1
        $testLine[0] | Should -Not -Match '(^| )-p'
    }
}

Describe 'Find-Backup' {
    BeforeAll {
        $tree = Join-Path $TestDrive 'find'
        foreach ($d in 'E\Hopover', 'E\deep\a\b\c', 'F') { New-Item -ItemType Directory -Path (Join-Path $tree $d) -Force | Out-Null }
        [IO.File]::WriteAllBytes((Join-Path $tree 'E\Hopover\Laptop 2026-11-20.hopover.7z'), (New-Object byte[] 1000))
        [IO.File]::WriteAllBytes((Join-Path $tree 'F\Desktop.hopover.7z.001'), (New-Object byte[] 4000))
        [IO.File]::WriteAllBytes((Join-Path $tree 'F\Desktop.hopover.7z.002'), (New-Object byte[] 1500))
        [IO.File]::WriteAllBytes((Join-Path $tree 'F\photos.7z'), (New-Object byte[] 10))
        # Beside the pieces, but not pieces of that Backup: a copy and another program's split archive.
        [IO.File]::WriteAllBytes((Join-Path $tree 'F\Desktop.hopover.7z.bak'), (New-Object byte[] 300))
        [IO.File]::WriteAllBytes((Join-Path $tree 'F\photos.7z.001'), (New-Object byte[] 10))
        # -Depth 2 reaches files two folders below a root, and no further.
        [IO.File]::WriteAllBytes((Join-Path $tree 'E\deep\a\At the edge.hopover.7z'), (New-Object byte[] 10))
        [IO.File]::WriteAllBytes((Join-Path $tree 'E\deep\a\b\Just too deep.hopover.7z'), (New-Object byte[] 10))
        $found = @(Find-Backup -Root (Join-Path $tree 'E'), (Join-Path $tree 'F') -Depth 2)
    }

    It 'lists each Backup once by name, a split one by its first piece with the size of all of them' {
        @($found | ForEach-Object Name | Sort-Object) | Should -Be @('At the edge', 'Desktop', 'Laptop 2026-11-20')
        $split = $found | Where-Object Name -eq 'Desktop'
        $split.Path | Should -Be (Join-Path $tree 'F\Desktop.hopover.7z.001')
        $split.Split | Should -BeTrue
        $split.Size | Should -Be 5500
        ($found | Where-Object Name -eq 'Laptop 2026-11-20').Size | Should -Be 1000
    }

    It 'skips other .7z files, later pieces, and anything deeper than -Depth' {
        @($found).Count | Should -Be 3
    }

    It 'lists a Backup two places reach once, newest first' {
        (Get-Item -LiteralPath (Join-Path $tree 'F\Desktop.hopover.7z.001')).LastWriteTime = (Get-Date).AddDays(-1)
        (Get-Item -LiteralPath (Join-Path $tree 'E\Hopover\Laptop 2026-11-20.hopover.7z')).LastWriteTime = (Get-Date)
        $places = @([pscustomobject]@{ Path = (Join-Path $tree 'F'); Depth = 0 }, [pscustomobject]@{ Path = $tree; Depth = 2 }, [pscustomobject]@{ Path = (Join-Path $tree 'E'); Depth = 1 })
        @(Find-BackupInPlaces $places | ForEach-Object Name) | Should -Be @('Laptop 2026-11-20', 'Desktop')
    }
}

Describe 'Get-BackupSearchPlaces' {
    BeforeAll {
        $saved = $env:OneDrive
        $env:OneDrive = Join-Path $TestDrive 'OneDrive'
        $start = Join-Path $TestDrive 'usb\Hopover'
        try { $places = @(Get-BackupSearchPlaces $start) } finally { $env:OneDrive = $saved }
        function Get-Depth([string]$Path) { @($places | Where-Object { $_.Path.TrimEnd('\') -eq $Path.TrimEnd('\') } | ForEach-Object Depth) }
    }

    It 'looks at the root and the Hopover folder of the Windows drive' {
        Get-Depth "$env:SystemDrive\" | Should -Be @(0)
        Get-Depth "$env:SystemDrive\Hopover" | Should -Be @(1)
    }

    It 'looks two folders into Desktop, Documents and the OneDrive folder' {
        Get-Depth ([Environment]::GetFolderPath('Desktop', 'DoNotVerify')) | Should -Be @(2)
        Get-Depth ([Environment]::GetFolderPath('MyDocuments', 'DoNotVerify')) | Should -Be @(2)
        Get-Depth (Join-Path $TestDrive 'OneDrive') | Should -Be @(2)
    }

    It 'looks in Downloads' {
        @($places | Where-Object { $_.Path -match 'Downloads' -and $_.Depth -eq 2 }).Count | Should -BeGreaterThan 0
    }

    It 'looks in the folder Hopover started from, and beside it, where the Backup sits next to its copy of Hopover' {
        Get-Depth $start | Should -Be @(1)
        Get-Depth (Join-Path $TestDrive 'usb') | Should -Be @(0)
    }
}

Describe 'Get-BackupSearchPlaces in the synced folders Back up suggests' {
    BeforeAll {
        # Drives as [IO.DriveInfo] gives them (only the members the search reads), and a Dropbox
        # account in Dropbox's own info.json, under a LOCALAPPDATA of the test's own.
        function New-SearchDrive([string]$Root, [string]$Label, [string]$Type = 'Fixed') {
            [pscustomobject]@{ RootDirectory = [pscustomobject]@{ FullName = $Root }; VolumeLabel = $Label; DriveType = $Type; IsReady = $true }
        }
        $savedLocal = $env:LOCALAPPDATA; $savedRoaming = $env:APPDATA
        $env:LOCALAPPDATA = Join-Path $TestDrive 'local'; $env:APPDATA = Join-Path $TestDrive 'roaming'
        $dropbox = Join-Path $TestDrive 'Dropbox (Personal)'
        New-Item -ItemType Directory -Path (Join-Path $env:LOCALAPPDATA 'Dropbox'), $dropbox -Force | Out-Null
        $info = [ordered]@{ personal = [ordered]@{ path = $dropbox; host = 1 } } | ConvertTo-Json -Depth 3
        [IO.File]::WriteAllText((Join-Path $env:LOCALAPPDATA 'Dropbox\info.json'), $info)
        # A damaged info.json in the other place Dropbox may keep it stops nothing.
        New-Item -ItemType Directory -Path (Join-Path $env:APPDATA 'Dropbox') -Force | Out-Null
        [IO.File]::WriteAllText((Join-Path $env:APPDATA 'Dropbox\info.json'), '{ not json')
        $drives = @((New-SearchDrive 'C:\' 'Windows'), (New-SearchDrive 'Q:\' 'Google Drive'), (New-SearchDrive 'G:\' 'STICK' 'Removable'))
        try { $places = @(Get-BackupSearchPlaces -Drives $drives) } finally { $env:LOCALAPPDATA = $savedLocal; $env:APPDATA = $savedRoaming }
        function Get-Depth([string]$Path) { @($places | Where-Object { $_.Path.TrimEnd('\') -eq $Path.TrimEnd('\') } | ForEach-Object Depth) }
    }

    It 'looks in My Drive''s Hopover Backups folder on a Google Drive drive, one folder deep' {
        Get-Depth 'Q:\My Drive\Hopover Backups' | Should -Be @(1)
    }

    It 'looks in each Dropbox account''s Hopover Backups folder, one folder deep' {
        Get-Depth (Join-Path $dropbox 'Hopover Backups') | Should -Be @(1)
    }

    It 'still looks at the root and the Hopover folder of every drive it is given, and in My Drive only on a Google Drive drive' {
        foreach ($root in 'C:\', 'Q:\', 'G:\') {
            Get-Depth $root | Should -Be @(0)
            Get-Depth ($root + 'Hopover') | Should -Be @(1)
        }
        @($places | Where-Object { $_.Path -like 'C:\My Drive*' -or $_.Path -like 'G:\My Drive*' }).Count | Should -Be 0 -Because 'only a Google Drive drive has My Drive'
    }
}

Describe 'A Backup made here, opened by the Linux Backup module' {
    BeforeAll {
        $phrase = "p$([char]0x00E4)ssw$([char]0x00F6)rd-$([char]0x65E5)$([char]0x672C)"
        $staging = New-TestStaging
        [IO.File]::WriteAllText((Join-Path $staging "data\settings\windows\Caf$([char]0x00E9).txt"), 'accented file name', $Utf8)
        $made = New-Backup -Source $staging -Destination (New-TestDestination) -Name 'Cross PC' -Password (New-TestPassword $phrase) -SevenZip $SevenZip
        $restoreRoot = Join-Path $TestDrive 'linux-restore'
        $unpacked = Invoke-LinuxModule @('unpack', $made.Path, '--restore-root', $restoreRoot) (New-TestPassword $phrase)
    }

    It 'unpacks it with a non-ASCII password into a folder named after it' {
        $unpacked.result | Should -Be 'ok'
        $unpacked.folder | Should -Be (Join-Path $restoreRoot 'Cross PC')
    }

    It 'yields the same hopover.json' {
        $here = Read-BackupManifest -Path $made.Path -Password (New-TestPassword $phrase) -SevenZip $SevenZip
        [IO.File]::ReadAllText((Join-Path $unpacked.folder 'hopover.json')) | Should -BeExactly $here.Raw
        $unpacked.manifest.computerName | Should -Be $env:COMPUTERNAME
        $unpacked.manifest.formatVersion | Should -Be $BackupFormatVersion
    }

    It 'yields the same file list, every file whole' {
        $files = @(Get-TreeHashes $unpacked.folder)
        $files | Should -Be @(Get-TreeHashes $staging)
        $files -match "Caf$([char]0x00E9)\.txt" | Should -Not -BeNullOrEmpty
    }

    It 'tests it, and refuses a wrong password' {
        (Invoke-LinuxModule @('test', $made.Path) (New-TestPassword $phrase)).result | Should -Be 'ok'
        (Invoke-LinuxModule @('test', $made.Path) (New-TestPassword 'not the password')).result | Should -Be 'wrong-password'
    }

    It 'finds it by name' {
        $found = Invoke-LinuxModule @('find', (Split-Path -Parent $made.Path))
        $found.name | Should -Be 'Cross PC'
        $found.path | Should -Be $made.Path
    }
}

Describe 'A Backup made by the Linux Backup module, opened here' {
    BeforeAll {
        $phrase = "p$([char]0x00E4)ssw$([char]0x00F6)rd-$([char]0x65E5)$([char]0x672C)"
        $staging = New-TestStaging
        New-Item -ItemType Directory -Path (Join-Path $staging 'data\settings\vscode'), (Join-Path $staging 'secrets') | Out-Null
        [IO.File]::WriteAllText((Join-Path $staging "data\settings\vscode\Caf$([char]0x00E9).json"), '{ "editor.fontSize": 14 }', $Utf8)
        [IO.File]::WriteAllText((Join-Path $staging 'secrets\env-user.json'), '{ "API_TOKEN": "planted-secret-value" }', $Utf8)
        $destination = New-TestDestination
        $made = Invoke-LinuxModule @('make', $staging, '--destination', $destination, '--name', 'Linux PC') (New-TestPassword $phrase)
    }

    It 'makes it with a non-ASCII password' {
        $made.result | Should -Be 'ok' -Because ($made | ConvertTo-Json -Compress)
        $made.path | Should -Be (Join-Path $destination 'Linux PC.hopover.7z')
    }

    It 'opens here with that password, and its hopover.json says it was made on Linux' {
        $read = Read-BackupManifest -Path $made.path -Password (New-TestPassword $phrase) -SevenZip $SevenZip
        $read.Result | Should -Be 'ok'
        $read.Manifest.sourceOs | Should -Be 'linux'
        $read.Manifest.formatVersion | Should -Be $BackupFormatVersion
        $read.Manifest.includesPasswordsAndKeys | Should -BeTrue
        @($read.Manifest.groups) | Should -Be @('settings')
    }

    It 'tests it, and refuses a wrong password' {
        (Test-Backup -Path $made.path -Password (New-TestPassword $phrase) -SevenZip $SevenZip).Result | Should -Be 'ok'
        (Test-Backup -Path $made.path -Password (New-TestPassword 'not the password') -SevenZip $SevenZip).Result | Should -Be 'wrong-password'
    }

    It 'unpacks here with the same file list, every file whole' {
        $restoreRoot = Join-Path $TestDrive 'windows-restore'
        $out = Expand-Backup -Path $made.path -Password (New-TestPassword $phrase) -RestoreRoot $restoreRoot -SevenZip $SevenZip
        $files = @(Get-TreeHashes $out.Folder)
        $files | Should -Be @(Get-TreeHashes $staging)
        $files -match "Caf$([char]0x00E9)\.json" | Should -Not -BeNullOrEmpty
        $files -match '^secrets\\env-user\.json ' | Should -Not -BeNullOrEmpty
    }
}

Describe 'Get-HopoverVersion' {
    # The release zip is `git archive` of the tag, which fills lib\version.txt's $Format:...$
    # placeholder with the tag. A clone keeps the placeholder and asks git instead.
    BeforeEach {
        $tool = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path (Join-Path $tool 'lib') | Out-Null
        Set-Content -LiteralPath (Join-Path $tool 'VERSION') -Value '0.2.0' -Encoding ASCII
    }

    It 'reads the version git archive wrote into lib\version.txt' {
        Set-Content -LiteralPath (Join-Path $tool 'lib\version.txt') -Value 'v0.2.6' -Encoding ASCII
        Get-HopoverVersion -Root $tool | Should -BeExactly 'v0.2.6'
    }

    It 'falls back to the VERSION line when the placeholder was never filled and there is no git' {
        Set-Content -LiteralPath (Join-Path $tool 'lib\version.txt') -Value '$Format:%(describe:tags=true)$' -Encoding ASCII
        Get-HopoverVersion -Root $tool | Should -BeExactly '0.2.0'
    }

    It 'falls back when git archive filled the placeholder with nothing (no tag to describe)' {
        Set-Content -LiteralPath (Join-Path $tool 'lib\version.txt') -Value '' -Encoding ASCII
        Get-HopoverVersion -Root $tool | Should -BeExactly '0.2.0'
    }

    It 'has git fill lib\version.txt when the release zip is made' {
        Push-Location $root
        try { (git check-attr export-subst -- lib/version.txt) | Should -BeExactly 'lib/version.txt: export-subst: set' } finally { Pop-Location }
        (Get-Content -LiteralPath (Join-Path $root 'lib\version.txt') -Raw).Trim() | Should -BeExactly '$Format:%(describe:tags=true)$'
    }
}

Describe 'The bundled 7zr.exe''s licence notice' {
    It 'is 7-Zip''s licence for the pinned version, with where its source is and the LGPL' {
        $notice = [IO.File]::ReadAllText((Join-Path $root 'lib\7zr-license.txt'))
        $notice | Should -Match ([regex]::Escape("7-Zip $($Pin.version)"))
        $source = "https://github.com/ip7z/7zip/releases/download/$($Pin.version)/7z$($Pin.version -replace '\.', '')-src.7z"
        $notice | Should -Match ([regex]::Escape($source))
        $notice | Should -Match 'GNU LESSER GENERAL PUBLIC LICENSE\s+Version 2\.1'
        $notice | Should -Match 'the "GNU LGPL" for all other files'
    }

    It 'is committed, while a bundled 7zr.exe is kept out of commits' {
        git -C $root check-ignore -q 'lib/7zr.exe'
        $LASTEXITCODE | Should -Be 0 -Because '.gitignore keeps a downloaded 7zr.exe out'
        # --no-index: check-ignore skips a tracked file otherwise, whatever the rules say.
        git -C $root check-ignore -q --no-index 'lib/7zr-license.txt'
        $LASTEXITCODE | Should -Be 1 -Because 'the notice is text, committed'
    }
}

Describe 'Get-SevenZip' {
    BeforeEach {
        $cache = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        # No bundled copy, unless a test puts one there: a clone's own lib\7zr.exe stays out of it.
        $bundle = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $bundle | Out-Null
        # A pin whose download can't happen: a test that uses it shows nothing was downloaded.
        $offline = [pscustomobject]@{ version = $Pin.version; url = 'https://127.0.0.1:9/7zr.exe'; sha256 = $Pin.sha256 }
    }

    It 'runs the bundled 7zr.exe beside the scripts when its hash matches the pin, and downloads nothing' {
        Copy-Item -LiteralPath $SevenZip -Destination (Join-Path $bundle '7zr.exe')
        $exe = Get-SevenZip -CacheDir $cache -BundleDir $bundle -Pin $offline
        $exe | Should -Be (Join-Path $bundle '7zr.exe')
        Test-Path -LiteralPath $cache | Should -BeFalse
    }

    It 'refuses a bundled copy that differs from the pin, says so, and uses the cached copy' {
        [IO.File]::WriteAllText((Join-Path $bundle '7zr.exe'), 'tampered')
        New-Item -ItemType Directory -Path $cache | Out-Null
        Copy-Item -LiteralPath $SevenZip -Destination (Join-Path $cache "7zr-$($Pin.version).exe")
        $out = @(Get-SevenZip -CacheDir $cache -BundleDir $bundle -Pin $offline 3>&1)
        @($out | Where-Object { $_ -is [string] }) | Should -Be @(Join-Path $cache "7zr-$($Pin.version).exe")
        "$(@($out | Where-Object { $_ -is [System.Management.Automation.WarningRecord] }))" | Should -Match 'Refused .*7zr\.exe.*SHA-256'
    }

    It 'looks for the bundled copy beside lib\Backup.ps1 when not told where' {
        $lib = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $lib | Out-Null
        Copy-Item -LiteralPath (Join-Path $root 'lib\Backup.ps1') -Destination $lib
        Copy-Item -LiteralPath $SevenZip -Destination (Join-Path $lib '7zr.exe')
        . (Join-Path $lib 'Backup.ps1')
        Get-SevenZip -CacheDir $cache -Pin $offline | Should -Be (Join-Path $lib '7zr.exe')
    }

    It 'names the refused bundled copy and the refused download when the download differs too' {
        [IO.File]::WriteAllText((Join-Path $bundle '7zr.exe'), 'tampered')
        $bad = [pscustomobject]@{ version = $Pin.version; url = $Pin.url; sha256 = ('0' * 64) }
        { Get-SevenZip -CacheDir $cache -BundleDir $bundle -Pin $bad 3>$null } | Should -Throw "*$bundle*7zr.exe*SHA-256*$($Pin.url)*SHA-256*"
    }

    It 'names the refused bundled copy and the failed download when it has neither' {
        [IO.File]::WriteAllText((Join-Path $bundle '7zr.exe'), 'tampered')
        { Get-SevenZip -CacheDir $cache -BundleDir $bundle -Pin $offline 3>$null } | Should -Throw '*7zr.exe*SHA-256*127.0.0.1*'
    }

    It 'downloads the pinned 7zr.exe into the cache and returns it when its hash matches' {
        $exe = Get-SevenZip -CacheDir $cache -BundleDir $bundle
        $exe | Should -Exist
        (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash | Should -Be $Pin.sha256
        (cmd /c "`"$exe`" 2>&1" | Out-String) | Should -Match ([regex]::Escape("7-Zip (r) $($Pin.version)"))
    }

    It 'refuses a download whose hash differs from the pin, and keeps nothing' {
        $bad = [pscustomobject]@{ version = $Pin.version; url = $Pin.url; sha256 = ('0' * 64) }
        { Get-SevenZip -CacheDir $cache -BundleDir $bundle -Pin $bad } | Should -Throw '*SHA-256*'
        @(Get-ChildItem -LiteralPath $cache -Recurse -File -ErrorAction SilentlyContinue).Count | Should -Be 0
    }

    It 'replaces a cached copy that no longer matches the pin' {
        $exe = Get-SevenZip -CacheDir $cache -BundleDir $bundle
        [IO.File]::WriteAllText($exe, 'tampered')
        $again = Get-SevenZip -CacheDir $cache -BundleDir $bundle
        (Get-FileHash -LiteralPath $again -Algorithm SHA256).Hash | Should -Be $Pin.sha256
    }
}
