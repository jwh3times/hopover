# Pester 6 tests for the plan: the groups a restore's steps belong to (catalog\groups.json), the
# items the page lists for Customize (lib\Plan.ps1), and turning a group off. CI runs them in
# Windows PowerShell 5.1 and PowerShell 7.

BeforeAll {
    $root = Split-Path -Parent $PSScriptRoot
    . (Join-Path $root 'lib\Common.ps1')
    . (Join-Path $root 'lib\Plan.ps1')
    $Restore = Join-Path $root 'Restore.ps1'

    # A PC's exports, as a Back up or a scan leaves them: a data folder with an app and Windows
    # Terminal's settings, and extras holding Notepad++'s app data and, with -Games, Steam's.
    function New-FixturePc([switch]$Games, [switch]$Repos) {
        $pc = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $data = Join-Path $pc 'data'
        New-Item -ItemType Directory -Path (Join-Path $data 'settings\terminal'), (Join-Path $pc 'extras'), (Join-Path $pc 'dev') | Out-Null
        [IO.File]::WriteAllText((Join-Path $data 'winget-packages.json'), '{ "Sources": [ { "SourceDetails": { "Name": "winget" }, "Packages": [ { "PackageIdentifier": "Mozilla.Firefox" } ] } ] }', $Utf8)
        [IO.File]::WriteAllText((Join-Path $data 'settings\terminal\settings.json'), '{ "theme": "dark" }', $Utf8)
        if ($Repos) {
            New-Item -ItemType Directory -Path (Join-Path $data 'settings\dev') | Out-Null
            [IO.File]::WriteAllText((Join-Path $data 'settings\dev\repos.json'), '[ { "Path": "site", "Url": "https://example.invalid/site.git", "Branch": "main" } ]', $Utf8)
        }
        $items = @([ordered]@{ Name = 'app-notepadplusplus'; Kind = 'folder'; File = 'app-notepadplusplus.zip'; RestoreTo = '%APPDATA%\Notepad++'; Admin = $false; Files = 3; SizeMB = 2; Bytes = 2MB; Status = 'ok' })
        if ($Games) { $items += [ordered]@{ Name = 'app-steam-userdata'; Kind = 'folder'; File = 'app-steam-userdata.zip'; RestoreTo = '%ProgramFiles(x86)%\Steam\userdata'; Admin = $true; Files = 900; SizeMB = 61440; Bytes = 60GB; Status = 'ok' } }
        [IO.File]::WriteAllText((Join-Path $pc 'extras\manifest.json'), (ConvertTo-Json -Depth 4 -InputObject ([ordered]@{ Computer = 'FIXTURE-PC'; Updated = '2026-11-28 09:00'; Items = $items })), $Utf8)
        [pscustomobject]@{ Root = $pc; Data = $data; Dev = (Join-Path $pc 'dev') }
    }
    function Get-FixtureCatalog($Pc) { Get-PlanCatalog -DataDir $Pc.Data -MigrationRoot $Pc.Root -DevRoot $Pc.Dev }
    function Find-PlanItem($Catalog, [string]$Step, [string]$Key) { @($Catalog.steps | Where-Object name -EQ $Step)[0].groups | ForEach-Object { $_.items } | Where-Object key -EQ $Key }
    function Find-Group($Groups, [string]$Id) { @($Groups | Where-Object id -EQ $Id)[0] }
}

Describe 'Linux Backup on Windows' {
    It 'offers known apps by catalog key and shows alternatives without installing unknown launchers' {
        $pc = New-FixturePc
        $apps = @(
            @{ catalogKey = 'Git.Git'; apt = 'git' }
            @{ catalogKey = 'postman'; flatpak = 'com.getpostman.Postman' }
            @{ catalogKey = 'linux:lutris'; apt = 'lutris' }
            @{ launcher = 'GitHub.cli' }
        )
        [IO.File]::WriteAllText((Join-Path $pc.Root 'hopover.json'), (ConvertTo-Json @{ sourceOs = 'linux'; apps = $apps } -Depth 4), $Utf8)
        $catalog = Get-FixtureCatalog $pc
        (Find-PlanItem $catalog winget 'Git.Git').detail | Should -Match 'winget.*Git.Git'
        (Find-PlanItem $catalog winget 'postman').detail | Should -Match 'Postman.Postman'
        (Find-PlanItem $catalog winget 'linux:lutris').detail | Should -Match 'Steam'
        (Find-PlanItem $catalog winget 'GitHub.cli').detail | Should -Match 'by hand'
        Find-PlanItem $catalog winget 'Mozilla.Firefox' | Should -BeNullOrEmpty
    }
}

Describe 'Customize file view' {
    It 'shows a file under a data folder reached through a short 8.3 name' {
        $data = (New-Item -ItemType Directory -Path (Join-Path $TestDrive 'long-named-data')).FullName
        $short = (New-Object -ComObject Scripting.FileSystemObject).GetFolder($data).ShortPath
        if ($short -eq $data) { Set-ItResult -Skipped -Because 'this volume makes no 8.3 names'; return }
        [IO.File]::WriteAllText((Join-Path $data 'view.txt'), 'fixture')
        $source = @{ DataDir = $short; MigrationRoot = $TestDrive }
        $ctx = @{ Request = @{ QueryString = @{ path = 'view.txt' } } }
        function Send-Text($Ctx, $Code, $Type, $Body) { $Ctx.Code = $Code; $Ctx.Body = $Body }
        Invoke-PlanRequest $ctx GET '/api/file' '' $source | Should -BeTrue
        $ctx.Code | Should -Be 200
        $ctx.Body | Should -BeExactly 'fixture'
    }
}

Describe 'The groups' {
    It 'puts every step of the Windows restore in exactly one group, and names no other' {
        $steps = @((& $Restore -List -AsJson) | ConvertFrom-Json | ForEach-Object { $_ } | ForEach-Object name)
        $grouped = @(Get-Groups | ForEach-Object { @($_.windows) } | Where-Object { $_ })
        @($grouped | Sort-Object) | Should -Be @($steps | Sort-Object)
        @($grouped | Select-Object -Unique).Count | Should -Be $grouped.Count -Because 'a step is in one group only'
    }

    It 'gives each step its group in the Windows restore''s list' {
        $listed = @((& $Restore -List -AsJson) | ConvertFrom-Json | ForEach-Object { $_ })
        ($listed | Where-Object name -EQ 'winget').group | Should -Be 'apps'
        ($listed | Where-Object name -EQ 'repos').group | Should -Be 'developer-tools'
        ($listed | Where-Object name -EQ 'prefs').group | Should -Be 'settings'
    }

    It 'has the five groups of the glossary, in its order' {
        @(Get-Groups | ForEach-Object id) | Should -Be @('apps', 'your-files', 'settings', 'games', 'developer-tools')
    }

    It 'puts game app data in Games, whichever step restores it' {
        $items = @((Read-JsonFile (Join-Path $ToolRoot 'catalog\app-data.json')).items)
        ($items | Where-Object name -EQ 'app-steam-userdata').group | Should -Be 'games'
        ($items | Where-Object name -EQ 'app-notepadplusplus').group | Should -BeNullOrEmpty -Because 'an item without a group is in its step''s'
        @($items | Where-Object { $_.group } | ForEach-Object group | Select-Object -Unique) | Should -Be @('games')
    }
}

Describe 'The items Customize lists' {
    It 'gives each item its size, where the export says it' {
        $pc = New-FixturePc
        $catalog = Get-FixtureCatalog $pc
        (Find-PlanItem $catalog 'terminal' 'terminal/settings.json').size | Should -Be (Get-Item -LiteralPath (Join-Path $pc.Data 'settings\terminal\settings.json')).Length
        (Find-PlanItem $catalog 'app-data' 'app-notepadplusplus').size | Should -Be 2MB
    }

    It 'gives an item of another group than its step''s that group' {
        $catalog = Get-FixtureCatalog (New-FixturePc -Games)
        (Find-PlanItem $catalog 'app-data' 'app-steam-userdata').group | Should -Be 'games'
        (Find-PlanItem $catalog 'app-data' 'app-notepadplusplus').group | Should -BeNullOrEmpty
        @($catalog.steps | Where-Object name -EQ 'app-data')[0].group | Should -Be 'settings'
    }

    It 'finds the group of an app-data item named from a pattern, and of no name that only starts like one' {
        $Config = @{}
        Get-AppDataGroup 'app-wow-retail-wtf' | Should -Be 'games'
        Get-AppDataGroup 'app-steam-userdata-old' | Should -Be ''
        Get-AppDataGroup 'app-notepadplusplus' | Should -Be ''
    }

    It 'finds only the groups this PC has: no Developer tools without repos or dev tools, no Games without games' {
        $catalog = Get-FixtureCatalog (New-FixturePc)
        @($catalog.groups | Where-Object found | ForEach-Object id) | Should -Be @('apps', 'settings')
    }

    It 'finds Games and Developer tools once the PC has them' {
        $catalog = Get-FixtureCatalog (New-FixturePc -Games -Repos)
        @($catalog.groups | Where-Object found | ForEach-Object id) | Should -Be @('apps', 'settings', 'games', 'developer-tools')
    }

    It 'lists the secret environment variables a Backup holds as items, without their values, and leaves the rest to do' {
        $pc = New-FixturePc
        New-Item -ItemType Directory -Path (Join-Path $pc.Data 'settings\windows'), (Join-Path $pc.Root 'secrets') | Out-Null
        [IO.File]::WriteAllText((Join-Path $pc.Root 'hopover.json'), '{ "formatVersion": 1 }', $Utf8)
        $name = "HOPOVER_PLAN_TOKEN_$([guid]::NewGuid().ToString('N').Substring(0, 8))"
        [IO.File]::WriteAllText((Join-Path $pc.Data 'settings\windows\env-user.json'), "{ ""Variables"": {}, ""SecretNames"": [""$name"", ""HOPOVER_PLAN_NOT_KEPT""] }", $Utf8)
        [IO.File]::WriteAllText((Join-Path $pc.Root 'secrets\env-user.json'), "{ ""Variables"": { ""$name"": ""a planted secret value"" } }", $Utf8)
        $catalog = Get-FixtureCatalog $pc
        $item = Find-PlanItem $catalog 'env-user' $name
        $item.status | Should -Be 'new'
        $item.detail | Should -Not -Match 'planted'
        $note = @($catalog.steps | Where-Object name -EQ 'env-user')[0].note
        $note | Should -Match 'HOPOVER_PLAN_NOT_KEPT'
        $note | Should -Not -Match $name
    }

    It 'lists an MCP server with secrets as an item when the Backup keeps them, and leaves it to do when it does not' {
        $pc = New-FixturePc
        New-Item -ItemType Directory -Path (Join-Path $pc.Data 'settings\claude') | Out-Null
        $servers = '{ "user": { "planted-http": { "type": "http", "url": "https://example.invalid/mcp", "headers": { "Authorization": "VALUE" } }, "bad name&": { "type": "http", "url": "https://example.invalid/bad" } } }'
        [IO.File]::WriteAllText((Join-Path $pc.Data 'settings\claude\mcp-servers.json'), $servers.Replace('VALUE', '<redacted>'), $Utf8)
        $mcpNote = { param($c) @($c.steps | Where-Object name -EQ 'claude')[0].note }
        $without = Get-FixtureCatalog $pc
        Find-PlanItem $without 'claude' 'planted-http' | Should -BeNullOrEmpty
        & $mcpNote $without | Should -Match 'add by hand: planted-http'

        New-Item -ItemType Directory -Path (Join-Path $pc.Root 'secrets\settings\claude') | Out-Null
        [IO.File]::WriteAllText((Join-Path $pc.Root 'hopover.json'), '{ "formatVersion": 1 }', $Utf8)
        [IO.File]::WriteAllText((Join-Path $pc.Root 'secrets\settings\claude\mcp-servers.json'), $servers.Replace('VALUE', 'Bearer a&planted!token%'), $Utf8)
        $with = Get-FixtureCatalog $pc
        $item = Find-PlanItem $with 'claude' 'planted-http'
        $item.detail | Should -Match 'kept in this Backup'
        $item.detail | Should -Not -Match 'planted'
        & $mcpNote $with | Should -Not -Match 'planted-http'
        & $mcpNote $with | Should -Match 'add by hand: bad name&' -Because 'a name claude.cmd would rewrite never reaches it'
    }

    It 'adds up the size of each group''s items' {
        $catalog = Get-FixtureCatalog (New-FixturePc -Games)
        (Find-Group $catalog.groups 'games').size | Should -Be 60GB
        (Find-Group $catalog.groups 'settings').size | Should -Be (2MB + (Find-PlanItem $catalog 'terminal' 'terminal/settings.json').size)
    }
}

Describe 'Turning a group off' {
    BeforeAll {
        $pc = New-FixturePc -Games -Repos
        $catalog = Get-FixtureCatalog $pc
        $empty = [ordered]@{ Note = 'kept'; SkipSteps = @(); Skip = [ordered]@{} }
        $devWindows = @((Get-Groups | Where-Object id -EQ 'developer-tools').windows)
        $devLinux = @((Get-Groups | Where-Object id -EQ 'developer-tools').linux)
    }

    It 'turns off the steps it owns, in the plan''s keys for each restore' {
        $plan = Set-PlanGroup -Plan $empty -Catalog $catalog -Group 'developer-tools' -Off
        @($plan.SkipSteps | Sort-Object) | Should -Be @($devWindows | Sort-Object)
        @($plan.LinuxSkipSteps | Sort-Object) | Should -Be @($devLinux | Sort-Object)
        $plan.Note | Should -Be 'kept'
        (Find-Group (Get-PlanGroups $catalog $plan) 'developer-tools').state | Should -Be 'off'
        (Find-Group (Get-PlanGroups $catalog $plan) 'apps').state | Should -Be 'on'
    }

    It 'unticks its items in another group''s step, and leaves that step on' {
        $plan = Set-PlanGroup -Plan $empty -Catalog $catalog -Group 'games' -Off
        @($plan.Skip.extras) | Should -Be @('app-steam-userdata')
        @($plan.SkipSteps).Count | Should -Be 0
    }

    It 'unticks its own items in a step that holds another group''s, instead of turning the step off' {
        $plan = Set-PlanGroup -Plan $empty -Catalog $catalog -Group 'settings' -Off
        @($plan.SkipSteps) | Should -Contain 'terminal'
        @($plan.SkipSteps) | Should -Contain 'drivers' -Because 'a step with nothing listed is the group''s too'
        @($plan.SkipSteps) | Should -Not -Contain 'app-data' -Because 'Steam''s app data is in Games, which stays on'
        @($plan.Skip.extras) | Should -Be @('app-notepadplusplus')
        (Find-Group (Get-PlanGroups $catalog $plan) 'games').state | Should -Be 'on'
    }

    It 'puts the plan back as it was when the group is turned on again' {
        $off = Set-PlanGroup -Plan $empty -Catalog $catalog -Group 'settings' -Off
        $off = Set-PlanGroup -Plan $off -Catalog $catalog -Group 'games' -Off
        $on = Set-PlanGroup -Plan $off -Catalog $catalog -Group 'settings'
        @($on.SkipSteps).Count | Should -Be 0
        @($on.Skip.extras) | Should -Be @('app-steam-userdata')
        (Find-Group (Get-PlanGroups $catalog $on) 'settings').state | Should -Be 'on'
    }

    It 'turns the Linux restore''s steps back on with the group' {
        $off = Set-PlanGroup -Plan $empty -Catalog $catalog -Group 'developer-tools' -Off
        $on = Set-PlanGroup -Plan $off -Catalog $catalog -Group 'developer-tools'
        @($on.SkipSteps).Count | Should -Be 0
        @($on.LinuxSkipSteps).Count | Should -Be 0
    }

    It 'says a group is partly on when its steps are off but its items in another group''s step are not' {
        $own = @((Get-Groups | Where-Object id -EQ 'settings').windows | Where-Object { $_ -ne 'app-data' })
        $plan = [ordered]@{ SkipSteps = $own; Skip = [ordered]@{} }
        (Find-Group (Get-PlanGroups $catalog $plan) 'settings').state | Should -Be 'some'
    }

    It 'says a group is off when the step its items are in is turned off' {
        $plan = [ordered]@{ SkipSteps = @('app-data'); Skip = [ordered]@{} }
        (Find-Group (Get-PlanGroups $catalog $plan) 'games').state | Should -Be 'off'
    }

    It 'says a group is partly on when only some of its items are unticked' {
        $plan = [ordered]@{ SkipSteps = @(); Skip = [ordered]@{ winget = @('Mozilla.Firefox') } }
        (Find-Group (Get-PlanGroups $catalog $plan) 'apps').state | Should -Be 'some'
    }

    It 'writes a plan the Windows restore honours' {
        $plan = Set-PlanGroup -Plan $empty -Catalog $catalog -Group 'settings' -Off
        $file = Join-Path $TestDrive 'settings-off.json'
        [IO.File]::WriteAllText($file, (ConvertTo-Json -Depth 5 -InputObject $plan), $Utf8)
        $out = & $Restore -DryRun -Steps app-data -DataDir $pc.Data -MigrationRoot $pc.Root -DevRoot $pc.Dev -Plan $file *>&1 | Out-String
        $out | Should -Match '1 item\(s\) skipped by plan'
    }
}

Describe 'The PATH lists' {
    BeforeAll {
        # The restore runs only its own prompt's steps, and CI's runners are elevated.
        $Scope = if (Test-IsAdmin) { 'Machine' } else { 'User' }
        $Step = "env-$($Scope.ToLower())"
        # A PATH entry whose folder name isn't ASCII, in a PATH list as Export-Settings.ps1's
        # Write-Out writes it: UTF-8 with no BOM, which Windows PowerShell 5.1's Get-Content reads
        # in the ANSI code page.
        $Entry = 'C:\HopoverTest\Jos' + [char]0x00E9 + [char]0x2019 + 's tools'
        $pc = New-FixturePc
        New-Item -ItemType Directory -Path (Join-Path $pc.Data 'settings\windows') | Out-Null
        [IO.File]::WriteAllText((Join-Path $pc.Data "settings\windows\$Step.json"), '{ "Variables": {} }', $Utf8)
        [IO.File]::WriteAllText((Join-Path $pc.Data "settings\windows\path-$($Scope.ToLower()).txt"), "$Entry`r`n", $Utf8)
    }

    It 'lists a PATH entry with non-ASCII characters as it was saved, in Windows PowerShell 5.1 too' {
        $item = Find-PlanItem (Get-FixtureCatalog $pc) $Step $Entry
        $item.label | Should -BeExactly $Entry
        $item.status | Should -Be 'new'
    }

    It 'adds back a PATH entry with non-ASCII characters as it was saved, in Windows PowerShell 5.1 too' {
        $out = & $Restore -DryRun -Steps $Step -DataDir $pc.Data -MigrationRoot $pc.Root -DevRoot $pc.Dev -IgnorePlan *>&1 | Out-String
        $out | Should -Match ([regex]::Escape("would: append 1 $Scope PATH entr(ies): $Entry"))
    }
}

Describe 'A Back up leaves out what the plan turns off' {
    BeforeAll {
        # Two app-data folders of the user's own (appData.custom), one standing in for the SSH
        # keys (app-ssh), and a dev root with a folder that isn't in git. -Only keeps the
        # catalog's real app data out of the test.
        function Invoke-Extras($Plan) {
            $pc = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
            $data = Join-Path $pc 'data'
            foreach ($d in 'kept', 'dropped', 'ssh', 'dev\notes') { New-Item -ItemType Directory -Path (Join-Path $pc $d) -Force | Out-Null; Set-Content -LiteralPath (Join-Path $pc "$d\a.txt") -Value 'x' -Encoding ASCII }
            New-Item -ItemType Directory -Path $data | Out-Null
            $config = [ordered]@{ devRoot = (Join-Path $pc 'dev'); excludedTypeRoots = @(); appData = [ordered]@{ custom = @(
                [ordered]@{ name = 'app-fixture-kept'; app = 'Fixture'; paths = @(Join-Path $pc 'kept') },
                [ordered]@{ name = 'app-fixture-dropped'; app = 'Fixture'; paths = @(Join-Path $pc 'dropped') },
                [ordered]@{ name = 'app-ssh'; app = 'OpenSSH'; paths = @(Join-Path $pc 'ssh') }) } }
            [IO.File]::WriteAllText((Join-Path $data 'config.json'), (ConvertTo-Json -Depth 5 -InputObject $config), $Utf8)
            [IO.File]::WriteAllText((Join-Path $data 'restore-plan.json'), (ConvertTo-Json -Depth 5 -InputObject $Plan), $Utf8)
            $out = Join-Path $pc 'extras'
            & (Join-Path $root 'Backup-Extras.ps1') -DataDir $data -Destination $out -Only 'app-fixture-*', 'app-ssh', 'dev-folder-*' *>&1 | Out-Null
            $items = @((Read-JsonFile (Join-Path $out 'manifest.json')).Items)
            $status = @{}
            foreach ($i in $items) { $status[$i.Name] = $i.Status }
            [pscustomobject]@{ Status = $status; Items = $items; Folder = $out }
        }
    }

    It 'archives an item the plan unticks no more' {
        $r = Invoke-Extras @{ SkipSteps = @(); Skip = @{ extras = @('app-fixture-dropped') } }
        $r.Status['app-fixture-kept'] | Should -Be 'ok'
        $r.Status['app-fixture-dropped'] | Should -Be 'skipped'
        Test-Path -LiteralPath (Join-Path $r.Folder 'app-fixture-dropped.zip') | Should -BeFalse
        ($r.Items | Where-Object Name -EQ 'app-fixture-dropped').Note | Should -Be 'left out by the plan'
    }

    It 'archives none of a step the plan turns off' {
        $r = Invoke-Extras @{ SkipSteps = @('app-data'); Skip = @{} }
        $r.Status['app-fixture-kept'] | Should -Be 'skipped'
        $r.Status['app-fixture-dropped'] | Should -Be 'skipped'
        $r.Status['dev-folder-notes'] | Should -Be 'ok'
    }

    It 'still archives a step the Linux restore puts back, until the plan turns it off there too' {
        (Invoke-Extras @{ SkipSteps = @('dev-extras'); Skip = @{} }).Status['dev-folder-notes'] | Should -Be 'ok'
        (Invoke-Extras @{ SkipSteps = @('dev-extras'); LinuxSkipSteps = @('dev-extras'); Skip = @{} }).Status['dev-folder-notes'] | Should -Be 'skipped'
    }

    It 'keeps the SSH keys while the Linux restore''s git-config step, which puts them back there, is on' {
        $r = Invoke-Extras @{ SkipSteps = @('app-data'); Skip = @{} }
        $r.Status['app-ssh'] | Should -Be 'ok'
        Test-Path -LiteralPath (Join-Path $r.Folder 'app-ssh.zip') | Should -BeTrue
        $r.Status['app-fixture-kept'] | Should -Be 'skipped' -Because 'only the Windows restore puts other app data back'
    }

    It 'leaves the SSH keys out once git-config is off on Linux too' {
        $r = Invoke-Extras @{ SkipSteps = @('app-data'); LinuxSkipSteps = @('git-config'); Skip = @{} }
        $r.Status['app-ssh'] | Should -Be 'skipped'
        ($r.Items | Where-Object Name -EQ 'app-ssh').Note | Should -Be 'left out by the plan'
    }
}

Describe 'The SSH keys, which each restore puts back in a step of another group' {
    BeforeAll {
        # A PC whose extras hold app data of Settings only (app-data is Settings' own step) and
        # the SSH keys, which Windows restores in app-data and Linux in git-config, and a dev
        # folder, which both restore in dev-extras.
        $pc = New-FixturePc
        $man = Join-Path $pc.Root 'extras\manifest.json'
        $m = Read-JsonFile $man
        $items = @($m.Items) + [pscustomobject]@{ Name = 'app-ssh'; Kind = 'folder'; File = 'app-ssh.zip'; RestoreTo = '%USERPROFILE%\.ssh'; Admin = $false; Files = 2; SizeMB = 0; Bytes = 900; Status = 'ok' } +
            [pscustomobject]@{ Name = 'dev-folder-notes'; Kind = 'folder'; File = 'dev-folder-notes.zip'; RestoreTo = 'notes'; Admin = $false; Files = 1; SizeMB = 0; Bytes = 100; Status = 'ok' }
        [IO.File]::WriteAllText($man, (ConvertTo-Json -Depth 4 -InputObject ([ordered]@{ Computer = $m.Computer; Updated = $m.Updated; Items = $items })), $Utf8)
        $catalog = Get-FixtureCatalog $pc
        $empty = [ordered]@{ SkipSteps = @(); Skip = [ordered]@{} }
        function Test-KeysLeftOut($Plan) {
            $s = Get-ExtrasStep 'app-ssh'
            Test-PlanLeavesOut $Plan $s.Windows 'extras' 'app-ssh' -LinuxStep $s.Linux
        }
    }

    It 'names the step each restore puts an extras item back in' {
        $s = Get-ExtrasStep 'app-ssh'
        $s.Windows | Should -Be 'app-data'
        $s.Linux | Should -Be 'git-config'
        (Get-ExtrasStep 'app-notepadplusplus').Linux | Should -BeNullOrEmpty
        (Get-ExtrasStep 'dev-folder-notes').Windows | Should -Be 'dev-extras'
        (Get-ExtrasStep 'dev-folder-notes').Linux | Should -Be 'dev-extras'
        (Get-ExtrasStep 'docker-volumes').Linux | Should -Be 'docker-volumes'
    }

    It 'marks only an item the Linux restore puts back in another step with that step' {
        (Find-PlanItem $catalog 'app-data' 'app-ssh').linuxStep | Should -Be 'git-config'
        (Find-PlanItem $catalog 'app-data' 'app-notepadplusplus').Contains('linuxStep') | Should -BeFalse -Because 'only the Windows restore puts it back'
        (Find-PlanItem $catalog 'dev-extras' 'dev-folder-notes').Contains('linuxStep') | Should -BeFalse -Because 'both restores put it back in dev-extras'
    }

    It 'turns a group''s step off as a whole when the Linux restore puts its item back in a step of the same group' {
        $item = [ordered]@{ key = 'dev-folder-notes'; linuxStep = 'dev-extras' }
        $one = @{ steps = @(@{ name = 'dev-extras'; group = 'developer-tools'; groups = @(@{ id = 'extras'; items = @($item) }) }) }
        $parts = Get-GroupParts $one (Get-Groups | Where-Object id -EQ 'developer-tools')
        @($parts.Items).Count | Should -Be 0
    }

    It 'unticks them when Settings is turned off, so a Back up leaves them out, and ticks them again when it is turned on' {
        $off = Set-PlanGroup -Plan $empty -Catalog $catalog -Group 'settings' -Off
        @($off.SkipSteps) | Should -Contain 'app-data'
        @($off.Skip.extras) | Should -Contain 'app-ssh'
        Test-KeysLeftOut $off | Should -BeTrue
        (Find-Group (Get-PlanGroups $catalog $off) 'settings').state | Should -Be 'off'
        $on = Set-PlanGroup -Plan $off -Catalog $catalog -Group 'settings'
        @($on.Skip.extras) | Should -Not -Contain 'app-ssh'
        Test-KeysLeftOut $on | Should -BeFalse
    }

    It 'keeps them when Developer tools is turned off, since the Windows restore puts them back in app-data' {
        $plan = Set-PlanGroup -Plan $empty -Catalog $catalog -Group 'developer-tools' -Off
        @($plan.Skip.extras) | Should -Not -Contain 'app-ssh'
        Test-KeysLeftOut $plan | Should -BeFalse
    }

    It 'keeps them with only the app-data step off, and leaves them out with git-config off on Linux too' {
        Test-KeysLeftOut ([ordered]@{ SkipSteps = @('app-data'); Skip = [ordered]@{} }) | Should -BeFalse
        Test-KeysLeftOut ([ordered]@{ SkipSteps = @('app-data'); LinuxSkipSteps = @('git-config'); Skip = [ordered]@{} }) | Should -BeTrue
    }
}

Describe 'A plan written by hand' {
    It 'reads a plan that names only the steps it turns off, with no Skip' {
        $pc = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $data = Join-Path $pc 'data'
        New-Item -ItemType Directory -Path $data | Out-Null
        [IO.File]::WriteAllText((Join-Path $data 'restore-plan.json'), '{ "SkipSteps": [ "app-data" ] }', $Utf8)
        $catalog = Get-PlanCatalog -DataDir $data -MigrationRoot $pc
        @($catalog.steps).Count | Should -BeGreaterThan 0
        $catalog.planText | Should -Match 'app-data'
    }
}

Describe 'A scan lists what a Back up would hold' {
    It 'lists each extras item with the size of what it would archive, and archives nothing' {
        $pc = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $data = Join-Path $pc 'data'
        New-Item -ItemType Directory -Path (Join-Path $pc 'app'), $data, (Join-Path $pc 'dev') | Out-Null
        [IO.File]::WriteAllBytes((Join-Path $pc 'app\big.bin'), (New-Object byte[] 3000))
        [IO.File]::WriteAllBytes((Join-Path $pc 'app\small.bin'), (New-Object byte[] 500))
        $config = [ordered]@{ devRoot = (Join-Path $pc 'dev'); excludedTypeRoots = @(); appData = [ordered]@{ custom = @([ordered]@{ name = 'app-fixture'; app = 'Fixture'; paths = @(Join-Path $pc 'app') }) } }
        [IO.File]::WriteAllText((Join-Path $data 'config.json'), (ConvertTo-Json -Depth 5 -InputObject $config), $Utf8)
        # A scan lists what the plan turns off too, so Customize can tick it again.
        [IO.File]::WriteAllText((Join-Path $data 'restore-plan.json'), '{ "SkipSteps": [ "app-data" ], "Skip": {} }', $Utf8)
        $out = Join-Path $pc 'extras'
        & (Join-Path $root 'Backup-Extras.ps1') -DataDir $data -Destination $out -Only 'app-fixture' -ListOnly *>&1 | Out-Null
        $item = @((Read-JsonFile (Join-Path $out 'manifest.json')).Items | Where-Object Name -EQ 'app-fixture')[0]
        $item.Status | Should -Be 'listed'
        $item.Bytes | Should -Be 3500
        $item.Files | Should -Be 2
        @(Get-ChildItem -LiteralPath $out -Filter *.zip).Count | Should -Be 0
        $catalog = Get-PlanCatalog -DataDir $data -MigrationRoot $pc -DevRoot (Join-Path $pc 'dev')
        (Find-PlanItem $catalog 'app-data' 'app-fixture').size | Should -Be 3500
    }

    It 'is what Preview restore previews: the dry run restores its items as though they were archived' {
        # The restore puts an item back only from its own kind of prompt, and CI's is elevated: so the
        # item is one for this prompt's pass.
        $pc = New-FixturePc
        $manifest = Join-Path $pc.Root 'extras\manifest.json'
        $m = Read-JsonFile $manifest
        foreach ($i in @($m.Items)) { $i.Status = 'listed'; $i.Admin = (Test-IsAdmin) }
        [IO.File]::WriteAllText($manifest, (ConvertTo-Json -Depth 4 -InputObject $m), $Utf8)
        $out = & $Restore -DryRun -Steps app-data -DataDir $pc.Data -MigrationRoot $pc.Root -DevRoot $pc.Dev -IgnorePlan *>&1 | Out-String
        $out | Should -Match 'extract app-notepadplusplus\.zip'
    }

    It 'keeps separate transcripts in the requested folder when two restores start together' {
        $pc = New-FixturePc
        $logs = New-Item -ItemType Directory -Path (Join-Path $pc.Root 'logs')
        # An empty manifest exercises the transcript without restoring anything.
        [IO.File]::WriteAllText((Join-Path $pc.Root 'extras\manifest.json'), '{"Items":[]}', $Utf8)
        foreach ($run in 1, 2) {
            & $Restore -LogDir $logs.FullName -Steps app-data -DataDir $pc.Data -MigrationRoot $pc.Root -DevRoot $pc.Dev -IgnorePlan *>&1 | Out-Null
        }
        $files = @(Get-ChildItem -LiteralPath $logs.FullName -Filter 'restore-*.log')
        $files.Count | Should -Be 2
        foreach ($file in $files) { $file.Name | Should -Match '-[a-f0-9]{32}(-admin)?\.log$' }
    }

    It 'is never restored for real: a scan''s items have no archive to restore' {
        $pc = New-FixturePc
        $into = Join-Path $pc.Root 'restored'
        New-Item -ItemType Directory -Path $into | Out-Null
        $manifest = Join-Path $pc.Root 'extras\manifest.json'
        $m = Read-JsonFile $manifest
        foreach ($i in @($m.Items)) { $i.Status = 'listed'; $i.RestoreTo = Join-Path $into 'App' }
        [IO.File]::WriteAllText($manifest, (ConvertTo-Json -Depth 4 -InputObject $m), $Utf8)
        $out = & $Restore -LogDir $pc.Root -Steps app-data -DataDir $pc.Data -MigrationRoot $pc.Root -DevRoot $pc.Dev -IgnorePlan *>&1 | Out-String
        $out | Should -Match 'no app items'
        $out | Should -Not -Match 'extract app-notepadplusplus'
    }
}
