# Pester 6 tests for Restore.ps1 restoring from a Backup (seam 3 of spec #12), in a child
# PowerShell whose per-user folders (LOCALAPPDATA, USERPROFILE, TEMP) are inside the test drive.
# Like Backup.Tests.ps1, they download the pinned 7zr.exe, so every run needs the network.

BeforeDiscovery {
    # -Skip is read while Pester discovers the tests, before any BeforeAll runs.
    . (Join-Path (Split-Path -Parent $PSScriptRoot) 'lib\Common.ps1')
    $ElevatedAtDiscovery = Test-IsAdmin
}

BeforeAll {
    $root = Split-Path -Parent $PSScriptRoot
    . (Join-Path $root 'lib\Common.ps1')
    . (Join-Path $root 'lib\Backup.ps1')
    $SevenZip = Get-SevenZip -CacheDir (Join-Path $TestDrive 'bin')
    $Restore = Join-Path $root 'Restore.ps1'
    $Shell = (Get-Process -Id $PID).Path
    $pw = (New-Object System.Net.NetworkCredential('', 'correct horse battery')).SecurePassword

    # The restore runs the steps of this prompt's pass only, and GitHub's Windows runners are
    # elevated: so the tests restore app-data, which runs in both passes, from an item of this pass.
    $Elevated = Test-IsAdmin
    $PromptKind = if ($Elevated) { 'elevated' } else { 'normal' }

    # A version-1 Backup, packed by hand from a frozen hopover.json so it stays a version-1
    # Backup whatever version New-Backup writes later: the exports under data\, an app-data item
    # in extras\ that restores %LOCALAPPDATA%\FixtureApp.
    $staging = Join-Path $TestDrive 'staging'
    New-Item -ItemType Directory -Path (Join-Path $staging 'data\settings\dev'), (Join-Path $staging 'extras'), (Join-Path $TestDrive 'app\FixtureApp') | Out-Null
    Set-Content -LiteralPath (Join-Path $staging 'hopover.json') -Encoding ASCII -Value (
        '{ "formatVersion": 1, "hopoverVersion": "v0.3.0", "created": "2026-11-27T09:00:00.0000000Z", "sourceOs": "windows", ' +
        '"computerName": "FIXTURE-PC", "encrypted": true, "includesPasswordsAndKeys": false, "captured": ["settings", "extras"], ' +
        '"groups": ["settings"], "apps": [] }')
    Set-Content -LiteralPath (Join-Path $staging 'data\settings\dev\gitconfig') -Value "[user]`n`tname = Fixture User" -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $TestDrive 'app\FixtureApp\settings.txt') -Value 'fixture settings' -Encoding ASCII
    & (Join-Path $env:SystemRoot 'System32\tar.exe') -a -c -f (Join-Path $staging 'extras\app-fixture.zip') -C (Join-Path $TestDrive 'app') FixtureApp
    # app-waiting's app isn't installed, so its data waits for it, on the to-do list.
    Copy-Item -LiteralPath (Join-Path $staging 'extras\app-fixture.zip') -Destination (Join-Path $staging 'extras\app-waiting.zip')
    $items = @(
        @{ Name = 'app-fixture'; File = 'app-fixture.zip'; Status = 'ok'; Kind = 'folder'; Admin = $Elevated; RestoreTo = '%LOCALAPPDATA%\FixtureApp' }
        @{ Name = 'app-waiting'; File = 'app-waiting.zip'; Status = 'ok'; Kind = 'folder'; Admin = $Elevated; RestoreTo = '%LOCALAPPDATA%\NotInstalled\Data' }
    )
    Set-Content -LiteralPath (Join-Path $staging 'extras\manifest.json') -Value (ConvertTo-Json @{ Items = $items } -Depth 4) -Encoding UTF8
    $BackupFile = Join-Path $TestDrive 'Fixture PC.hopover.7z'
    Push-Location $staging
    try { & $SevenZip a -t7z '-pcorrect horse battery' -mhe=on $BackupFile * | Out-Null } finally { Pop-Location }

    # A profile: the per-user folders a child PowerShell gets, with the 7zr.exe these tests downloaded.
    function New-Profile {
        $d = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        foreach ($sub in 'appdata\Hopover\bin', 'home', 'temp') { New-Item -ItemType Directory -Path (Join-Path $d $sub) | Out-Null }
        Copy-Item -LiteralPath $SevenZip -Destination (Join-Path $d 'appdata\Hopover\bin')
        return [pscustomobject]@{ AppData = (Join-Path $d 'appdata'); Home = (Join-Path $d 'home'); Temp = (Join-Path $d 'temp')
            Unpacked = (Join-Path $d 'appdata\Hopover\restore\Fixture PC') }
    }

    # Restore.ps1 -Backup in a child PowerShell, the password piped in, in that profile.
    function Invoke-Restore($Where, [string]$Phrase = 'correct horse battery', [string[]]$Arguments = @('-DryRun', '-Steps', 'app-data'), [string]$File = $BackupFile) {
        $saved = @{ LOCALAPPDATA = $env:LOCALAPPDATA; USERPROFILE = $env:USERPROFILE; TEMP = $env:TEMP; TMP = $env:TMP }
        $env:LOCALAPPDATA = $Where.AppData; $env:USERPROFILE = $Where.Home; $env:TEMP = $Where.Temp; $env:TMP = $Where.Temp
        $ErrorActionPreference = 'Continue'   # the child's own errors are output to read, not to throw
        try {
            $out = $Phrase | & $Shell -NoProfile -ExecutionPolicy Bypass -File $Restore -Backup $File @Arguments 2>&1 | Out-String
            return [pscustomobject]@{ Output = $out; ExitCode = $LASTEXITCODE }
        } finally {
            foreach ($k in $saved.Keys) { Set-Item -Path "env:$k" -Value $saved[$k] }
        }
    }
}

Describe 'Restore without Git' -Skip:$ElevatedAtDiscovery {
    It 'checks for Git only when cloning: <Case>' -ForEach @(
        @{ Case = 'empty'; Expected = 'cloned 0, already there 0' }
        @{ Case = 'deselected'; Expected = '1 item\(s\) skipped by plan' }
        @{ Case = 'local only'; Expected = 'site: no remote' }
        @{ Case = 'present'; Expected = 'cloned 0, already there 1' }
        @{ Case = 'selected'; Expected = 'FAILED: git missing' }
    ) {
        $p = New-Profile
        $data = Join-Path $p.Home 'data'
        $dev = Join-Path $data 'settings\dev'
        New-Item -ItemType Directory -Path $dev | Out-Null
        $repos = '[{"Path":"site","Url":"https://example.invalid/site.git"}]'
        if ($Case -eq 'empty') { $repos = '[]' }
        if ($Case -eq 'local only') { $repos = '[{"Path":"site"}]' }
        if ($Case -eq 'present') { New-Item -ItemType Directory -Path (Join-Path $p.Home 'site\.git') | Out-Null }
        if ($Case -eq 'deselected') {
            Set-Content (Join-Path $data 'restore-plan.json') '{"Skip":{"repos":["site"]}}' -Encoding ASCII
        }
        Set-Content (Join-Path $dev 'repos.json') $repos -Encoding ASCII
        $savedPath = $env:Path
        try {
            $env:Path = "$env:SystemRoot\System32"
            $out = & $Shell -NoProfile -ExecutionPolicy Bypass -File $Restore -DryRun -Steps repos -DataDir $data -MigrationRoot $p.Home -DevRoot $p.Home -LogDir $p.Home | Out-String
        } finally { $env:Path = $savedPath }
        $out | Should -Match $Expected
        if ($Case -ne 'selected') { $out | Should -Not -Match 'FAILED' }
    }
}

Describe 'Linux Backup on Windows' {
    BeforeAll {
        $stage = Join-Path $TestDrive 'linux'
        $dev = Join-Path $stage 'data\settings\dev'
        New-Item -ItemType Directory -Path $dev | Out-Null
        $manifest = @{ formatVersion = 1; sourceOs = 'linux'; computerName = 'ubuntu'; apps = @(
            @{ catalogKey = 'Mozilla.Firefox'; apt = 'firefox' }
            @{ catalogKey = 'Git.Git'; apt = 'git' }
            @{ catalogKey = 'linux:lutris'; apt = 'lutris' }
        ) }
        [IO.File]::WriteAllText((Join-Path $stage 'hopover.json'), (ConvertTo-Json $manifest -Depth 4), $Utf8)
        [IO.File]::WriteAllText((Join-Path $stage 'data\restore-plan.json'), '{"Skip":{"linux-packages":["Git.Git"]}}', $Utf8)
        [IO.File]::WriteAllText((Join-Path $dev 'gitconfig'), "[user]`n  name = Example`n[credential]`n  helper = /usr/bin/git-credential-libsecret`n[core]`n  editor = /usr/bin/nano`n", $Utf8)
        $linuxFile = Join-Path $TestDrive 'Ubuntu.hopover.7z'
        Push-Location $stage
        try { & $SevenZip a -t7z '-pcorrect horse battery' -mhe=on $linuxFile * | Out-Null } finally { Pop-Location }
    }

    It 'previews the selected winget apps and records Windows alternatives' -Skip:$ElevatedAtDiscovery {
        $p = New-Profile
        $todo = Join-Path $p.Home 'todo.json'
        $run = Invoke-Restore $p -File $linuxFile -Arguments @('-DryRun', '-Steps', 'winget', '-TodoFile', $todo)
        $run.Output | Should -Match 'would: winget install .*Mozilla\.Firefox'
        $run.Output | Should -Not -Match 'winget install .*Git\.Git'
        (Read-JsonList $todo).text | Should -Match 'Lutris.*Steam'
        @(Get-ChildItem -LiteralPath $p.Temp).Count | Should -Be 0
    }

    It 'uses a Windows Git helper and keeps Linux settings for reference' -Skip:$ElevatedAtDiscovery {
        $p = New-Profile
        $run = Invoke-Restore $p -File $linuxFile -Arguments @('-Steps', 'git-config')
        $run.ExitCode | Should -Be 0
        $config = [IO.File]::ReadAllText((Join-Path $p.Home '.gitconfig'))
        $config | Should -Match 'name = Example'
        $config | Should -Match 'helper = manager'
        $config | Should -Not -Match '/usr/bin'
        [IO.File]::ReadAllText((Join-Path $p.Home '.gitconfig.linux')) | Should -Match '/usr/bin/nano'
    }
}

Describe 'Restore.ps1 -Backup -DryRun' {
    BeforeAll {
        $p = New-Profile
        $run = Invoke-Restore $p
    }

    It 'restores a version-1 Backup from an unpacked copy: its data folder and its extras' {
        $run.ExitCode | Should -Be 0
        $run.Output | Should -Match 'unpacked for this dry run'
        $run.Output | Should -Match ([regex]::Escape("\data  ($PromptKind prompt, DRY RUN)"))
        $run.Output | Should -Match ([regex]::Escape("would: extract app-fixture.zip -> $($p.AppData)"))
    }

    It 'changes nothing, and removes the copy it unpacked for the dry run' {
        $run.Output | Should -Match '== app-data'   # the step ran, and only reported
        Join-Path $p.AppData 'FixtureApp' | Should -Not -Exist
        $p.Unpacked | Should -Not -Exist
        @(Get-ChildItem -LiteralPath $p.Temp -Recurse -File | Where-Object { $_.FullName -match 'hopover' }).Count | Should -Be 0
    }

    It 'reports every restore step, here or as one for the other kind of prompt' {
        $all = Invoke-Restore (New-Profile) -Arguments @('-DryRun')
        $all.ExitCode | Should -Be 0
        $steps = @((& $Restore -List -AsJson) | ConvertFrom-Json | ForEach-Object { $_ } | ForEach-Object name)
        $steps.Count | Should -BeGreaterThan 10
        $summary = $all.Output.Substring($all.Output.IndexOf('Summary'))
        foreach ($s in $steps) { $summary | Should -Match "(?m)(^\s+$([regex]::Escape($s))\s|for:.*\b$([regex]::Escape($s))\b)" -Because "step $s" }
    }
}

Describe 'Restore.ps1 -Backup holding passwords and keys' {
    # A Backup made as New-Backup.ps1 makes an encrypted one that includes passwords and keys: the
    # exports redacted under data\, and their originals and the secret environment variables'
    # values in secrets\. The environment step of this prompt's pass is dry-run (one sets Machine
    # variables); the npm one, a step of the normal pass, runs for real into the test profile.
    BeforeAll {
        $s = Join-Path $TestDrive 'secret-staging'
        New-Item -ItemType Directory -Path (Join-Path $s 'data\settings\dev'), (Join-Path $s 'data\settings\windows'), (Join-Path $s 'secrets\settings\dev'), (Join-Path $s 'extras') | Out-Null
        Set-Content -LiteralPath (Join-Path $s 'hopover.json') -Encoding ASCII -Value (
            '{ "formatVersion": 1, "hopoverVersion": "v0.14.0", "created": "2026-11-30T09:00:00.0000000Z", "sourceOs": "windows", ' +
            '"computerName": "FIXTURE-PC", "encrypted": true, "includesPasswordsAndKeys": true, "captured": ["settings"], "groups": ["settings"], "apps": [] }')
        Set-Content -LiteralPath (Join-Path $s 'extras\manifest.json') -Value '{ "Items": [] }' -Encoding ASCII
        $Token = 'npm_PlantedNpmToken0123456789abcdefghij'
        $Value = 'PlantedEnvTokenValue0123456789abcdef'
        Set-Content -LiteralPath (Join-Path $s 'data\settings\dev\npmrc') -Value '//registry.npmjs.org/:_authToken=<redacted>' -Encoding ASCII
        Set-Content -LiteralPath (Join-Path $s 'secrets\settings\dev\npmrc') -Value "//registry.npmjs.org/:_authToken=$Token" -Encoding ASCII
        $VarName = "HOPOVER_TEST_TOKEN_$([guid]::NewGuid().ToString('N').Substring(0, 8))"
        foreach ($scope in 'user', 'machine') {
            Set-Content -LiteralPath (Join-Path $s "data\settings\windows\env-$scope.json") -Encoding ASCII -Value "{ ""Variables"": {}, ""SecretNames"": [""$VarName"", ""HOPOVER_TEST_NOT_KEPT""] }"
            Set-Content -LiteralPath (Join-Path $s "secrets\env-$scope.json") -Encoding ASCII -Value "{ ""Variables"": { ""$VarName"": ""$Value"" } }"
        }
        # User MCP servers: one with a header value, one started by a command with an env value,
        # one with neither, two whose value or argument cmd.exe would rewrite were it an argument,
        # one with no type, one Claude Code refuses, and one whose name cmd.exe would rewrite.
        $McpHeader = 'PlantedMcpHeaderValue0123456789'
        $McpEnv = 'PlantedMcpEnvValue0123456789'
        $McpRewritten = 'Bearer "100%" ^a&b|c<d>e!'
        New-Item -ItemType Directory -Path (Join-Path $s 'data\settings\claude'), (Join-Path $s 'secrets\settings\claude') | Out-Null
        $servers = { param($header, $value, $rewritten) [ordered]@{ user = [ordered]@{
            'planted-http'  = [ordered]@{ type = 'http'; url = 'https://example.invalid/mcp'; headers = [ordered]@{ Authorization = $header } }
            'planted-stdio' = [ordered]@{ type = 'stdio'; command = 'npx'; args = @('-y', 'planted-server'); env = [ordered]@{ PLANTED_KEY = $value } }
            'plain-http'    = [ordered]@{ type = 'http'; url = 'https://example.invalid/plain' }
            'percent-http'  = [ordered]@{ type = 'http'; url = 'https://example.invalid/percent'; headers = [ordered]@{ Authorization = $rewritten } }
            'percent-stdio' = [ordered]@{ command = 'npx'; args = @('planted%server&!'); env = [ordered]@{ PLANTED_RAW = $rewritten } }
            'untyped-http'  = [ordered]@{ url = 'https://example.invalid/untyped' }
            'refused-http'  = [ordered]@{ type = 'http'; url = 'https://example.invalid/refused' }
            'bad name&'     = [ordered]@{ type = 'http'; url = 'https://example.invalid/bad' } }; projects = @{} } }
        Set-Content -LiteralPath (Join-Path $s 'data\settings\claude\mcp-servers.json') -Encoding ASCII -Value (ConvertTo-Json -Depth 6 -InputObject (& $servers '<redacted>' '<redacted>' '<redacted>'))
        Set-Content -LiteralPath (Join-Path $s 'secrets\settings\claude\mcp-servers.json') -Encoding ASCII -Value (ConvertTo-Json -Depth 6 -InputObject (& $servers "Bearer $McpHeader" $McpEnv $McpRewritten))
        # A stand-in claude, an npm-style claude.cmd: it lists no servers, refuses the server named
        # refused-http, and records each command it is given with the JSON it read on standard
        # input (Servers, by name), and the to-do items the step left.
        function Invoke-WithClaude($Where, [string]$File) {
            $bin = Join-Path $Where.Home 'claude-bin'
            New-Item -ItemType Directory -Path $bin -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $bin 'claude.cmd') -Encoding ASCII -Value ("@echo off`r`nif ""%1 %2""==""mcp list"" exit /b 0`r`n" +
                "echo %*>>""%~dp0calls.txt""`r`nfindstr ""^"" >>""%~dp0calls.txt""`r`necho.>>""%~dp0calls.txt""`r`nif ""%3""==""refused-http"" exit /b 1`r`nexit /b 0`r`n")
            $savedPath = $env:Path
            $env:Path = "$bin;$env:Path"
            $todo = Join-Path $Where.Home 'todo.json'
            try { $run = Invoke-Restore $Where -File $File -Arguments @('-Steps', 'claude', '-TodoFile', $todo) } finally { $env:Path = $savedPath }
            $calls = Join-Path $bin 'calls.txt'
            $text = if (Test-Path -LiteralPath $calls) { [IO.File]::ReadAllText($calls) } else { '' }
            # Each call: its arguments on one line, then the JSON it read.
            $servers = [ordered]@{}
            $lines = @($text -split "`r?`n" | Where-Object { $_.Trim() })
            for ($i = 0; $i -lt $lines.Count; $i += 2) {
                $words = $lines[$i].Trim() -split ' '
                $servers[$words[2]] = [pscustomobject]@{ Arguments = $lines[$i].Trim(); Json = $(if ($i + 1 -lt $lines.Count) { $lines[$i + 1] | ConvertFrom-Json } else { $null }) }
            }
            return [pscustomobject]@{ Output = $run.Output; ExitCode = $run.ExitCode; Calls = $text; Servers = $servers
                ByHand = @(Read-JsonList $todo | Where-Object code -EQ 'todo-mcp-servers' | ForEach-Object { $_.details.names }) }
        }
        $SecretBackup = Join-Path $TestDrive 'Secret PC.hopover.7z'
        Push-Location $s
        try { & $SevenZip a -t7z '-pcorrect horse battery' -mhe=on $SecretBackup * | Out-Null } finally { Pop-Location }
        # The same Backup made without passwords and keys: no secrets\ part.
        Remove-Item -LiteralPath (Join-Path $s 'secrets') -Recurse -Force
        $RedactedBackup = Join-Path $TestDrive 'Redacted PC.hopover.7z'
        Push-Location $s
        try { & $SevenZip a -t7z '-pcorrect horse battery' -mhe=on $RedactedBackup * | Out-Null } finally { Pop-Location }
        $EnvStep = if ($Elevated) { 'env-machine' } else { 'env-user' }
    }

    It 'sets the secret environment variables the Backup holds, naming them only, and leaves only the others to do' {
        $p = New-Profile
        $todo = Join-Path $p.Home 'todo.json'
        $run = Invoke-Restore $p -File $SecretBackup -Arguments @('-DryRun', '-Steps', $EnvStep, '-TodoFile', $todo)
        $run.ExitCode | Should -Be 0 -Because $run.Output
        $run.Output | Should -Match "would: set (User|Machine) env $VarName \(secret\)"
        $run.Output | Should -Not -Match $Value
        $items = @(Read-JsonList $todo | Where-Object code -EQ 'todo-secrets')
        $items.Count | Should -Be 1
        @($items[0].details.names) | Should -Be @('HOPOVER_TEST_NOT_KEPT')
    }

    It 'puts .npmrc back whole, with its token, instead of asking for npm login' -Skip:$ElevatedAtDiscovery {
        # git-config is a step of the normal pass, which an elevated prompt (GitHub's runners) defers.
        $p = New-Profile
        $todo = Join-Path $p.Home 'todo.json'
        $run = Invoke-Restore $p -File $SecretBackup -Arguments @('-Steps', 'git-config', '-TodoFile', $todo)
        $run.ExitCode | Should -Be 0 -Because $run.Output
        (Get-Content -LiteralPath (Join-Path $p.Home '.npmrc') -Raw) | Should -Match ([regex]::Escape($Token))
        @(Read-JsonList $todo | Where-Object code -EQ 'todo-npm-login').Count | Should -Be 0
    }

    It 'asks for npm login, and sets no secret, when the Backup holds only the redacted copies' -Skip:$ElevatedAtDiscovery {
        $p = New-Profile
        $todo = Join-Path $p.Home 'todo.json'
        $run = Invoke-Restore $p -File $RedactedBackup -Arguments @('-Steps', 'git-config', '-TodoFile', $todo)
        $run.ExitCode | Should -Be 0 -Because $run.Output
        Join-Path $p.Home '.npmrc' | Should -Not -Exist
        @(Read-JsonList $todo | Where-Object code -EQ 'todo-npm-login').Count | Should -Be 1
        $envRun = Invoke-Restore $p -File $RedactedBackup -Arguments @('-DryRun', '-Steps', $EnvStep, '-TodoFile', $todo)
        $envRun.Output | Should -Not -Match "would: set (User|Machine) env $VarName"
        @(@(Read-JsonList $todo | Where-Object code -EQ 'todo-secrets')[0].details.names) | Should -Be @($VarName, 'HOPOVER_TEST_NOT_KEPT')
    }

    It 'adds each MCP server with its header and env values on standard input, printing neither' -Skip:$ElevatedAtDiscovery {
        # claude is a step of the normal pass, which an elevated prompt (GitHub's runners) defers.
        $run = Invoke-WithClaude (New-Profile) $SecretBackup
        $run.ExitCode | Should -Be 0 -Because $run.Output
        $s = $run.Servers
        $s['planted-http'].Arguments | Should -Be 'mcp add-json planted-http - --scope user'
        $s['planted-http'].Json.type | Should -Be 'http'
        $s['planted-http'].Json.url | Should -Be 'https://example.invalid/mcp'
        $s['planted-http'].Json.headers.Authorization | Should -BeExactly "Bearer $McpHeader"
        $s['planted-stdio'].Json.command | Should -Be 'npx'
        @($s['planted-stdio'].Json.args) | Should -Be @('-y', 'planted-server')
        $s['planted-stdio'].Json.env.PLANTED_KEY | Should -BeExactly $McpEnv
        $s['plain-http'].Json.url | Should -Be 'https://example.invalid/plain'
        $run.Output | Should -Match ([regex]::Escape('claude mcp add-json planted-http --scope user: http https://example.invalid/mcp (with 1 header and env value(s), not shown)'))
        $run.Output | Should -Match ([regex]::Escape('claude mcp add-json planted-stdio --scope user: stdio npx (2 argument(s) not shown) (with 1 header and env value(s), not shown)'))
        foreach ($hidden in $McpHeader, $McpEnv, 'planted-server', 'planted%server', $McpRewritten, '100%') { $run.Output | Should -Not -Match ([regex]::Escape($hidden)) }
    }

    It 'adds an MCP server whose value or command cmd.exe would rewrite as an argument, unchanged' -Skip:$ElevatedAtDiscovery {
        $run = Invoke-WithClaude (New-Profile) $SecretBackup
        $run.Servers['percent-http'].Json.headers.Authorization | Should -BeExactly $McpRewritten
        @($run.Servers['percent-stdio'].Json.args) | Should -Be @('planted%server&!')
        $run.Servers['percent-stdio'].Json.env.PLANTED_RAW | Should -BeExactly $McpRewritten
        $run.Calls | Should -Match '"args":\["planted%server' -Because 'one argument is still a list'
        $run.ByHand | Should -Not -Contain 'percent-http'
        $run.ByHand | Should -Not -Contain 'percent-stdio'
    }

    It 'gives an MCP server with no type the type of its URL or command' -Skip:$ElevatedAtDiscovery {
        $run = Invoke-WithClaude (New-Profile) $SecretBackup
        $run.Servers['untyped-http'].Json.type | Should -Be 'http'
        $run.Servers['percent-stdio'].Json.type | Should -Be 'stdio'
    }

    It 'leaves an MCP server Claude Code refuses, or whose name cmd.exe would rewrite, to do by hand' -Skip:$ElevatedAtDiscovery {
        $run = Invoke-WithClaude (New-Profile) $SecretBackup
        $run.Servers.Contains('bad') | Should -BeFalse -Because 'a name holding & never reaches claude.cmd'
        $run.Servers.Contains('refused-http') | Should -BeTrue
        $run.ByHand | Should -Be @('refused-http', 'bad name&')
        $run.Output | Should -Match '; 6 MCP server\(s\) added'
    }

    It 'adds only the MCP servers with no values withheld when the Backup holds only the redacted copy, and lists the rest to do' -Skip:$ElevatedAtDiscovery {
        $run = Invoke-WithClaude (New-Profile) $RedactedBackup
        $run.ExitCode | Should -Be 0 -Because $run.Output
        $run.Calls | Should -Match 'plain-http'
        $run.Calls | Should -Not -Match 'planted-'
        $run.ByHand | Should -Be @('planted-http', 'planted-stdio', 'percent-http', 'percent-stdio', 'refused-http', 'bad name&')
    }
}

Describe 'Restore.ps1 -Backup, for real' {
    BeforeAll {
        $p = New-Profile
        $run = Invoke-Restore $p -Arguments @('-Steps', 'app-data')
    }

    It 'restores from the Backup into this profile' {
        $run.ExitCode | Should -Be 0
        (Get-Content -LiteralPath (Join-Path $p.AppData 'FixtureApp\settings.txt') -Raw) | Should -Match 'fixture settings'
    }

    It 'keeps the unpacked copy for the next run, and says where it is and what it holds' {
        Join-Path $p.Unpacked 'data\settings\dev\gitconfig' | Should -Exist
        $run.Output | Should -Match ([regex]::Escape($p.Unpacked))
        $run.Output | Should -Match 'unencrypted'
    }

    It 'puts that copy on Hopover''s to-do list, so I''m done on the page deletes it' {
        $todo = Read-JsonFile (Join-Path $p.AppData 'Hopover\todo.json')
        $todo.copy | Should -Be $p.Unpacked
        $todo.backup.path | Should -Be $BackupFile
    }

    It 'reuses that copy on the next run, a dry run included' {
        $again = Invoke-Restore $p
        $again.ExitCode | Should -Be 0
        $again.Output | Should -Match 'already unpacked'
        Join-Path $p.Unpacked 'data\settings\dev\gitconfig' | Should -Exist
    }
}

Describe 'Restore.ps1 -Backup with the password piped in' {
    It 'uses the password piped in, without the BOM a UTF-8 console puts in front of it' {
        # Windows PowerShell 5.1 pipes into a PowerShell it starts with a UTF-8 BOM in front when the
        # console is UTF-8 (code page 65001, as on GitHub's Windows runners), and PowerShell 7 reads
        # it as the password's first character. The child's input here is those bytes, from a file.
        $p = New-Profile
        $stdin = Join-Path $p.Temp 'stdin.txt'
        [IO.File]::WriteAllBytes($stdin, [byte[]](@(0xEF, 0xBB, 0xBF) + [Text.Encoding]::ASCII.GetBytes("correct horse battery`r`n")))
        $stdout = Join-Path $p.Home 'stdout.txt'
        $arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', """$Restore""", '-Backup', """$BackupFile""", '-DryRun', '-Steps', 'app-data')
        $saved = @{ LOCALAPPDATA = $env:LOCALAPPDATA; USERPROFILE = $env:USERPROFILE; TEMP = $env:TEMP; TMP = $env:TMP }
        $savedEncoding = [Console]::InputEncoding
        try { [Console]::InputEncoding = [Text.Encoding]::UTF8 } catch { Set-ItResult -Skipped -Because 'this host has no console whose encoding can be set'; return }
        try {
            $env:LOCALAPPDATA = $p.AppData; $env:USERPROFILE = $p.Home; $env:TEMP = $p.Temp; $env:TMP = $p.Temp
            $child = Start-Process -FilePath $Shell -ArgumentList $arguments -RedirectStandardInput $stdin -RedirectStandardOutput $stdout `
                -RedirectStandardError (Join-Path $p.Home 'stderr.txt') -NoNewWindow -Wait -PassThru
        } finally {
            [Console]::InputEncoding = $savedEncoding
            foreach ($k in $saved.Keys) { Set-Item -Path "env:$k" -Value $saved[$k] }
        }
        $out = Get-Content -LiteralPath $stdout -Raw
        $child.ExitCode | Should -Be 0 -Because $out
        $out | Should -Match 'unpacked for this dry run'
    }
}

Describe 'Restore.ps1 -Pass, the three passes of a Restore from the page' {
    It 'leaves app-data out of the first pass, and runs only app-data in the last' {
        $first = Invoke-Restore (New-Profile) -Arguments @('-DryRun', '-Pass', 'first')
        $first.ExitCode | Should -Be 0 -Because $first.Output
        $first.Output | Should -Not -Match '(?m)^== app-data:'
        $first.Output | Should -Match '(?m)^== [a-z-]+: ' -Because 'the rest of this prompt''s steps run'
        $last = Invoke-Restore (New-Profile) -Arguments @('-DryRun', '-Pass', 'last')
        $last.ExitCode | Should -Be 0 -Because $last.Output
        @([regex]::Matches($last.Output, '(?m)^== ([a-z-]+): ') | ForEach-Object { $_.Groups[1].Value }) | Should -Be @('app-data')
    }

    It 'says nothing about running again from another prompt, since the other passes do that' {
        (Invoke-Restore (New-Profile) -Arguments @('-DryRun')).Output | Should -Match 'Run again from'
        $pass = Invoke-Restore (New-Profile) -Arguments @('-DryRun', '-Pass', 'user')
        $pass.ExitCode | Should -Be 0 -Because $pass.Output
        $pass.Output | Should -Match '(?m)^Summary' -Because 'the pass ran to its end'
        $pass.Output | Should -Not -Match 'Run again from'
    }

    It 'writes what is left to do as message codes, and each step''s progress as job events' {
        $p = New-Profile
        $todo = Join-Path $p.Home 'todo.json'
        $events = Join-Path $p.Home 'events.jsonl'
        $run = Invoke-Restore $p -Arguments @('-DryRun', '-Pass', 'user', '-Steps', 'app-data', '-TodoFile', $todo, '-EventLog', $events)
        $run.ExitCode | Should -Be 0 -Because $run.Output
        $items = @(Read-JsonList $todo)
        $items.Count | Should -Be 1
        $items[0].code | Should -Be 'todo-app-data-waiting'
        @($items[0].details.items) | Should -Be @('app-waiting')
        $types = @(Get-Content -LiteralPath $events | ConvertFrom-Json | ForEach-Object { "$($_.type):$($_.step):$($_.ok)" })
        $types | Should -Be @('step-started:app-data:', 'step-finished:app-data:True')
    }
}

# docker-volumes is a step of the normal pass, which an elevated prompt leaves for a normal one.
Describe 'Restore.ps1 with a Docker that does not answer' -Skip:$ElevatedAtDiscovery {
    BeforeAll {
        function Invoke-VolumeRestore([string]$Hangs, [int]$DockerSeconds) {
            $where = New-Profile
            $copy = Join-Path $where.Home 'copy'
            foreach ($sub in 'copy\data\settings', 'copy\extras\docker-volumes', 'bin') { New-Item -ItemType Directory -Path (Join-Path $where.Home $sub) -Force | Out-Null }
            foreach ($v in 'data', 'new') { [IO.File]::WriteAllText((Join-Path $copy "extras\docker-volumes\$v.tgz"), 'x') }
            Copy-Item -LiteralPath (Join-Path $root 'tests\fixtures\Stub-Docker.ps1') -Destination (Join-Path $where.Home 'bin\docker.ps1')
            $todo = Join-Path $where.Home 'todo.json'
            $log = Join-Path $where.Home 'docker.log'
            $names = 'LOCALAPPDATA', 'USERPROFILE', 'TEMP', 'TMP', 'PATH', 'HOPOVER_STUB_DOCKER_HANGS', 'HOPOVER_STUB_DOCKER_LOG'
            $saved = @{}
            foreach ($k in $names) { $saved[$k] = [Environment]::GetEnvironmentVariable($k) }
            $env:LOCALAPPDATA = $where.AppData; $env:USERPROFILE = $where.Home; $env:TEMP = $where.Temp; $env:TMP = $where.Temp
            $env:PATH = "$(Join-Path $where.Home 'bin');$env:PATH"; $env:HOPOVER_STUB_DOCKER_HANGS = $Hangs; $env:HOPOVER_STUB_DOCKER_LOG = $log
            $ErrorActionPreference = 'Continue'
            try {
                $out = & $Shell -NoProfile -ExecutionPolicy Bypass -File $Restore -Steps docker-volumes -DataDir (Join-Path $copy 'data') -MigrationRoot $copy -IgnorePlan -TodoFile $todo -DockerSeconds $DockerSeconds 2>&1 | Out-String
            } finally { foreach ($k in $names) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) } }
            [pscustomobject]@{ Out = $out; Todo = @(Read-JsonList $todo); Calls = @(Read-TextLines $log) }
        }
    }
    It 'names a stuck create and never tries to fill that volume' {
        $r = Invoke-VolumeRestore -Hangs 'create' -DockerSeconds 3
        $r.Todo.code | Should -Be @('todo-docker-failed') -Because $r.Out
        $r.Todo[0].details.names | Should -Be @('new')
        @($r.Calls | Where-Object { $_ -match ' run | volume rm |late create' }) | Should -BeNullOrEmpty
    }
    It 'stops a stuck transfer and removes only its own volume so a retry can fill it' {
        $r = Invoke-VolumeRestore -Hangs 'transfer' -DockerSeconds 3
        $r.Todo.code | Should -Be @('todo-docker-failed') -Because $r.Out
        $r.Todo[0].details.names | Should -Be @('new')
        ($r.Calls -join ' ') | Should -Match 'run --name (hopover-[a-f0-9]+).*info.*rm -f \1.*volume rm new'
        ($r.Calls -join ' ') | Should -Not -Match 'volume rm data'
    }
    It 'lets a long transfer finish while the engine answers' {
        $r = Invoke-VolumeRestore -Hangs 'working' -DockerSeconds 3
        $r.Out | Should -Match 'restored 1 of 2'
        ($r.Calls -join ' ') | Should -Match 'run .*info'
        ($r.Calls -join ' ') | Should -Not -Match 'volume rm'
    }

    It 'ends, and puts the volumes on the to-do list to finish once Docker answers' {
        $r = Invoke-VolumeRestore -Hangs 'info' -DockerSeconds 2
        $r.Todo.code | Should -Be @('todo-docker-no-answer') -Because $r.Out
        $r.Todo[0].details.volumes | Should -Be 2
        $r.Todo[0].finish | Should -BeTrue
    }
    It 'restores over nothing when Docker is up but never lists the volumes it has' {
        $r = Invoke-VolumeRestore -Hangs 'volume' -DockerSeconds 10
        $r.Todo.code | Should -Be @('todo-docker-no-answer') -Because $r.Out
        @($r.Calls | Where-Object { $_ -match ' volume ls ' }).Count | Should -Be 1 -Because $r.Out
        @($r.Calls | Where-Object { $_ -match ' volume create | run ' }) | Should -BeNullOrEmpty
    }
}

Describe 'Restore.ps1 when a step needs Windows to restart' {
    BeforeAll {
        # The steps a run printed a heading for, in order.
        function Get-RunSteps([string]$Output) { @([regex]::Matches($Output, '(?m)^== ([a-z-]+): ') | ForEach-Object { $_.Groups[1].Value }) }
    }

    It 'stops after the step that asks for the restart, and says where it stopped' {
        # prefs and app-data run from either prompt, prefs first.
        $p = New-Profile
        $restart = Join-Path $p.Home 'restart.json'
        $events = Join-Path $p.Home 'events.jsonl'
        $run = Invoke-Restore $p -Arguments @('-DryRun', '-RestartAfter', 'prefs', '-RestartFile', $restart, '-EventLog', $events)
        $run.ExitCode | Should -Be 0 -Because $run.Output
        $steps = Get-RunSteps $run.Output
        $steps | Should -Contain 'prefs'
        $steps | Should -Not -Contain 'app-data' -Because 'the steps after a restart wait for it'
        (Read-JsonFile $restart).step | Should -Be 'prefs'
        $said = @(Get-Content -LiteralPath $events | ConvertFrom-Json | Where-Object { $_.code -eq 'restore-restart-needed' })
        $said.Count | Should -Be 1
        $said[0].details.step | Should -Be 'prefs'
    }

    It 'carries on after that step with -After, running none before it' {
        $run = Invoke-Restore (New-Profile) -Arguments @('-DryRun', '-After', 'prefs')
        $run.ExitCode | Should -Be 0 -Because $run.Output
        $steps = Get-RunSteps $run.Output
        $steps | Should -Contain 'app-data'
        $order = @((& $Shell -NoProfile -ExecutionPolicy Bypass -File $Restore -List -AsJson | Out-String | ConvertFrom-Json) | ForEach-Object { $_.name })
        foreach ($s in $steps) { $order.IndexOf($s) | Should -BeGreaterThan $order.IndexOf('prefs') -Because "$s comes after prefs" }
    }

    It 'names the step each to-do item came from, and the ones finishing it reruns' {
        $p = New-Profile
        $todo = Join-Path $p.Home 'todo.json'
        $run = Invoke-Restore $p -Arguments @('-DryRun', '-Pass', 'user', '-Steps', 'app-data', '-TodoFile', $todo)
        $run.ExitCode | Should -Be 0 -Because $run.Output
        $items = @(Read-JsonList $todo)
        $items[0].step | Should -Be 'app-data'
        $items[0].finish | Should -BeTrue -Because 'its app is opened once, then the step runs again'
    }
}

Describe 'Invoke-AdminSteps.ps1 holding a Restore''s two passes' {
    BeforeAll {
        . (Join-Path $root 'lib\Jobs.ps1')
        # A Restore's unpacked copy, the folder the job and the helper talk through, and the helper
        # started as a Restore starts it (without the prompt: these steps don't need the rights).
        $p = New-Profile
        $saved = @{ LOCALAPPDATA = $env:LOCALAPPDATA; USERPROFILE = $env:USERPROFILE; TEMP = $env:TEMP; TMP = $env:TMP }
        $env:LOCALAPPDATA = $p.AppData; $env:USERPROFILE = $p.Home; $env:TEMP = $p.Temp; $env:TMP = $p.Temp
        try {
            [void](Expand-Backup -Path $BackupFile -Password $pw -SevenZip $SevenZip)
            $signals = Join-Path $p.Home 'admin'
            $events = Join-Path $p.Home 'events.jsonl'
            $helper = Start-AdminHelper -Steps 'admin-first', 'admin-last' -DataDir (Join-Path $p.Unpacked 'data') -StagingDir $signals -MigrationRoot $p.Unpacked `
                -Signals $signals -EventLog $events -AdminHelper (Join-Path $root 'Invoke-AdminSteps.ps1')
        } finally {
            foreach ($k in $saved.Keys) { Set-Item -Path "env:$k" -Value $saved[$k] }
        }
        function Get-Steps { @(Read-JobEvents $events).Events | Where-Object { $_.type -like 'step-*' } | ForEach-Object { "$($_.type):$($_.step)" } }
    }
    AfterAll { if ($helper.Process -and -not $helper.Process.HasExited) { $helper.Process.Kill() } }

    It 'holds each step until the job says it''s due, then runs Restore.ps1''s first pass and says it''s done' {
        $helper.Ran | Should -BeTrue
        Start-Sleep -Seconds 3
        @(Get-Steps).Count | Should -Be 0 -Because 'nothing runs before the job says so'
        Invoke-HeldAdminStep $helper 'admin-first' -TimeoutSeconds 180 | Should -Be 0
        $steps = @(Get-Steps)
        $steps[0] | Should -Be 'step-started:admin-first'
        $steps[-1] | Should -Be 'step-finished:admin-first'
        # A step of this prompt's pass (the tests run the helper without the rights it would have).
        $ours = if ($Elevated) { 'hosts' } else { 'git-config' }
        $steps | Should -Contain "step-started:$ours" -Because 'Restore.ps1''s own steps report through the same log'
        $steps | Should -Not -Contain 'step-started:app-data' -Because 'app data waits for the last pass'
        Join-Path $signals 'todo-admin-first.json' | Should -Exist
    }

    It 'ends without the steps still held when the job says none are coming' {
        Stop-HeldAdminSteps $helper
        $helper.Process.WaitForExit(30000) | Should -BeTrue
        @(Get-Steps) | Should -Not -Contain 'step-started:admin-last'
        Join-Path $signals 'done-admin-last' | Should -Not -Exist
        Join-Path $signals 'done-admin-first' | Should -Exist -Because 'the step it ran says it is done'
    }
}

Describe 'Restore.ps1 -Backup refusing' {
    It 'stops on a wrong password in plain words, before any step, unpacking nothing' {
        $p = New-Profile
        $run = Invoke-Restore $p -Phrase 'wrong horse battery'
        $run.ExitCode | Should -Not -Be 0
        $run.Output | Should -Match ([regex]::Escape("That password doesn't open the Backup ""Fixture PC"". Nothing was restored."))
        $run.Output | Should -Not -Match '\.ps1:\d'   # a message, not a script error from any file
        $run.Output | Should -Not -Match '== [a-z-]+: '   # no step ran
        $p.Unpacked | Should -Not -Exist
        @(Get-ChildItem -LiteralPath $p.Temp -Recurse -File).Count | Should -Be 0
    }

    It 'says so in plain words when a folder that is not Hopover''s is in the way' {
        $p = New-Profile
        New-Item -ItemType Directory -Path $p.Unpacked | Out-Null
        Set-Content -LiteralPath (Join-Path $p.Unpacked 'keep.txt') -Value 'mine' -Encoding ASCII
        $run = Invoke-Restore $p -Arguments @('-Steps', 'app-data')
        $run.ExitCode | Should -Not -Be 0
        $run.Output | Should -Match "in the way and wasn't unpacked by Hopover; move it, then try again\. Nothing was restored\."
        $run.Output | Should -Not -Match '\.ps1:\d'   # a message, not a script error from any file
        Join-Path $p.Unpacked 'keep.txt' | Should -Exist
    }

    It 'refuses -DataDir alongside -Backup, since the Backup holds the data folder' {
        $p = New-Profile
        $run = Invoke-Restore $p -Arguments @('-DryRun', '-DataDir', (Join-Path $p.Home 'elsewhere'))
        $run.ExitCode | Should -Not -Be 0
        $run.Output | Should -Match 'leave out -DataDir and -MigrationRoot'
        $run.Output | Should -Not -Match '== [a-z-]+: '   # no step ran
    }
}
