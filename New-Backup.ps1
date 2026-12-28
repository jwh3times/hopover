<#
    New-Backup.ps1
    Makes a Backup of this PC: one file, <name>.hopover.7z, that holds everything a restore needs
    (docs/adr/0002-one-encrypted-backup-file.md). It runs the capture scripts (app catalog,
    settings export, extras and drivers) into a staging folder, writes hopover.json, and packs the
    lot, AES-256 encrypted with its file names hidden, using the pinned 7-Zip (lib\7zip.json,
    downloaded and hash-checked on first use).

    Before it stages anything it checks there's room: about the size of what the Backup will hold,
    measured first (or a scan's, -ScanDir), a tenth more and at least 1 GB more, where it stages
    and where it saves, both together on one drive. Short of room, it stops and says how much each
    drive needs. On a FAT32 drive it saves the Backup in 4000 MB pieces, since no file there can
    pass 4 GB. Beside the Backup it leaves a Hopover folder, the tool with its 7-Zip, and START
    HERE.txt, which says how to put the Backup back, so a fresh PC can open it with no network.

    Saving the drivers needs administrator rights. Windows asks for them once, as the Back up
    starts, and the drivers are saved in a window of their own (Invoke-AdminSteps.ps1); everything
    else runs as you. Say No, and the Backup is made without the drivers. From PowerShell opened
    as administrator nothing is asked.

        powershell -ExecutionPolicy Bypass -File .\New-Backup.ps1 -Destination E:\
        powershell -ExecutionPolicy Bypass -File .\New-Backup.ps1 -Destination E:\ -Name "Laptop before reinstall"

    It asks for the password twice. To pass it from another program, pipe it in:
        <program that prints the password> | powershell -File .\New-Backup.ps1 -Destination E:\

    A forgotten password can't be recovered. -NoEncryption makes an unprotected Backup instead.

    An encrypted Backup includes your passwords and keys: the values of secret environment
    variables, the tokens the settings export redacts from settings files (.npmrc and the like),
    gitignored .env files and your .ssh folder, so the restore puts them back. They sit in a part of
    their own (secrets\, and the extras dev-local-files and app-ssh). An unprotected Backup never
    holds them, and -NoPasswordsAndKeys leaves them out of an encrypted one. Sign-in sessions,
    credential stores and browser cookies are never in a Backup.

    Options:
        -Destination    folder to save the Backup in (default: the migrationRoot option)
        -Name           the Backup's name (default: "<PC name> <yyyy-mm-dd>"); .hopover.7z is added
        -NoEncryption   make a Backup anyone can open, without passwords and keys
        -NoPasswordsAndKeys  leave passwords and keys out of an encrypted Backup
        -Steps a,b      capture only these: catalog, settings, extras, drivers (default: all)
        -SplitMB n      write the Backup in pieces of n MB (.001, .002, ...); on FAT32, 4000 MB unless given
        -CopyTo         also save a copy in this folder, tested there with the password
                        before the Back up reports success
        -StagingDir     where to build it first (default: %TEMP%); a folder is made inside and removed after
        -ScanDir        a scan's folder (Measure-Backup.ps1 -Destination): the room check reads its sizes
                        instead of measuring; Hopover's page passes its latest scan
        -EventLog       also append progress events to this file, one JSON object per line (lib\Jobs.ps1);
                        Hopover's page runs it this way
        -AdminHelper    for tests: a script run in place of the administrator helper, without asking
                        for administrator rights (same parameters as Invoke-AdminSteps.ps1)
        -DamageCopy     for tests: cut the copy's last byte before its test, as a failing drive might

    A save folder that isn't there is made, when the folder it would go in is.

    Defaults come from the Options; parameters override them. Your data folder is only read.
#>

[CmdletBinding(PositionalBinding = $false)]
param(
    [string]$Destination,
    [string]$Name,
    [switch]$NoEncryption,
    [switch]$NoPasswordsAndKeys,
    [string[]]$Steps = @('all'),
    [int]$SplitMB = 0,
    [string]$StagingDir,
    [string]$ScanDir,
    # Data folder (default: $env:HOPOVER_DATA, else .\data).
    [string]$DataDir,
    [string]$EventLog,
    [string]$AdminHelper,
    [string]$CopyTo,
    [switch]$DamageCopy
)

$ErrorActionPreference = 'Stop'
$scriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
. (Join-Path $scriptDir 'lib\Common.ps1')
. (Join-Path $scriptDir 'lib\Backup.ps1')
. (Join-Path $scriptDir 'lib\Jobs.ps1')
. (Join-Path $scriptDir 'lib\Plan.ps1')

# Progress events for the page, when it asked for them. Every message is a code the page's string
# table words, with the details that fill it in.
function Send-Event { if ($EventLog) { Add-JobEvent -Path $EventLog @args } }
trap {
    Send-Event -Type 'job-finished' -Ok $false -Code 'backup-failed' -Details @{ reason = $_.Exception.Message }
    break
}
$DataDir = Resolve-DataDir $DataDir
$Config  = Get-Options $DataDir

$known = @('catalog', 'settings', 'extras', 'drivers')
$Steps = @(Split-List $Steps | ForEach-Object { $_.ToLower() })
if ($Steps -contains 'all') { $Steps = $known }
$unknown = @($Steps | Where-Object { $known -notcontains $_ })
if ($unknown.Count) { throw "Unknown step(s): $($unknown -join ', '). Choose from: $($known -join ', ')." }
# Drivers the plan turns off aren't saved, since no restore would put them back; Backup-Extras.ps1
# leaves out what the plan turns off in the same way.
if ($Steps -contains 'drivers' -and (Test-PlanLeavesOut (Read-PlanFile $DataDir) 'drivers')) {
    Write-Host 'The plan (restore-plan.json) turns the drivers off, so this Backup leaves them out.' -ForegroundColor Cyan
    $Steps = @($Steps | Where-Object { $_ -ne 'drivers' })
}

if (-not $Destination) { $Destination = Expand-ConfigPath $Config.migrationRoot }
if (-not $Destination) { throw "Say where to save the Backup: -Destination <folder> (or set migrationRoot in $($Config['_file']))." }
$Destination = [IO.Path]::GetFullPath($Destination)
$drive = [IO.Path]::GetPathRoot($Destination)
if (-not (Test-Path -LiteralPath $drive)) { throw "$drive isn't connected." }
if (-not $Name) { $Name = "$env:COMPUTERNAME $(Get-Date -Format 'yyyy-MM-dd')" }
if ($Name.IndexOfAny([IO.Path]::GetInvalidFileNameChars()) -ge 0) { throw "A Backup's name can't contain any of: \ / : * ? "" < > |" }
# A save folder that isn't there is made, once the folder it would go in is.
function Assert-SaveFolder([string]$Folder) {
    if (Test-Path -LiteralPath $Folder -PathType Container) { return }
    $parent = Split-Path -Parent $Folder
    if (-not ($parent -and (Test-Path -LiteralPath $parent -PathType Container))) { throw "$Folder isn't there, and neither is the folder it would go in. Nothing was backed up." }
}
Assert-SaveFolder $Destination
if (Test-BackupNameTaken $Destination $Name) { throw "There is already a Backup called ""$Name"" in $Destination. Choose another -Name." }
# The second copy's folder: a folder of its own, on a drive that's there.
if ($CopyTo) {
    $CopyTo = [IO.Path]::GetFullPath($CopyTo)
    if ($CopyTo.TrimEnd('\') -eq $Destination.TrimEnd('\')) { throw "The copy needs a folder of its own, not the Backup's: $CopyTo. Nothing was backed up." }
    $copyDrive = [IO.Path]::GetPathRoot($CopyTo)
    if (-not (Test-Path -LiteralPath $copyDrive)) { throw "$copyDrive isn't connected." }
    Assert-SaveFolder $CopyTo
    if (Test-BackupNameTaken $CopyTo $Name) { throw "There is already a Backup called ""$Name"" in $CopyTo. Choose another -Name." }
}
$base = if ($StagingDir) { $StagingDir } else { $env:TEMP }

# Room for it, before anything is staged: what the plan keeps of the extras, from a scan or
# measured now (listed, not archived), and the drivers.
$manifest = $null
if ($Steps -contains 'extras') {
    if ($ScanDir) {
        $manifest = Read-JsonFile (Join-Path $ScanDir 'extras\manifest.json')
    } else {
        Write-Host 'Measuring what this Backup will hold...' -ForegroundColor Cyan
        $measure = Join-Path $base "hopover-measure-$(Get-Date -Format 'yyyyMMdd-HHmmss')-$PID"
        $measureArgs = @{ DataDir = $DataDir; Destination = $measure; ListOnly = $true }
        if ($NoEncryption -or $NoPasswordsAndKeys) { $measureArgs.NoPasswordsAndKeys = $true } else { $measureArgs.Include = $SecretOptional }
        try {
            & (Join-Path $scriptDir 'Backup-Extras.ps1') @measureArgs *> $null
            $manifest = Read-JsonFile (Join-Path $measure 'manifest.json')
        } finally { Remove-Item -LiteralPath $measure -Recurse -Force -ErrorAction SilentlyContinue }
    }
}
$driverBytes = if ($Steps -contains 'drivers') { Get-DriverStoreBytes } else { 0 }
$estimate = Get-BackupEstimate -Manifest $manifest -Plan (Read-PlanFile $DataDir) -Steps $Steps -DriverBytes $driverBytes
# Where the Backup is saved: the save folder, and the copy's when there is one. The room check and
# the pieces both read this one list.
$savePlaces = @(@($Destination, $CopyTo) | Where-Object { $_ })
$short = @(Test-BackupRoom -Bytes $estimate -Places (@($base) + $savePlaces))
if ($short.Count) {
    $gb = { param($b) '{0:N1} GB' -f ($b / 1GB) }
    Write-Host "There isn't room for this Backup (about $(& $gb $estimate) before compression). Nothing was backed up." -ForegroundColor Red
    foreach ($d in $short) { Write-Host "  $($d.Drive) needs $(& $gb $d.Needed) free, and has $(& $gb $d.Free)." -ForegroundColor Red }
    Write-Host 'Free some space, save the Backup on another drive (-Destination), or stage it elsewhere (-StagingDir).'
    $drives = @($short | ForEach-Object { [ordered]@{ drive = $_.Drive; needed = $_.Needed; free = $_.Free } })
    Send-Event -Type 'job-finished' -Ok $false -Code 'no-room' -Details @{ bytes = $estimate; drives = $drives }
    exit 1
}

# The password: from standard input when something pipes it in, else typed twice.
$password = $null
if ($NoEncryption) {
    Write-Host 'This Backup will not be protected: anyone who gets the file can read everything in it.' -ForegroundColor Yellow
} else {
    if ([Console]::IsInputRedirected) {
        $password = ConvertFrom-PipedPassword ([Console]::In.ReadLine())
    } else {
        Write-Host 'Choose a password for the Backup. It cannot be recovered if you forget it, so keep it in your password manager.' -ForegroundColor Cyan
        $password = Read-Host 'Password' -AsSecureString
        $again = Read-Host 'Type it again' -AsSecureString
        if ((ConvertFrom-BackupPassword $password) -cne (ConvertFrom-BackupPassword $again)) { throw 'The two passwords are different. Nothing was backed up.' }
    }
    $plain = ConvertFrom-BackupPassword $password
    if (-not $plain -or $plain.Length -lt 8) { throw 'The password needs at least 8 characters. Nothing was backed up.' }
}

$sevenZip = Get-SevenZip

# On FAT32 no file can pass 4 GB: the Backup goes in pieces, when either place is FAT32.
$fileSystems = @($savePlaces | ForEach-Object { Get-FileSystem ([IO.Path]::GetPathRoot($_)) })
$splitBytes = Get-AutoSplitBytes -FileSystem $fileSystems -SplitMB $SplitMB
if ($splitBytes -and -not $SplitMB) { Write-Host "A place it's saved is FAT32, so the Backup is saved in pieces of $($splitBytes / 1MB) MB (.001, .002, ...)." -ForegroundColor Cyan }
New-Item -ItemType Directory -Path $Destination -Force | Out-Null
$staging = Join-Path $base "hopover-backup-$(Get-Date -Format 'yyyyMMdd-HHmmss')-$PID"
$stagingData = Join-Path $staging 'data'
New-Item -ItemType Directory -Path $stagingData -Force | Out-Null
$problems = New-Object System.Collections.Generic.List[string]
$captured = @()
try {
    # The staging data folder carries the Options it was made with: the scripts below read them
    # from here, and so does a restore from this Backup.
    $opts = [ordered]@{}
    foreach ($k in @($Config.Keys)) { if (-not $k.StartsWith('_')) { $opts[$k] = $Config[$k] } }
    [IO.File]::WriteAllText((Join-Path $stagingData 'config.json'), (ConvertTo-Json -InputObject $opts -Depth 6), $Utf8)
    foreach ($f in 'restore-plan.json', 'NOTES.md') {
        $src = Join-Path $DataDir $f
        if (Test-Path -LiteralPath $src -PathType Leaf) { Copy-Item -LiteralPath $src -Destination $stagingData }
    }

    # Passwords and keys go only into an encrypted Backup that includes them: the settings export
    # saves them in the staging tree's secrets\ part, beside data\, and the extras add app-ssh.
    # Otherwise they aren't captured at all, and New-Backup leaves out anything that slipped in.
    $withSecrets = -not ($NoEncryption -or $NoPasswordsAndKeys)
    $settingsArgs = @{ DataDir = $stagingData }
    $extrasArgs = @{ DataDir = $stagingData; Destination = (Join-Path $staging 'extras') }
    if ($withSecrets) { $settingsArgs.SecretsDir = Join-Path $staging 'secrets'; $extrasArgs.Include = $SecretOptional }
    else { $extrasArgs.NoPasswordsAndKeys = $true }
    $runs = [ordered]@{
        catalog  = { & (Join-Path $scriptDir 'Catalog-InstalledApps.ps1') -DataDir $stagingData }
        settings = { & (Join-Path $scriptDir 'Export-Settings.ps1') @settingsArgs }
        extras   = { & (Join-Path $scriptDir 'Backup-Extras.ps1') @extrasArgs }
        drivers  = { & (Join-Path $scriptDir 'Save-Drivers.ps1') -DataDir $stagingData -Destination (Join-Path $staging 'drivers') }
    }
    # Each capture step, and packing, is an equal share of the progress.
    $total = @($known | Where-Object { $Steps -contains $_ }).Count + 1
    $done = 0

    # The steps that need administrator rights go first, in one helper: Windows asks for the
    # rights as the Back up starts, while you're there, and only once. In a PowerShell that has
    # them already, they run here with the rest.
    $needAdmin = @($JobAdminSteps['backup'] | Where-Object { $Steps -contains $_ })
    $viaHelper = $needAdmin.Count -and ($AdminHelper -or -not (Test-IsAdmin))
    if ($viaHelper) {
        Write-Host ''
        Write-Host "== Backup: $($needAdmin -join ', '), in a window with administrator rights (Windows asks for them)" -ForegroundColor Cyan
        $helper = Invoke-AdminHelper -Steps $needAdmin -DataDir $stagingData -StagingDir $staging -EventLog $EventLog -AdminHelper $AdminHelper
        if ($helper.Ran) {
            # A step counts once it left its folder, as one that ran here does whatever its exit.
            $captured += $helper.Done
            $missed = @($needAdmin | Where-Object { $helper.Done -notcontains $_ })
            if ($missed.Count) {
                $problems.Add("The administrator helper stopped before it saved: $($missed -join ', '), so this Backup leaves them out. The details are in $($helper.Log).")
                Send-Event -Type 'message' -Code 'admin-failed' -Details @{ steps = $missed; log = $helper.Log }
            } elseif ($helper.ExitCode) {
                $problems.Add("The $($needAdmin -join ', ') step reported a problem (exit $($helper.ExitCode)); the details are in $($helper.Log).")
            }
        } else {
            $why = if ($helper.Reason) { "Hopover couldn't get administrator rights ($($helper.Reason))" } else { 'Administrator rights weren''t given' }
            $problems.Add("$why, so this Backup leaves out: $($needAdmin -join ', ').")
            $details = @{ steps = $needAdmin }
            if ($helper.Reason) { $details.reason = $helper.Reason }
            Send-Event -Type 'message' -Code 'admin-skipped' -Details $details
        }
        $done += $needAdmin.Count
        Send-Event -Type 'percent' -Percent ([int](100 * $done / $total))
    }

    foreach ($step in $known) {
        if ($Steps -notcontains $step -or ($viaHelper -and $needAdmin -contains $step)) { continue }
        Write-Host ''
        Write-Host "== Backup: $step" -ForegroundColor Cyan
        Send-Event -Type 'step-started' -Step $step
        $global:LASTEXITCODE = 0
        try { & $runs[$step] | Out-Host } catch { throw "The $step step failed, so no Backup was made: $($_.Exception.Message)" }
        $exit = $LASTEXITCODE
        if ($exit) {
            $problems.Add("The $step step reported a problem (exit $exit); see its output above.")
            Send-Event -Type 'message' -Step $step -Code 'step-problem' -Details @{ exitCode = $exit }
        }
        $captured += $step
        $done++
        Send-Event -Type 'step-finished' -Step $step -Ok (-not $exit)
        Send-Event -Type 'percent' -Percent ([int](100 * $done / $total))
    }

    # Save-Drivers.ps1 copies its device list into the data folder only when settings\windows is
    # there already, and the helper's drivers run before the settings step makes it. The restore
    # plan's Drivers view reads that copy, so a Backup carries it however its drivers were saved.
    $driverList = Join-Path $staging 'drivers\README.md'
    $listCopy = Join-Path $stagingData 'settings\windows\drivers.md'
    if ((Test-Path -LiteralPath $driverList -PathType Leaf) -and -not (Test-Path -LiteralPath $listCopy)) {
        New-Item -ItemType Directory -Path (Split-Path -Parent $listCopy) -Force | Out-Null
        Copy-Item -LiteralPath $driverList -Destination $listCopy
    }

    Write-Host ''
    Write-Host "== Backup: packing $Name$BackupSuffix" -ForegroundColor Cyan
    Send-Event -Type 'step-started' -Step 'pack'
    # In the steps' own order, whichever ran first.
    $captured = @($known | Where-Object { $captured -contains $_ })
    $made = New-Backup -Source $staging -Destination $Destination -Name $Name -Password $password -NoEncryption:$NoEncryption `
        -NoPasswordsAndKeys:$NoPasswordsAndKeys -SplitBytes $splitBytes -Captured $captured -SevenZip $sevenZip
    Send-Event -Type 'step-finished' -Step 'pack' -Ok $true -Details @{ path = $made.Path; copyTo = $CopyTo }
} finally {
    # The staging folder is an unencrypted copy of everything: it must not stay behind unnoticed.
    Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $staging) {
        Write-Host "Couldn't remove the staging folder $staging. It holds an unencrypted copy of the Backup: delete it yourself." -ForegroundColor Red
        Send-Event -Type 'message' -Code 'staging-not-removed' -Details @{ path = $staging }
    }
}

# The tool and START HERE.txt beside a copy of the Backup, so a fresh PC can open it with no
# network. The Backup is made by now: what goes wrong here is a problem, not a failed Backup.
function Save-ToolBeside([string]$Folder) {
    $toolThere = $false
    try {
        $tool = Copy-ToolFolder -Destination $Folder -ToolRoot $scriptDir -SevenZip $sevenZip -DataDir $DataDir
        $toolThere = $tool.Written
        if (-not $tool.Written) {
            $problems.Add("There is a Hopover folder in $Folder that isn't Hopover's, so the tool wasn't saved beside the Backup; START HERE.txt says where to download it.")
            Send-Event -Type 'message' -Code 'tool-folder-taken' -Details @{ path = $tool.Path }
        }
    } catch {
        $problems.Add("Couldn't save the Hopover folder beside the Backup: $($_.Exception.Message)")
        Send-Event -Type 'message' -Code 'tool-folder-failed' -Details @{ path = (Join-Path $Folder 'Hopover'); reason = $_.Exception.Message }
    }
    try { Write-StartHere -Destination $Folder -ToolThere $toolThere }
    catch {
        $problems.Add("Couldn't write START HERE.txt beside the Backup: $($_.Exception.Message)")
        Send-Event -Type 'message' -Code 'start-here-failed' -Details @{ path = (Join-Path $Folder 'START HERE.txt'); reason = $_.Exception.Message }
    }
}
Save-ToolBeside $Destination

# The second copy: copied, then tested where it landed with the password, before the job says it
# finished. One that fails is removed, and the job ends failed, though the Backup itself is made.
$copies = @($made.Path)
$copyFailed = $null
if ($CopyTo) {
    Write-Host ''
    Write-Host "== Backup: copying it to $CopyTo and testing the copy" -ForegroundColor Cyan
    Send-Event -Type 'step-started' -Step 'copy'
    $copied = Copy-BackupTo -Files @($made.Files) -Destination $CopyTo -Password $(if ($made.Encrypted) { $password }) -SevenZip $sevenZip -Damage:$DamageCopy -OnCreated {
        param($Leaf, $MadeFolder)
        Send-Event -Type 'copy-created' -Details @{ name = $Leaf; madeFolder = $MadeFolder }
    }
    Send-Event -Type 'step-finished' -Step 'copy' -Ok ([bool]$copied.Ok)
    if ($copied.Ok) {
        Save-ToolBeside $CopyTo
        $copies += $copied.Path
    } else {
        $copyFailed = $copied
    }
}

$size = (@($made.Files) | ForEach-Object { (Get-Item -LiteralPath $_).Length } | Measure-Object -Sum).Sum
Write-Host ''
Write-Host "Backup made: $($made.Path) ($([math]::Round($size / 1MB, 1)) MB$(if (@($made.Files).Count -gt 1) { " in $(@($made.Files).Count) pieces" }))" -ForegroundColor Green
if ($copies.Count -gt 1) { Write-Host "A copy, tested with the password: $($copies[1])" -ForegroundColor Green }
if ($made.Encrypted) { Write-Host 'It is encrypted. Without its password nobody can open it, including you.' }
if ($NoEncryption -and @($made.LeftOut).Count) {
    Write-Host "  [!] Left out because the Backup isn't encrypted (they hold passwords and keys): $(@($made.LeftOut) -join ', ')." -ForegroundColor Yellow
    Send-Event -Type 'message' -Code 'left-out-secrets' -Details @{ items = @($made.LeftOut) }
} elseif ($NoPasswordsAndKeys -and -not $NoEncryption) {
    Write-Host '  Passwords and keys were left out, as asked: set them up by hand on the new PC.' -ForegroundColor Cyan
}
foreach ($p in $problems) { Write-Host "  [!] $p" -ForegroundColor Yellow }
if ($Steps.Count -lt $known.Count) {
    Write-Host "  [!] This Backup holds only: $($captured -join ', ')." -ForegroundColor Yellow
    Send-Event -Type 'message' -Code 'only-some-steps' -Details @{ captured = @($captured) }
}
foreach ($f in @($made.Files)) { Send-Event -Type 'item' -Code 'backup-file' -Details @{ path = $f; bytes = (Get-Item -LiteralPath $f).Length } }
Send-Event -Type 'percent' -Percent 100
if ($copyFailed) {
    Write-Host "  [!] The copy at $CopyTo failed, so it was removed: $($copyFailed.Reason)" -ForegroundColor Red
    Write-Host "      The Backup itself is saved at $($made.Path). Copy it there yourself, or back up again." -ForegroundColor Red
    Send-Event -Type 'job-finished' -Ok $false -Code 'copy-failed' -Details @{ path = $made.Path; copy = $copyFailed.Path; reason = $copyFailed.Reason }
    exit 1
}
Send-Event -Type 'job-finished' -Ok $true -Code 'backup-made' -Details @{ path = $made.Path; bytes = $size; pieces = @($made.Files).Count; encrypted = [bool]$made.Encrypted; copies = @($copies) }
