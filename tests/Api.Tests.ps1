# Pester 6 tests for Hopover.ps1's page API (seam 2 of spec #12). The shared cases in
# api-cases.json run against a real server in a child PowerShell, one per case, whose per-user
# folders (LOCALAPPDATA, TEMP, the data folder) are inside the test drive and whose Back up runs
# tests\fixtures\Stub-Backup.ps1. The tests after them are this server's own: the password's way to
# the job, what closing the window does, and a real Back up made from the page. They download the
# pinned 7zr.exe, so every run needs the network.

BeforeDiscovery {
    $file = Join-Path $PSScriptRoot 'api-cases.json'
    # The cases for this server: those for every server, and those for Windows.
    # HOPOVER_API_CASE, a wildcard, runs only the cases whose names match it: Pester's own name
    # filter is read before these tests are named.
    $only = if ($env:HOPOVER_API_CASE) { $env:HOPOVER_API_CASE } else { '*' }
    $ApiCases = @((Get-Content -LiteralPath $file -Raw | ConvertFrom-Json).cases | Where-Object { (-not $_.os -or @($_.os) -contains 'windows') -and $_.name -like $only } |
        ForEach-Object { @{ Title = $_.name; Case = $_ } })
}

BeforeAll {
    $root = Split-Path -Parent $PSScriptRoot
    . (Join-Path $root 'lib\Common.ps1')
    . (Join-Path $root 'lib\Backup.ps1')
    . (Join-Path $root 'lib\Jobs.ps1')
    $SevenZip = Get-SevenZip -CacheDir (Join-Path $TestDrive 'bin') -BundleDir $TestDrive
    $Hopover = Join-Path $root 'Hopover.ps1'
    $Stub = Join-Path $PSScriptRoot 'fixtures\Stub-Backup.ps1'
    $StubHelper = Join-Path $PSScriptRoot 'fixtures\Stub-AdminSteps.ps1'
    $StubScan = Join-Path $PSScriptRoot 'fixtures\Stub-Scan.ps1'
    $StubRestart = Join-Path $PSScriptRoot 'fixtures\Stub-Restart.ps1'
    # Each user's RunOnce key, under one the tests remove at the end: never the real one.
    $RunOnceRoot = 'HKCU:\Software\HopoverTests'
    $Shell = (Get-Process -Id $PID).Path
    Add-Type -AssemblyName System.Net.Http
    $Http = New-Object System.Net.Http.HttpClient
    $Http.Timeout = [TimeSpan]::FromSeconds(60)

    # The Backup the Restore cases restore: a version-1 Backup packed by hand (password "correct
    # horse battery") holding the exports under data\ and two app-data items of this prompt's pass
    # (GitHub's runners are elevated): app-fixture restores %LOCALAPPDATA%\FixtureApp, and
    # app-waiting waits for an app that isn't installed, so it goes on the to-do list. It was made
    # just now, so the Ready check's cases find it recent.
    $staging = Join-Path $TestDrive 'fixture-staging'
    New-Item -ItemType Directory -Path (Join-Path $staging 'data\settings\dev'), (Join-Path $staging 'extras'), (Join-Path $TestDrive 'fixture-app\FixtureApp') | Out-Null
    Set-Content -LiteralPath (Join-Path $staging 'hopover.json') -Encoding ASCII -Value (
        '{ "formatVersion": 1, "hopoverVersion": "v0.9.0", "created": "' + (Get-Date).ToUniversalTime().ToString('o') + '", "sourceOs": "windows", ' +
        '"computerName": "FIXTURE-PC", "encrypted": true, "includesPasswordsAndKeys": false, "captured": ["settings", "extras"], ' +
        '"groups": ["settings"], "apps": [] }')
    Set-Content -LiteralPath (Join-Path $staging 'data\settings\dev\gitconfig') -Value "[user]`n`tname = Fixture User" -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $TestDrive 'fixture-app\FixtureApp\settings.txt') -Value 'fixture settings' -Encoding ASCII
    & (Join-Path $env:SystemRoot 'System32\tar.exe') -a -c -f (Join-Path $staging 'extras\app-fixture.zip') -C (Join-Path $TestDrive 'fixture-app') FixtureApp
    Copy-Item -LiteralPath (Join-Path $staging 'extras\app-fixture.zip') -Destination (Join-Path $staging 'extras\app-waiting.zip')
    $admin = Test-IsAdmin
    $items = @(
        @{ Name = 'app-fixture'; File = 'app-fixture.zip'; Status = 'ok'; Kind = 'folder'; Admin = $admin; RestoreTo = '%LOCALAPPDATA%\FixtureApp' }
        @{ Name = 'app-waiting'; File = 'app-waiting.zip'; Status = 'ok'; Kind = 'folder'; Admin = $admin; RestoreTo = '%LOCALAPPDATA%\NotInstalled\Data' }
    )
    Set-Content -LiteralPath (Join-Path $staging 'extras\manifest.json') -Value (ConvertTo-Json @{ Items = $items } -Depth 4) -Encoding UTF8
    $FixtureBackup = Join-Path $TestDrive 'Fixture PC.hopover.7z'
    Push-Location $staging
    try { & $SevenZip a -t7z '-pcorrect horse battery' -mhe=on $FixtureBackup * | Out-Null } finally { Pop-Location }

    # A user with nothing on record: their own per-user folders, the 7zr.exe these tests
    # downloaded, an empty data folder, an empty folder to save Backups in, and the folder Restore
    # looks for Backups in, holding the fixture Backup twice: as made, and renamed.
    function New-Profile {
        $d = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        foreach ($sub in 'appdata\Hopover\bin', 'temp', 'home', 'data', 'out', 'backups\old') { New-Item -ItemType Directory -Path (Join-Path $d $sub) | Out-Null }
        Copy-Item -LiteralPath $SevenZip -Destination (Join-Path $d 'appdata\Hopover\bin')
        Copy-Item -LiteralPath $FixtureBackup -Destination (Join-Path $d 'backups\Fixture PC.hopover.7z')
        Copy-Item -LiteralPath $FixtureBackup -Destination (Join-Path $d 'backups\old\renamed.7z')
        [pscustomobject]@{ Dir = $d; AppData = (Join-Path $d 'appdata'); Temp = (Join-Path $d 'temp'); Home = (Join-Path $d 'home'); Data = (Join-Path $d 'data')
            Out = (Join-Path $d 'out'); Backups = (Join-Path $d 'backups'); RunOnce = (Join-Path $RunOnceRoot "$(Split-Path -Leaf $d)\RunOnce") }
    }

    # Runs $Block with that user's per-user folders as the environment, then puts it back. $Mode
    # and $HelperMode tell the stand-in Back up and the stand-in helper what to do.
    function Invoke-AsUser($Where, [scriptblock]$Block, [string]$Mode, [string]$HelperMode) {
        $names = 'LOCALAPPDATA', 'USERPROFILE', 'TEMP', 'TMP', 'HOPOVER_DATA', 'HOPOVER_STUB', 'HOPOVER_STUB_HELPER', 'HOPOVER_OPTIONS'
        $saved = @{}; foreach ($k in $names) { $saved[$k] = [Environment]::GetEnvironmentVariable($k) }
        $env:LOCALAPPDATA = $Where.AppData; $env:USERPROFILE = $Where.Home; $env:TEMP = $Where.Temp; $env:TMP = $Where.Temp; $env:HOPOVER_DATA = $Where.Data; $env:HOPOVER_STUB = $Mode
        $env:HOPOVER_STUB_HELPER = $HelperMode; $env:HOPOVER_OPTIONS = $null
        try { & $Block }
        finally { foreach ($k in $names) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) } }
    }

    # Hopover.ps1 for that user, with the stand-in Back up unless $Real, and always the stand-in
    # elevated helper, the user's scratch RunOnce key and the stand-in for restarting Windows; with
    # $ProbeFile, the Ready check reads that probe fixture, with $RestartAfter a Restore acts as
    # though that step asked for a restart, and -Resume starts it as the RunOnce entry does. Returns
    # once it is serving.
    function Start-Server($Where, [string]$Mode = 'finishes', [switch]$Real, [string]$HelperMode, [string]$ProbeFile, [string]$RestartAfter, [switch]$Resume) {
        $port = Get-Random -Minimum 20000 -Maximum 45000
        $arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', """$Hopover""", '-NoBrowser', '-Port', $port, '-AdminHelper', """$StubHelper""", '-ScanScript', """$StubScan""",
            '-SearchFolder', """$($Where.Backups)""", '-RunOnceKey', """$($Where.RunOnce)""", '-RestartScript', """$StubRestart""")
        if (-not $Real) { $arguments += @('-BackupScript', """$Stub""") }
        if ($ProbeFile) { $arguments += @('-ProbeFile', """$ProbeFile""") }
        if ($RestartAfter) { $arguments += @('-RestartAfter', $RestartAfter) }
        if ($Resume) { $arguments += '-Resume' }
        $arguments += @('-PickerScript', """$(Join-Path $PSScriptRoot 'fixtures\Stub-Picker.ps1')""")
        $p = Invoke-AsUser $Where { Start-Process -FilePath $Shell -ArgumentList $arguments -WindowStyle Hidden -PassThru } $Mode $HelperMode
        $file = Join-Path $Where.AppData 'Hopover\server.json'
        $deadline = (Get-Date).AddSeconds(60)
        while ((Get-Date) -lt $deadline) {
            # Hopover may still have server.json open for writing. Try again next poll.
            try { $s = Read-JsonFile $file } catch [IO.IOException] { $s = $null }
            if ($s -and $s.pid -eq $p.Id) { return [pscustomobject]@{ Process = $p; Base = "http://localhost:$($s.port)"; Token = $s.token; Where = $Where } }
            if ($p.HasExited) { throw "Hopover.ps1 exited with $($p.ExitCode) before serving." }
            Start-Sleep -Milliseconds 200
        }
        throw 'Hopover.ps1 did not start serving within a minute.'
    }

    # Ends the server as closing its window does.
    function Stop-Server($Server) {
        if ($Server -and -not $Server.Process.HasExited) { Stop-Process -Id $Server.Process.Id -Force; $Server.Process.WaitForExit(20000) | Out-Null }
    }

    function Invoke-Api($Server, [string]$Method, [string]$Path, $Body, [bool]$Token = $true) {
        $req = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::new($Method), $Server.Base + $Path)
        if ($Token) { $req.Headers.Add('X-Token', $Server.Token) }
        if ($null -ne $Body) { $req.Content = [System.Net.Http.StringContent]::new((ConvertTo-Json -InputObject $Body -Depth 10 -Compress), $Utf8, 'application/json') }
        $res = $Http.SendAsync($req).GetAwaiter().GetResult()
        $text = $res.Content.ReadAsStringAsync().GetAwaiter().GetResult()
        $json = $null
        if ($res.Content.Headers.ContentType -and $res.Content.Headers.ContentType.MediaType -eq 'application/json') { $json = $text | ConvertFrom-Json }
        $headers = @{}
        foreach ($h in @($res.Headers) + @($res.Content.Headers)) { $headers[$h.Key] = ($h.Value -join ', ') }
        [pscustomobject]@{ Status = [int]$res.StatusCode; Headers = $headers; Text = $text; Json = $json }
    }

    # Does $Actual hold $Expected? The rules are in api-cases.json's $comment.
    function Test-Subset($Expected, $Actual) {
        if ($null -eq $Expected) { return $null -eq $Actual }
        if ($Expected -is [System.Management.Automation.PSCustomObject]) {
            if ($Actual -isnot [System.Management.Automation.PSCustomObject]) { return $false }
            foreach ($p in $Expected.PSObject.Properties) {
                $a = $Actual.PSObject.Properties[$p.Name]
                if (-not (Test-Subset $p.Value $(if ($a) { $a.Value } else { $null }))) { return $false }
            }
            return $true
        }
        if ($Expected -is [array]) {
            # @() around the whole if: assigning an if's output unrolls a one-item array to the item.
            $items = @(if ($null -eq $Actual) { } else { $Actual })
            if ($Expected.Count -eq 0) { return $items.Count -eq 0 }
            $i = 0
            foreach ($e in $Expected) {
                while ($i -lt $items.Count -and -not (Test-Subset $e $items[$i])) { $i++ }
                if ($i -ge $items.Count) { return $false }
                $i++
            }
            return $true
        }
        if ($Expected -is [string]) { return $null -ne $Actual -and ([string]$Actual) -clike $Expected }
        if ($Expected -is [bool]) { return $Actual -is [bool] -and $Actual -eq $Expected }
        return $null -ne $Actual -and $Actual -eq $Expected
    }

    # A step with every {name} filled in, as JSON text so each string is escaped once, and each '/'
    # in its body, expected JSON and files turned into Windows' '\' (api-cases.json's $comment).
    function Expand-Step($Step, $Vars) {
        $text = ConvertTo-Json -InputObject $Step -Depth 30 -Compress
        foreach ($k in $Vars.Keys) { $text = $text.Replace("{$k}", (ConvertTo-Json -InputObject ([string]$Vars[$k]) -Compress).Trim('"')) }
        $step = $text | ConvertFrom-Json
        if ($step.request -and $step.request.PSObject.Properties.Name -contains 'body') { $step.request.body = ConvertTo-WindowsSeparator $step.request.body }
        if ($step.expect -and $step.expect.PSObject.Properties.Name -contains 'json') { $step.expect.json = ConvertTo-WindowsSeparator $step.expect.json }
        if ($step.files) { $step.files = ConvertTo-WindowsSeparator $step.files }
        if ($step.make) { $step.make = ConvertTo-WindowsSeparator $step.make }
        $step
    }
    function ConvertTo-WindowsSeparator($Value) {
        if ($Value -is [string]) { return $Value.Replace('/', '\') }
        if ($Value -is [System.Management.Automation.PSCustomObject]) {
            foreach ($p in @($Value.PSObject.Properties)) { $p.Value = ConvertTo-WindowsSeparator $p.Value }
            return $Value
        }
        # The comma keeps an array an array, a one-item one included, when it is returned.
        if ($Value -is [array]) { return , @($Value | ForEach-Object { ConvertTo-WindowsSeparator $_ }) }
        return $Value
    }

    # A dotted path into JSON; a number picks an array's item.
    function Get-JsonPath($Json, [string]$Path) {
        $v = $Json
        foreach ($part in $Path.Split('.')) { if ($part -match '^\d+$') { $v = @($v)[[int]$part] } else { $v = $v.$part } }
        $v
    }

    function Invoke-Case($Case) {
        $where = New-Profile
        if ($Case.options) {
            [IO.File]::WriteAllText((Join-Path $where.AppData 'Hopover\options.json'), (ConvertTo-Json -InputObject $Case.options -Depth 10), $Utf8)
        }
        # The drive this user's folders are on, and two letters that aren't it.
        $here = $where.Dir.Substring(0, 1).ToUpper()
        $vars = @{ destination = $where.Out; missing = (Join-Path $where.Dir 'nowhere'); data = $where.Data; backups = $where.Backups; appdata = $where.AppData
            restore = (Join-Path $where.AppData 'Hopover\restore'); userstep = 'app-data'; os = 'windows'
            options = (Join-Path $where.AppData 'Hopover\options.json'); systemError = 'drive-windows'; hereName = $here
            here = $here; windows = @('W', 'V' | Where-Object { $_ -ne $here })[0]; usb = @('U', 'T' | Where-Object { $_ -ne $here })[0] }
        $probeFile = $null
        if ($Case.probe) {
            $probeFile = Join-Path $where.Dir 'probe.json'
            $text = ConvertTo-Json -InputObject $Case.probe -Depth 10
            foreach ($k in $vars.Keys) { $text = $text.Replace("{$k}", (ConvertTo-Json -InputObject ([string]$vars[$k]) -Compress).Trim('"')) }
            [IO.File]::WriteAllText($probeFile, $text, $Utf8)
        }
        $stubMode = if ($Case.backup) { $Case.backup } else { 'finishes' }
        $restartAfter = if ($Case.restartAfter) { ([string]$Case.restartAfter).Replace('{userstep}', $vars.userstep) } else { '' }
        $server = Start-Server $where $stubMode -Real:($stubMode -eq 'real') -HelperMode ([string]$Case.helper) -ProbeFile $probeFile -RestartAfter $restartAfter
        try {
            $n = 0
            foreach ($raw in @($Case.steps)) {
                if ($raw.os -and @($raw.os) -notcontains 'windows') { continue }
                $n++
                if ($raw.restart) {
                    Stop-Server $server
                    $server = Start-Server $where $stubMode -Real:($stubMode -eq 'real') -HelperMode ([string]$Case.helper) -ProbeFile $probeFile -RestartAfter $restartAfter -Resume:([bool]$raw.resume)
                    continue
                }
                $step = Expand-Step $raw $vars
                foreach ($m in @($step.make | Where-Object { $_ })) { New-Item -ItemType Directory -Path $m -Force | Out-Null }
                $r = $step.request
                $token = -not ($r.PSObject.Properties.Name -contains 'token' -and $r.token -eq $false)
                $body = if ($r.PSObject.Properties.Name -contains 'body') { $r.body } else { $null }
                $res = Invoke-Api $server $r.method $r.path $body $token
                if ($step.until) {
                    $deadline = (Get-Date).AddSeconds(30)
                    while (-not (Test-Subset $step.until $res.Json) -and (Get-Date) -lt $deadline) {
                        Start-Sleep -Milliseconds 250
                        $res = Invoke-Api $server $r.method $r.path $body $token
                    }
                }
                $where_ = "step $n ($($r.method) $($r.path)), which answered $($res.Status) $($res.Text)"
                $res.Status | Should -Be $step.expect.status -Because $where_
                if ($step.expect.headers) { foreach ($h in $step.expect.headers.PSObject.Properties) { $res.Headers[$h.Name] | Should -BeLikeExactly $h.Value -Because $where_ } }
                if ($step.expect.PSObject.Properties.Name -contains 'json') { Test-Subset $step.expect.json $res.Json | Should -BeTrue -Because $where_ }
                if ($step.expect.PSObject.Properties.Name -contains 'text') { $res.Text | Should -BeLike $step.expect.text -Because $where_ }
                if ($step.save) { foreach ($s in $step.save.PSObject.Properties) { $vars[$s.Name] = Get-JsonPath $res.Json $s.Value } }
                if ($step.files) {
                    foreach ($f in @($step.files.present | Where-Object { $_ })) { $f | Should -Exist -Because $where_ }
                    foreach ($f in @($step.files.absent | Where-Object { $_ })) { $f | Should -Not -Exist -Because $where_ }
                }
            }
        } finally { Stop-Server $server }
    }

    function Start-Backup($Server, [string]$Name, [string]$Phrase = 'correct horse battery', $Extra = @{}) {
        $body = @{ name = $Name; password = $Phrase; passwordAgain = $Phrase; destination = $Server.Where.Out } + $Extra
        $res = Invoke-Api $Server 'POST' '/api/backup' $body
        $res.Status | Should -Be 200 -Because $res.Text
        $res.Json.job.id
    }

    # The paths a Backup holds, sorted, and its hopover.json without the time it was made.
    $BackupPassword = (New-Object System.Net.NetworkCredential('', 'correct horse battery')).SecurePassword
    function Get-BackupListing([string]$File) {
        @((Invoke-SevenZip -SevenZip $SevenZip -Arguments @('l', '-ba', '-slt', '-sccUTF-8', $File) -Password $BackupPassword).Stdout -split "`r?`n" |
            Where-Object { $_ -like 'Path = *' } | ForEach-Object { $_.Substring(7) } | Sort-Object)
    }
    function Get-BackupManifest([string]$File) {
        $m = (Read-BackupManifest -Path $File -Password $BackupPassword -SevenZip $SevenZip).Manifest
        $m.PSObject.Properties.Remove('created')
        $m
    }

    function Wait-OpenPicker($Where) {
        $opened = Join-Path $Where.Out 'opened'
        $deadline = (Get-Date).AddSeconds(10)
        while (-not (Test-Path $opened) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 50 }
        $opened | Should -Exist
        Get-Process -Id ([int][IO.File]::ReadAllText($opened))
    }

    function Wait-PickerResult($Server, $Poll) {
        $deadline = (Get-Date).AddSeconds(10)
        do {
            Start-Sleep -Milliseconds 50
            $result = Invoke-Api $Server 'GET' $Poll
        } while ($result.Status -eq 202 -and (Get-Date) -lt $deadline)
        $result.Status | Should -Be 200
        (Invoke-Api $Server 'GET' $Poll).Status | Should -Be 404
        $result.Json
    }

    function Wait-HopoverJob($Server, [string]$Id, [scriptblock]$Until) {
        $deadline = (Get-Date).AddSeconds(60)
        do {
            $r = (Invoke-Api $Server 'GET' "/api/jobs/$Id/events?since=0").Json
            if (& $Until $r) { return $r }
            Start-Sleep -Milliseconds 250
        } while ((Get-Date) -lt $deadline)
        throw "Job $Id didn't get there in a minute: $(ConvertTo-Json -InputObject $r -Depth 6 -Compress)"
    }
}

AfterAll {
    if (Test-Path -LiteralPath $RunOnceRoot) { Remove-Item -LiteralPath $RunOnceRoot -Recurse -Force }
}

Describe 'The page API (api-cases.json)' {
    It '<Title>' -ForEach $ApiCases {
        Invoke-Case $Case
    }
}

Describe 'The page''s string table' {
    It 'words every message code the scripts and the server send' {
        $page = Get-Content -LiteralPath (Join-Path $root 'ui\index.html') -Raw
        $codes = foreach ($f in 'Hopover.ps1', 'New-Backup.ps1', 'Measure-Backup.ps1', 'Restore-Backup.ps1', 'Restore.ps1', 'Invoke-AdminSteps.ps1', 'Test-WipeReady.ps1', 'lib\Jobs.ps1', 'lib\Server.ps1', 'lib\Plan.ps1', 'lib\Todo.ps1') {
            $text = Get-Content -LiteralPath (Join-Path $root $f) -Raw
            [regex]::Matches($text, "-Code '([a-z-]+)'|Send-Error \`$\w+ \d+ '([a-z-]+)'|Close-EndedJob \`$\w+ '([a-z-]+)'|Add-Todo '([a-z-]+)'|code = '([a-z-]+)'") |
                ForEach-Object { @($_.Groups[1].Value, $_.Groups[2].Value, $_.Groups[3].Value, $_.Groups[4].Value, $_.Groups[5].Value) | Where-Object { $_ } }
        }
        $codes = @($codes | Sort-Object -Unique)
        $codes.Count | Should -BeGreaterThan 15
        foreach ($c in $codes) { $page | Should -Match "'$([regex]::Escape($c))':" -Because "the code $c" }
    }

    It 'words each code once: a second entry would silently replace the first' {
        $page = Get-Content -LiteralPath (Join-Path $root 'ui\index.html') -Raw
        $keys = @([regex]::Matches($page, "(?m)^  '([a-z0-9-]+)':") | ForEach-Object { $_.Groups[1].Value })
        $keys.Count | Should -BeGreaterThan 100
        @($keys | Group-Object | Where-Object Count -gt 1 | ForEach-Object Name) | Should -BeNullOrEmpty
    }

    It 'words every result of the Ready check, each rule''s name and every item to confirm' {
        $page = Get-Content -LiteralPath (Join-Path $root 'ui\index.html') -Raw
        $ready = Get-Content -LiteralPath (Join-Path $root 'lib\Ready.ps1') -Raw
        $made = [regex]::Matches($ready, "New-ReadyResult '[a-z]+' '([a-z-]+)' '([a-z-]+)'")
        $made.Count | Should -BeGreaterThan 20
        $rules = @($made | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
        $codes = @($made | ForEach-Object { $_.Groups[2].Value }) + @([regex]::Matches($ready, "'(confirm-[a-z-]+)'") | ForEach-Object { $_.Groups[1].Value } | Where-Object { $rules -notcontains $_ })
        # A copy that doesn't open is copy- and Test-Backup's result.
        $codes += 'wrong-password', 'password-needed', 'missing', 'damaged' | ForEach-Object { "copy-$_" }
        foreach ($c in @($codes | Sort-Object -Unique)) { $page | Should -Match "'$([regex]::Escape($c))':" -Because "the code $c" }
        foreach ($rule in $rules) { $page | Should -Match "'rule-$([regex]::Escape($rule))':" -Because "the rule $rule" }
        foreach ($step in 'probe', 'test') { $page | Should -Match "'step-ready-${step}':" -Because "Test-WipeReady.ps1's step $step" }
    }

    It 'words every way a Backup can fail to open, which a Restore reports as backup- and the result' {
        $page = Get-Content -LiteralPath (Join-Path $root 'ui\index.html') -Raw
        foreach ($r in 'wrong-password', 'password-needed', 'missing', 'damaged', 'newer') { $page | Should -Match "'backup-$r':" -Because "Read-BackupManifest's result $r" }
    }
}

Describe 'Customize, from the latest scan that finished' {
    BeforeAll {
        # A scan this user ran before the server started, which found one app: $Finished says
        # whether it said it finished; one that didn't ended with the server that ran it.
        function New-ScanJob($Where, [string]$Id, [string]$App, [switch]$Finished) {
            $dir = Join-Path $Where.AppData "Hopover\jobs\$Id"
            New-Item -ItemType Directory -Path (Join-Path $dir 'scan\data') -Force | Out-Null
            [IO.File]::WriteAllText((Join-Path $dir 'job.json'), (ConvertTo-Json -InputObject ([ordered]@{ id = $Id; kind = 'scan'; started = '2026-01-01T00:00:00Z'; name = 'Old PC' })), $Utf8)
            [IO.File]::WriteAllText((Join-Path $dir 'scan\data\winget-packages.json'), "{ ""Sources"": [ { ""SourceDetails"": { ""Name"": ""winget"" }, ""Packages"": [ { ""PackageIdentifier"": ""$App"" } ] } ] }", $Utf8)
            $events = Join-Path $dir 'events.jsonl'
            Add-JobEvent -Path $events -Type 'job-started' -Code 'scan-started'
            if ($Finished) { Add-JobEvent -Path $events -Type 'job-finished' -Ok $true -Code 'scan-made' }
        }
        function Get-Apps($Server) {
            $r = Invoke-Api $Server 'GET' '/api/data' $null
            if ($r.Status -ne 200) { return "status $($r.Status)" }
            @($r.Json.steps | Where-Object name -EQ 'winget')[0].groups | ForEach-Object { $_.items } | ForEach-Object key
        }
    }

    It 'has nothing to customize when the only scan never finished' {
        $where = New-Profile
        New-ScanJob $where '20260101-000000-aaaaaa' 'Unfinished.App'
        $server = Start-Server $where
        try { (Invoke-Api $server 'GET' '/api/data' $null).Json.error | Should -Be 'scan-needed' }
        finally { Stop-Server $server }
    }

    It 'customizes the newest scan, not an older one' {
        $where = New-Profile
        New-ScanJob $where '20260101-000000-aaaaaa' 'Old.App' -Finished
        $server = Start-Server $where
        try {
            Get-Apps $server | Should -Be @('Old.App')
            $id = (Invoke-Api $server 'POST' '/api/scan' $null).Json.job.id
            Wait-HopoverJob $server $id { param($r) $r.job.status -ne 'running' } | Out-Null
            Get-Apps $server | Should -Be @('Mozilla.Firefox')
        } finally { Stop-Server $server }
    }
}

Describe 'Check I''m ready, from the latest check that finished' {
    BeforeAll {
        # A Ready check this user ran before the server started, which saved what it found (all
        # copies missing, on a PC with one drive): $Finished says whether it said it finished.
        function New-ReadyJob($Where, [string]$Id, [string]$Copy, [switch]$Finished) {
            $dir = Join-Path $Where.AppData "Hopover\jobs\$Id"
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            [IO.File]::WriteAllText((Join-Path $dir 'job.json'), (ConvertTo-Json -InputObject ([ordered]@{ id = $Id; kind = 'ready'; started = '2026-01-01T00:00:00Z'; name = 'Old PC'; copies = @($Copy) })), $Utf8)
            $record = [ordered]@{ copies = @($Copy); checked = '2026-01-01T00:00:00Z'; maxAgeHours = 24
                probe = [ordered]@{ drives = @([ordered]@{ letter = 'Q'; label = 'Windows'; system = $true; removable = $false }); syncedFolders = @(); cloudBackup = $null; repos = @(); installerMedia = @() }
                tested = @([ordered]@{ path = $Copy; result = 'missing'; message = ''; created = $null; groups = @(); identity = $null }) }
            [IO.File]::WriteAllText((Join-Path $dir 'ready.json'), (ConvertTo-Json -InputObject $record -Depth 8), $Utf8)
            $events = Join-Path $dir 'events.jsonl'
            Add-JobEvent -Path $events -Type 'job-started' -Code 'ready-started'
            if ($Finished) { Add-JobEvent -Path $events -Type 'job-finished' -Ok $true -Code 'ready-checked' -Details @{ ready = $false } }
        }
    }

    It 'shows the check before a newer one that didn''t finish, and names that one' {
        $where = New-Profile
        New-ReadyJob $where '20260101-000000-aaaaaa' 'Q:\Older.hopover.7z' -Finished
        New-ReadyJob $where '20260101-000001-bbbbbb' 'Q:\Newer.hopover.7z'
        $server = Start-Server $where
        try {
            $view = (Invoke-Api $server 'GET' '/api/ready').Json
            $view.check.job | Should -Be '20260101-000000-aaaaaa'
            @($view.check.copies) | Should -Be @('Q:\Older.hopover.7z')
            $view.latest.id | Should -Be '20260101-000001-bbbbbb'
            $view.latest.status | Should -Be 'failed' -Because 'it ended with the server that ran it'
        } finally { Stop-Server $server }
    }
}

Describe 'A Restore that waits for Windows to restart' {
    It 'starts Hopover with -Resume from RunOnce as you sign in, and removes the entry once it carries on' {
        $where = New-Profile
        $server = Start-Server $where -RestartAfter 'app-data'
        try {
            $res = Invoke-Api $server 'POST' '/api/restore' @{ path = (Join-Path $where.Backups 'Fixture PC.hopover.7z'); password = 'correct horse battery'; steps = @('app-data') }
            $res.Status | Should -Be 200 -Because $res.Text
            [void](Wait-HopoverJob $server $res.Json.job.id { param($r) $r.job.status -ne 'running' })
            (Get-ItemProperty -LiteralPath $where.RunOnce -Name 'Hopover').Hopover | Should -BeExactly """$(Join-Path $root 'Hopover.cmd')"" -Resume"
            Stop-Server $server
            $server = Start-Server $where -Resume
            Get-ItemProperty -LiteralPath $where.RunOnce -Name 'Hopover' -ErrorAction SilentlyContinue | Should -BeNullOrEmpty
        } finally { Stop-Server $server }
    }

    It 'carries on from the page, once asked, when no RunOnce entry will' {
        $where = New-Profile
        $server = Start-Server $where -RestartAfter 'app-data'
        try {
            $res = Invoke-Api $server 'POST' '/api/restore' @{ path = (Join-Path $where.Backups 'Fixture PC.hopover.7z'); password = 'correct horse battery'; steps = @('app-data') }
            $waited = $res.Json.job.id
            [void](Wait-HopoverJob $server $waited { param($r) $r.job.status -ne 'running' })
            # As after a sign-in that ran the entry but didn't get Hopover going.
            Remove-ItemProperty -LiteralPath $where.RunOnce -Name 'Hopover'
            (Invoke-Api $server 'GET' '/api/state').Json.restart.runOnce | Should -BeFalse
            (Invoke-Api $server 'POST' '/api/restart/carry-on' @{}).Json.error | Should -Be 'confirm-needed'
            $on = Invoke-Api $server 'POST' '/api/restart/carry-on' @{ confirm = $true }
            $on.Status | Should -Be 200 -Because $on.Text
            $done = Wait-HopoverJob $server $on.Json.job.id { param($r) $r.job.status -ne 'running' }
            $done.job.status | Should -Be 'finished' -Because (ConvertTo-Json -InputObject $done.events -Depth 6)
            (Invoke-Api $server 'GET' "/api/jobs/$waited/events?since=0").Json.job.status | Should -Be 'finished'
            (Invoke-Api $server 'GET' '/api/state').Json.restart | Should -BeNullOrEmpty
        } finally { Stop-Server $server }
    }
}

Describe 'Finishing a to-do item ("I''ve opened it, finish it")' {
    It 'leaves the item unticked when running its step again fails' {
        $where = New-Profile
        $server = Start-Server $where
        try {
            $res = Invoke-Api $server 'POST' '/api/restore' @{ path = (Join-Path $where.Backups 'Fixture PC.hopover.7z'); password = 'correct horse battery'; steps = @('app-data') }
            [void](Wait-HopoverJob $server $res.Json.job.id { param($r) $r.job.status -ne 'running' })
            # A step Restore.ps1 doesn't know: running it again fails before it starts.
            $file = Join-Path $where.AppData 'Hopover\todo.json'
            $todo = Get-Content -LiteralPath $file -Raw | ConvertFrom-Json
            $todo.items[0].step = 'nothing-like-it'
            [IO.File]::WriteAllText($file, (ConvertTo-Json -InputObject $todo -Depth 8), $Utf8)
            $id = $todo.items[0].id
            $on = Invoke-Api $server 'POST' '/api/todo/finish' @{ id = $id }
            $on.Status | Should -Be 200 -Because $on.Text
            $done = Wait-HopoverJob $server $on.Json.job.id { param($r) $r.job.status -ne 'running' }
            $end = @($done.events | Where-Object { $_.type -eq 'job-finished' })[0]
            $end.code | Should -Be 'restore-finished-step'
            $end.details.PSObject.Properties.Name | Should -Contain 'done'
            $end.details.done | Should -BeFalse
            # Still on the list, unticked: ticked, it would be the last, and the list would be gone.
            $left = @((Invoke-Api $server 'GET' '/api/state').Json.todo.items | Where-Object { $_.id -eq $id })
            $left.Count | Should -Be 1
            $left[0].done | Should -BeFalse
        } finally { Stop-Server $server }
    }
}

Describe 'Server startup' {
    It 'retries a poll that reads server.json during a write' {
        $where = New-Profile
        $file = Join-Path $where.AppData 'Hopover\server.json'
        $writer = [IO.File]::CreateText($file)
        $writer.Write((ConvertTo-Json @{ pid = $PID; port = 23456; token = 'fixture' }))
        $writer.Flush()
        # Stand in for the child process and finish its write between the first two polls.
        function Invoke-AsUser { Get-Process -Id $PID }
        Mock Start-Sleep { $writer.Dispose() }
        try {
            $server = Start-Server $where
            $server.Base | Should -Be 'http://localhost:23456'
        } finally { $writer.Dispose() }
    }
}

Describe 'Hopover.ps1 jobs' {
    BeforeEach { $server = $null }
    AfterEach { Stop-Server $server }

    It 'closes a held file picker when the server exits' {
        $where = New-Profile
        $server = Start-Server $where
        (Invoke-Api $server 'POST' '/api/pick-file' @{ start = $where.Out }).Status | Should -Be 202
        $child = Wait-OpenPicker $where
        $child.HasExited | Should -BeFalse
        Stop-Server $server
        $child.WaitForExit(5000) | Should -BeTrue
    }

    It 'serves state, job events and Stop while the folder picker stays open' {
        $where = New-Profile
        $server = Start-Server $where 'waits'
        $pick = Invoke-Api $server 'POST' '/api/pick-folder' @{ start = $where.Out }
        $pick.Status | Should -Be 202
        $poll = "/api/pickers/$($pick.Json.pending)"
        [void](Wait-OpenPicker $where)
        (Invoke-Api $server 'GET' $poll $null $false).Status | Should -Be 403
        (Invoke-Api $server 'GET' '/api/pickers/other').Status | Should -Be 404
        (Invoke-Api $server 'POST' '/api/pick-file' @{}).Status | Should -Be 409
        (Invoke-Api $server 'GET' '/api/state').Status | Should -Be 200
        $id = Start-Backup $server 'Waiting PC'
        [void](Wait-HopoverJob $server $id { param($r) @($r.events | Where-Object { $_.type -eq 'step-started' }).Count })
        (Invoke-Api $server 'POST' "/api/jobs/$id/stop" @{ confirm = $true }).Json.job.status | Should -Be 'stopped'
        (Invoke-Api $server 'GET' $poll).Status | Should -Be 202
        New-Item -ItemType File -Path (Join-Path $where.Out 'release') | Out-Null
        (Wait-PickerResult $server $poll).path | Should -Be $where.Out
    }

    It 'clears the file picker after cancellation and returns a Backup on retry' {
        $where = New-Profile
        $server = Start-Server $where
        $old = Join-Path $where.Backups 'old'
        foreach ($folder in $where.Out, $old) {
            New-Item -ItemType File -Path (Join-Path $folder 'release') | Out-Null
        }
        $first = Invoke-Api $server 'POST' '/api/pick-file' @{ start = $where.Out }
        $poll = "/api/pickers/$($first.Json.pending)"
        $cancel = Wait-PickerResult $server $poll
        $cancel.picker | Should -BeTrue
        $cancel.backup | Should -BeNullOrEmpty
        $next = Invoke-Api $server 'POST' '/api/pick-file' @{ start = $old }
        (Invoke-Api $server 'GET' $poll).Status | Should -Be 404
        $picked = Wait-PickerResult $server "/api/pickers/$($next.Json.pending)"
        $picked.backup.path | Should -Be (Join-Path $old 'renamed.7z')
    }

    It 'reports a split Backup name collision in either folder before starting a job' {
        $where = New-Profile
        $server = Start-Server $where
        [IO.File]::WriteAllText((Join-Path $where.Backups 'laptop.hopover.7z.001'), 'old')
        foreach ($folder in $where.Out, $where.Backups) {
            $body = @{ name = 'Laptop'; destination = $folder; password = 'correct horse battery'; passwordAgain = 'correct horse battery' }
            if ($folder -eq $where.Out) { $body.copyTo = $where.Backups }
            $res = Invoke-Api $server 'POST' '/api/backup' $body
            $res.Status | Should -Be 400
            $res.Json.error | Should -Be 'backup-exists'
            $res.Json.details.path | Should -Be $where.Backups
        }
    }

    It 'gives a Back up its password on standard input, never on its command line' {
        $server = Start-Server (New-Profile)
        $id = Start-Backup $server 'Test PC' 'correct horse battery'
        [void](Wait-HopoverJob $server $id { param($r) $r.job.status -eq 'finished' })
        $received = Read-JsonFile (Join-Path $server.Where.AppData "Hopover\jobs\$id\received.json")
        $received.stdin | Should -BeExactly 'correct horse battery'
        $received.commandLine | Should -Not -Match 'horse'
        $received.commandLine | Should -Match ([regex]::Escape('-Name "Test PC"'))
    }

    It 'includes passwords and keys in a Back up unless the page unticks them' {
        $server = Start-Server (New-Profile)
        $with = Start-Backup $server 'With keys'
        [void](Wait-HopoverJob $server $with { param($r) $r.job.status -eq 'finished' })
        $without = Start-Backup $server 'Without keys' -Extra @{ passwordsAndKeys = $false }
        [void](Wait-HopoverJob $server $without { param($r) $r.job.status -eq 'finished' })
        (Read-JsonFile (Join-Path $server.Where.AppData "Hopover\jobs\$with\received.json")).passwordsAndKeys | Should -BeTrue
        (Read-JsonFile (Join-Path $server.Where.AppData "Hopover\jobs\$without\received.json")).passwordsAndKeys | Should -BeFalse
    }

    It 'gives a Back up the latest scan that finished, for its room check' {
        $server = Start-Server (New-Profile)
        $before = Start-Backup $server 'Before a scan'
        [void](Wait-HopoverJob $server $before { param($r) $r.job.status -eq 'finished' })
        (Read-JsonFile (Join-Path $server.Where.AppData "Hopover\jobs\$before\received.json")).scanDir | Should -BeNullOrEmpty
        # A scan that finished, as one the page ran.
        $scan = Join-Path $server.Where.AppData 'Hopover\jobs\20260101-000000-aaaaaa'
        New-Item -ItemType Directory -Path (Join-Path $scan 'scan') -Force | Out-Null
        [IO.File]::WriteAllText((Join-Path $scan 'job.json'), (ConvertTo-Json -InputObject ([ordered]@{ id = '20260101-000000-aaaaaa'; kind = 'scan'; started = '2026-01-01T00:00:00Z'; name = 'Test PC' })), $Utf8)
        Add-JobEvent -Path (Join-Path $scan 'events.jsonl') -Type 'job-finished' -Ok $true -Code 'scan-made'
        $after = Start-Backup $server 'After a scan'
        [void](Wait-HopoverJob $server $after { param($r) $r.job.status -eq 'finished' })
        (Read-JsonFile (Join-Path $server.Where.AppData "Hopover\jobs\$after\received.json")).scanDir | Should -Be (Join-Path $scan 'scan')
    }

    It 'removes the job''s staging copy when the job is stopped' {
        $server = Start-Server (New-Profile) 'waits'
        $id = Start-Backup $server 'Waiting PC'
        [void](Wait-HopoverJob $server $id { param($r) @($r.events | Where-Object { $_.type -eq 'step-started' }).Count })
        $staging = Join-Path $server.Where.AppData "Hopover\jobs\$id\staging"
        Join-Path $staging 'unencrypted.txt' | Should -Exist
        $stub = @(Get-CimInstance Win32_Process -Filter "ParentProcessId = $($server.Process.Id)" | Where-Object { $_.CommandLine -match 'Stub-Backup' })
        $stub.Count | Should -Be 1
        (Invoke-Api $server 'POST' "/api/jobs/$id/stop" @{ confirm = $true }).Status | Should -Be 200
        $staging | Should -Not -Exist
        Get-Process -Id $stub[0].ProcessId -ErrorAction SilentlyContinue | Should -BeNullOrEmpty -Because 'Stop ends the job''s processes'
    }

    It 'ends a job when Hopover''s window closes, and says so when Hopover starts again' {
        $where = New-Profile
        $server = Start-Server $where 'waits'
        $id = Start-Backup $server 'Waiting PC'
        [void](Wait-HopoverJob $server $id { param($r) @($r.events | Where-Object { $_.type -eq 'step-started' }).Count })
        $stub = @(Get-CimInstance Win32_Process -Filter "ParentProcessId = $($server.Process.Id)" | Where-Object { $_.CommandLine -match 'Stub-Backup' })
        $stub.Count | Should -Be 1
        Stop-Server $server
        $deadline = (Get-Date).AddSeconds(20)
        while ((Get-Process -Id $stub[0].ProcessId -ErrorAction SilentlyContinue) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 200 }
        Get-Process -Id $stub[0].ProcessId -ErrorAction SilentlyContinue | Should -BeNullOrEmpty

        $server = Start-Server $where 'waits'
        # Cleared as Hopover starts, before anything asks: the staging copy is unencrypted.
        Join-Path $where.Out 'Waiting PC.hopover.7z' | Should -Not -Exist
        Join-Path $where.AppData "Hopover\jobs\$id\staging" | Should -Not -Exist
        $state = (Invoke-Api $server 'GET' '/api/state').Json
        $state.activeJob | Should -BeNullOrEmpty
        $state.lastJob.id | Should -Be $id
        $state.lastJob.status | Should -Be 'failed'
        $events = (Invoke-Api $server 'GET' "/api/jobs/$id/events?since=0").Json.events
        @($events | Where-Object { $_.type -eq 'job-finished' -and $_.code -eq 'job-interrupted' }).Count | Should -Be 1
        Join-Path $where.Out 'Waiting PC.hopover.7z' | Should -Not -Exist
        Join-Path $where.AppData "Hopover\jobs\$id\staging" | Should -Not -Exist
    }

    It 'keeps a Backup that was made before Hopover''s window closed, though the job hadn''t said so' {
        $where = New-Profile
        $server = Start-Server $where 'packed'
        $id = Start-Backup $server 'Packed PC'
        [void](Wait-HopoverJob $server $id { param($r) @($r.events | Where-Object { $_.type -eq 'step-finished' -and $_.step -eq 'pack' }).Count })
        Stop-Server $server
        $server = Start-Server $where 'packed'
        (Invoke-Api $server 'GET' '/api/state').Json.lastJob.status | Should -Be 'failed'
        Join-Path $where.Out 'Packed PC.hopover.7z' | Should -Exist
    }

    It 'reads past an event the job was killed in the middle of writing' {
        $server = Start-Server (New-Profile) 'torn'
        $id = Start-Backup $server 'Torn PC'
        [void](Wait-HopoverJob $server $id { param($r) @($r.events | Where-Object { $_.type -eq 'step-started' }).Count })
        Start-Sleep -Milliseconds 500
        (Invoke-Api $server 'POST' "/api/jobs/$id/stop" @{ confirm = $true }).Status | Should -Be 200
        $r = Invoke-Api $server 'GET' "/api/jobs/$id/events?since=0"
        $r.Status | Should -Be 200 -Because $r.Text
        $r.Json.job.status | Should -Be 'stopped'
        @($r.Json.events | Where-Object { $_.code -eq 'job-stopped' }).Count | Should -Be 1
    }

    It 'doesn''t lose an event the job was still writing when the page asked' {
        $server = Start-Server (New-Profile) 'slow'
        $id = Start-Backup $server 'Slow PC'
        [void](Wait-HopoverJob $server $id { param($r) @($r.events | Where-Object { $_.type -eq 'step-started' }).Count })
        Start-Sleep -Milliseconds 800   # the event's first half is on disk now, its second isn't
        $first = (Invoke-Api $server 'GET' "/api/jobs/$id/events?since=0").Json
        @($first.events | Where-Object { $_.type -eq 'message' }).Count | Should -Be 0
        Start-Sleep -Seconds 4
        $then = (Invoke-Api $server 'GET' "/api/jobs/$id/events?since=$($first.next)").Json
        @($then.events | Where-Object { $_.type -eq 'message' -and $_.code -eq 'only-some-steps' }).Count | Should -Be 1
    }

    It 'starts despite a job folder whose records it can''t read' {
        $where = New-Profile
        $bad = Join-Path $where.AppData 'Hopover\jobs\20260101-000000-abcdef'
        New-Item -ItemType Directory -Path $bad -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $bad 'job.json') -Value '' -Encoding ASCII
        Set-Content -LiteralPath (Join-Path $bad 'events.jsonl') -Value '{"type":"job-sta' -Encoding ASCII
        # JSON, but not a job's record.
        $odd = Join-Path $where.AppData 'Hopover\jobs\20260101-000001-abcdef'
        New-Item -ItemType Directory -Path $odd -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $odd 'job.json') -Value '{ "kind": "backup", "name": "Odd" }' -Encoding ASCII
        $server = Start-Server $where
        $r = Invoke-Api $server 'GET' '/api/state'
        $r.Status | Should -Be 200 -Because $r.Text
        $r.Json.activeJob | Should -BeNullOrEmpty
    }

    It 'keeps its token out of the page, which another user on this PC could fetch' {
        $server = Start-Server (New-Profile)
        $page = Invoke-Api $server 'GET' '/' $null $false
        $page.Status | Should -Be 200
        $page.Text | Should -Not -Match $server.Token
    }

    It 'opens the Hopover already running instead of starting a second one' {
        $where = New-Profile
        $server = Start-Server $where
        $before = Get-Content -LiteralPath (Join-Path $where.AppData 'Hopover\server.json') -Raw
        $ErrorActionPreference = 'Continue'   # the child's own errors are output to read, not to throw
        $out = Invoke-AsUser $where { & $Shell -NoProfile -ExecutionPolicy Bypass -File $Hopover -NoBrowser -Port 1 2>&1 | Out-String }
        $LASTEXITCODE | Should -Be 0
        $out | Should -Match ([regex]::Escape("already running: $($server.Base)/"))
        Get-Content -LiteralPath (Join-Path $where.AppData 'Hopover\server.json') -Raw | Should -BeExactly $before
    }

    It 'never starts a second Hopover over a running one it can''t reach, nor touches its job' {
        $where = New-Profile
        $server = Start-Server $where 'waits'
        $id = Start-Backup $server 'Waiting PC'
        [void](Wait-HopoverJob $server $id { param($r) @($r.events | Where-Object { $_.type -eq 'step-started' }).Count })
        # As when the first is busy (its folder dialog open) and doesn't answer.
        Remove-Item -LiteralPath (Join-Path $where.AppData 'Hopover\server.json')
        $ErrorActionPreference = 'Continue'
        $out = Invoke-AsUser $where { & $Shell -NoProfile -ExecutionPolicy Bypass -File $Hopover -NoBrowser -Port 1 2>&1 | Out-String }
        $LASTEXITCODE | Should -Not -Be 0 -Because $out
        $out | Should -Match 'already running'
        (Invoke-Api $server 'GET' "/api/jobs/$id/events?since=0").Json.job.status | Should -Be 'running'
        Join-Path $where.AppData "Hopover\jobs\$id\staging\unencrypted.txt" | Should -Exist
    }

    It 'says why, in plain words, when New-Backup.ps1 fails' {
        $server = Start-Server (New-Profile) -Real
        $id = Start-Backup $server 'Failing PC' 'correct horse battery' @{ steps = @('nonsense') }
        $done = Wait-HopoverJob $server $id { param($r) $r.job.status -ne 'running' }
        $done.job.status | Should -Be 'failed'
        $end = @($done.events | Where-Object { $_.type -eq 'job-finished' })
        $end.Count | Should -Be 1
        $end[0].code | Should -Be 'backup-failed'
        $end[0].details.reason | Should -Match 'Unknown step\(s\): nonsense'
    }

    It 'makes, from the page, the same Backup as the command line' {
        $where = New-Profile
        $server = Start-Server $where -Real
        $id = Start-Backup $server 'From the page' 'correct horse battery' @{ steps = @() }
        $done = Wait-HopoverJob $server $id { param($r) $r.job.status -ne 'running' }
        $done.job.status | Should -Be 'finished' -Because (ConvertTo-Json -InputObject $done.events -Depth 6)
        $made = @($done.events | Where-Object { $_.type -eq 'job-finished' })[0].details.path
        $made | Should -Be (Join-Path $where.Out 'From the page.hopover.7z')
        # New-Backup.ps1's own events: packing, the file it made, and the end.
        $types = @($done.events | ForEach-Object { "$($_.type):$($_.step)$($_.code)" })
        $types | Should -Contain 'step-started:pack'
        $types | Should -Contain 'step-finished:pack'
        $types | Should -Contain 'item:backup-file'
        $types | Should -Contain 'message:only-some-steps'
        $types | Should -Not -Contain 'message:helper-given' -Because 'no step needed administrator rights, so nothing asked for them'
        @($done.events | Where-Object { $_.type -eq 'percent' })[-1].percent | Should -Be 100
        # Once the job's process has exited, Hopover removes its staging folder too.
        $staging = Join-Path $where.AppData "Hopover\jobs\$id\staging"
        $deadline = (Get-Date).AddSeconds(15)
        while ((Test-Path -LiteralPath $staging) -and (Get-Date) -lt $deadline) { [void](Invoke-Api $server 'GET' "/api/jobs/$id/events?since=0"); Start-Sleep -Milliseconds 250 }
        $staging | Should -Not -Exist

        $ErrorActionPreference = 'Continue'
        $out = Invoke-AsUser $where { 'correct horse battery' | & $Shell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'New-Backup.ps1') -Destination $where.Out -Name 'From the command line' -Steps ',' 2>&1 | Out-String }
        $LASTEXITCODE | Should -Be 0 -Because $out

        $page = Get-BackupListing $made
        $page.Count | Should -BeGreaterThan 0
        $page | Should -Be (Get-BackupListing (Join-Path $where.Out 'From the command line.hopover.7z'))
        $manifests = foreach ($f in $made, (Join-Path $where.Out 'From the command line.hopover.7z')) { ConvertTo-Json -InputObject (Get-BackupManifest $f) -Depth 6 -Compress }
        $manifests[0] | Should -BeExactly $manifests[1]
    }

    It 'puts the drivers the administrator helper saved in a Back up made from the page' {
        $server = Start-Server (New-Profile) -Real
        $id = Start-Backup $server 'With drivers' 'correct horse battery' @{ steps = @('drivers') }
        $done = Wait-HopoverJob $server $id { param($r) $r.job.status -ne 'running' }
        $done.job.status | Should -Be 'finished' -Because (ConvertTo-Json -InputObject $done.events -Depth 6)
        @($done.events | Where-Object { $_.code -eq 'helper-given' }).Count | Should -Be 1 -Because 'one helper runs every administrator step'
        @($done.events | Where-Object { $_.type -eq 'percent' })[0].percent | Should -Be 50 -Because 'the drivers are one of the two shares, packing the other'
        $made = @($done.events | Where-Object { $_.type -eq 'job-finished' })[0].details.path
        Get-BackupListing $made | Should -Contain 'drivers\README.md'
        Get-BackupListing $made | Should -Contain 'data\settings\windows\drivers.md' -Because "the restore plan's Drivers view reads the device list there"
        @((Get-BackupManifest $made).captured) | Should -Contain 'drivers'
    }

    It 'leaves the drivers out of a Back up whose plan turns them off, and asks for no administrator rights' {
        $where = New-Profile
        [IO.File]::WriteAllText((Join-Path $where.Data 'restore-plan.json'), '{ "SkipSteps": [ "drivers" ], "Skip": {} }', $Utf8)
        $server = Start-Server $where -Real
        $id = Start-Backup $server 'Plan PC' 'correct horse battery' @{ steps = @('drivers') }
        $done = Wait-HopoverJob $server $id { param($r) $r.job.status -ne 'running' }
        $done.job.status | Should -Be 'finished' -Because (ConvertTo-Json -InputObject $done.events -Depth 6)
        @($done.events | Where-Object { $_.code -eq 'helper-given' }).Count | Should -Be 0 -Because 'no step needs the rights'
        $made = @($done.events | Where-Object { $_.type -eq 'job-finished' })[0].details.path
        @(Get-BackupListing $made | Where-Object { $_ -like 'drivers*' }).Count | Should -Be 0
        Get-BackupListing $made | Should -Contain 'data\restore-plan.json' -Because 'the restore reads the same plan'
    }

    It 'leaves the drivers out of the Backup when the administrator helper <Why>' -ForEach @(
        @{ Why = 'is declined'; Mode = 'declines' }
        @{ Why = 'fails before saving them'; Mode = 'fails' }
    ) {
        $server = Start-Server (New-Profile) -Real -HelperMode $Mode
        $id = Start-Backup $server 'Without drivers' 'correct horse battery' @{ steps = @('drivers') }
        $done = Wait-HopoverJob $server $id { param($r) $r.job.status -ne 'running' }
        $done.job.status | Should -Be 'finished' -Because (ConvertTo-Json -InputObject $done.events -Depth 6)
        @($done.events | Where-Object { $_.type -eq 'step-started' -and $_.step -eq 'drivers' }).Count | Should -Be 0
        $made = @($done.events | Where-Object { $_.type -eq 'job-finished' })[0].details.path
        @(Get-BackupListing $made | Where-Object { $_ -like 'drivers*' }).Count | Should -Be 0
        @((Get-BackupManifest $made).captured) | Should -Not -Contain 'drivers'
    }
}
