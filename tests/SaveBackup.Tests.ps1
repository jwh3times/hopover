# Pester 6 tests for saving a Backup (#21): the room check before anything is staged
# (Get-BackupEstimate in lib\Plan.ps1, Test-BackupRoom in lib\Backup.ps1), splitting on FAT32
# (Get-AutoSplitBytes), the Hopover folder and START HERE.txt left beside the Backup
# (Copy-ToolFolder, Write-StartHere), the second copy (Copy-BackupTo) and the places the page
# suggests (Get-SavePlaces in lib\Probe.ps1), through New-Backup.ps1 where they show. The New-Backup.ps1
# runs use the pinned 7zr.exe, downloaded into TestDrive, so they need the network.

BeforeAll {
    $root = Split-Path -Parent $PSScriptRoot
    . (Join-Path $root 'lib\Common.ps1')
    . (Join-Path $root 'lib\Backup.ps1')
    . (Join-Path $root 'lib\Plan.ps1')
    . (Join-Path $root 'lib\Probe.ps1')
    $Pin = Get-SevenZipPin

    # A scan's extras manifest: what Backup-Extras.ps1 -ListOnly lists, every item sized.
    function New-ScanManifest {
        [pscustomobject]@{ Items = @(
            [pscustomobject]@{ Name = 'dev-a'; Status = 'listed'; Bytes = 100 }
            [pscustomobject]@{ Name = 'files-documents'; Status = 'listed'; Bytes = 1000; Folder = 'Documents'; Subfolders = @(
                [pscustomobject]@{ Name = 'Taxes'; Key = 'Documents/Taxes'; Bytes = 300; LeftOut = $false; Synced = '' }
                [pscustomobject]@{ Name = 'Shared'; Key = 'Documents/Shared'; Bytes = 200; LeftOut = $false; Synced = 'onedrive' }) }
            [pscustomobject]@{ Name = 'files-pictures'; Status = 'listed'; Bytes = 500; Folder = 'Pictures'; Synced = 'onedrive' }
            [pscustomobject]@{ Name = 'app-gone'; Status = 'skipped'; Bytes = 7000 }
        ) }
    }
    function New-TestPlan($Plan = @{}) { ConvertTo-Plan $Plan }
    function New-TestFolder { New-Item -ItemType Directory -Path (Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))) | ForEach-Object FullName }
    # A Hopover folder's files, relative, with / between folders, in order.
    function Get-ToolFiles([string]$Tool) {
        @(Get-ChildItem -LiteralPath $Tool -Recurse -File -Force | ForEach-Object { $_.FullName.Substring($Tool.Length + 1).Replace('\', '/') } | Sort-Object)
    }

    # New-Backup.ps1 in a child process, as the page and the command line run it, with this run's
    # own Hopover folder (LOCALAPPDATA, holding the pinned 7zr.exe) and TEMP.
    $SevenZip = Get-SevenZip -CacheDir (Join-Path $TestDrive 'bin') -BundleDir $TestDrive
    function New-Run {
        $d = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        foreach ($sub in 'appdata\Hopover\bin', 'data', 'out', 'temp') { New-Item -ItemType Directory -Path (Join-Path $d $sub) | Out-Null }
        Copy-Item -LiteralPath $SevenZip -Destination (Join-Path $d "appdata\Hopover\bin\7zr-$($Pin.version).exe")
        [pscustomobject]@{ Dir = $d; Out = (Join-Path $d 'out'); Temp = (Join-Path $d 'temp'); Data = (Join-Path $d 'data') }
    }
    function Invoke-NewBackup($Run, [string]$Name, [string[]]$More = @(), [string]$Steps = ',', [string]$Destination) {
        if (-not $Destination) { $Destination = $Run.Out }
        $stdin = Join-Path $Run.Dir "stdin-$([guid]::NewGuid().ToString('N')).txt"
        [IO.File]::WriteAllText($stdin, "correct horse battery`r`n")
        $log = Join-Path $Run.Dir "out-$([guid]::NewGuid().ToString('N')).txt"
        $arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', """$(Join-Path $root 'New-Backup.ps1')""",
            '-Destination', """$Destination""", '-Name', """$Name""", '-Steps', $Steps, '-DataDir', """$($Run.Data)""") + $More
        $saved = @{ LOCALAPPDATA = $env:LOCALAPPDATA; TEMP = $env:TEMP; TMP = $env:TMP }
        try {
            $env:LOCALAPPDATA = Join-Path $Run.Dir 'appdata'; $env:TEMP = $Run.Temp; $env:TMP = $Run.Temp
            $child = Start-Process -FilePath (Get-Process -Id $PID).Path -ArgumentList $arguments -RedirectStandardInput $stdin `
                -RedirectStandardOutput $log -RedirectStandardError "$log.err" -NoNewWindow -Wait -PassThru
        } finally {
            foreach ($k in $saved.Keys) { Set-Item -Path "env:$k" -Value $saved[$k] }
        }
        [pscustomobject]@{ ExitCode = $child.ExitCode; Out = ((Get-Content -LiteralPath $log, "$log.err" -Raw -ErrorAction SilentlyContinue) -join '') }
    }
}

Describe 'Docker volume scan' {
    BeforeAll {
        # -Hangs: the Docker command that gets no answer.
        function Invoke-VolumeScan([string]$Hangs, [switch]$BackUp, [int]$DockerSeconds = 30) {
            $dir = New-TestFolder
            $out = Join-Path $dir 'extras'
            $stub = Join-Path $PSScriptRoot 'fixtures\Stub-Docker.ps1'
            $log = Join-Path $dir 'docker.log'
            $saved = $env:HOPOVER_STUB_DOCKER_HANGS
            try {
                $env:HOPOVER_STUB_DOCKER_HANGS = $Hangs; $env:HOPOVER_STUB_DOCKER_LOG = $log
                & (Join-Path $root 'Backup-Extras.ps1') -DataDir $dir -DevRoot (Join-Path $dir 'no-dev') -Destination $out -Only docker-volumes -ListOnly:(-not $BackUp) -Docker $stub -DockerSeconds $DockerSeconds *>&1 | Out-Null
            } finally { $env:HOPOVER_STUB_DOCKER_HANGS = $saved; $env:HOPOVER_STUB_DOCKER_LOG = $null }
            $script:DockerCalls = @(Read-TextLines $log)
            $script:VolumeScanDir = $dir
            (Read-JsonFile (Join-Path $out 'manifest.json')).Items[0]
        }
    }
    It 'skips only a missing Docker command in a scan and a Back up' {
        $dir = New-TestFolder
        $stopped = Join-Path $dir 'stopped.ps1'
        [IO.File]::WriteAllText($stopped, 'exit 1')
        foreach ($docker in 'no-such-docker', $stopped) {
            foreach ($listing in $true, $false) {
                $out = New-TestFolder
                $options = @(if ($listing) { '-ListOnly' })
                & (Get-Process -Id $PID).Path -NoProfile -File (Join-Path $root 'Backup-Extras.ps1') -DataDir $dir -DevRoot (Join-Path $dir 'no-dev') -Destination $out -Only docker-volumes -Docker $docker @options | Out-Null
                $code = $LASTEXITCODE
                $item = (Read-JsonFile (Join-Path $out 'manifest.json')).Items[0]
                if ($docker -eq $stopped) {
                    $item.Status | Should -Be 'NOT RUN'
                    $item.Note | Should -Match 'not running'
                    $code | Should -Be 1
                } else {
                    $item.Status | Should -Be 'skipped'
                    $item.Note | Should -Match 'not installed'
                    $code | Should -Be 0
                }
            }
        }
    }
    It 'explains on the page why Docker volumes were left out of a scan or Back up' {
        . (Join-Path $root 'lib\Jobs.ps1')
        foreach ($backup in $true, $false) {
            $item = Invoke-VolumeScan -BackUp:$backup -Hangs 'volume' -DockerSeconds 2
            $item.DockerProblem | Should -Be 'no-list'
            $log = Join-Path $VolumeScanDir 'events.jsonl'
            Add-CaptureProblem $log 'extras' 1 $VolumeScanDir 'step-problem'
            $message = Read-JsonFile $log
            $message.code | Should -Be 'docker-volumes-left-out'
            $message.details.reason | Should -Be 'no-list'
        }
    }

    It 'matches decimal sizes to named volumes and keeps an unknown distinct from zero' {
        $item = Invoke-VolumeScan
        $item.Volumes | Should -Be @('empty', 'cache', 'data', 'missing')
        $item.VolumeBytes | Should -Be @(0, 200700, 12340000000, $null)
        $item.Bytes | Should -Be 12340200700
        $kept = Get-BackupEstimate @{ Items = @($item) } @{ Skip = @{ 'docker-volumes' = @('missing', 'cache') } } 'extras' 3>&1
        @($kept) | Should -Be @(12340000000)
    }
    It 'discards incomplete output when Docker takes too long and still lists the names' {
        $saved = $env:HOPOVER_STUB_DOCKER_SLOW
        try {
            $env:HOPOVER_STUB_DOCKER_SLOW = '1'
            $item = Invoke-VolumeScan
        } finally { $env:HOPOVER_STUB_DOCKER_SLOW = $saved }
        $item.Volumes | Should -Contain 'data'
        $item.VolumeBytes | Should -Be @($null, $null, $null, $null)
        $item.Bytes | Should -Be 0
    }
    It 'asks the same Docker to archive each volume, and names the ones it could not' {
        $item = Invoke-VolumeScan -BackUp
        $item.Status | Should -Be 'PARTIAL'
        $item.Note | Should -Be '0 of 4 named volumes; failed: empty, cache, data, missing'
        @($DockerCalls | Where-Object { $_ -match '^\d+ run ' }).Count | Should -Be 4
        $target = ($DockerCalls | Where-Object { $_ -match '^\d+ run ' } | Select-Object -First 1) -replace '^.* -v (.*):/backup .*$', '$1'
        $target | Should -Exist
        @(Get-ChildItem -LiteralPath $target -File).Count | Should -Be 0
    }
    It 'names an archive that stalled and stops its container when Docker stops answering' {
        $item = Invoke-VolumeScan -BackUp -Hangs 'transfer' -DockerSeconds 3
        $item.Status | Should -Be 'PARTIAL'
        $item.Note | Should -Match 'failed: data'
        ($DockerCalls -join ' ') | Should -Match 'run --name (hopover-[a-f0-9]+).*info.*rm -f \1'
    }

    It 'stops waiting for a Docker that never answers, and says the volumes were not saved' {
        $item = Invoke-VolumeScan -Hangs 'info' -DockerSeconds 2
        $item.Status | Should -Be 'NOT RUN'
        $item.Note | Should -Match 'did not answer'
    }
    # Not "0 volumes, ok": the Backup would say it is whole. The wait leaves the stand-in, a
    # PowerShell of its own, time to start and answer the first question.
    It 'says the same when Docker is up but never lists its volumes (<Name>)' -ForEach @(
        @{ Name = 'a scan'; BackUp = $false }
        @{ Name = 'a Back up'; BackUp = $true }
    ) {
        $item = Invoke-VolumeScan -Hangs 'volume' -BackUp:$BackUp -DockerSeconds 10
        $item.Status | Should -Be 'NOT RUN'
        $item.Note | Should -Match 'did not list its volumes'
    }
}

Describe 'Get-BackupEstimate' {
    It 'warns for names in older Docker scans only when the Backup keeps them' {
        $manifest = @{ Items = @(@{ Name = 'docker-volumes'; Status = 'listed'; Bytes = 0; Volumes = @('one', 'two') }) }
        $result = @(Get-BackupEstimate $manifest @{ SkipSteps = @('docker-volumes') } 'extras' 3>&1)
        $result[0].Message | Should -Match 'space estimate leaves out 2 Docker volumes'
        $result[1] | Should -Be 0
        $off = @{ SkipSteps = @('docker-volumes'); LinuxSkipSteps = @('docker-volumes') }
        @(Get-BackupEstimate $manifest $off 'extras' 3>&1) | Should -Be @(0)
    }

    It 'counts only selected Docker volumes once, including an empty volume' {
        $manifest = @{ Items = @(@{ Name = 'docker-volumes'; Status = 'listed'; Bytes = 700
            Volumes = @('small', 'big', 'empty'); VolumeBytes = @(200, 500, 0) }) }
        Get-BackupEstimate $manifest @{} 'extras' | Should -Be 700
        Get-BackupEstimate $manifest @{ Skip = @{ 'docker-volumes' = @('small') } } 'extras' | Should -Be 500
        Get-BackupEstimate $manifest @{ Skip = @{ 'docker-volumes' = @('big') } } 'extras' | Should -Be 200
        Get-BackupEstimate $manifest @{ Skip = @{ 'docker-volumes' = @('small', 'big') } } 'extras' | Should -Be 0
    }

    It 'counts what the plan keeps of a scan, leaving out a synced folder no one ticked' {
        # dev-a, and Documents without its synced Shared folder; Pictures is synced as a whole.
        Get-BackupEstimate -Manifest (New-ScanManifest) -Plan (New-TestPlan) -Steps 'extras' | Should -Be 900
    }

    It 'leaves out an item and a folder inside one that the plan unticks' {
        $plan = New-TestPlan @{ Skip = @{ extras = @('dev-a'); 'your-files' = @('Documents/Taxes') } }
        Get-BackupEstimate -Manifest (New-ScanManifest) -Plan $plan -Steps 'extras' | Should -Be 500
    }

    It 'counts a synced folder, and one inside a folder, once the plan ticks it' {
        $plan = New-TestPlan @{ Include = @{ extras = @('files-pictures'); 'your-files' = @('Documents/Shared') } }
        Get-BackupEstimate -Manifest (New-ScanManifest) -Plan $plan -Steps 'extras' | Should -Be 1600
    }

    It 'leaves out a step the plan turns off on both restores, and keeps one the Linux restore still runs' {
        $plan = New-TestPlan @{ SkipSteps = @('your-files'); LinuxSkipSteps = @('your-files') }
        Get-BackupEstimate -Manifest (New-ScanManifest) -Plan $plan -Steps 'extras' | Should -Be 100
        Get-BackupEstimate -Manifest (New-ScanManifest) -Plan (New-TestPlan @{ SkipSteps = @('your-files') }) -Steps 'extras' | Should -Be 900
    }

    It 'counts the drivers only when the drivers step runs, and the extras only when theirs does' {
        Get-BackupEstimate -Manifest (New-ScanManifest) -Plan (New-TestPlan) -Steps 'extras', 'drivers' -DriverBytes 50 | Should -Be 950
        Get-BackupEstimate -Manifest (New-ScanManifest) -Plan (New-TestPlan) -Steps 'drivers' -DriverBytes 50 | Should -Be 50
        Get-BackupEstimate -Manifest (New-ScanManifest) -Plan (New-TestPlan) -Steps 'catalog' -DriverBytes 50 | Should -Be 0
    }
}

Describe 'Test-BackupRoom' {
    BeforeAll {
        $GB = [long]1GB
        # Free space by drive, as Get-FreeBytes gives it; $null for a place it can't measure.
        function New-Free($Map) { $m = $Map; { param($Root) $m[$Root.Substring(0, 1).ToUpper()] }.GetNewClosure() }
    }

    It 'asks each place for the estimate and a tenth more, at least 1 GB more' {
        $short = @(Test-BackupRoom -Bytes (20 * $GB) -Places 'C:\Temp', 'E:\' -FreeBytes (New-Free @{ C = 21 * $GB; E = 100 * $GB }))
        $short.Count | Should -Be 1
        $short[0].Drive | Should -Be 'C:\'
        $short[0].Needed | Should -Be (22 * $GB)
        $short[0].Free | Should -Be (21 * $GB)
        @(Test-BackupRoom -Bytes (2 * $GB) -Places 'C:\Temp' -FreeBytes (New-Free @{ C = [long](2.9 * $GB) })).Count | Should -Be 1 -Because 'a tenth of 2 GB is less than the 1 GB at least'
    }

    It 'adds the places on one drive together' {
        $short = @(Test-BackupRoom -Bytes (10 * $GB) -Places 'C:\Temp', 'c:\Backups' -FreeBytes (New-Free @{ C = 15 * $GB }))
        $short.Count | Should -Be 1
        $short[0].Needed | Should -Be (22 * $GB)
    }

    It 'finds room, and leaves a place it can''t measure unchecked' {
        @(Test-BackupRoom -Bytes (10 * $GB) -Places 'C:\Temp', 'E:\' -FreeBytes (New-Free @{ C = 12 * $GB; E = 11 * $GB })).Count | Should -Be 0
        @(Test-BackupRoom -Bytes (10 * $GB) -Places '\\server\share\Backups' -FreeBytes (New-Free @{})).Count | Should -Be 0
    }
}

Describe 'Get-AutoSplitBytes' {
    It 'writes 4000 MB pieces on FAT32, and whole files elsewhere, unless told a size' {
        Get-AutoSplitBytes -FileSystem 'FAT32' | Should -Be ([long]4000MB)
        Get-AutoSplitBytes -FileSystem 'exFAT' | Should -Be 0
        Get-AutoSplitBytes -FileSystem 'NTFS' | Should -Be 0
        Get-AutoSplitBytes -FileSystem '' | Should -Be 0
        Get-AutoSplitBytes -FileSystem 'FAT32' -SplitMB 100 | Should -Be ([long]100MB)
        Get-AutoSplitBytes -FileSystem 'NTFS' -SplitMB 100 | Should -Be ([long]100MB)
    }

    It 'writes pieces when either place is FAT32, so the copy fits there too' {
        Get-AutoSplitBytes -FileSystem 'NTFS', 'FAT32' | Should -Be ([long]4000MB)
        Get-AutoSplitBytes -FileSystem 'FAT32', 'NTFS' | Should -Be ([long]4000MB)
        Get-AutoSplitBytes -FileSystem 'NTFS', 'exFAT' | Should -Be 0
        Get-AutoSplitBytes -FileSystem 'NTFS', 'FAT32' -SplitMB 100 | Should -Be ([long]100MB)
    }
}

Describe 'Get-SavePlaces' {
    BeforeAll {
        # The probe's drives and synced folders, as lib\Probe.ps1 documents them.
        function New-Drive([string]$Letter, [string]$FileSystem = 'NTFS', [switch]$Removable, [switch]$System, [string]$Label = '', [long]$Free = 50GB, [long]$Size = 100GB) {
            [pscustomobject]@{ letter = $Letter; label = $Label; sizeBytes = $Size; freeBytes = $Free; fileSystem = $FileSystem; system = [bool]$System; removable = [bool]$Removable; dynamicDisks = @() }
        }
        $Probe = [pscustomobject]@{
            drives = @(
                (New-Drive 'C' -System -Free 80GB)
                (New-Drive 'D' -Label 'Data' -Free 900GB)
                # Q:, a letter no test PC is likely to have: the places must not need the drive there.
                (New-Drive 'Q' -FileSystem 'FAT32' -Label 'Google Drive' -Free 15GB)
                (New-Drive 'G' -FileSystem 'FAT32' -Removable -Label 'STICK' -Free 30GB)
                (New-Drive 'H' -FileSystem 'exFAT' -Removable -Label 'Passport' -Free 1500GB)
                (New-Drive 'I' -FileSystem '' -Removable -Free 0 -Size 0)
                (New-Drive 'K' -FileSystem 'UDF' -Removable -Label 'DISC' -Free 0 -Size 4GB)
                (New-Drive 'S' -Label 'Games' -Free 200GB))
            syncedFolders = @(
                [pscustomobject]@{ service = 'onedrive'; path = 'C:\Users\someone\OneDrive' }
                [pscustomobject]@{ service = 'google-drive'; path = 'Q:\' })
        }
    }

    It 'lists removable drives, then synced folders, then the other internal drives, each with its free space' {
        $places = @(Get-SavePlaces -Probe $Probe -Options @{})
        @($places | ForEach-Object path) | Should -Be @('G:\', 'H:\', 'C:\Users\someone\OneDrive\Hopover Backups', 'Q:\My Drive\Hopover Backups', 'D:\', 'S:\')
        @($places | ForEach-Object kind) | Should -Be @('removable', 'removable', 'synced', 'synced', 'drive', 'drive')
        $places[0].label | Should -Be 'STICK'
        $places[0].freeBytes | Should -Be ([long]30GB)
        $places[0].fileSystem | Should -Be 'FAT32'
        $places[2].service | Should -Be 'onedrive'
        $places[2].freeBytes | Should -Be ([long]80GB) -Because 'a synced folder fills the drive it is on before it uploads'
        $places[2].fileSystem | Should -Be 'NTFS'
        $places[3].freeBytes | Should -Be ([long]15GB)
        $places[3].fileSystem | Should -Be 'FAT32'
        $places[3].label | Should -Be 'My Drive' -Because 'Google Drive refuses a folder beside My Drive, at its drive''s top level'
        $places[2].label | Should -Be 'OneDrive'
        $places[4].label | Should -Be 'Data'
    }

    It 'leaves out the Windows drive, a drive with nothing in it, a disc, and a synced drive as a plain drive' {
        $letters = @(Get-SavePlaces -Probe $Probe -Options @{} | Where-Object kind -ne 'synced' | ForEach-Object { $_.path.Substring(0, 1) })
        $letters | Should -Not -Contain 'C'
        $letters | Should -Not -Contain 'I'
        $letters | Should -Not -Contain 'K'
        $letters | Should -Not -Contain 'Q'
    }

    It 'marks the drives the user said they''ll wipe, but not a synced folder on one' {
        $places = @(Get-SavePlaces -Probe $Probe -Options @{ wipedDrives = @('D', 'g:') })
        @($places | Where-Object wiped | ForEach-Object path) | Should -Be @('G:\', 'D:\')
        @($places | Where-Object { $_.kind -eq 'synced' -and $_.wiped }).Count | Should -Be 0 -Because 'its copy is kept online, whatever happens to the drive'
    }

    It 'gives nothing for a probe with no drives' {
        @(Get-SavePlaces -Probe ([pscustomobject]@{ drives = @(); syncedFolders = @() }) -Options @{}).Count | Should -Be 0
    }
}

Describe 'The room check in New-Backup.ps1' {
    It 'warns about the unmeasured volume and stops before staging the measured Docker volume' {
        $run = New-Run
        $scan = Join-Path $run.Dir 'scan'
        New-Item -ItemType Directory -Path (Join-Path $scan 'extras') | Out-Null
        $item = @{ Name = 'docker-volumes'; Status = 'listed'; Bytes = [long]1e16
            Volumes = @('large', 'unknown'); VolumeBytes = @([long]1e16, $null) }
        [IO.File]::WriteAllText((Join-Path $scan 'extras\manifest.json'), (ConvertTo-Json @{ Items = @($item) } -Depth 4), $Utf8)
        $r = Invoke-NewBackup $run 'Large volumes' @('-ScanDir', """$scan""") 'extras'
        $r.Out | Should -Match 'space estimate leaves out 1 Docker volume'
        $r.Out | Should -Match 'needs .* free'
        $r.ExitCode | Should -Be 1
        Get-ChildItem -LiteralPath $run.Temp -Force | Should -BeNullOrEmpty
    }

    It 'stops before anything is staged when the Backup won''t fit, naming the drive, the space needed and free' {
        $run = New-Run
        $scan = Join-Path $run.Dir 'scan'
        New-Item -ItemType Directory -Path (Join-Path $scan 'extras') | Out-Null
        # Ten petabytes: more than any drive here.
        $manifest = @{ Items = @(@{ Name = 'dev-huge'; Status = 'listed'; Bytes = [long]1e16 }) }
        [IO.File]::WriteAllText((Join-Path $scan 'extras\manifest.json'), (ConvertTo-Json -InputObject $manifest -Depth 4), $Utf8)
        $events = Join-Path $run.Dir 'events.jsonl'
        $r = Invoke-NewBackup $run 'Too big' @('-ScanDir', """$scan""", '-EventLog', """$events""") 'extras'
        $r.ExitCode | Should -Not -Be 0
        $drive = [IO.Path]::GetPathRoot($run.Temp)
        $r.Out | Should -Match ([regex]::Escape($drive))
        $r.Out | Should -Match 'needs .* free'
        @(Get-ChildItem -LiteralPath $run.Temp -Force) | Should -BeNullOrEmpty -Because 'nothing was staged'
        @(Get-ChildItem -LiteralPath $run.Out -Force) | Should -BeNullOrEmpty
        $all = @(Get-Content -LiteralPath $events | ForEach-Object { $_ | ConvertFrom-Json })
        $room = @($all | Where-Object { $_.code -eq 'no-room' })
        $room.Count | Should -Be 1
        $room[0].details.drives[0].drive | Should -Be $drive
        # Staged and saved on one drive: both, each with a tenth more.
        [double]$room[0].details.drives[0].needed | Should -BeGreaterOrEqual 2.2e16
        [double]$room[0].details.drives[0].free | Should -BeGreaterThan 0
        @($all | Where-Object { $_.type -eq 'job-finished' })[0].ok | Should -BeFalse
    }

    It 'counts the second copy''s place too' {
        $run = New-Run
        $scan = Join-Path $run.Dir 'scan'
        New-Item -ItemType Directory -Path (Join-Path $scan 'extras') | Out-Null
        $manifest = @{ Items = @(@{ Name = 'dev-huge'; Status = 'listed'; Bytes = [long]1e16 }) }
        [IO.File]::WriteAllText((Join-Path $scan 'extras\manifest.json'), (ConvertTo-Json -InputObject $manifest -Depth 4), $Utf8)
        $events = Join-Path $run.Dir 'events.jsonl'
        $copy = Join-Path $run.Dir 'copy'
        $r = Invoke-NewBackup $run 'Too big twice' @('-ScanDir', """$scan""", '-EventLog', """$events""", '-CopyTo', """$copy""") 'extras'
        $r.ExitCode | Should -Not -Be 0
        $room = @(Get-Content -LiteralPath $events | ForEach-Object { $_ | ConvertFrom-Json } | Where-Object { $_.code -eq 'no-room' })
        # Staged, saved and copied on one drive: all three, each with a tenth more.
        [double]$room[0].details.drives[0].needed | Should -BeGreaterOrEqual 3.3e16
        $copy | Should -Not -Exist
    }
}

Describe 'The Hopover folder and START HERE.txt beside a Backup' {
    It 'leaves the running tool in place when reached through a short 8.3 name' {
        $dest = New-TestFolder
        $tool = (New-Item -ItemType Directory -Path (Join-Path $dest 'Hopover')).FullName
        $short = (New-Object -ComObject Scripting.FileSystemObject).GetFolder($tool).ShortPath
        if ($short -eq $tool) { Set-ItResult -Skipped -Because 'this volume makes no 8.3 names'; return }
        $marker = Join-Path $tool '.hopover-copy'
        [IO.File]::WriteAllText($marker, 'original')
        $result = Copy-ToolFolder -Destination $dest -ToolRoot $short -SevenZip $SevenZip
        [IO.File]::ReadAllText($marker) | Should -BeExactly 'original'
        $result.Reason | Should -Be 'running-from-it'
    }

    It 'leaves the tool, with its 7-Zip and no private or development files, and START HERE.txt naming the Backup' {
        $run = New-Run
        $r = Invoke-NewBackup $run 'Laptop before reinstall'
        $r.ExitCode | Should -Be 0 -Because $r.Out
        $tool = Join-Path $run.Out 'Hopover'
        Join-Path $tool 'Hopover.cmd' | Should -Exist
        Join-Path $tool 'Hopover.ps1' | Should -Exist
        (Get-FileHash -LiteralPath (Join-Path $tool 'lib\7zr.exe') -Algorithm SHA256).Hash | Should -Be $Pin.sha256
        foreach ($gone in 'data', 'tests', '.github', '.git', 'docs', 'linux\tests', 'AGENTS.md') { Join-Path $tool $gone | Should -Not -Exist }
        $version = ([IO.File]::ReadAllText((Join-Path $tool 'lib\version.txt'))).Trim()
        $version | Should -Be (Get-HopoverVersion $root)
        $version | Should -Not -Match 'Format:'
        $start = [IO.File]::ReadAllText((Join-Path $run.Out 'START HERE.txt'))
        $start | Should -Match 'Laptop before reinstall\.hopover\.7z'
        $start | Should -Match 'Hopover\.cmd'
        $start | Should -Match 'hopover\.sh'
        $start | Should -Match 'password'
    }

    It 'holds what the release zip holds, plus its 7-Zip' {
        if (-not (Test-Path -LiteralPath (Join-Path $root '.git'))) { Set-ItResult -Skipped -Because 'not a git clone'; return }
        $dest = New-TestFolder
        (Copy-ToolFolder -Destination $dest -ToolRoot $root -SevenZip $SevenZip).Written | Should -BeTrue
        $tool = Join-Path $dest 'Hopover'
        foreach ($kept in 'Hopover.cmd', 'Hopover.ps1', 'hopover.sh', 'lib\Common.ps1', 'lib\7zr-license.txt', 'catalog\groups.json', 'linux\restore_linux.py', 'ui\index.html', 'README.md') {
            Join-Path $tool $kept | Should -Exist
        }
        foreach ($gone in 'tests', '.github', 'docs', 'scripts', 'changelog.d', 'linux\tests', '.agents', '.claude', 'data', 'AGENTS.md', 'CLAUDE.md', '.gitattributes', 'pyproject.toml', 'uv.lock', 'ui\icons\Render-Icons.ps1') {
            Join-Path $tool $gone | Should -Not -Exist
        }
    }

    It 'copies from a clone what git archive gives: tracked files, by the zip''s rules, never untracked or ignored ones' {
        $clone = New-TestFolder
        foreach ($f in 'Hopover.cmd', 'lib\Common.ps1', 'docs\guide.md', 'notes.secret', 'untracked.txt', '.env', 'data\config.json') {
            New-Item -ItemType File -Path (Join-Path $clone $f) -Force | Out-Null
        }
        [IO.File]::WriteAllText((Join-Path $clone '.gitattributes'), "/.gitattributes export-ignore`n/.gitignore export-ignore`n/docs export-ignore`n*.secret export-ignore`n")
        [IO.File]::WriteAllText((Join-Path $clone '.gitignore'), "/.env`n/data/`n")
        # A warning git prints is an error in Windows PowerShell 5.1, even redirected.
        $ErrorActionPreference = 'Continue'
        & git -C $clone init -q 2>$null
        & git -C $clone config core.autocrlf false 2>$null
        & git -C $clone add Hopover.cmd lib/Common.ps1 docs/guide.md notes.secret .gitattributes .gitignore 2>$null
        & git -C $clone -c user.name=test -c user.email=test@example.invalid commit -q -m test 2>$null
        $ErrorActionPreference = 'Stop'
        $LASTEXITCODE | Should -Be 0
        $dest = New-TestFolder
        (Copy-ToolFolder -Destination $dest -ToolRoot $clone -SevenZip $SevenZip).Written | Should -BeTrue
        Get-ToolFiles (Join-Path $dest 'Hopover') | Should -Be @('.hopover-copy', 'Hopover.cmd', 'lib/7zr.exe', 'lib/Common.ps1', 'lib/version.txt')
    }

    It 'writes no folder, and copies nothing, from a clone git can''t read' {
        $clone = New-TestFolder
        New-Item -ItemType Directory -Path (Join-Path $clone '.git') | Out-Null
        foreach ($f in 'Hopover.cmd', '.env') { New-Item -ItemType File -Path (Join-Path $clone $f) | Out-Null }
        $dest = New-TestFolder
        { Copy-ToolFolder -Destination $dest -ToolRoot $clone -SevenZip $SevenZip } | Should -Throw '*git*'
        @(Get-ChildItem -LiteralPath $dest -Force) | Should -BeNullOrEmpty -Because 'no folder, whole or partial, is left'
    }

    It 'copies a release-zip folder the same way, never its data folder, the one -DataDir names, or a Backup in it' {
        $from = New-TestFolder
        foreach ($f in 'Hopover.cmd', 'README.md', 'lib\Common.ps1', 'linux\backup.py', 'data\config.json', 'mine\config.json', 'old.hopover.7z', 'Hopover\Hopover.cmd') {
            New-Item -ItemType File -Path (Join-Path $from $f) -Force | Out-Null
        }
        $dest = New-TestFolder
        (Copy-ToolFolder -Destination $dest -ToolRoot $from -SevenZip $SevenZip -DataDir (Join-Path $from 'mine')).Written | Should -BeTrue
        Get-ToolFiles (Join-Path $dest 'Hopover') | Should -Be @('.hopover-copy', 'Hopover.cmd', 'lib/7zr.exe', 'lib/Common.ps1', 'lib/version.txt', 'linux/backup.py', 'README.md')
    }

    It 'excludes both nested save folders from a release copy, including short paths, and still copies the tool into itself' {
        $from = New-TestFolder
        foreach ($file in 'Hopover.cmd', 'lib\Common.ps1', 'My Backups\holiday.jpg', 'lib\other copy\private.txt') {
            New-Item -ItemType File -Path (Join-Path $from $file) -Force | Out-Null
        }
        $dest = Join-Path $from 'My Backups'
        $copy = Join-Path $from 'lib\other copy'
        $short = (New-Object -ComObject Scripting.FileSystemObject).GetFolder($dest).ShortPath
        foreach ($place in $dest, $short, $from) {
            $other = if ($place -eq $from) { @($dest, $copy) } else { @($copy) }
            (Copy-ToolFolder -Destination $place -ToolRoot $from -SevenZip $SevenZip -SaveFolders $other).Written | Should -BeTrue
            Get-ToolFiles (Join-Path ([IO.Path]::GetFullPath($place)) 'Hopover') | Should -Be @('.hopover-copy', 'Hopover.cmd', 'lib/7zr.exe', 'lib/Common.ps1', 'lib/version.txt')
        }
        Join-Path $dest 'holiday.jpg' | Should -Exist
    }

    It 'leaves alone a Hopover folder it didn''t write, or one holding a data folder' {
        foreach ($case in @(@('Hopover.cmd', 'data\config.json'), @('.hopover-copy', 'Hopover.cmd', 'data\config.json'))) {
            $dest = New-TestFolder
            foreach ($f in $case) { New-Item -ItemType File -Path (Join-Path $dest "Hopover\$f") -Force | Out-Null }
            $made = Copy-ToolFolder -Destination $dest -ToolRoot $root -SevenZip $SevenZip
            $made.Written | Should -BeFalse
            $made.Reason | Should -Be 'not-hopover'
            Join-Path $dest 'Hopover\data\config.json' | Should -Exist
        }
    }

    It 'saves the Backup in pieces, with START HERE.txt naming the first' {
        $run = New-Run
        $r = Invoke-NewBackup $run 'In pieces' @('-SplitMB', '1')
        $r.ExitCode | Should -Be 0 -Because $r.Out
        Join-Path $run.Out 'In pieces.hopover.7z.001' | Should -Exist
        [IO.File]::ReadAllText((Join-Path $run.Out 'START HERE.txt')) | Should -Match 'In pieces\.hopover\.7z\.001'
        Join-Path $run.Out 'Hopover\Hopover.cmd' | Should -Exist
    }

    It 'points to a previous marked copy after a failure and recommends a download beside an unrelated folder' {
        $dest = New-TestFolder
        $tool = Join-Path $dest 'Hopover'
        New-Item -ItemType File -Path (Join-Path $tool 'Hopover.cmd') -Force | Out-Null
        $file = Join-Path $dest 'START HERE.txt'
        Write-StartHere -Destination $dest -ToolThere $false
        $start = [IO.File]::ReadAllText($file)
        $start | Should -Match 'releases/latest'
        $start | Should -Not -Match 'no Hopover folder|beside this file'

        New-Item -ItemType File -Path (Join-Path $tool '.hopover-copy') | Out-Null
        Write-StartHere -Destination $dest -ToolThere $false
        $start = [IO.File]::ReadAllText($file)
        $start | Should -Match 'Open the Hopover folder beside this file'
        $start | Should -Match 'bash Hopover/hopover.sh'
        $start | Should -Match 'newer'
        $start | Should -Match 'needs the network'
        New-Item -ItemType File -Path (Join-Path $tool 'lib\7zr.exe') -Force | Out-Null
        Write-StartHere -Destination $dest -ToolThere $false
        [IO.File]::ReadAllText($file) | Should -Not -Match 'needs the network'
        $start | Should -Match 'releases/latest'
    }

    It 'lists every Backup in the folder, and replaces its own Hopover folder' {
        $run = New-Run
        (Invoke-NewBackup $run 'First').ExitCode | Should -Be 0
        $stale = Join-Path $run.Out 'Hopover\stale.txt'
        [IO.File]::WriteAllText($stale, 'from an older Hopover')
        $r = Invoke-NewBackup $run 'Second'
        $r.ExitCode | Should -Be 0 -Because $r.Out
        $stale | Should -Not -Exist
        $start = [IO.File]::ReadAllText((Join-Path $run.Out 'START HERE.txt'))
        $start | Should -Match 'First\.hopover\.7z'
        $start | Should -Match 'Second\.hopover\.7z'
    }

    It 'leaves a Hopover folder that isn''t its own alone, says so, and points to the download' {
        $run = New-Run
        $mine = Join-Path $run.Out 'Hopover\mine.txt'
        New-Item -ItemType File -Path $mine -Force | Out-Null
        $r = Invoke-NewBackup $run 'Beside yours'
        $r.ExitCode | Should -Be 0 -Because $r.Out
        $mine | Should -Exist
        Join-Path $run.Out 'Hopover\Hopover.cmd' | Should -Not -Exist
        $r.Out | Should -Match 'Hopover folder'
        $start = [IO.File]::ReadAllText((Join-Path $run.Out 'START HERE.txt'))
        $start | Should -Match 'github\.com/jwh3times/hopover/releases'
    }
}

Describe 'A split Backup name' {
    It 'refuses a case alias in the <Place> folder before capture' -ForEach @(
        @{ Place = 'save'; Piece = '001' }
        @{ Place = 'copy'; Piece = '002' }
    ) {
        $run = New-Run
        $copy = New-TestFolder
        $folder = if ($Place -eq 'save') { $run.Out } else { $copy }
        $old = Join-Path $folder "laptop.hopover.7z.$Piece"
        [IO.File]::WriteAllText($old, 'older Backup')
        $events = Join-Path $run.Dir 'events.jsonl'
        $r = Invoke-NewBackup $run 'Laptop' @('-EventLog', """$events""", '-SplitMB', '1', '-CopyTo', """$copy""")
        $r.ExitCode | Should -Not -Be 0
        $r.Out | Should -Match 'already a Backup called "Laptop"'
        $log = @(Read-TextLines $events | ForEach-Object { $_ | ConvertFrom-Json })
        @($log.type) | Should -Be @('job-finished')
        $log[0].code | Should -Be 'backup-failed'
        [IO.File]::ReadAllText($old) | Should -Be 'older Backup'
        { New-Backup -Source $run.Data -Destination $folder -Name Laptop -NoEncryption -SplitBytes 1MB -SevenZip $SevenZip } |
            Should -Throw '*already a Backup*'
        [IO.File]::WriteAllText((Join-Path $folder 'other.hopover.7z.bak'), 'unrelated')
        Test-BackupNameTaken $folder 'other' | Should -BeFalse
        [IO.File]::WriteAllText((Join-Path $folder 'whole.hopover.7z'), 'whole')
        Test-BackupNameTaken $folder 'Whole' | Should -BeTrue
    }
}

Describe 'A second copy of the Backup' {
    It 'copies the Backup to a second folder, made if missing, tests it there, and leaves Hopover and START HERE.txt beside each' {
        $run = New-Run
        $events = Join-Path $run.Dir 'events.jsonl'
        $copy = Join-Path $run.Dir 'copy'
        $r = Invoke-NewBackup $run 'Twice' @('-EventLog', """$events""", '-CopyTo', """$copy""")
        $r.ExitCode | Should -Be 0 -Because $r.Out
        $first = Join-Path $run.Out 'Twice.hopover.7z'
        $second = Join-Path $copy 'Twice.hopover.7z'
        $second | Should -Exist
        (Get-FileHash -LiteralPath $second).Hash | Should -Be (Get-FileHash -LiteralPath $first).Hash
        $phrase = (New-Object System.Net.NetworkCredential('', 'correct horse battery')).SecurePassword
        (Test-Backup -Path $second -Password $phrase -SevenZip $SevenZip).Result | Should -Be 'ok'
        foreach ($place in $run.Out, $copy) {
            Join-Path $place 'Hopover\Hopover.cmd' | Should -Exist
            [IO.File]::ReadAllText((Join-Path $place 'START HERE.txt')) | Should -Match 'Twice\.hopover\.7z'
        }
        $all = @(Get-Content -LiteralPath $events | ForEach-Object { $_ | ConvertFrom-Json })
        @($all | Where-Object { $_.type -eq 'step-finished' -and $_.step -eq 'copy' })[0].ok | Should -BeTrue
        $end = @($all | Where-Object { $_.type -eq 'job-finished' })[0]
        $end.ok | Should -BeTrue
        @($end.details.copies) | Should -Be @($first, $second)
    }

    It 'keeps the packed Backup readable on interruption and removes only the pieces this copy created' {
        . (Join-Path $root 'lib\Jobs.ps1')
        $run = New-Run
        $events = Get-JobEventsPath $run.Dir
        $copy = New-TestFolder
        $result = Invoke-NewBackup $run 'Saved' @('-EventLog', """$events""", '-CopyTo', """$copy""")
        $result.ExitCode | Should -Be 0 -Because $result.Out
        $job = @{ id = '20260101-000000-aaaaaa'; kind = 'backup'; name = 'Saved'; destination = $run.Out }
        [IO.File]::WriteAllText((Join-Path $run.Dir 'job.json'), (ConvertTo-Json $job), $Utf8)
        # Replay the real events up to the point where the job has written the copy but
        # hasn't confirmed it. A file the job didn't create must survive, even a matching piece.
        $before = [Collections.Generic.List[string]]::new()
        foreach ($line in (Read-TextLines $events)) {
            $entry = $line | ConvertFrom-Json
            if ($entry.step -eq 'copy' -and $entry.type -eq 'step-finished') { break }
            $before.Add($line)
        }
        # If the copy already passed its test, it stays too.
        [IO.File]::WriteAllLines($events, [string[]]($before.ToArray() + $line), $Utf8)
        Close-EndedJob $run.Dir 'job-interrupted' | Should -BeTrue
        Join-Path $copy 'Saved.hopover.7z' | Should -Exist
        (Read-JobEvents $events).Events[-1].details.copyTo | Should -BeNullOrEmpty

        [IO.File]::WriteAllLines($events, $before.ToArray(), $Utf8)
        $other = Join-Path $copy 'Saved.hopover.7z.002'
        [IO.File]::WriteAllText($other, 'mine')
        Close-EndedJob $run.Dir 'job-ended' @{ exitCode = 9 } | Should -BeTrue
        Join-Path $copy 'Saved.hopover.7z' | Should -Not -Exist
        [IO.File]::ReadAllText($other) | Should -Be 'mine'
        $end = (Read-JobEvents $events).Events[-1]
        $end.details.exitCode | Should -Be 9
        $end.details.path | Should -Be (Join-Path $run.Out 'Saved.hopover.7z')
        $end.details.copyTo | Should -Be $copy
        $phrase = (New-Object System.Net.NetworkCredential('', 'correct horse battery')).SecurePassword
        (Test-Backup -Path $end.details.path -Password $phrase -SevenZip $SevenZip).Result | Should -Be 'ok'
    }

    It 'never overwrites or removes a piece that appeared after the initial name check' {
        $from = New-TestFolder
        $copy = New-TestFolder
        $files = foreach ($part in '001', '002') {
            $path = Join-Path $from "Test.hopover.7z.$part"
            [IO.File]::WriteAllText($path, 'piece')
            $path
        }
        $existing = Join-Path $copy 'Test.hopover.7z.002'
        [IO.File]::WriteAllText($existing, 'mine')
        (Copy-BackupTo -Files $files -Destination $copy -SevenZip $SevenZip).Ok | Should -BeFalse
        [IO.File]::ReadAllText($existing) | Should -Be 'mine'
        Join-Path $copy 'Test.hopover.7z.001' | Should -Not -Exist
    }

    It 'copies every piece of a split Backup, and tests the copy from its first piece' {
        # 3 MB that 7-Zip can't shrink, in 1 MB pieces.
        $source = New-TestFolder
        New-Item -ItemType Directory -Path (Join-Path $source 'data') | Out-Null
        $bytes = New-Object byte[] (3MB)
        (New-Object Random 7).NextBytes($bytes)
        [IO.File]::WriteAllBytes((Join-Path $source 'data\noise.bin'), $bytes)
        $phrase = (New-Object System.Net.NetworkCredential('', 'correct horse battery')).SecurePassword
        $made = New-Backup -Source $source -Destination (New-TestFolder) -Name 'Pieces' -Password $phrase -SplitBytes 1MB -SevenZip $SevenZip
        @($made.Files).Count | Should -BeGreaterThan 2
        $copy = Join-Path (New-TestFolder) 'copy'
        $copied = Copy-BackupTo -Files @($made.Files) -Destination $copy -Password $phrase -SevenZip $SevenZip
        $copied.Ok | Should -BeTrue -Because $copied.Reason
        $copied.Path | Should -Be (Join-Path $copy 'Pieces.hopover.7z.001')
        @(Get-ChildItem -LiteralPath $copy | ForEach-Object Name | Sort-Object) | Should -Be @($made.Files | ForEach-Object { Split-Path -Leaf $_ } | Sort-Object)
        $bad = Copy-BackupTo -Files @($made.Files) -Destination (Join-Path (New-TestFolder) 'bad') -Password $phrase -SevenZip $SevenZip -Damage
        $bad.Ok | Should -BeFalse
        Split-Path -Parent $bad.Path | Should -Not -Exist -Because 'every piece it copied is removed, and the folder it made'
        # A folder that was there already stays, with what else it held.
        $kept = New-TestFolder
        [IO.File]::WriteAllText((Join-Path $kept 'mine.txt'), 'mine')
        (Copy-BackupTo -Files @($made.Files) -Destination $kept -Password $phrase -SevenZip $SevenZip -Damage).Ok | Should -BeFalse
        @(Get-ChildItem -LiteralPath $kept | ForEach-Object Name) | Should -Be @('mine.txt')
        # An empty one too: it was the user's, not made for the copy.
        $empty = New-TestFolder
        (Copy-BackupTo -Files @($made.Files) -Destination $empty -Password $phrase -SevenZip $SevenZip -Damage).Ok | Should -BeFalse
        $empty | Should -Exist
        @(Get-ChildItem -LiteralPath $empty -Force) | Should -BeNullOrEmpty
    }

    It 'ends with copy-failed, removes the copy, and keeps the Backup, when the copy fails its test' {
        $run = New-Run
        $events = Join-Path $run.Dir 'events.jsonl'
        $copy = Join-Path $run.Dir 'copy'
        $r = Invoke-NewBackup $run 'Bad copy' @('-EventLog', """$events""", '-CopyTo', """$copy""", '-DamageCopy')
        $r.ExitCode | Should -Not -Be 0
        $first = Join-Path $run.Out 'Bad copy.hopover.7z'
        $first | Should -Exist
        Join-Path $run.Out 'Hopover\Hopover.cmd' | Should -Exist
        $copy | Should -Not -Exist -Because 'a copy that failed its test is gone, with the folder made for it, and no tool or START HERE.txt points to it'
        $r.Out | Should -Match ([regex]::Escape($copy))
        $all = @(Get-Content -LiteralPath $events | ForEach-Object { $_ | ConvertFrom-Json })
        @($all | Where-Object { $_.type -eq 'step-finished' -and $_.step -eq 'copy' })[0].ok | Should -BeFalse
        $end = @($all | Where-Object { $_.type -eq 'job-finished' })
        $end.Count | Should -Be 1
        $end[0].ok | Should -BeFalse
        $end[0].code | Should -Be 'copy-failed'
        $end[0].details.path | Should -Be $first
        $end[0].details.copy | Should -Be (Join-Path $copy 'Bad copy.hopover.7z')
        $end[0].details.reason | Should -Match 'damaged'
    }

    It 'makes a save folder that isn''t there when the folder it would go in is, and refuses one whose folder isn''t' {
        $run = New-Run
        $new = Join-Path $run.Out 'New folder'
        $copy = Join-Path $run.Dir 'copy'
        $r = Invoke-NewBackup $run 'Somewhere new' @('-CopyTo', """$copy""") -Destination $new
        $r.ExitCode | Should -Be 0 -Because $r.Out
        Join-Path $new 'Somewhere new.hopover.7z' | Should -Exist
        Join-Path $copy 'Somewhere new.hopover.7z' | Should -Exist
        $nowhere = Join-Path $run.Dir 'no\such'
        foreach ($r in (Invoke-NewBackup $run 'Nowhere' -Destination $nowhere), (Invoke-NewBackup $run 'Nowhere' @('-CopyTo', """$nowhere"""))) {
            $r.ExitCode | Should -Not -Be 0
            # PowerShell 7 colours an error and wraps its message to the console's width, with a |
            # before each line.
            ($r.Out -replace '\x1b\[[0-9;]*m', '' -replace '[\s|]+', ' ') | Should -Match 'neither is the folder it would go in'
        }
        Join-Path $run.Dir 'no' | Should -Not -Exist
    }

    It 'refuses the Backup''s own folder for the copy, before anything starts' {
        $run = New-Run
        $r = Invoke-NewBackup $run 'Same place' @('-CopyTo', """$($run.Out.ToUpper())""")
        $r.ExitCode | Should -Not -Be 0
        $r.Out | Should -Match 'folder of its own'
        @(Get-ChildItem -LiteralPath $run.Out -Force) | Should -BeNullOrEmpty
    }
}
