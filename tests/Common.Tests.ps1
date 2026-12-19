# Pester 6 tests for lib\Common.ps1. CI runs them in Windows PowerShell 5.1 and PowerShell 7:
#
#     Invoke-Pester -Path tests -CI

BeforeAll {
    . (Join-Path (Split-Path -Parent $PSScriptRoot) 'lib\Common.ps1')
}

Describe 'Read-JsonFile' {
    It 'reads a relative path from PowerShell''s location, not the process''s folder' {
        $dir = Join-Path $TestDrive 'json-here'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        [IO.File]::WriteAllText((Join-Path $dir 'here.json'), '{ "name": "here" }', $Utf8)
        Push-Location $dir
        try { (Read-JsonFile 'here.json').name | Should -Be 'here' } finally { Pop-Location }
    }

    It 'reads UTF-8 without a BOM as UTF-8 in Windows PowerShell 5.1 too' {
        $phone = 'Sam' + [char]0x2019 + 's Phone'
        $file = Join-Path $TestDrive 'utf8.json'
        [IO.File]::WriteAllText($file, (ConvertTo-Json -InputObject @{ name = $phone }), $Utf8)
        (Read-JsonFile $file).name | Should -Be $phone
    }

    It 'is how every script reads JSON: none pipes Get-Content with no encoding into ConvertFrom-Json' {
        # Windows PowerShell 5.1's Get-Content reads a file with no BOM in the ANSI code page.
        $root = Split-Path -Parent $PSScriptRoot
        $files = @(git -C $root ls-files -- '*.ps1' | Where-Object { $_ -notlike 'tests/*' })
        $files.Count | Should -BeGreaterThan 0
        $found = foreach ($f in $files) {
            Select-String -LiteralPath (Join-Path $root $f) -Pattern 'Get-Content\b[^|\r\n]*\|\s*ConvertFrom-Json' |
                Where-Object { $_.Line -notmatch 'Get-Content\b[^|\r\n]*-Encoding' } |
                ForEach-Object { "${f}:$($_.LineNumber)" }
        }
        @($found) | Should -BeNullOrEmpty
    }
}

Describe 'Split-List' {
    It 'splits the single "a,b" string powershell -File passes' {
        Split-List @('winget, choco,,npm ') | Should -Be @('winget', 'choco', 'npm')
    }

    It 'drops the empty string an unset list parameter passes' {
        @(Split-List @('')).Count | Should -Be 0
    }
}

Describe 'Get-Options' {
    # Each test gets its own data folder and its own per-user app-data folder.
    BeforeEach {
        $dir = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $appData = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $dir, (Join-Path $appData 'Hopover') | Out-Null
        $savedLocalAppData = $env:LOCALAPPDATA
        $env:LOCALAPPDATA = $appData
        $optionsFile = Join-Path $appData 'Hopover\options.json'
        Remove-Item Env:\HOPOVER_OPTIONS -ErrorAction SilentlyContinue
    }
    AfterEach { $env:LOCALAPPDATA = $savedLocalAppData; Remove-Item Env:\HOPOVER_OPTIONS -ErrorAction SilentlyContinue }

    It 'returns the defaults when neither options.json nor config.json exists' {
        $opt = Get-Options $dir
        $opt['_exists'] | Should -BeFalse
        $opt['repoDepth'] | Should -Be 3
        $opt['devRoot'] | Should -Be 'C:\dev'
        @($opt['wipedDrives']).Count | Should -Be 0
    }

    It 'names the data folder''s config.json as the file to edit when neither exists, since it survives the wipe' {
        (Get-Options $dir)['_file'] | Should -Be (Join-Path $dir 'config.json')
    }

    It 'names options.json as the file to edit when there is no data folder' {
        (Get-Options '')['_file'] | Should -Be $optionsFile
    }

    It 'skips $schema and _comment keys, inside sections too' {
        Set-Content -LiteralPath $optionsFile -Value '{ "$schema": "x", "_comment": "y", "repoDepth": 5, "linux": { "aur": "never", "_aur": "z", "$id": "w" } }' -Encoding UTF8
        $opt = Get-Options $dir
        $opt['repoDepth'] | Should -Be 5
        $opt.Contains('$schema') | Should -BeFalse
        $opt.Contains('_comment') | Should -BeFalse
        $opt['linux']['aur'] | Should -Be 'never'
        $opt['linux'].Contains('_aur') | Should -BeFalse
        $opt['linux'].Contains('$id') | Should -BeFalse
    }

    It 'reads options.json from the per-user Hopover folder over the defaults' {
        Set-Content -LiteralPath $optionsFile -Value '{ "repoDepth": 7, "linux": { "aur": "never" } }' -Encoding UTF8
        $opt = Get-Options $dir
        $opt['repoDepth'] | Should -Be 7
        $opt['linux']['aur'] | Should -Be 'never'
        $opt['linux']['nodeMajor'] | Should -Be 24
        $opt['_exists'] | Should -BeTrue
        $opt['_file'] | Should -Be $optionsFile
    }

    It 'reads the options file HOPOVER_OPTIONS names instead of this account''s, as the elevated helper does' {
        # The helper runs as whoever approved the prompt: their own options.json is not the user's.
        Set-Content -LiteralPath $optionsFile -Value '{ "devRoot": "E:\\admin" }' -Encoding UTF8
        $users = Join-Path $dir 'users-options.json'
        Set-Content -LiteralPath $users -Value '{ "devRoot": "D:\\work" }' -Encoding UTF8
        $env:HOPOVER_OPTIONS = $users
        Get-OptionsPath | Should -Be $users
        (Get-Options $dir)['devRoot'] | Should -Be 'D:\work'
    }

    It 'reads back a non-ASCII path Set-OptionsValue wrote, in Windows PowerShell 5.1 too' {
        # Set-OptionsValue writes UTF-8 with no BOM, which 5.1's Get-Content reads as ANSI.
        $folder = 'D:\Caf' + [char]0x00E9 + [char]0x2019 + 's Backups'
        Set-OptionsValue 'devRoot' $folder
        (Get-Options $dir)['devRoot'] | Should -BeExactly $folder
    }

    It 'falls back to USERPROFILE\AppData\Local when LOCALAPPDATA is unset' {
        $env:LOCALAPPDATA = ''
        Get-OptionsPath | Should -Be (Join-Path $env:USERPROFILE 'AppData\Local\Hopover\options.json')
    }

    It 'reads a data folder''s config.json when there is no options.json' {
        Set-Content -LiteralPath (Join-Path $dir 'config.json') -Value '{ "devRoot": "D:\\code", "repoDepth": 5 }' -Encoding UTF8
        $opt = Get-Options $dir
        $opt['devRoot'] | Should -Be 'D:\code'
        $opt['repoDepth'] | Should -Be 5
        $opt['_exists'] | Should -BeTrue
        $opt['_file'] | Should -Be (Join-Path $dir 'config.json')
    }

    It 'layers options.json over config.json, so config.json keys options.json lacks still apply' {
        Set-Content -LiteralPath (Join-Path $dir 'config.json') -Value '{ "devRoot": "D:\\code", "repoDepth": 5, "linux": { "aur": "never", "nodeMajor": 22 } }' -Encoding UTF8
        Set-Content -LiteralPath $optionsFile -Value '{ "repoDepth": 2, "linux": { "aur": "auto" } }' -Encoding UTF8
        $opt = Get-Options $dir
        $opt['repoDepth'] | Should -Be 2
        $opt['devRoot'] | Should -Be 'D:\code'
        $opt['linux']['aur'] | Should -Be 'auto'
        $opt['linux']['nodeMajor'] | Should -Be 22
        $opt['_file'] | Should -Be $optionsFile
    }
}

Describe 'Script parameters over Options' {
    # Restore.ps1 -List names the dev root it settled on in the repos step's text.
    BeforeEach {
        $dir = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $appData = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $dir, (Join-Path $appData 'Hopover') | Out-Null
        $savedLocalAppData = $env:LOCALAPPDATA
        $env:LOCALAPPDATA = $appData
        Set-Content -LiteralPath (Join-Path $appData 'Hopover\options.json') -Value '{ "devRoot": "D:\\from-options" }' -Encoding UTF8
        $restore = Join-Path (Split-Path -Parent $PSScriptRoot) 'Restore.ps1'
    }
    AfterEach { $env:LOCALAPPDATA = $savedLocalAppData }

    It 'uses the Options when no parameter is given' {
        $steps = & $restore -List -AsJson -DataDir $dir | ConvertFrom-Json
        @($steps | Where-Object { $_.name -eq 'repos' })[0].text | Should -Be 'Clone repos into D:\from-options'
    }

    It 'lets a parameter win over the Options' {
        $steps = & $restore -List -AsJson -DataDir $dir -DevRoot 'E:\from-parameter' | ConvertFrom-Json
        @($steps | Where-Object { $_.name -eq 'repos' })[0].text | Should -Be 'Clone repos into E:\from-parameter'
    }
}

Describe 'Get-WipedDrives' {
    It 'always counts the Windows drive, even when the list is empty' {
        $system = $env:SystemDrive.Substring(0, 1).ToUpper()
        @(Get-WipedDrives @{ wipedDrives = @() }) | Should -BeExactly @($system)
    }

    It 'adds the listed drives once each, upper-case, whatever way they are written' {
        $system = $env:SystemDrive.Substring(0, 1).ToUpper()
        $drives = @(Get-WipedDrives @{ wipedDrives = @('d', 'D:', 'e:\', "$($system.ToLower()):") })
        $drives | Should -BeExactly @($system, 'D', 'E')
    }

    It 'drops entries that are not a single drive letter' {
        $system = $env:SystemDrive.Substring(0, 1).ToUpper()
        $drives = @(Get-WipedDrives @{ wipedDrives = @('D:\Games', 'DE', '', '  ', '1', 'f') })
        $drives | Should -BeExactly @($system, 'F')
    }
}

Describe 'Read-JsonList' {
    It 'yields each element of a top-level JSON array' {
        $file = Join-Path $TestDrive 'list.json'
        Set-Content -LiteralPath $file -Value '[{"Id":"a"},{"Id":"b"}]' -Encoding UTF8
        @(Read-JsonList $file).Count | Should -Be 2
    }

    It 'returns an empty array for a missing file' {
        @(Read-JsonList (Join-Path $TestDrive 'missing.json')).Count | Should -Be 0
    }
}
