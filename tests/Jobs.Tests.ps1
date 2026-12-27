# Pester 6 tests for lib\Jobs.ps1: job order, records and cleanup after a stopped job. Each
# test has a LOCALAPPDATA of its own in the test drive.

BeforeAll {
    $root = Split-Path -Parent $PSScriptRoot
    . (Join-Path $root 'lib\Common.ps1')
    . (Join-Path $root 'lib\Backup.ps1')
    . (Join-Path $root 'lib\Jobs.ps1')
    $savedAppData = $env:LOCALAPPDATA
    $savedOptions = $env:HOPOVER_OPTIONS
    $env:HOPOVER_OPTIONS = $null

    # A job of $Kind for the Backup at $Backup, with no events yet, as one stopped part-way leaves it.
    function New-StoppedJob([string]$Kind, [string]$Backup) {
        $id = (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + ([guid]::NewGuid().ToString('N').Substring(0, 6))
        $dir = Join-Path (Get-JobsRoot) $id
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $job = [ordered]@{ id = $id; kind = $Kind; started = (Get-Date).ToString('o'); name = (Get-BackupName $Backup); backup = $Backup }
        Set-Content -LiteralPath (Join-Path $dir 'job.json') -Value (ConvertTo-Json $job) -Encoding UTF8
        $dir
    }
    # The Backup's copy, unpacked part or all of the way, with Hopover's marker saying which.
    function New-UnpackedCopy([string]$Backup, [bool]$Complete) {
        $copy = Get-UnpackFolder $Backup
        New-Item -ItemType Directory -Path (Join-Path $copy 'data') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $copy 'data\secrets.txt') -Value 'unencrypted' -Encoding ASCII
        Set-Content -LiteralPath (Join-Path $copy '.hopover-unpacked.json') -Encoding ASCII -Value ('{ "backup": "x", "from": "' + ($Backup -replace '\\', '\\') + '", "complete": ' + $Complete.ToString().ToLower() + ' }')
        $copy
    }
}
AfterAll {
    $env:LOCALAPPDATA = $savedAppData
    $env:HOPOVER_OPTIONS = $savedOptions
}

Describe 'Ending a job that stopped part-way' {
    BeforeEach { $env:LOCALAPPDATA = Join-Path $TestDrive ([guid]::NewGuid().ToString('N')) }

    It 'removes only the stopped split Backup pieces with the exact name' {
        $id = New-JobId
        $dir = Join-Path $TestDrive $id
        New-Item -ItemType Directory -Path $dir | Out-Null
        $job = @{ id = $id; kind = 'backup'; name = 'Laptop'; destination = $TestDrive }
        Set-Content -LiteralPath (Join-Path $dir 'job.json') -Value (ConvertTo-Json $job) -Encoding UTF8
        $partial = Join-Path $TestDrive 'Laptop.hopover.7z.001'
        $other = Join-Path $TestDrive 'laptop.hopover.7z.002'
        $longer = Join-Path $TestDrive 'Laptop.hopover.7z.old.hopover.7z.001'
        $whole = Join-Path $TestDrive 'laptop.hopover.7z'
        foreach ($path in $partial, $other, $longer, $whole) { [IO.File]::WriteAllText($path, 'piece') }
        Close-EndedJob $dir 'job-stopped' | Should -BeTrue
        $partial | Should -Not -Exist
        $other | Should -Exist
        $longer | Should -Exist
        $whole | Should -Exist
    }

    It 'removes the half copy a stopped <Kind> job left, which holds the Backup''s files unencrypted' -ForEach @(@{ Kind = 'restore' }, @{ Kind = 'open' }) {
        $backup = 'E:\Laptop.hopover.7z'
        $copy = New-UnpackedCopy $backup $false
        $dir = New-StoppedJob $Kind $backup
        Close-EndedJob $dir 'job-stopped' | Should -BeTrue
        $copy | Should -Not -Exist
    }

    It 'keeps a whole copy, which the to-do list and a Restore from it still use' {
        $backup = 'E:\Laptop.hopover.7z'
        $copy = New-UnpackedCopy $backup $true
        $dir = New-StoppedJob 'open' $backup
        Close-EndedJob $dir 'job-stopped' | Should -BeTrue
        $copy | Should -Exist
    }
}

Describe 'Get-JobDirs' {
    It 'lists Restore before an earlier Open in the same second regardless of the random suffix' {
        $env:LOCALAPPDATA = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $start = [datetime]'2026-01-01T12:00:01Z'
        foreach ($job in @(
            # A later write to an older record must not move that job into the next second.
            @{ id = '20260101-120000-aaaaaa'; kind = 'scan'; ms = 950 }
            @{ id = '20260101-120001-ffffff'; kind = 'open'; ms = 100 }
            @{ id = '20260101-120001-111111'; kind = 'restore'; ms = 900 }
        )) {
            $dir = Join-Path (Get-JobsRoot) $job.id
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            $record = Join-Path $dir 'job.json'
            [IO.File]::WriteAllText($record, (ConvertTo-Json @{ id = $job.id; kind = $job.kind }), $Utf8)
            [IO.File]::SetLastWriteTimeUtc($record, $start.ToUniversalTime().AddMilliseconds($job.ms))
        }
        $kinds = @(Get-JobDirs | ForEach-Object { (Read-Job $_).kind })
        $kinds -join ',' | Should -Be 'restore,open,scan'
    }
}

Describe 'Read-Job' {
    It 'reads a Backup path with non-ASCII characters as Hopover.ps1 wrote it, in Windows PowerShell 5.1 too' {
        # Hopover.ps1 writes job.json as UTF-8 with no BOM, which 5.1's Get-Content reads as ANSI;
        # Get-OpenBackup matches this path against the copy's marker.
        $backup = 'E:\Caf' + [char]0x00E9 + [char]0x2019 + 's Backups\Laptop.hopover.7z'
        $dir = Join-Path $TestDrive (New-JobId)
        New-Item -ItemType Directory -Path $dir | Out-Null
        $job = [ordered]@{ id = (Split-Path -Leaf $dir); kind = 'open'; started = (Get-Date).ToString('o'); name = 'Laptop'; backup = $backup }
        [IO.File]::WriteAllText((Join-Path $dir 'job.json'), (ConvertTo-Json -InputObject $job), $Utf8)
        (Read-Job $dir).backup | Should -BeExactly $backup
    }
}
