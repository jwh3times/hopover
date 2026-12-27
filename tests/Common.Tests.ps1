# Pester 6 tests for lib\Common.ps1. CI runs them in Windows PowerShell 5.1 and PowerShell 7:
#
#     Invoke-Pester -Path tests -CI

BeforeAll {
    . (Join-Path (Split-Path -Parent $PSScriptRoot) 'lib\Common.ps1')
}

Describe 'Invoke-Docker' {
    BeforeAll {
        $stub = Join-Path $PSScriptRoot 'fixtures\Stub-Docker.ps1'
    }
    It 'gives the lines Docker printed' {
        $r = Invoke-Docker 'volume', 'ls', '--format', '{{.Name}}  {{.Driver}}' -Docker $stub
        $r.State | Should -Be 'ok'
        $r.Lines | Should -Contain 'data'
    }
    It 'tells a Docker that isn''t installed from one that isn''t running' {
        (Invoke-Docker 'info' -Docker 'no-such-docker').State | Should -Be 'missing'
        (Invoke-Docker 'ps' -Docker $stub).State | Should -Be 'failed'
    }
    # A shim, as some package managers install, starts the real client: both must go.
    It 'stops waiting for an answer that never comes, leaving neither the client nor what it started' {
        $dir = Join-Path $TestDrive 'shim'
        New-Item -ItemType Directory -Path $dir | Out-Null
        $shim = Join-Path $dir 'docker.cmd'
        $shell = (Get-Process -Id $PID).Path
        [IO.File]::WriteAllText($shim, "@""$shell"" -NoProfile -ExecutionPolicy Bypass -File ""$stub"" %*`r`n")
        $log = Join-Path $dir 'calls.log'
        $names = 'HOPOVER_STUB_DOCKER_HANGS', 'HOPOVER_STUB_DOCKER_LOG'
        $saved = @{}
        foreach ($k in $names) { $saved[$k] = [Environment]::GetEnvironmentVariable($k) }
        try {
            $env:HOPOVER_STUB_DOCKER_HANGS = 'info'; $env:HOPOVER_STUB_DOCKER_LOG = $log
            $clock = [Diagnostics.Stopwatch]::StartNew()
            $global:LASTEXITCODE = 7
            $r = Invoke-Docker 'info' -Docker $shim -Seconds 8
        } finally { foreach ($k in $names) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) } }
        $r.State | Should -Be 'no-answer'
        $r.Lines | Should -BeNullOrEmpty
        $clock.Elapsed.TotalSeconds | Should -BeLessThan 30
        $LASTEXITCODE | Should -Be 7 -Because 'a caller reads it as the exit code of the script it ran'
        $client = @(Read-TextLines $log)[0].Split(' ')[0]
        Get-Process -Id $client -ErrorAction SilentlyContinue | Should -BeNullOrEmpty
    }
}

Describe 'Invoke-Docker with a client that ends and leaves a child holding its output' {
    It 'stops waiting for that output too' {
        $client = Join-Path $TestDrive 'leaves-a-child.cmd'
        $shell = (Get-Process -Id $PID).Path
        [IO.File]::WriteAllText($client, "@start ""child"" /b ""$shell"" -NoProfile -Command ""Start-Sleep -Seconds 15""`r`n@exit /b 0`r`n")
        (Invoke-Docker 'info' -Docker $client -Seconds 3).State | Should -Be 'no-answer'
    }
}

Describe 'Get-DockerVolumes' {
    It 'gives the volumes, or says why it can''t: <State>, when <Case>' -ForEach @(
        @{ State = 'ok';      Case = 'Docker lists them';                       Info = '"29.10.1"'; Volume = '"a"; "b"'; Names = @('a', 'b') }
        @{ State = 'ok';      Case = 'there are none';                          Info = '"29.10.1"'; Volume = '';         Names = @() }
        @{ State = 'stopped'; Case = 'info fails';                              Info = 'exit 1';    Volume = '"a"';      Names = @() }
        @{ State = 'stopped'; Case = 'an older client gives no version';        Info = '""';        Volume = 'exit 1';   Names = @() }
        @{ State = 'no-list'; Case = 'Docker is up and the list fails';         Info = '"29.10.1"'; Volume = 'exit 1';   Names = @() }
    ) {
        $stub = Join-Path $TestDrive "docker-$([guid]::NewGuid().ToString('N')).ps1"
        [IO.File]::WriteAllText($stub, "if (`$args[0] -eq 'info') { $Info } else { $Volume }")
        $r = Get-DockerVolumes -Docker $stub
        $r.State | Should -Be $State
        $r.Names | Should -Be $Names
    }
    It 'says there is no Docker when it isn''t installed' {
        (Get-DockerVolumes -Docker 'no-such-docker').State | Should -Be 'missing'
    }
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
}

Describe 'Reading JSON without Read-JsonFile' {
    BeforeAll {
        # Windows PowerShell 5.1's Get-Content reads a file with no BOM in the ANSI code page unless
        # it is told -Encoding UTF8, so JSON Hopover wrote comes back garbled. The lines of $Path
        # where Get-Content without it feeds ConvertFrom-Json: through a pipe, on one line or
        # several, or as its argument. The parser finds them however the statement is laid out.
        function Find-AnsiJsonRead([string]$Path) {
            $tokens = $null; $errors = $null
            $ast = [Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors)
            $reads = $ast.FindAll({
                    param($n)
                    $n -is [Management.Automation.Language.CommandAst] -and $n.GetCommandName() -in 'Get-Content', 'gc', 'cat', 'type'
                }, $true)
            foreach ($read in $reads) {
                if (-not (Test-Utf8Read $read) -and (Test-FeedsJson $read)) { $read.Extent.StartLineNumber }
            }
        }
        function Test-Utf8Read($Command) {
            $elements = $Command.CommandElements
            for ($i = 1; $i -lt $elements.Count; $i++) {
                $e = $elements[$i]
                if ($e -isnot [Management.Automation.Language.CommandParameterAst] -or $e.ParameterName -ne 'Encoding') { continue }
                $value = if ($e.Argument) { $e.Argument } elseif ($i + 1 -lt $elements.Count) { $elements[$i + 1] } else { $null }
                return ($value -is [Management.Automation.Language.StringConstantExpressionAst] -and $value.Value -match '^utf8')
            }
            return $false
        }
        # Whether what $Command reads reaches ConvertFrom-Json: a later element of a pipeline it
        # sits in, or a ConvertFrom-Json it is an argument of.
        function Test-FeedsJson($Command) {
            $node = $Command
            while ($node.Parent) {
                $parent = $node.Parent
                if ($parent -is [Management.Automation.Language.CommandAst] -and $parent.GetCommandName() -eq 'ConvertFrom-Json') { return $true }
                if ($parent -is [Management.Automation.Language.PipelineAst]) {
                    $after = $false
                    foreach ($element in $parent.PipelineElements) {
                        if ([object]::ReferenceEquals($element, $node)) { $after = $true; continue }
                        if ($after -and $element -is [Management.Automation.Language.CommandAst] -and $element.GetCommandName() -eq 'ConvertFrom-Json') { return $true }
                    }
                }
                $node = $parent
            }
            return $false
        }
        function Test-Snippet([string]$Code) {
            $file = Join-Path $TestDrive "$([guid]::NewGuid().ToString('N')).ps1"
            [IO.File]::WriteAllText($file, $Code, $Utf8)
            @(Find-AnsiJsonRead $file)
        }
    }

    It 'finds Get-Content feeding ConvertFrom-Json as <Form>' -ForEach @(
        @{ Form = 'a pipe'; Code = 'Get-Content -LiteralPath $f -Raw | ConvertFrom-Json' }
        @{ Form = 'a pipe that wraps onto the next line'; Code = "Get-Content -LiteralPath `$f -Raw |`r`n    ConvertFrom-Json" }
        @{ Form = 'a pipe from parentheses'; Code = '(Get-Content -LiteralPath $f -Raw) | ConvertFrom-Json' }
        @{ Form = 'its argument'; Code = 'ConvertFrom-Json (Get-Content -LiteralPath $f -Raw)' }
        @{ Form = 'its -InputObject'; Code = 'ConvertFrom-Json -InputObject (Get-Content -LiteralPath $f -Raw)' }
        @{ Form = 'a pipe, read with -Encoding Default'; Code = 'Get-Content -LiteralPath $f -Raw -Encoding Default | ConvertFrom-Json' }
        @{ Form = 'a pipe, through an alias'; Code = 'gc $f -Raw | ConvertFrom-Json' }
    ) {
        Test-Snippet "`$f = 'x.json'`r`n$Code" | Should -Be @(2)
    }

    It 'passes <Form>' -ForEach @(
        @{ Form = 'Get-Content -Encoding UTF8 into ConvertFrom-Json'; Code = 'Get-Content -LiteralPath $f -Raw -Encoding UTF8 | ConvertFrom-Json' }
        @{ Form = 'Get-Content -Encoding:UTF8 into ConvertFrom-Json'; Code = 'Get-Content -LiteralPath $f -Raw -Encoding:UTF8 | ConvertFrom-Json' }
        @{ Form = 'Read-JsonFile'; Code = 'Read-JsonFile $f' }
        @{ Form = 'Get-Content that reads no JSON'; Code = 'Get-Content -LiteralPath $f | Where-Object { $_ }' }
    ) {
        Test-Snippet "`$f = 'x.json'`r`n$Code" | Should -BeNullOrEmpty
    }

    It 'is in no script outside tests' {
        $root = Split-Path -Parent $PSScriptRoot
        $files = @(git -C $root ls-files -- '*.ps1' | Where-Object { $_ -notlike 'tests/*' })
        $files.Count | Should -BeGreaterThan 0
        $found = foreach ($f in $files) { Find-AnsiJsonRead (Join-Path $root $f) | ForEach-Object { "${f}:$_" } }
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
        # A Linux PC's drives are named by ID, apart from the drive letters in wipedDrives.
        $opt['linux'].Contains('wipedDrives') | Should -BeTrue
        @($opt['linux']['wipedDrives']).Count | Should -Be 0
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
