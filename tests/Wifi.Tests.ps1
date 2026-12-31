# Pester 6 tests for Wi-Fi networks, part of the passwords and keys (GLOSSARY.md): captured by a
# Back up (Backup-Extras.ps1), listed in Customize (lib\Plan.ps1), and added back by the Windows
# restore (Add-WifiNetworks in lib\Common.ps1, Restore.ps1's wifi step). netsh is
# tests\fixtures\Stub-Netsh.ps1 throughout, so no test touches this PC's networks.
# CI runs them in Windows PowerShell 5.1 and PowerShell 7.

BeforeAll {
    $root = Split-Path -Parent $PSScriptRoot
    . (Join-Path $root 'lib\Common.ps1')
    . (Join-Path $root 'lib\Plan.ps1')
    $Netsh = Join-Path $root 'tests\fixtures\Stub-Netsh.ps1'

    # A "PC" whose saved networks are profile files in the stand-in's folder, as netsh's
    # key=clear export writes them.
    function New-Network([string]$Store, [string]$Name, [string]$Auth = 'WPA2PSK', [string]$Encryption = 'AES', [string]$Key = "key-of-$Name", [switch]$Hidden, [switch]$OneX) {
        $shared = if ($Key) { "<sharedKey><keyType>passPhrase</keyType><protected>false</protected><keyMaterial>$Key</keyMaterial></sharedKey>" } else { '' }
        $xml = @"
<?xml version="1.0"?>
<WLANProfile xmlns="http://www.microsoft.com/networking/WLAN/profile/v1">
	<name>$Name</name>
	<SSIDConfig><SSID><name>$Name</name></SSID>$(if ($Hidden) { '<nonBroadcast>true</nonBroadcast>' })</SSIDConfig>
	<connectionType>ESS</connectionType>
	<connectionMode>auto</connectionMode>
	<MSM><security>
		<authEncryption><authentication>$Auth</authentication><encryption>$Encryption</encryption><useOneX>$(([string][bool]$OneX).ToLower())</useOneX></authEncryption>
		$shared
	</security></MSM>
</WLANProfile>
"@
        [IO.File]::WriteAllText((Join-Path $Store "$Name.xml"), $xml, $Utf8)
    }
    function New-Pc {
        $pc = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $store = Join-Path $pc 'netsh'
        New-Item -ItemType Directory -Path $store -Force | Out-Null
        $env:HOPOVER_STUB_NETSH = $store
        $env:HOPOVER_STUB_NETSH_LOG = Join-Path $pc 'netsh.log'
        $env:HOPOVER_STUB_NETSH_FAIL = ''
        $env:HOPOVER_STUB_NETSH_EXPORT = '0'
        [pscustomobject]@{ Folder = $pc; Store = $store; Log = $env:HOPOVER_STUB_NETSH_LOG }
    }
    # -Include wifi, as a Back up that includes passwords and keys passes it ($SecretOptional).
    function Invoke-WifiBackup($Pc, $Plan = @{ SkipSteps = @(); Skip = @{} }, [switch]$ListOnly, [switch]$NoPasswordsAndKeys, [string[]]$Include = @('wifi'), [scriptblock]$WifiAdapter = { $true }) {
        $data = Join-Path $Pc.Folder 'data'
        # settings\ too: Restore.ps1 reads this data folder as a Backup's.
        New-Item -ItemType Directory -Path (Join-Path $data 'settings') -Force | Out-Null
        $config = [ordered]@{ devRoot = (Join-Path $Pc.Folder 'no-dev'); excludedTypeRoots = @(); appData = [ordered]@{ custom = @() } }
        [IO.File]::WriteAllText((Join-Path $data 'config.json'), (ConvertTo-Json -Depth 5 -InputObject $config), $Utf8)
        [IO.File]::WriteAllText((Join-Path $data 'restore-plan.json'), (ConvertTo-Json -Depth 5 -InputObject $Plan), $Utf8)
        $out = Join-Path $Pc.Folder 'extras'
        $global:LASTEXITCODE = 0
        & (Join-Path $root 'Backup-Extras.ps1') -DataDir $data -Destination $out -Only 'wifi' -Include $Include -Netsh $Netsh -WifiAdapter $WifiAdapter -UserFolders @{} -SyncedFolders @() -ListOnly:$ListOnly -NoPasswordsAndKeys:$NoPasswordsAndKeys *>&1 | Out-Null
        $code = $LASTEXITCODE
        $item = @((Read-JsonFile (Join-Path $out 'manifest.json')).Items | Where-Object Name -EQ 'wifi')[0]
        [pscustomobject]@{ Item = $item; Folder = $out; ExitCode = $code }
    }
    # The profile files a Back up's wifi archive holds, read back.
    function Get-ArchivedNetworks([string]$Zip) {
        $into = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        [void](Expand-FolderZip $Zip $into)
        @(Get-ChildItem -LiteralPath $into -Filter *.xml | ForEach-Object { Read-WifiProfile $_.FullName } | Sort-Object Name)
    }
}

AfterAll {
    Remove-Item Env:\HOPOVER_STUB_NETSH, Env:\HOPOVER_STUB_NETSH_LOG, Env:\HOPOVER_STUB_NETSH_FAIL, Env:\HOPOVER_STUB_NETSH_EXPORT -ErrorAction SilentlyContinue
}

Describe 'Wi-Fi networks in a Back up' {

    It 'skips an empty Wi-Fi export (scan: <Scan>, netsh: <Code>)' -ForEach @(
        @{ Scan = $true; Code = 1; Adapter = { $false } }
        @{ Scan = $false; Code = 1; Adapter = { $false } }
        @{ Scan = $false; Code = 0; Adapter = { $true } }
    ) {
        $pc = New-Pc
        $env:HOPOVER_STUB_NETSH_EXPORT = $Code
        $r = Invoke-WifiBackup $pc -ListOnly:$Scan -WifiAdapter $Adapter
        $r.Item.Status | Should -Be 'skipped'
        $r.ExitCode | Should -Be 0
    }

    It 'warns about an incomplete Wi-Fi export (profiles: <Count>, scan: <Scan>)' -ForEach @(
        @{ Count = 0; Scan = $false; Status = 'FAILED' }
        @{ Count = 0; Scan = $true; Status = 'FAILED' }
        @{ Count = 1; Scan = $false; Status = 'PARTIAL' }
        @{ Count = 1; Scan = $true; Status = 'PARTIAL' }
    ) {
        . (Join-Path $root 'lib\Jobs.ps1')
        $pc = New-Pc
        if ($Count) { New-Network $pc.Store 'Home' }
        $env:HOPOVER_STUB_NETSH_EXPORT = '1'
        $r = Invoke-WifiBackup $pc -ListOnly:$Scan
        $r.Item.Status | Should -Be $Status
        $r.Item.Note | Should -Match 'netsh exit 1'
        $r.Item.Files | Should -Be $Count
        Test-Path (Join-Path $r.Folder 'wifi.zip') | Should -Be ($Count -gt 0 -and -not $Scan)
        $r.ExitCode | Should -Be 1
        $log = Join-Path $pc.Folder 'events.jsonl'
        Add-CaptureProblem $log 'extras' $r.ExitCode $pc.Folder 'step-problem'
        (Read-JsonFile $log).code | Should -Be 'wifi-export-failed'
    }

    It 'keeps the general warning when another item also failed' {
        . (Join-Path $root 'lib\Jobs.ps1')
        $pc = New-Pc
        $env:HOPOVER_STUB_NETSH_EXPORT = '1'
        $r = Invoke-WifiBackup $pc
        $manifest = Join-Path $r.Folder 'manifest.json'
        $items = @($r.Item, @{ Name = 'files-documents'; Status = 'FAILED' })
        [IO.File]::WriteAllText($manifest, (ConvertTo-Json @{ Items = $items } -Depth 5), $Utf8)
        $log = Join-Path $pc.Folder 'events.jsonl'
        Add-CaptureProblem $log 'extras' $r.ExitCode $pc.Folder 'step-problem'
        @((Read-JobEvents $log).Events | ForEach-Object code) | Should -Be @('wifi-export-failed', 'step-problem')
    }

    It 'archives every saved network with its key, naming each and its security in the manifest' {
        $pc = New-Pc
        New-Network $pc.Store 'Home'
        New-Network $pc.Store 'Cabin' -Auth 'WPA3SAE'
        $r = Invoke-WifiBackup $pc
        $r.Item.Status | Should -Be 'ok'
        $r.Item.Files | Should -Be 2
        @($r.Item.Networks | Sort-Object Name | ForEach-Object { "$($_.Name)|$($_.Security)" }) | Should -Be @('Cabin|WPA3SAE', 'Home|WPA2PSK')
        @(Get-ArchivedNetworks (Join-Path $r.Folder $r.Item.File) | ForEach-Object { "$($_.Name)=$($_.Key)" }) | Should -Be @('Cabin=key-of-Cabin', 'Home=key-of-Home')
    }

    It 'leaves out a network the plan unticks' {
        $pc = New-Pc
        New-Network $pc.Store 'Home'
        New-Network $pc.Store 'Cafe'
        $r = Invoke-WifiBackup $pc @{ SkipSteps = @(); Skip = @{ wifi = @('Cafe') } }
        @(Get-ArchivedNetworks (Join-Path $r.Folder $r.Item.File) | ForEach-Object Name) | Should -Be @('Home')
        @($r.Item.Networks | Where-Object LeftOut | ForEach-Object Name) | Should -Be @('Cafe')
    }

    It 'lists the networks in a scan and keeps no key, nor any archive' {
        $pc = New-Pc
        New-Network $pc.Store 'Home'
        $r = Invoke-WifiBackup $pc -ListOnly
        $r.Item.Status | Should -Be 'listed'
        @($r.Item.Networks | ForEach-Object Name) | Should -Be @('Home')
        @(Get-ChildItem -LiteralPath $r.Folder -Recurse -File | Where-Object { [IO.File]::ReadAllText($_.FullName) -match 'key-of-Home' }) | Should -BeNullOrEmpty
        Test-Path -LiteralPath (Join-Path $r.Folder 'wifi.zip') | Should -BeFalse
    }

    It 'leaves the networks out of a Backup without passwords and keys' {
        $pc = New-Pc
        New-Network $pc.Store 'Home'
        $r = Invoke-WifiBackup $pc -NoPasswordsAndKeys
        $r.Item.Status | Should -Be 'skipped'
        Test-Path -LiteralPath (Join-Path $r.Folder 'wifi.zip') | Should -BeFalse
    }

    It 'keeps the networks while the wifi step is on in either restore, whatever else is off' {
        $pc = New-Pc
        New-Network $pc.Store 'Home'
        $r = Invoke-WifiBackup $pc @{ SkipSteps = @('app-data', 'wifi'); LinuxSkipSteps = @(); Skip = @{} }
        $r.Item.Status | Should -Be 'ok'
    }

    It 'lists every network in a scan, unticked ones too, so Customize can tick them again' {
        $pc = New-Pc
        New-Network $pc.Store 'Home'
        New-Network $pc.Store 'Cafe'
        $r = Invoke-WifiBackup $pc @{ SkipSteps = @(); Skip = @{ wifi = @('Cafe') } } -ListOnly
        @($r.Item.Networks | Sort-Object Name | ForEach-Object { "$($_.Name)|$($_.LeftOut)" }) | Should -Be @('Cafe|False', 'Home|False')
    }

    It 'asks netsh for the keys only in a Back up, never in a scan' {
        $pc = New-Pc
        New-Network $pc.Store 'Home'
        $null = Invoke-WifiBackup $pc -ListOnly
        Get-Content -LiteralPath $pc.Log | Should -Be @('export')
        Remove-Item -LiteralPath $pc.Log
        $null = Invoke-WifiBackup $pc
        Get-Content -LiteralPath $pc.Log | Should -Be @('export key=clear')
    }

    It 'keeps the networks, names and all, when run again for other items' {
        $phone = 'Sam' + [char]0x2019 + 's Phone'
        $pc = New-Pc
        New-Network $pc.Store $phone
        $r = Invoke-WifiBackup $pc
        & (Join-Path $root 'Backup-Extras.ps1') -DataDir (Join-Path $pc.Folder 'data') -Destination $r.Folder -Only 'files-*' -UserFolders @{} -SyncedFolders @() *>&1 | Out-Null
        $again = @((Read-JsonFile (Join-Path $r.Folder 'manifest.json')).Items | Where-Object Name -EQ 'wifi')[0]
        @($again.Networks | ForEach-Object Name) | Should -Be @($phone)
    }

    It 'archives no key when run on its own unless asked to' {
        $pc = New-Pc
        New-Network $pc.Store 'Home'
        $r = Invoke-WifiBackup $pc -Include @()
        $r.Item.Status | Should -Be 'skipped'
        Test-Path -LiteralPath (Join-Path $r.Folder 'wifi.zip') | Should -BeFalse
    }

    It 'archives nothing once the wifi step is off in both restores' {
        $pc = New-Pc
        New-Network $pc.Store 'Home'
        $r = Invoke-WifiBackup $pc @{ SkipSteps = @('wifi'); LinuxSkipSteps = @('wifi'); Skip = @{} }
        $r.Item.Status | Should -Be 'skipped'
        Test-Path -LiteralPath (Join-Path $r.Folder 'wifi.zip') | Should -BeFalse
    }
}

Describe 'Wi-Fi networks added back by the Windows restore' {
    BeforeAll {
        # A Back up of an old PC's networks, then a new PC with networks of its own ($Have).
        function New-Restore([string[]]$Have = @()) {
            $old = New-Pc
            New-Network $old.Store 'Home'
            New-Network $old.Store 'Cafe' -Auth 'WPA3SAE'
            $backup = Invoke-WifiBackup $old
            $new = New-Pc
            foreach ($h in $Have) { New-Network $new.Store $h -Key "new-pc-key-of-$h" }
            [pscustomobject]@{ Zip = (Join-Path $backup.Folder 'wifi.zip'); Networks = @($backup.Item.Networks); New = $new }
        }
        function Get-PcNetworks($Pc) { @(Get-ChildItem -LiteralPath $Pc.Store -Filter *.xml | ForEach-Object { Read-WifiProfile $_.FullName } | Sort-Object Name) }
        function Get-Added($Pc) { if (Test-Path -LiteralPath $Pc.Log) { @(Get-Content -LiteralPath $Pc.Log) } else { @() } }
    }

    It 'adds every network, with its key, for every user of the PC' {
        $r = New-Restore
        $result = Add-WifiNetworks $r.Zip $r.Networks -Netsh $Netsh -HasAdapter { $true } 6>$null
        @($result.Added | Sort-Object) | Should -Be @('Cafe', 'Home')
        Get-Added $r.New | Sort-Object | Should -Be @('add Cafe all', 'add Home all')
        @(Get-PcNetworks $r.New | ForEach-Object { "$($_.Name)=$($_.Key)" }) | Should -Be @('Cafe=key-of-Cafe', 'Home=key-of-Home')
    }

    It 'keeps a network the PC already has, and counts it' {
        $r = New-Restore -Have 'Home'
        $result = Add-WifiNetworks $r.Zip $r.Networks -Netsh $Netsh -HasAdapter { $true } 6>$null
        $result.Kept | Should -Be @('Home')
        Get-Added $r.New | Should -Be @('add Cafe all')
        @(Get-PcNetworks $r.New | Where-Object Name -EQ 'Home' | ForEach-Object Key) | Should -Be @('new-pc-key-of-Home')
    }

    It 'knows a network the PC already has when its name isn''t ASCII, as a phone''s hotspot often is' {
        # "Sam's Phone" with a typographic apostrophe, read back from the manifest in 5.1 too.
        $phone = 'Sam' + [char]0x2019 + 's Phone'
        $old = New-Pc
        New-Network $old.Store $phone
        $backup = Invoke-WifiBackup $old
        $new = New-Pc
        New-Network $new.Store $phone -Key 'new-pc-key'
        $result = Add-WifiNetworks (Join-Path $backup.Folder 'wifi.zip') @($backup.Item.Networks) -Netsh $Netsh -HasAdapter { $true } 6>$null
        $result.Kept | Should -Be @($phone)
        Get-Added $new | Should -BeNullOrEmpty
    }

    It 'never tries a network the Back up left out' {
        $old = New-Pc
        New-Network $old.Store 'Home'
        New-Network $old.Store 'Cafe'
        $backup = Invoke-WifiBackup $old @{ SkipSteps = @(); Skip = @{ wifi = @('Cafe') } }
        $new = New-Pc
        $result = Add-WifiNetworks (Join-Path $backup.Folder 'wifi.zip') @($backup.Item.Networks) -Netsh $Netsh -HasAdapter { $true } 6>$null
        $result.Wanted | Should -Be @('Home')
        $result.Failed | Should -BeNullOrEmpty
        Get-Added $new | Should -Be @('add Home all')
    }

    It 'leaves out a network the plan unticks' {
        $r = New-Restore
        $result = Add-WifiNetworks $r.Zip $r.Networks -Skip @('Cafe') -Netsh $Netsh -HasAdapter { $true } 6>$null
        $result.Added | Should -Be @('Home')
        Get-Added $r.New | Should -Be @('add Home all')
    }

    It 'adds nothing, and says so, on a PC with no Wi-Fi adapter' {
        $r = New-Restore
        $result = Add-WifiNetworks $r.Zip $r.Networks -Netsh $Netsh -HasAdapter { $false } 6>$null
        $result.NoAdapter | Should -BeTrue
        $result.Added | Should -BeNullOrEmpty
        Get-Added $r.New | Should -BeNullOrEmpty
    }

    It 'says what it would add in a dry run, and adds nothing' {
        $r = New-Restore -Have 'Home'
        $out = Add-WifiNetworks $r.Zip $r.Networks -DryRun -Netsh $Netsh -HasAdapter { $true } 6>&1 | Out-String
        $out | Should -Match 'would: add Wi-Fi network Cafe'
        $out | Should -Not -Match 'Wi-Fi network Home'
        Get-Added $r.New | Should -BeNullOrEmpty
    }

    It 'reports a network Windows refuses' {
        $r = New-Restore
        $env:HOPOVER_STUB_NETSH_FAIL = 'Cafe'
        $result = Add-WifiNetworks $r.Zip $r.Networks -Netsh $Netsh -HasAdapter { $true } 6>$null
        $result.Failed | Should -Be @('Cafe')
        $result.Added | Should -Be @('Home')
    }

    It 'leaves no profile, nor its key, behind once it has added them' {
        $r = New-Restore
        $before = @(Get-ChildItem -LiteralPath ([IO.Path]::GetTempPath()) -Directory -Filter 'hopover-wifi-*' -ErrorAction SilentlyContinue | ForEach-Object FullName)
        [void](Add-WifiNetworks $r.Zip $r.Networks -Netsh $Netsh -HasAdapter { $true } 6>$null)
        @(Get-ChildItem -LiteralPath ([IO.Path]::GetTempPath()) -Directory -Filter 'hopover-wifi-*' -ErrorAction SilentlyContinue | Where-Object { $before -notcontains $_.FullName }) | Should -BeNullOrEmpty
    }

    It 'runs as its step from either prompt, keeping a network already there and leaving out one the plan unticks, whatever their names' {
        # Names a 5.1 that read the manifest or the plan in the ANSI code page would garble.
        $phone = 'Sam' + [char]0x2019 + 's Phone'
        $cafe = 'Caf' + [char]0x00E9
        $old = New-Pc
        foreach ($n in 'Home', $phone, $cafe) { New-Network $old.Store $n }
        $null = Invoke-WifiBackup $old
        $new = New-Pc
        New-Network $new.Store $phone -Key 'new-pc-key'
        $plan = Join-Path $old.Folder 'plan.json'
        [IO.File]::WriteAllText($plan, (ConvertTo-Json -Depth 4 -InputObject @{ SkipSteps = @(); Skip = @{ wifi = @($cafe) } }), $Utf8)
        $out = & (Join-Path $root 'Restore.ps1') -LogDir $TestDrive -Steps wifi -DataDir (Join-Path $old.Folder 'data') -MigrationRoot $old.Folder -DevRoot (Join-Path $old.Folder 'no-dev') `
            -Plan $plan -Netsh $Netsh -WifiAdapter { $true } *>&1 | Out-String -Width 4096
        $out | Should -Match 'wifi\s+added 1 network\(s\); 1 already there, kept'
        Get-Added $new | Should -Be @('add Home all')
    }

    It 'leaves the user a to-do item that runs the step again as them, on a PC with no Wi-Fi adapter' {
        $old = New-Pc
        New-Network $old.Store 'Home'
        $null = Invoke-WifiBackup $old
        $new = New-Pc
        $todo = Join-Path $old.Folder 'todo.json'
        $null = & (Join-Path $root 'Restore.ps1') -LogDir $TestDrive -Steps wifi -DataDir (Join-Path $old.Folder 'data') -MigrationRoot $old.Folder -DevRoot (Join-Path $old.Folder 'no-dev') `
            -IgnorePlan -Netsh $Netsh -WifiAdapter { $false } -TodoFile $todo *>&1
        $items = @(Read-JsonList $todo)
        @($items | ForEach-Object { "$($_.code)|$($_.step)|$($_.elevated)|$($_.finish)|$(@($_.details.names) -join ',')" }) | Should -Be @('todo-wifi-no-adapter|wifi|False|True|Home')
        Get-Added $new | Should -BeNullOrEmpty
    }

    It 'adds them in the first elevated pass, after the drivers and before Chocolatey, and again as the user' {
        $steps = @((& (Join-Path $root 'Restore.ps1') -List -AsJson) | ConvertFrom-Json | ForEach-Object { $_ })
        $names = @($steps | ForEach-Object name)
        $wifi = @($steps | Where-Object name -EQ 'wifi')[0]
        $wifi.admin | Should -BeNullOrEmpty -Because 'a step of both prompts, so its to-do item''s finish can run it as the user'
        $wifi.group | Should -Be 'settings'
        $names.IndexOf('wifi') | Should -BeGreaterThan $names.IndexOf('drivers')
        $names.IndexOf('wifi') | Should -BeLessThan $names.IndexOf('choco')
    }
}

Describe 'Wi-Fi networks in Customize' {
    It 'lists each network a scan found, by name, with its security' {
        $pc = New-Pc
        New-Network $pc.Store 'Home'
        New-Network $pc.Store 'Cabin' -Auth 'WPA3SAE' -Hidden
        $null = Invoke-WifiBackup $pc -ListOnly
        $catalog = Get-PlanCatalog -DataDir (Join-Path $pc.Folder 'data') -MigrationRoot $pc.Folder -DevRoot (Join-Path $pc.Folder 'no-dev')
        $step = @($catalog.steps | Where-Object name -EQ 'wifi')[0]
        $step.group | Should -Be 'settings'
        $items = @($step.groups | Where-Object id -EQ 'wifi' | ForEach-Object { $_.items })
        @($items | ForEach-Object { "$($_.key)|$($_.label)|$($_.detail)" }) | Should -Be @('Cabin|Cabin|WPA3-Personal; hidden', 'Home|Home|WPA2-Personal')
    }

    It 'lists only the networks a Back up carries' {
        $pc = New-Pc
        New-Network $pc.Store 'Home'
        New-Network $pc.Store 'Cafe'
        $null = Invoke-WifiBackup $pc @{ SkipSteps = @(); Skip = @{ wifi = @('Cafe') } }
        $catalog = Get-PlanCatalog -DataDir (Join-Path $pc.Folder 'data') -MigrationRoot $pc.Folder -DevRoot (Join-Path $pc.Folder 'no-dev')
        $step = @($catalog.steps | Where-Object name -EQ 'wifi')[0]
        @($step.groups | Where-Object id -EQ 'wifi' | ForEach-Object { $_.items } | ForEach-Object key) | Should -Be @('Home')
    }
}
