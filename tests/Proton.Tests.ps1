# Synthetic Windows registrations, Cloud Files provider and local Proton settings.
BeforeAll {
    $root = Split-Path -Parent $PSScriptRoot
    . (Join-Path $root 'lib\Common.ps1')
    . (Join-Path $root 'lib\Probe.ps1')
    . (Join-Path $root 'lib\Backup.ps1')
    . (Join-Path $root 'lib\Todo.ps1')
    . (Join-Path $root 'lib\Ready.ps1')

    $originalLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = $TestDrive
    $dir = Join-Path $TestDrive 'Proton\Proton Drive'
    $homeRoot = Join-Path $TestDrive 'My files'
    $custom = Join-Path $TestDrive 'Custom location'
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    New-Item -ItemType Directory -Path $dir, $homeRoot, $custom | Out-Null
    function Get-ProtonRegistrations { $registrations }
    function Get-ProtonProviderState { $providerState }
    function Set-Fixture {
        [IO.File]::WriteAllText("$dir\UserSettings.json", '{"UserId":"active"}')
        [IO.File]::WriteAllText("$dir\Mappings.json", (ConvertTo-Json @{ Mappings = $maps } -Depth 6))
    }
}
AfterAll { $env:LOCALAPPDATA = $originalLocal }

Describe 'Proton Drive on Windows' {
    It 'requires fresh Proton upload evidence per check and copy before a wipe' {
        $sync = [pscustomobject]@{ service = 'proton-drive'; path = 'W:\Cloud'; uploadFailed = $false }
        $probe = @{ drives = @([pscustomobject]@{ letter = 'W'; system = $true }); syncedFolders = @($sync) }
        $file = 'W:\Cloud\sample.hopover.7z'
        $test = [pscustomobject]@{ path = $file; result = 'ok'; identity = 'one'; groups = @('your-files'); created = (Get-Date) }
        $record = @{ job = 'first'; copies = @($file); tested = @($test); probe = $probe }
        $options = Get-ConfigDefaults
        $check = Test-ReadyCheck -Copies $file -Probe $probe -Options $options -Tested $test
        $check.ready | Should -BeFalse
        $check.results.code | Should -Contain 'upload-pending'
        $view = (Get-ReadyView $record $options).check
        $view.ready | Should -BeFalse
        $tick = $view.confirm | Where-Object code -eq 'confirm-upload'
        $tick.details.path | Should -Be $file
        Mock Read-ReadyConfirmed { $tick.id }
        (Get-ReadyView $record $options).check.ready | Should -BeTrue
        $record.job = 'second'
        (Get-ReadyView $record $options).check.ready | Should -BeFalse
        $record.job = 'first'
        $test.groups = @()
        (Get-ReadyView $record $options).check.results.code | Should -Contain 'no-cloud-backup'
        $test.groups = @('your-files')
        $sync.uploadFailed = $true
        (Get-ReadyView $record $options).check.results.code | Should -Contain 'all-copies-wiped'
        $sync.uploadFailed = $false
        $test.path = 'W:\Cloud-old\sample.hopover.7z'
        $record.copies = @($test.path)
        (Get-ReadyView $record $options).check.results.code | Should -Contain 'all-copies-wiped'
        $test.path = 'E:\safe.hopover.7z'
        $record.copies = @($test.path, $file)
        $record.tested += [pscustomobject]@{ path = $file; result = 'damaged' }
        $record.job = 'third'
        $independent = (Get-ReadyView $record $options).check
        $independent.ready | Should -BeTrue
        $independent.confirm.code | Should -Not -Contain 'confirm-upload'
    }

    It 'rejects disconnected, stale or ambiguous Proton locations without losing Dropbox' {
        $dropbox = Join-Path $TestDrive 'Dropbox'
        New-Item -ItemType Directory -Path $dropbox -Force | Out-Null
        [IO.File]::WriteAllText("$dropbox\info.json", (ConvertTo-Json @{ personal = @{ path = $dropbox } }))
        function Assert-Unrecognised {
            $folders = @(Get-ProbeSyncedFolders @())
            $folders.service | Should -Contain 'dropbox'
            $folders.service | Should -Not -Contain 'proton-drive'
            $search = @(Get-BackupSearchPlaces -Drives @())
            foreach ($candidate in $homeRoot, $custom, "$TestDrive\missing") {
                $search.Path | Should -Not -Contain "$candidate\Hopover Backups"
            }
        }
        Set-Fixture
        @(Get-ProbeSyncedFolders @()).service | Should -Contain 'proton-drive'
        foreach ($providerState in @($null, 0, 16)) { Assert-Unrecognised }
        $providerState = 1
        foreach ($name in @("ProtonDrive!other!active!1", "ProtonDrive!$sid!old!1", "ProtonDrive!$sid!active!9")) {
            $registrations[0].name = $name
            Assert-Unrecognised
        }
        $registrations[0].name = "ProtonDrive!$sid!active!1"
        $registrations[0].path = $custom
        Assert-Unrecognised
        $registrations[0].path = $homeRoot
        $maps[0].Status = '1'
        Set-Fixture
        Assert-Unrecognised
        $maps[0].Status = 1
        $maps[0].Remote.RootItemType = 99
        Set-Fixture
        Assert-Unrecognised
        $maps[0].Remote.RootItemType = 1
        foreach ($field in 'Status', 'Type', 'SyncMethod') {
            $maps[0][$field] = 99
            Set-Fixture
            Assert-Unrecognised
            $maps[0][$field] = 1
        }
        $maps[0].Remote.IsReadOnly = $true
        Set-Fixture
        Assert-Unrecognised
        $maps[0].Remote.IsReadOnly = $false
        $maps[0].Local.RootFolderPath = $registrations[0].path = "$TestDrive\missing"
        Set-Fixture
        Assert-Unrecognised
        $maps[0].Local.RootFolderPath = $registrations[0].path = $homeRoot
        Set-Fixture
        [IO.File]::WriteAllText("$dir\UserSettings.json", '{}')
        Assert-Unrecognised
        Set-Fixture
        [IO.File]::WriteAllText("$dir\Mappings.json", '{')
        Assert-Unrecognised
    }

    BeforeEach {
        $providerState = 1
        $maps = @(@{ Id = 1; Type = 1; Status = 1; SyncMethod = 1; Local = @{ RootFolderPath = $homeRoot }; Remote = @{ IsReadOnly = $false; RootItemType = 1 } })
        $registrations = @(@{ name = "ProtonDrive!$sid!active!1"; path = $homeRoot })
    }

    It 'suggests each matching Proton location once and finds its Backup' {
        $maps += @{ Id = 2; Type = 1; Status = 1; SyncMethod = 1; Local = @{ RootFolderPath = $custom }; Remote = @{ IsReadOnly = $false; RootItemType = 1 } }
        $registrations += @($registrations[0], @{ name = "ProtonDrive!$sid!active!2"; path = $custom })
        Set-Fixture
        $probe = @{ drives = @(); syncedFolders = @(Get-ProbeSyncedFolders @()) }
        $places = @(Get-SavePlaces $probe @{} | Where-Object service -eq 'proton-drive')
        $places.Count | Should -Be 2
        $places.path | Should -Contain "$homeRoot\Hopover Backups"
        $places.path | Should -Contain "$custom\Hopover Backups"
        # Same mapping and registration while paused. Even an idle provider
        # cannot establish that a file has finished uploading.
        $probe.drives = @(@{ letter = $homeRoot.Substring(0, 1); system = $true })
        $copy = "$homeRoot\Hopover Backups\sample.hopover.7z"
        $tested = @{ path = $copy; result = 'ok'; identity = 'one'; groups = @('your-files'); created = (Get-Date) }
        $check = Test-ReadyCheck -Copies $copy -Probe $probe -Options (Get-ConfigDefaults) -Tested $tested
        $check.ready | Should -BeFalse
        $check.results.code | Should -Contain 'upload-pending'
        $folder = "$custom\Hopover Backups"
        New-Item -ItemType Directory -Path $folder -Force | Out-Null
        $file = "$folder\sample.hopover.7z"
        [IO.File]::WriteAllText($file, 'fixture')
        $search = @(Get-BackupSearchPlaces -Drives @() | Where-Object Path -eq $folder)
        $search.Count | Should -Be 1
        (Find-BackupInPlaces $search).Path | Should -Be $file

        # Switching accounts must drop old registrations, even on the same PC.
        $registrations += @{ name = "ProtonDrive!$sid!second!1"; path = $homeRoot }
        [IO.File]::WriteAllText("$dir\UserSettings.json", '{"UserId":"second"}')
        New-Item -ItemType Directory -Path "$homeRoot\Hopover Backups" -Force | Out-Null
        [IO.File]::WriteAllText($copy, 'fixture')
        $search = @(Get-BackupSearchPlaces -Drives @())
        $search.Path | Should -Not -Contain $folder
        (Find-BackupInPlaces @($search | Where-Object Path -eq "$homeRoot\Hopover Backups")).Path | Should -Be $copy
    }
}
