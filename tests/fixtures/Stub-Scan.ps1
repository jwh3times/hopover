# A stand-in for Measure-Backup.ps1, the scan, in the page API tests: the same parameters, and
# events written the way it writes them. It "finds" a PC with one app (Mozilla.Firefox), Windows
# Terminal's settings, Notepad++'s app data (2 MB), Steam's (60 GB, a game) and Docker volumes.

[CmdletBinding(PositionalBinding = $false)]
param(
    [Parameter(Mandatory)][string]$Destination,
    [string[]]$Steps = @('all'),
    [string]$DataDir,
    [string]$EventLog
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $root 'lib\Common.ps1')
. (Join-Path $root 'lib\Jobs.ps1')

$data = Join-Path $Destination 'data'
foreach ($step in 'catalog', 'settings', 'extras') {
    Add-JobEvent -Path $EventLog -Type 'step-started' -Step $step
    switch ($step) {
        'catalog' {
            New-Item -ItemType Directory -Path $data -Force | Out-Null
            [IO.File]::WriteAllText((Join-Path $data 'winget-packages.json'), '{ "Sources": [ { "SourceDetails": { "Name": "winget" }, "Packages": [ { "PackageIdentifier": "Mozilla.Firefox" } ] } ] }', $Utf8)
        }
        'settings' {
            New-Item -ItemType Directory -Path (Join-Path $data 'settings\terminal') -Force | Out-Null
            [IO.File]::WriteAllText((Join-Path $data 'settings\terminal\settings.json'), '{ "theme": "dark" }', $Utf8)
        }
        'extras' {
            New-Item -ItemType Directory -Path (Join-Path $Destination 'extras') -Force | Out-Null
            $items = @(
                [ordered]@{ Name = 'app-notepadplusplus'; Kind = 'folder'; File = 'app-notepadplusplus.zip'; RestoreTo = '%APPDATA%\Notepad++'; Admin = $false; Files = 3; SizeMB = 2; Bytes = 2MB; Status = 'listed' }
                [ordered]@{ Name = 'app-steam-userdata'; Kind = 'folder'; File = 'app-steam-userdata.zip'; RestoreTo = '%ProgramFiles(x86)%\Steam\userdata'; Admin = $true; Files = 900; SizeMB = 61440; Bytes = 60GB; Status = 'listed' }
                [ordered]@{ Name = 'docker-volumes'; Kind = 'docker'; Status = 'listed'; Volumes = @('cache', 'empty', 'unknown'); VolumeBytes = @(5000000000, 0, $null); Bytes = 5000000000 }
            )
            [IO.File]::WriteAllText((Join-Path $Destination 'extras\manifest.json'), (ConvertTo-Json -Depth 4 -InputObject ([ordered]@{ Computer = $env:COMPUTERNAME; Updated = (Get-Date -Format 'yyyy-MM-dd HH:mm'); Items = $items })), $Utf8)
        }
    }
    Add-JobEvent -Path $EventLog -Type 'step-finished' -Step $step -Ok $true
}
Add-JobEvent -Path $EventLog -Type 'job-finished' -Ok $true -Code 'scan-made' -Details @{ path = $Destination }
