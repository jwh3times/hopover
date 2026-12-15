<#
    Measure-Backup.ps1
    Looks through this PC for what a Back up would hold, and archives nothing: the scan Hopover's
    page runs when Back up opens, so it can show the groups found here and list every item, with
    its size, in Customize (lib\Plan.ps1). It runs the app catalog and the settings export into
    <Destination>\data, as New-Backup.ps1 does into its staging folder, and lists the extras
    (Backup-Extras.ps1 -ListOnly) in <Destination>\extras. The drivers are saved only by a Back up.

        powershell -ExecutionPolicy Bypass -File .\Measure-Backup.ps1 -Destination "$env:TEMP\scan"

    Options:
        -Destination    the folder to write the scan to (made if missing)
        -Steps a,b      look only at these: catalog, settings, extras (default: all)
        -DataDir        the data folder whose Options apply (default: $env:HOPOVER_DATA, else
                        .\data); it is only read. The scan lists what the plan turns off too.
        -EventLog       also append progress events to this file, one JSON object per line
                        (lib\Jobs.ps1); Hopover's page runs it this way

    The scan holds the settings export, redacted as in a Back up, unencrypted: Hopover keeps only
    the latest one, in its own folder under %LOCALAPPDATA%\Hopover\jobs.
#>

[CmdletBinding(PositionalBinding = $false)]
param(
    [Parameter(Mandatory)][string]$Destination,
    [string[]]$Steps = @('all'),
    [string]$DataDir,
    [string]$EventLog
)

$ErrorActionPreference = 'Stop'
$scriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
. (Join-Path $scriptDir 'lib\Common.ps1')
. (Join-Path $scriptDir 'lib\Jobs.ps1')
. (Join-Path $scriptDir 'lib\Backup.ps1')

function Send-Event { if ($EventLog) { Add-JobEvent -Path $EventLog @args } }
trap {
    Send-Event -Type 'job-finished' -Ok $false -Code 'scan-failed' -Details @{ reason = $_.Exception.Message }
    break
}
$DataDir = Resolve-DataDir $DataDir
$Config  = Get-Options $DataDir

$known = @('catalog', 'settings', 'extras')
$Steps = @(Split-List $Steps | ForEach-Object { $_.ToLower() })
if ($Steps -contains 'all') { $Steps = $known }
$unknown = @($Steps | Where-Object { $known -notcontains $_ })
if ($unknown.Count) { throw "Unknown step(s): $($unknown -join ', '). Choose from: $($known -join ', ')." }

$scanData = Join-Path $Destination 'data'
New-Item -ItemType Directory -Path $scanData -Force | Out-Null
# The steps read the Options from the scan's data folder, as a Back up's read them from its own.
$opts = [ordered]@{}
foreach ($k in @($Config.Keys)) { if (-not $k.StartsWith('_')) { $opts[$k] = $Config[$k] } }
[IO.File]::WriteAllText((Join-Path $scanData 'config.json'), (ConvertTo-Json -InputObject $opts -Depth 6), $Utf8)

$runs = [ordered]@{
    catalog  = { & (Join-Path $scriptDir 'Catalog-InstalledApps.ps1') -DataDir $scanData }
    settings = { & (Join-Path $scriptDir 'Export-Settings.ps1') -DataDir $scanData }
    # A Back up from the page is encrypted and includes passwords and keys unless unticked, so the
    # scan lists their items too (it archives nothing).
    extras   = { & (Join-Path $scriptDir 'Backup-Extras.ps1') -DataDir $scanData -Destination (Join-Path $Destination 'extras') -ListOnly -Include $SecretOptional }
}
$todo = @($known | Where-Object { $Steps -contains $_ })
$done = 0
foreach ($step in $todo) {
    Write-Host ''
    Write-Host "== Looking at: $step" -ForegroundColor Cyan
    Send-Event -Type 'step-started' -Step $step
    $global:LASTEXITCODE = 0
    & $runs[$step] | Out-Host
    $exit = $LASTEXITCODE
    if ($exit) { Send-Event -Type 'message' -Step $step -Code 'scan-step-problem' -Details @{ exitCode = $exit } }
    $done++
    Send-Event -Type 'step-finished' -Step $step -Ok (-not $exit)
    Send-Event -Type 'percent' -Percent ([int](100 * $done / $todo.Count))
}
Write-Host ''
Write-Host "Scan written to $Destination" -ForegroundColor Green
Send-Event -Type 'job-finished' -Ok $true -Code 'scan-made' -Details @{ path = $Destination }
