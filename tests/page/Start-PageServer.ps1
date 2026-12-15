# Starts a scratch Hopover.ps1 for page.test.mjs: the stand-ins the API tests use (the elevated
# helper, the scan, the restart), per-user folders inside -Dir, a probe fixture for Back up's
# suggested places, and a fixture Backup (password "correct horse battery") in the folder Restore
# looks in, built as tests\Api.Tests.ps1 builds its own. Prints one line of JSON once the server is
# serving: its address with the token, its process id, the scratch RunOnce key, the places Back up
# should suggest and the file a Restore puts back. The fixture's own plan turns off every restore
# step but app-data, whose one item goes into the scratch folders, so a Restore from the page
# changes nothing outside them. It downloads the pinned 7zr.exe unless lib\7zr.exe matches the pin.
[CmdletBinding(PositionalBinding = $false)]
param(
    # An empty folder for this run; page.test.mjs removes it afterwards.
    [Parameter(Mandatory)][string]$Dir
)
$ErrorActionPreference = 'Stop'
$tests = Split-Path -Parent $PSScriptRoot
$repo = Split-Path -Parent $tests
. (Join-Path $repo 'lib\Common.ps1')
. (Join-Path $repo 'lib\Backup.ps1')

foreach ($sub in 'appdata\Hopover\bin', 'temp', 'home', 'data', 'out', 'backups', 'staging\data\settings\dev', 'staging\extras', 'app\FixtureApp') {
    New-Item -ItemType Directory -Path (Join-Path $Dir $sub) -Force | Out-Null
}
$sevenZip = Get-SevenZip -CacheDir (Join-Path $Dir 'appdata\Hopover\bin')

# The fixture Backup: the API tests' own, with its app-data item in this prompt's pass (GitHub's
# runners are elevated), so a Restore from the page puts it back from either prompt.
$staging = Join-Path $Dir 'staging'
Set-Content -LiteralPath (Join-Path $staging 'hopover.json') -Encoding ASCII -Value (
    '{ "formatVersion": 1, "hopoverVersion": "v0.9.0", "created": "' + (Get-Date).ToUniversalTime().ToString('o') + '", "sourceOs": "windows", ' +
    '"computerName": "FIXTURE-PC", "encrypted": true, "includesPasswordsAndKeys": false, "captured": ["settings", "extras"], ' +
    '"groups": ["settings"], "apps": [] }')
Set-Content -LiteralPath (Join-Path $staging 'data\settings\dev\gitconfig') -Value "[user]`n`tname = Fixture User" -Encoding ASCII
Set-Content -LiteralPath (Join-Path $Dir 'app\FixtureApp\settings.txt') -Value 'fixture settings' -Encoding ASCII
& (Join-Path $env:SystemRoot 'System32\tar.exe') -a -c -f (Join-Path $staging 'extras\app-fixture.zip') -C (Join-Path $Dir 'app') FixtureApp
if ($LASTEXITCODE) { throw "tar exited with $LASTEXITCODE" }
$items = @(@{ Name = 'app-fixture'; File = 'app-fixture.zip'; Status = 'ok'; Kind = 'folder'; Admin = (Test-IsAdmin); RestoreTo = '%LOCALAPPDATA%\FixtureApp'; Bytes = 2048 })
Set-Content -LiteralPath (Join-Path $staging 'extras\manifest.json') -Value (ConvertTo-Json @{ Items = $items } -Depth 4) -Encoding UTF8
$steps = @((& (Join-Path $repo 'Restore.ps1') -List -AsJson | Out-String | ConvertFrom-Json) | ForEach-Object { $_ } | ForEach-Object { $_.name })
if ($steps -notcontains 'app-data') { throw 'Restore.ps1 -List names no app-data step.' }
$plan = [ordered]@{ SkipSteps = @($steps | Where-Object { $_ -ne 'app-data' }) }
[IO.File]::WriteAllText((Join-Path $staging 'data\restore-plan.json'), (ConvertTo-Json -InputObject $plan -Depth 4), $Utf8)
Push-Location $staging
try { & $sevenZip a -t7z '-pcorrect horse battery' -mhe=on (Join-Path $Dir 'backups\Fixture PC.hopover.7z') * | Out-Null } finally { Pop-Location }
if ($LASTEXITCODE) { throw "7-Zip exited with $LASTEXITCODE" }

# Back up's suggested places: a USB stick, a synced folder (the scratch out folder) and another
# drive, with the Windows drive left out; the letters are ones the scratch folder isn't on.
$here = $Dir.Substring(0, 1).ToUpper()
$windows = @('W', 'V' | Where-Object { $_ -ne $here })[0]
$usb = @('U', 'T' | Where-Object { $_ -ne $here })[0]
$probe = [ordered]@{
    drives         = @(
        [ordered]@{ letter = $windows; label = 'Windows'; sizeBytes = 500000000000; freeBytes = 100000000000; fileSystem = 'NTFS'; system = $true; removable = $false; dynamicDisks = @() }
        [ordered]@{ letter = $here; label = 'Data'; sizeBytes = 2000000000000; freeBytes = 1000000000000; fileSystem = 'NTFS'; system = $false; removable = $false; dynamicDisks = @() }
        [ordered]@{ letter = $usb; label = 'STICK'; sizeBytes = 32000000000; freeBytes = 25000000000; fileSystem = 'FAT32'; system = $false; removable = $true; dynamicDisks = @() }
    )
    syncedFolders  = @([ordered]@{ service = 'onedrive'; path = (Join-Path $Dir 'out') })
    cloudBackup    = $null
    repos          = @()
    installerMedia = @()
}
$probeFile = Join-Path $Dir 'probe.json'
[IO.File]::WriteAllText($probeFile, (ConvertTo-Json -InputObject $probe -Depth 10), $Utf8)

$env:LOCALAPPDATA = Join-Path $Dir 'appdata'; $env:USERPROFILE = Join-Path $Dir 'home'; $env:TEMP = Join-Path $Dir 'temp'; $env:TMP = $env:TEMP
$env:HOPOVER_DATA = Join-Path $Dir 'data'; $env:HOPOVER_OPTIONS = $null; $env:HOPOVER_STUB_HELPER = ''; $env:HOPOVER_STUB = 'finishes'
$runOnce = "HKCU:\Software\HopoverTests\page-$(Split-Path -Leaf $Dir)\RunOnce"
$port = Get-Random -Minimum 20000 -Maximum 45000
$fixtures = Join-Path $tests 'fixtures'
$arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', """$(Join-Path $repo 'Hopover.ps1')""", '-NoBrowser', '-Port', $port,
    '-AdminHelper', """$(Join-Path $fixtures 'Stub-AdminSteps.ps1')""", '-ScanScript', """$(Join-Path $fixtures 'Stub-Scan.ps1')""",
    '-BackupScript', """$(Join-Path $fixtures 'Stub-Backup.ps1')""", '-SearchFolder', """$(Join-Path $Dir 'backups')""",
    '-RunOnceKey', """$runOnce""", '-RestartScript', """$(Join-Path $fixtures 'Stub-Restart.ps1')""", '-ProbeFile', """$probeFile""")
$p = Start-Process -FilePath (Get-Process -Id $PID).Path -ArgumentList $arguments -WindowStyle Hidden -PassThru
$file = Join-Path $env:LOCALAPPDATA 'Hopover\server.json'
$deadline = (Get-Date).AddSeconds(60)
while ((Get-Date) -lt $deadline) {
    $s = Read-JsonFile $file
    if ($s -and $s.pid -eq $p.Id) {
        ConvertTo-Json -Compress -InputObject ([ordered]@{ url = "http://localhost:$($s.port)/#token=$($s.token)"; pid = $p.Id; runOnce = $runOnce
                places = @("${usb}:\", (Join-Path $Dir 'out\Hopover Backups'), "${here}:\"); restored = (Join-Path $env:LOCALAPPDATA 'FixtureApp\settings.txt') })
        exit 0
    }
    if ($p.HasExited) { throw "Hopover.ps1 exited with $($p.ExitCode) before serving." }
    Start-Sleep -Milliseconds 200
}
Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
throw 'Hopover.ps1 did not start serving within a minute.'
