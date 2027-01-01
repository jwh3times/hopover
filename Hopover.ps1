<#
    Hopover.ps1
    Hopover's home page: Back up, Check I'm ready and Restore, in your browser
    (docs/adr/0003-powershell-and-a-browser-page.md). Hopover.cmd starts it; double-click that.

        powershell -ExecutionPolicy Bypass -File .\Hopover.ps1
        powershell -ExecutionPolicy Bypass -File .\Hopover.ps1 -Port 8800 -NoBrowser

    A Back up runs as a job in a child process. Closing the browser tab doesn't stop it, and
    opening Hopover again reconnects to it; closing this window, or a confirmed Stop on the page,
    ends it. While it runs, starting Hopover again just opens the page again.

    Opening Back up first scans this PC (Measure-Backup.ps1, a job of its own) for the groups and
    items a Back up would hold, with their sizes. The page shows the groups it found, and
    Customize lists every item; what you turn off goes in the plan (restore-plan.json in the data
    folder), which the Back up honours and carries for the restore (lib\Plan.ps1).

    Check I'm ready runs the Ready check on the Backup you pick, with its password typed again,
    as a job of its own (Test-WipeReady.ps1). The page shows each rule's result, the drives the
    reinstall will wipe (marking one saves it to the Options and judges the check again at once),
    and the "confirm yourself" items as tick boxes it remembers (lib\Ready.ps1).

    Restore lists the Backups it finds on this PC's drives and in your folders (or one you choose
    with Choose file...), and restores the one you pick with its password, as a job of its own
    (Restore-Backup.ps1): one administrator prompt, the administrator steps, your steps, then the
    app data that needs administrator rights. What's left for you to do is a to-do list the page
    shows every time Hopover opens, until each item is ticked (lib\Todo.ps1). An item that waits
    on an app being opened once has "I've opened it, finish it", which runs just its step again.

    When a step of a Restore needs Windows to restart, the Restore stops after it and waits: the
    page says so, with Restart now. A RunOnce entry starts Hopover again as you sign in (with
    -Resume), and it carries on from the next step by itself.

    The page is served on http://localhost only, and every request has to carry a token that
    changes each run, so other sites in the browser can't use it. Hopover makes no network request
    of its own except downloading 7-Zip (and, when restoring, apps).

    Options:
        -Port n          first port to try (default 8765; the next ten are tried after it)
        -NoBrowser       don't open the page
        -Resume          carry on a Restore that waited for Windows to restart (the RunOnce entry
                         a Restore adds starts Hopover this way as you sign in)
        -BackupScript    for tests: the script a Back up runs instead of New-Backup.ps1
                         (same parameters, the password on standard input)
        -AdminHelper     for tests: the script a job runs instead of the administrator helper,
                         Invoke-AdminSteps.ps1, without asking for administrator rights
        -PickerScript    for tests: a stand-in for the native file and folder dialogs
        -ScanScript      for tests: the script a scan runs instead of Measure-Backup.ps1
                         (same parameters)
        -SearchFolder    for tests: look for Backups in this folder (two folders deep) instead
                         of this PC's drives and your folders
        -ProbeFile       for tests: the Ready check and the suggested places to save read this
                         system probe fixture (JSON, the shape lib\Probe.ps1 documents) instead
                         of this PC
        -RestartAfter    for tests: a Restore acts as though this step needed Windows to restart
        -RunOnceKey      for tests: the registry key for the RunOnce entry, in place of
                         HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce
        -RestartScript   for tests: the script Restart now runs instead of restarting Windows

    The page and a job run as you, so what they write belongs to you. A job's steps that need
    administrator rights run in one helper, and Windows asks for the rights once, as the job starts.

    Works in Windows PowerShell 5.1 (a fresh install) and PowerShell 7.
#>

[CmdletBinding(PositionalBinding = $false)]
param(
    [int]$Port = 8765,
    [switch]$NoBrowser,
    [string]$BackupScript,
    [string]$AdminHelper,
    [string]$ScanScript,
    [string]$PickerScript,
    [string]$SearchFolder,
    [string]$ProbeFile,
    [switch]$Resume,
    [string]$RestartAfter,
    [string]$RunOnceKey,
    [string]$RestartScript
)

$ErrorActionPreference = 'Stop'
$scriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$scriptDir = $scriptDir.TrimEnd('\')
. (Join-Path $scriptDir 'lib\Common.ps1')
. (Join-Path $scriptDir 'lib\Backup.ps1')
. (Join-Path $scriptDir 'lib\Server.ps1')
. (Join-Path $scriptDir 'lib\Jobs.ps1')
. (Join-Path $scriptDir 'lib\Plan.ps1')
. (Join-Path $scriptDir 'lib\Todo.ps1')
. (Join-Path $scriptDir 'lib\Ready.ps1')
. (Join-Path $scriptDir 'lib\Probe.ps1')
if (-not $BackupScript) { $BackupScript = Join-Path $scriptDir 'New-Backup.ps1' }
$RestoreScript = Join-Path $scriptDir 'Restore-Backup.ps1'
$ReadyScript = Join-Path $scriptDir 'Test-WipeReady.ps1'
if (-not $RunOnceKey) { $RunOnceKey = $DefaultRunOnceKey }
if (-not $ScanScript) { $ScanScript = Join-Path $scriptDir 'Measure-Backup.ps1' }
if (-not $PickerScript) { $PickerScript = Join-Path $scriptDir 'lib\Picker.ps1' }
$PagePath   = Join-Path $scriptDir 'ui\index.html'
$HopoverDir = Get-HopoverHome
$ServerFile = Join-Path $HopoverDir 'server.json'
if (-not (Test-Path -LiteralPath $PagePath)) { throw "Missing $PagePath." }

# ---------------------------------------------------------------------------
# One Hopover per user. A second start opens that one's page and never touches its jobs.
# ---------------------------------------------------------------------------
$mutexKey = [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($Utf8.GetBytes($HopoverDir.ToLowerInvariant()))).Replace('-', '')
$script:Mutex = New-Object System.Threading.Mutex($false, "Local\Hopover-$($mutexKey.Substring(0, 32))")
$owned = $false
try { $owned = $script:Mutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $owned = $true }
if (-not $owned) {
    # It may be starting this moment: give it a few seconds to say where it is.
    $running = $null
    $deadline = (Get-Date).AddSeconds(10)
    while (-not $running -and (Get-Date) -lt $deadline) {
        try { $running = Read-JsonFile $ServerFile } catch { }
        if (-not ($running -and $running.url -and $running.token)) { $running = $null; Start-Sleep -Milliseconds 250 }
    }
    if ($running) {
        Write-Host "Hopover is already running: $($running.url)" -ForegroundColor Cyan
        if (-not $NoBrowser) { Start-Process "$($running.url)#token=$($running.token)" }
        exit 0
    }
    Write-Host 'Hopover is already running, but its page address can''t be read. Close its window ("Hopover is running"), then start Hopover again.' -ForegroundColor Red
    exit 1
}
try { $Host.UI.RawUI.WindowTitle = "Hopover is running $([char]0x2014) close this to stop" } catch { }

# ---------------------------------------------------------------------------
# Jobs (lib\Jobs.ps1)
# ---------------------------------------------------------------------------
$script:Running = @{}   # job id -> the process and job object of a job this server started

# A job's summary, once any end it didn't say is recorded: a job of this server whose process
# exited without a job-finished event, or a job of an earlier run, whose processes ended with it.
function Sync-Job([string]$Dir) {
    $job = Read-Job $Dir
    if (-not $job) { return $null }
    $events = Get-JobEventsPath $Dir
    $mine = $script:Running[$job.id]
    if ($mine -and $mine.Process.HasExited) {
        [void](Close-EndedJob $Dir 'job-ended' @{ exitCode = $mine.Process.ExitCode })
        Remove-JobStaging $Dir
        Close-JobProcess $mine
        $script:Running.Remove($job.id)
    } elseif (-not $mine) {
        [void](Close-EndedJob $Dir 'job-interrupted')
    }
    $status = Get-JobStatusFromEvents (Read-JobEvents $events).Events
    $summary = [ordered]@{ id = $job.id; kind = $job.kind; status = $status; started = $job.started; name = $job.name; destination = $job.destination }
    if ($job.kind -in $CopyJobKinds) { $summary.backup = $job.backup }
    if ($job.kind -eq 'ready') { $summary.copies = @($job.copies) }
    $summary
}

function Get-ActiveJob {
    foreach ($dir in Get-JobDirs) {
        $s = Sync-Job $dir
        if ($s -and $s.status -eq 'running') { return $s }
    }
    return $null
}

# The last Back up or Restore, which the home page reports on: a scan is only a step towards a Back
# up, and a Ready check shows its result on its own view.
function Get-LastJob {
    $dir = @(Get-JobDirs | Where-Object { (Read-Job $_).kind -notin 'scan', 'ready', 'open' }) | Select-Object -First 1
    if ($dir) { return Sync-Job $dir }
    return $null
}

# The latest scan's folder and summary, whatever its state, or $null when this user has none.
function Get-LastScanDir { @(Get-JobDirs | Where-Object { (Read-Job $_).kind -eq 'scan' }) | Select-Object -First 1 }

# What Customize plans: the latest scan that finished, with the user's own plan and Options, or
# $null before one has.
function Get-ScanSource {
    $dir = Get-LastScanDir
    if (-not $dir -or (Sync-Job $dir).status -ne 'finished') { return $null }
    $data = Resolve-DataDir $null
    $options = Get-Options $data
    $scan = Join-Path $dir 'scan'
    return @{ DataDir = (Join-Path $scan 'data'); MigrationRoot = $scan; DevRoot = (Expand-ConfigPath $options.devRoot); PlanPath = (Join-Path $data 'restore-plan.json'); Config = $options }
}

# The Backup Open unpacked last, while its copy is whole and still holds it: { Name; Path; Copy },
# or $null. One is open at a time. An Open the password stopped, or a Restore that stopped or
# failed, leaves the one before it open; a Restore that ran (or waits for a restart) closes it, as
# do I'm done and a Restore of another Backup, which delete its copy.
function Get-OpenBackup {
    foreach ($dir in @(Get-JobDirs | Where-Object { (Read-Job $_).kind -in $CopyJobKinds })) {
        $job = Read-Job $dir
        $status = (Sync-Job $dir).status
        if ($job.kind -eq 'restore') {
            if ($status -in 'running', 'finished', 'restart') { return $null }
            continue
        }
        if ($status -ne 'finished') { continue }
        $path = [string]$job.backup
        $copy = Get-UnpackFolder $path
        $marker = $null
        if (Test-UnpackedCopy $copy) { try { $marker = Read-JsonFile (Join-Path $copy '.hopover-unpacked.json') } catch { } }
        # Two Backups of the same name share a copy's folder: it must hold this one.
        $holds = $marker -and $marker.complete -and [string]::Equals([string]$marker.from, $path, [StringComparison]::OrdinalIgnoreCase)
        if ($holds) { return [pscustomobject]@{ Name = (Get-BackupName $path); Path = $path; Copy = $copy } }
        return $null
    }
    return $null
}

# What Customize plans over the open Backup: its copy, with the copy's own plan and Options, as the
# Restore from it reads them; $null when none is open.
function Get-OpenBackupSource {
    $open = Get-OpenBackup
    if (-not $open) { return $null }
    $data = Join-Path $open.Copy 'data'
    $options = Get-Options $data
    return @{ DataDir = $data; MigrationRoot = $open.Copy; DevRoot = (Expand-ConfigPath $options.devRoot); PlanPath = (Join-Path $data 'restore-plan.json'); Config = $options }
}

# A scan of this PC for Back up's groups and Customize. Only the latest scan is kept: it holds
# the settings export unencrypted (redacted, as in a Back up).
function Start-ScanJob($Ctx) {
    if (Get-ActiveJob) { Send-Error $Ctx 409 'job-running'; return }
    foreach ($old in Get-JobDirs) {
        $s = Join-Path $old 'scan'
        if (Test-Path -LiteralPath $s) { Remove-Item -LiteralPath $s -Recurse -Force -ErrorAction SilentlyContinue }
    }
    $id = New-JobId
    $dir = Join-Path (Get-JobsRoot) $id
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $job = [ordered]@{ id = $id; kind = 'scan'; started = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ'); name = $env:COMPUTERNAME }
    [IO.File]::WriteAllText((Join-Path $dir 'job.json'), (ConvertTo-Json -InputObject $job), $Utf8)
    $events = Get-JobEventsPath $dir
    Add-JobEvent -Path $events -Type 'job-started' -Code 'scan-started'
    try {
        $script:Running[$id] = Start-JobProcess $ScanScript @('-Destination', (Join-Path $dir 'scan'), '-EventLog', $events) $null
    } catch {
        [void](Close-EndedJob $dir 'scan-failed' @{ reason = $_.Exception.Message })
        throw
    }
    Write-Host 'Looking through this PC for what a Back up would hold...' -ForegroundColor Cyan
    Send-Json $Ctx @{ job = (Sync-Job $dir) }
}

# Jobs an earlier run left unfinished ended with it: say so, and clear what they left behind.
function Close-InterruptedJobs { foreach ($dir in Get-JobDirs) { [void](Sync-Job $dir) } }

# A name Windows keeps for a device: a file called that (with any extension) can't be made.
function Test-DeviceName([string]$Name) { $Name.Split('.')[0].Trim() -match '^(con|prn|aux|nul|com[0-9]|lpt[0-9])$' }

# A folder to save a Backup in, as the page gives it: { Path } once it's a whole path that is
# there, or whose own folder is there (New-Backup.ps1 makes it, once it has room), else
# { Error; Details }.
function Resolve-SaveFolder([string]$Given) {
    $path = [Environment]::ExpandEnvironmentVariables($Given.Trim())
    # A whole path: a drive (E:\) or a network share (\\server\share). Anything else would be
    # taken from wherever Hopover happens to run.
    if ($path -notmatch '^([A-Za-z]:[\\/]|\\\\[^\\]+\\[^\\]+)') { return @{ Error = 'destination-not-whole'; Details = @{ path = $path } } }
    try { $path = [IO.Path]::GetFullPath($path) } catch { return @{ Error = 'destination-not-found'; Details = @{ path = $path } } }
    $parent = Split-Path -Parent $path
    if (-not (Test-Path -LiteralPath $path -PathType Container) -and -not ($parent -and (Test-Path -LiteralPath $parent -PathType Container))) {
        return @{ Error = 'destination-not-found'; Details = @{ path = $path } }
    }
    return @{ Path = $path }
}

# A Back up from the page: the same New-Backup.ps1 the command line runs, with a second copy when
# the page asks for one (copyTo).
function Start-BackupJob($Ctx, $Body) {
    if (Get-ActiveJob) { Send-Error $Ctx 409 'job-running'; return }
    $name = ([string]$Body.name).Trim()
    $password = [string]$Body.password
    if (-not $name) { Send-Error $Ctx 400 'name-missing'; return }
    if ($name.IndexOfAny([IO.Path]::GetInvalidFileNameChars()) -ge 0 -or $name.Trim('.') -ne $name -or (Test-DeviceName $name)) { Send-Error $Ctx 400 'name-invalid' @{ name = $name }; return }
    if (-not ([string]$Body.destination).Trim()) { Send-Error $Ctx 400 'destination-missing'; return }
    $place = Resolve-SaveFolder ([string]$Body.destination)
    if ($place.Error) { Send-Error $Ctx 400 $place.Error $place.Details; return }
    $destination = $place.Path
    if (Test-BackupNameTaken $destination $name) { Send-Error $Ctx 400 'backup-exists' @{ name = $name; path = $destination }; return }
    $copyTo = ''
    if (([string]$Body.copyTo).Trim()) {
        $place = Resolve-SaveFolder ([string]$Body.copyTo)
        if ($place.Error) { Send-Error $Ctx 400 $place.Error $place.Details; return }
        $copyTo = $place.Path
        if ($copyTo.TrimEnd('\') -eq $destination.TrimEnd('\')) { Send-Error $Ctx 400 'copy-same-place' @{ path = $copyTo }; return }
        if (Test-BackupNameTaken $copyTo $name) { Send-Error $Ctx 400 'backup-exists' @{ name = $name; path = $copyTo }; return }
    }
    if ($password.Length -lt 8) { Send-Error $Ctx 400 'password-too-short'; return }
    if ($password -cne [string]$Body.passwordAgain) { Send-Error $Ctx 400 'passwords-differ'; return }

    $id = New-JobId
    $dir = Join-Path (Get-JobsRoot) $id
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $job = [ordered]@{ id = $id; kind = 'backup'; started = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ'); name = $name; destination = $destination }
    [IO.File]::WriteAllText((Join-Path $dir 'job.json'), (ConvertTo-Json -InputObject $job), $Utf8)
    $events = Get-JobEventsPath $dir
    Add-JobEvent -Path $events -Type 'job-started' -Code 'backup-started' -Details @{ name = $name; destination = $destination; copyTo = $copyTo }

    $arguments = @('-Destination', $destination, '-Name', $name, '-StagingDir', (Join-Path $dir 'staging'), '-EventLog', $events)
    if ($copyTo) { $arguments += @('-CopyTo', $copyTo) }
    # "Include passwords and keys", ticked unless the page says false.
    if ($Body.PSObject.Properties.Name -contains 'passwordsAndKeys' -and $Body.passwordsAndKeys -is [bool] -and -not $Body.passwordsAndKeys) { $arguments += '-NoPasswordsAndKeys' }
    if ($AdminHelper) { $arguments += @('-AdminHelper', $AdminHelper) }
    # The latest scan's sizes, for the room check; without one, New-Backup.ps1 measures for itself.
    $scanDir = Get-LastScanDir
    if ($scanDir -and (Sync-Job $scanDir).status -eq 'finished') { $arguments += @('-ScanDir', (Join-Path $scanDir 'scan')) }
    # The command line's -Steps, which the tests use to make a quick Backup; the page sends none,
    # so every step runs. A trailing comma keeps an empty list a list: New-Backup.ps1 runs no step.
    if ($Body.PSObject.Properties.Name -contains 'steps') {
        $list = (@($Body.steps) | ForEach-Object { [string]$_ }) -join ','
        $arguments += @('-Steps', "$list,")
    }
    $secure = (New-Object System.Net.NetworkCredential('', $password)).SecurePassword
    try {
        $script:Running[$id] = Start-JobProcess $BackupScript $arguments $secure
    } catch {
        [void](Close-EndedJob $dir 'backup-failed' @{ reason = $_.Exception.Message })
        throw
    }
    Write-Host "Back up started: $name -> $destination" -ForegroundColor Cyan
    Send-Json $Ctx @{ job = (Sync-Job $dir) }
}

# The places the page suggests saving a Backup: from the system probe, or the tests' probe fixture.
function Get-HopoverSavePlaces {
    $probe = if ($ProbeFile) { Read-JsonFile $ProbeFile } else { Get-QuickSaveProbe }
    @(Get-SavePlaces -Probe $probe -Options (Get-Options (Resolve-DataDir $null)))
}

# A Backup as the page lists it.
function ConvertTo-BackupEntry($Found) {
    [ordered]@{ name = $Found.Name; path = $Found.Path; size = [long]$Found.Size; split = [bool]$Found.Split; modified = $Found.Modified.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') }
}

# The Backups Restore offers without the user browsing (lib\Backup.ps1's places), newest first.
function Get-FoundBackups {
    $places = if ($SearchFolder) { @([pscustomobject]@{ Path = $SearchFolder; Depth = 2 }) } else { Get-BackupSearchPlaces $scriptDir }
    @(Find-BackupInPlaces $places | ForEach-Object { ConvertTo-BackupEntry $_ })
}

# A Restore job of the Backup at $Path: its record, its job-started event ($Code, with $Details),
# and Restore-Backup.ps1 started with $Arguments and the password, if any, on its standard input.
# Returns its folder.
function Start-RestoreProcess([string]$Path, [string]$Code, $Details, [string[]]$Arguments, [securestring]$Password, [string]$Kind = 'restore') {
    $id = New-JobId
    $dir = Join-Path (Get-JobsRoot) $id
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $job = [ordered]@{ id = $id; kind = $Kind; started = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ'); name = (Get-BackupName $Path); backup = $Path }
    [IO.File]::WriteAllText((Join-Path $dir 'job.json'), (ConvertTo-Json -InputObject $job), $Utf8)
    $events = Get-JobEventsPath $dir
    Add-JobEvent -Path $events -Type 'job-started' -Code $Code -Details $Details
    $all = @('-Backup', $Path, '-EventLog', $events, '-RunOnceKey', $RunOnceKey) + @($Arguments)
    if ($AdminHelper) { $all += @('-AdminHelper', $AdminHelper) }
    if ($RestartAfter) { $all += @('-RestartAfter', $RestartAfter) }
    try {
        $script:Running[$id] = Start-JobProcess $RestoreScript $all $Password
    } catch {
        [void](Close-EndedJob $dir 'restore-failed' @{ reason = $_.Exception.Message })
        throw
    }
    return $dir
}

# The Backup a Restore or an Open names: its whole path, or $null once an error is sent.
function Resolve-RequestedBackup($Ctx, $Body) {
    $path = [Environment]::ExpandEnvironmentVariables(([string]$Body.path).Trim().Trim('"'))
    if (-not $path) { Send-Error $Ctx 400 'backup-path-missing'; return $null }
    if ($path -notmatch '^([A-Za-z]:[\\/]|\\\\[^\\]+\\[^\\]+)') { Send-Error $Ctx 400 'backup-path-not-whole' @{ path = $path }; return $null }
    try { $path = [IO.Path]::GetFullPath($path) } catch { Send-Error $Ctx 400 'backup-missing' @{ path = $path }; return $null }
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { Send-Error $Ctx 400 'backup-missing' @{ path = $path }; return $null }
    return $path
}

# Open: the password checked and the Backup unpacked into its copy (Restore-Backup.ps1
# -OpenOnly), so the page can show what comes back before restoring. Recording the copy replaces
# the copy of a Backup opened or restored before (lib\Todo.ps1's Save-RestoreTodo).
function Start-OpenJob($Ctx, $Body) {
    if (Get-ActiveJob) { Send-Error $Ctx 409 'job-running'; return }
    if (Get-RestartWaiting) { Send-Error $Ctx 409 'restart-waiting'; return }
    $path = Resolve-RequestedBackup $Ctx $Body
    if (-not $path) { return }
    $secure = (New-Object System.Net.NetworkCredential('', [string]$Body.password)).SecurePassword
    $dir = Start-RestoreProcess $path 'open-started' @{ name = (Get-BackupName $path); path = $path } @('-OpenOnly') $secure 'open'
    Write-Host "Opening: $path" -ForegroundColor Cyan
    Send-Json $Ctx @{ job = (Sync-Job $dir) }
}

# A Restore from the page: Restore-Backup.ps1, the password on its standard input. It checks the
# password itself, so a big Backup's check doesn't hold up the page. The open Backup restores from
# its copy, with no password.
function Start-RestoreJob($Ctx, $Body) {
    if (Get-ActiveJob) { Send-Error $Ctx 409 'job-running'; return }
    if (Get-RestartWaiting) { Send-Error $Ctx 409 'restart-waiting'; return }
    $path = Resolve-RequestedBackup $Ctx $Body
    if (-not $path) { return }

    $arguments = @()
    # The open Backup restores from its copy, with the choices made over it, and no password.
    $open = Get-OpenBackup
    $fromCopy = $open -and [string]::Equals($open.Path, $path, [StringComparison]::OrdinalIgnoreCase)
    if ($fromCopy) { $arguments += '-FromCopy' }
    # For tests, as for a Back up: only these steps in the pass that runs as you.
    if ($Body.PSObject.Properties.Name -contains 'steps') {
        $list = (@($Body.steps) | ForEach-Object { [string]$_ }) -join ','
        $arguments += @('-Steps', "$list,")
    }
    $secure = if ($fromCopy) { $null } else { (New-Object System.Net.NetworkCredential('', [string]$Body.password)).SecurePassword }
    $dir = Start-RestoreProcess $path 'restore-started' @{ name = (Get-BackupName $path); path = $path } $arguments $secure
    Write-Host "Restore started: $path" -ForegroundColor Cyan
    Send-Json $Ctx @{ job = (Sync-Job $dir) }
}

# The Restore waiting for Windows to restart, if any: its folder and what it recorded
# (restart.json: the Backup, its copy, where it stopped, the to-do items so far).
function Get-RestartWaitingJob {
    foreach ($dir in Get-JobDirs) {
        if ((Read-Job $dir).kind -ne 'restore' -or (Sync-Job $dir).status -ne 'restart') { continue }
        $record = $null
        try { $record = Read-JsonFile (Join-Path $dir 'restart.json') } catch { }
        if ($record) { return [pscustomobject]@{ Dir = $dir; Record = $record } }
    }
    return $null
}

# What the page says about it: { job, name, step, why, runOnce }, or $null.
function Get-RestartWaiting {
    $w = Get-RestartWaitingJob
    if (-not $w) { return $null }
    [ordered]@{ job = (Read-Job $w.Dir).id; name = [string]$w.Record.name; step = [string]$w.Record.step; why = [string]$w.Record.why; runOnce = (Test-HopoverRunOnce $RunOnceKey) }
}

# Carries on the Restore that waited for a restart: a Restore of its own, from the unpacked copy
# and the step after the one that asked, keeping its to-do items. The one that waited then says
# where it carried on. Returns the new job's folder, or $null when nothing waited.
function Start-ResumedJob {
    $w = Get-RestartWaitingJob
    if (-not $w) { return $null }
    $r = $w.Record
    $arguments = @('-FromCopy', '-After', [string]$r.after, '-Carried', (Join-Path $w.Dir 'restart.json'))
    $steps = @($r.steps | Where-Object { $_ -and $_ -ne 'all' })
    if ($steps.Count) { $arguments += @('-Steps', "$($steps -join ','),") }
    $dir = Start-RestoreProcess ([string]$r.backup) 'restore-resumed' @{ name = [string]$r.name; after = [string]$r.step } $arguments $null
    Remove-HopoverRunOnce $RunOnceKey
    Add-JobEvent -Path (Get-JobEventsPath $w.Dir) -Type 'job-finished' -Ok $true -Code 'restore-carried-on' -Details @{ job = (Read-Job $dir).id }
    Write-Host "Carrying on the Restore of $($r.name) after the restart." -ForegroundColor Cyan
    return $dir
}

# Carry on now, confirmed: for when no RunOnce entry will (Windows ran it, but Hopover didn't get
# going), or you've restarted another way.
function Resume-HopoverRestore($Ctx, $Body) {
    if (-not (Get-RestartWaiting)) { Send-Error $Ctx 409 'restart-not-needed'; return }
    if (-not ($Body -and $Body.confirm -eq $true)) { Send-Error $Ctx 400 'confirm-needed'; return }
    if (Get-ActiveJob) { Send-Error $Ctx 409 'job-running'; return }
    $dir = Start-ResumedJob
    Send-Json $Ctx @{ job = (Sync-Job $dir) }
}

# Restart now, confirmed, while a Restore waits for it.
function Restart-HopoverPC($Ctx, $Body) {
    if (-not (Get-RestartWaiting)) { Send-Error $Ctx 409 'restart-not-needed'; return }
    if (-not ($Body -and $Body.confirm -eq $true)) { Send-Error $Ctx 400 'confirm-needed'; return }
    Write-Host 'Restarting Windows: Hopover carries on after you sign in.' -ForegroundColor Cyan
    if ($RestartScript) { & $RestartScript }
    # A few seconds, so the page hears back before Windows closes it.
    else { & (Join-Path $env:SystemRoot 'System32\shutdown.exe') /r /t 10 /c 'Hopover carries on after you sign in.' }
    Send-Json $Ctx @{ restarting = $true }
}

# "I've opened it, finish it": runs the step that left a to-do item again, from the unpacked copy.
function Start-FinishJob($Ctx, $Body) {
    $todo = Read-Todo
    $item = @($todo.items | Where-Object { $_ -and [string]$_.id -eq [string]$Body.id -and -not $_.done }) | Select-Object -First 1
    if (-not $item) { Send-Error $Ctx 404 'todo-not-found'; return }
    if (-not $item.finish -or -not $item.step) { Send-Error $Ctx 400 'todo-not-finishable'; return }
    if (Get-ActiveJob) { Send-Error $Ctx 409 'job-running'; return }
    if (Get-RestartWaiting) { Send-Error $Ctx 409 'restart-waiting'; return }
    if (-not ($todo.copy -and (Test-UnpackedCopy ([string]$todo.copy)))) { Send-Error $Ctx 409 'copy-gone'; return }
    $path = [string]$todo.backup.path
    $arguments = @('-FromCopy', '-Only', [string]$item.step)
    if ($item.elevated) { $arguments += '-Elevated' }
    $dir = Start-RestoreProcess $path 'restore-finishing' @{ name = (Get-BackupName $path); step = [string]$item.step } $arguments $null
    Write-Host "Finishing $($item.step) for $(Get-BackupName $path)" -ForegroundColor Cyan
    Send-Json $Ctx @{ job = (Sync-Job $dir) }
}

# A Ready check from the page: Test-WipeReady.ps1, which tests the copies where they are saved with
# the password on its standard input, and saves what it found for the page to judge again.
function Start-ReadyJob($Ctx, $Body) {
    if (Get-ActiveJob) { Send-Error $Ctx 409 'job-running'; return }
    $copies = @(@($Body.paths) | ForEach-Object { [Environment]::ExpandEnvironmentVariables(([string]$_).Trim().Trim('"')) } | Where-Object { $_ })
    if (-not $copies.Count) { Send-Error $Ctx 400 'backup-path-missing'; return }
    $full = @()
    foreach ($c in $copies) {
        if ($c -notmatch '^([A-Za-z]:[\\/]|\\\\[^\\]+\\[^\\]+)') { Send-Error $Ctx 400 'backup-path-not-whole' @{ path = $c }; return }
        try { $full += [IO.Path]::GetFullPath($c) } catch { Send-Error $Ctx 400 'backup-missing' @{ path = $c }; return }
    }
    $copies = @($full | Select-Object -Unique)
    $name = Get-BackupName $copies[0]

    $id = New-JobId
    $dir = Join-Path (Get-JobsRoot) $id
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $job = [ordered]@{ id = $id; kind = 'ready'; started = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ'); name = $name; copies = $copies }
    [IO.File]::WriteAllText((Join-Path $dir 'job.json'), (ConvertTo-Json -InputObject $job), $Utf8)
    # One copy a line: a comma in a Backup's name would split -Backup's list.
    $list = Join-Path $dir 'copies.txt'
    [IO.File]::WriteAllText($list, ($copies -join "`n"), $Utf8)
    $events = Get-JobEventsPath $dir
    Add-JobEvent -Path $events -Type 'job-started' -Code 'ready-started' -Details @{ name = $name; copies = $copies }

    $arguments = @('-BackupList', $list, '-EventLog', $events, '-ResultFile', (Join-Path $dir 'ready.json'))
    if ($ProbeFile) { $arguments += @('-ProbeFile', $ProbeFile) }
    $secure = (New-Object System.Net.NetworkCredential('', [string]$Body.password)).SecurePassword
    try {
        $script:Running[$id] = Start-JobProcess $ReadyScript $arguments $secure
    } catch {
        [void](Close-EndedJob $dir 'ready-failed' @{ reason = $_.Exception.Message })
        throw
    }
    Write-Host "Checking you're ready: $($copies -join ', ')" -ForegroundColor Cyan
    Send-Json $Ctx @{ job = (Sync-Job $dir) }
}

# The latest Ready check that finished, as the job saved it (ready.json), with its job's id and
# name; $null before one has.
function Get-ReadyRecord {
    foreach ($dir in Get-JobDirs) {
        $job = Read-Job $dir
        if ($job.kind -ne 'ready' -or (Sync-Job $dir).status -ne 'finished') { continue }
        $record = $null
        try { $record = Read-JsonFile (Join-Path $dir 'ready.json') } catch { }
        if (-not $record) { continue }
        $record | Add-Member -NotePropertyName job -NotePropertyValue $job.id -Force
        $record | Add-Member -NotePropertyName name -NotePropertyValue $job.name -Force
        return $record
    }
    return $null
}

# The Backup the last Back up made, which Check I'm ready offers first: { name, path }, or $null.
function Get-LastBackupMade {
    foreach ($dir in Get-JobDirs) {
        $job = Read-Job $dir
        if ($job.kind -ne 'backup') { continue }
        # A stopped or failed second copy still leaves the packed Backup.
        $kept = 'copy-failed', 'job-stopped', 'job-interrupted', 'job-ended'
        $end = @((Read-JobEvents (Get-JobEventsPath $dir)).Events | Where-Object { $_.type -eq 'job-finished' -and ($_.ok -or $_.code -in $kept) -and $_.details.path }) | Select-Object -Last 1
        if ($end) {
            $copies = @(@($end.details.copies) | Where-Object { $_ } | ForEach-Object { [string]$_ })
            if (-not $copies.Count) { $copies = @([string]$end.details.path) }
            # When it finished, in UTC: PowerShell 7's JSON reader turns the text into a date.
            $made = if ($end.time -is [datetime]) { $end.time.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ') } else { [string]$end.time }
            return [ordered]@{ name = (Get-BackupName ([string]$end.details.path)); path = [string]$end.details.path; copies = $copies; made = $made }
        }
    }
    return $null
}

# Check I'm ready's view: the latest check that finished, judged with the Options as they are now,
# and the newest check whatever its state, so the page can say when that one didn't finish.
function Send-ReadyView($Ctx, $Record) {
    $view = Get-ReadyView $Record (Get-Options (Resolve-DataDir $null))
    $newest = @(Get-JobDirs | Where-Object { (Read-Job $_).kind -eq 'ready' }) | Select-Object -First 1
    $view.latest = $(if ($newest) { Sync-Job $newest } else { $null })
    $view.lastBackup = Get-LastBackupMade
    Send-Json $Ctx $view
}

# Marks a drive the check's probe found as wiped or not, in the Options.
function Set-HopoverWipedDrive($Ctx, $Body) {
    $record = Get-ReadyRecord
    if (-not $record) { Send-Error $Ctx 404 'ready-check-needed'; return }
    $letter = ([string]$Body.id).Trim().TrimEnd('\', '/', ':').ToUpper()
    $drive = @($record.probe.drives | Where-Object { $_ -and ([string]$_.letter).ToUpper() -eq $letter }) | Select-Object -First 1
    if (-not $drive) { Send-Error $Ctx 400 'drive-unknown' @{ drive = $letter }; return }
    if ($drive.system) { Send-Error $Ctx 400 'drive-windows' @{ drive = $letter }; return }
    Set-WipedDrive (Get-Options (Resolve-DataDir $null)) $letter ($Body.wiped -eq $true)
    Send-ReadyView $Ctx $record
}

# Ticks or unticks one of the latest check's "confirm yourself" items.
function Set-HopoverConfirmed($Ctx, $Body) {
    $record = Get-ReadyRecord
    if (-not $record) { Send-Error $Ctx 404 'ready-check-needed'; return }
    $id = [string]$Body.id
    $view = Get-ReadyView $record (Get-Options (Resolve-DataDir $null))
    if (-not @($view.check.confirm | Where-Object { $_.id -eq $id }).Count) { Send-Error $Ctx 404 'confirm-not-found'; return }
    Set-ReadyConfirmed $id ($Body.done -eq $true)
    Send-ReadyView $Ctx $record
}

# Ticks or unticks a to-do item; ticking the last deletes the unpacked copy, unless a Restore is
# running from it.
function Set-HopoverTodo($Ctx, $Body) {
    $active = Get-ActiveJob
    # A Restore waiting for a restart carries on from the copy too.
    $restoring = [bool]($active -and $active.kind -in $CopyJobKinds) -or [bool](Get-RestartWaiting)
    if (-not (Set-TodoItem ([string]$Body.id) ($Body.done -eq $true) -KeepCopy:$restoring)) { Send-Error $Ctx 404 'todo-not-found'; return }
    Send-Json $Ctx @{ todo = (Get-TodoState) }
}

# I'm done: deletes the unpacked copy, which holds the Backup's files unencrypted. Not while a
# Restore runs from it, or an Open unpacks it.
function Complete-HopoverRestore($Ctx) {
    $active = Get-ActiveJob
    if ($active -and $active.kind -in $CopyJobKinds) { Send-Error $Ctx 409 'job-running'; return }
    if (Get-RestartWaiting) { Send-Error $Ctx 409 'restart-waiting'; return }
    $problem = Remove-RestoreCopy
    if ($problem) { Send-Error $Ctx 500 'copy-not-removed' @{ reason = $problem }; return }
    Send-Json $Ctx @{ todo = (Get-TodoState) }
}

# A confirmed Stop. A job that finished just before it was stopped stays finished.
function Stop-HopoverJob($Ctx, [string]$Dir, $Body) {
    if (-not ($Body -and $Body.confirm -eq $true)) { Send-Error $Ctx 400 'confirm-needed'; return }
    $job = Read-Job $Dir
    $mine = $script:Running[$job.id]
    if ($mine) {
        Stop-JobProcess $mine
        $script:Running.Remove($job.id)
        if (Close-EndedJob $Dir 'job-stopped') { Write-Host "Stopped the $($job.kind): $($job.name)" -ForegroundColor Yellow }
    }
    # A Restore waiting for a restart, its process ended or just ending.
    if ((Sync-Job $Dir).status -eq 'restart') {
        # A Restore waiting for a restart: nothing carries it on after sign-in now.
        Remove-HopoverRunOnce $RunOnceKey
        Add-JobEvent -Path (Get-JobEventsPath $Dir) -Type 'job-finished' -Ok $false -Code 'job-stopped'
        Write-Host "Stopped the $($job.kind) waiting for a restart: $($job.name)" -ForegroundColor Yellow
    }
    Send-Json $Ctx @{ job = (Sync-Job $Dir) }
}

# The events from ?since=n on, each as the job wrote it.
function Send-JobEvents($Ctx, [string]$Dir) {
    $since = 0
    [void][int]::TryParse([string]$Ctx.Request.QueryString['since'], [ref]$since)
    $summary = Sync-Job $Dir
    $read = Read-JobEvents (Get-JobEventsPath $Dir) $since
    $json = '{"job":' + (ConvertTo-Json -InputObject $summary -Compress) + ',"events":[' + ($read.Raw -join ',') + '],"next":' + $read.Next + '}'
    Send-Text $Ctx 200 'application/json; charset=utf-8' $json
}

# A Backup chosen in Windows' own file dialog, whatever it's called, or $null.
function Get-PickedFile([string]$Path) {
    if (-not $path) { return $null }
    $f = Get-Item -LiteralPath $path
    $split = $f.Name -match '\.001$'
    # A split one's size is all its pieces (<name>.001, .002, ...).
    $size = if ($split) { (@(Get-ChildItem -LiteralPath $f.DirectoryName -File -Filter ($f.Name -replace '\.001$', '.???') | Where-Object { $_.Name -match '\.\d{3}$' }) | Measure-Object Length -Sum).Sum } else { $f.Length }
    ConvertTo-BackupEntry ([pscustomobject]@{ Name = (Get-BackupName $path); Path = $f.FullName; Size = $size; Split = $split; Modified = $f.LastWriteTime })
}

# One picker per server, independent of the running job. Only the caller gets its polling ID.
$script:Picker = $null
function Start-Picker($Ctx, [string]$Kind, [string]$Start) {
    if ($script:Picker) { Send-Error $Ctx 409 'picker-busy'; return }
    $child = Start-PickerProcess $PickerScript $Kind $Start
    $script:Picker = @{
        Id = [guid]::NewGuid().ToString('N'); Kind = $Kind; Child = $child
        Idle = [Diagnostics.Stopwatch]::StartNew()
    }
    Send-Json $Ctx @{ pending = $script:Picker.Id } 202
}

function Close-Picker {
    if (-not $script:Picker) { return }
    $child = $script:Picker.Child
    $script:Picker = $null
    Close-JobProcess $child
    $child.Process.Dispose()
}

function Send-PickerResult($Ctx, [string]$Id) {
    $pick = $script:Picker
    if (-not $pick -or $pick.Id -cne $Id) { Send-Error $Ctx 404 'picker-missing'; return }
    $child = $pick.Child
    if (-not $child.Process.HasExited -or -not $child.Out.IsCompleted) {
        $pick.Idle.Restart()
        Send-Json $Ctx @{ pending = $Id } 202
        return
    }
    try {
        if ($child.Process.ExitCode -ne 0) { Send-Error $Ctx 500 'picker-failed'; return }
        $selected = $child.Out.GetAwaiter().GetResult().Trim()
        if ($pick.Kind -eq 'file') {
            Send-Json $Ctx @{ backup = (Get-PickedFile $selected); picker = $true }
        } else {
            $folder = if ($selected -and (Test-Path -LiteralPath $selected -PathType Container)) { $selected }
            Send-Json $Ctx @{ path = $folder; picker = $true }
        }
    } finally { Close-Picker }
}

# ---------------------------------------------------------------------------
# HTTP
# ---------------------------------------------------------------------------
$Token = [guid]::NewGuid().ToString('N')

function Invoke-Request($Ctx) {
    $req = $Ctx.Request
    $path = $req.Url.AbsolutePath
    $method = $req.HttpMethod

    # The page goes out without the token: it takes it from the address this server opened.
    if ($path -eq '/' -and $method -eq 'GET') { Send-Page $Ctx $PagePath '' 'home'; return }
    if (-not $path.StartsWith('/api/')) { Send-Text $Ctx 404 'text/plain' 'Not found'; return }
    if (-not (Test-RequestToken $Ctx $Token)) { Send-Text $Ctx 403 'text/plain' 'Forbidden'; return }

    $body = $null
    $text = ''
    if ($method -eq 'POST') {
        $text = Read-Body $Ctx
        if ($text.Trim()) {
            try { $body = $text | ConvertFrom-Json } catch { Send-Error $Ctx 400 'not-json'; return }
        }
    }

    # Customize: the latest scan's items, the plan, groups and the dry run (lib\Plan.ps1).
    if ($PlanRoutes.ContainsKey($path)) {
        if ($req.QueryString['over'] -eq 'backup') {
            $active = Get-ActiveJob
            if ($active -and $active.kind -in $CopyJobKinds) { Send-Error $Ctx 409 'job-running'; return }
            $source = Get-OpenBackupSource
            if (-not $source) { Send-Error $Ctx 404 'backup-not-open'; return }
        } else { $source = Get-ScanSource }
        [void](Invoke-PlanRequest $Ctx $method $path $text $source)
        return
    }

    if ($method -eq 'GET' -and $path -match '^/api/pickers/([^/]+)$') {
        Send-PickerResult $Ctx $Matches[1]
        return
    }
    if ($path -match '^/api/jobs/([^/]+)/(events|stop)$') {
        $dir = Get-JobDir $Matches[1]
        $action = $Matches[2]
        if (-not $dir) { Send-Error $Ctx 404 'job-not-found'; return }
        if ($action -eq 'events' -and $method -eq 'GET') { Send-JobEvents $Ctx $dir; return }
        if ($action -eq 'stop' -and $method -eq 'POST') { Stop-HopoverJob $Ctx $dir $body; return }
        Send-Error $Ctx 405 'wrong-method'
        return
    }

    switch ("$method $path") {
        'GET /api/ping' { Send-Json $Ctx @{ ok = $true } }
        'GET /api/state' {
            $options = Get-Options (Resolve-DataDir $null)
            $suggested = Expand-ConfigPath $options.migrationRoot
            $open = Get-OpenBackup
            Send-Json $Ctx ([ordered]@{
                computer             = $env:COMPUTERNAME
                os                   = 'windows'
                version              = Get-HopoverVersion
                suggestedName        = "$env:COMPUTERNAME $(Get-Date -Format 'yyyy-MM-dd')"
                suggestedDestination = $(if ($suggested -and (Test-Path -LiteralPath $suggested -PathType Container)) { $suggested } else { '' })
                activeJob            = Get-ActiveJob
                lastJob              = Get-LastJob
                scan                 = $(foreach ($d in @(Get-LastScanDir)) { Sync-Job $d })
                todo                 = Get-TodoState
                restart              = Get-RestartWaiting
                openBackup           = $(if ($open) { [ordered]@{ name = $open.Name; path = $open.Path } } else { $null })
            })
        }
        'POST /api/backup' { if ($null -eq $body) { Send-Error $Ctx 400 'not-json' } else { Start-BackupJob $Ctx $body } }
        'POST /api/scan' { Start-ScanJob $Ctx }
        'POST /api/pick-folder' { Start-Picker $Ctx 'folder' ([string]$body.start) }
        'GET /api/backups' { Send-Json $Ctx @{ backups = @(Get-FoundBackups) } }
        'GET /api/destinations' { Send-Json $Ctx @{ places = @(Get-HopoverSavePlaces) } }
        # picker: Windows always has its file dialog (the Linux server may have none, and says so).
        'POST /api/pick-file' { Start-Picker $Ctx 'file' ([string]$body.start) }
        'POST /api/restore' { if ($null -eq $body) { Send-Error $Ctx 400 'not-json' } else { Start-RestoreJob $Ctx $body } }
        'POST /api/restore/open' { if ($null -eq $body) { Send-Error $Ctx 400 'not-json' } else { Start-OpenJob $Ctx $body } }
        'POST /api/restore/finish' { Complete-HopoverRestore $Ctx }
        'POST /api/todo' { if ($null -eq $body) { Send-Error $Ctx 400 'not-json' } else { Set-HopoverTodo $Ctx $body } }
        'POST /api/todo/finish' { if ($null -eq $body) { Send-Error $Ctx 400 'not-json' } else { Start-FinishJob $Ctx $body } }
        'POST /api/restart' { Restart-HopoverPC $Ctx $body }
        'POST /api/restart/carry-on' { Resume-HopoverRestore $Ctx $body }
        'GET /api/ready' { Send-ReadyView $Ctx (Get-ReadyRecord) }
        'POST /api/ready' { if ($null -eq $body) { Send-Error $Ctx 400 'not-json' } else { Start-ReadyJob $Ctx $body } }
        'POST /api/ready/drive' { if ($null -eq $body) { Send-Error $Ctx 400 'not-json' } else { Set-HopoverWipedDrive $Ctx $body } }
        'POST /api/ready/confirm' { if ($null -eq $body) { Send-Error $Ctx 400 'not-json' } else { Set-HopoverConfirmed $Ctx $body } }
        default { Send-Error $Ctx 404 'not-found' }
    }
}

# ---------------------------------------------------------------------------
# Run
# ---------------------------------------------------------------------------
New-Item -ItemType Directory -Path $HopoverDir -Force | Out-Null
Close-InterruptedJobs
# Started by the RunOnce entry as you sign in: carry on the Restore that waited for the restart.
# If it can't start, Hopover still opens, and its page offers Carry on now.
if ($Resume) {
    try { [void](Start-ResumedJob) }
    catch { Write-Host "Couldn't carry on the Restore after the restart: $($_.Exception.Message)" -ForegroundColor Red }
}

$server = Start-LocalListener $Port
$url = "http://localhost:$($server.Port)/"
[IO.File]::WriteAllText($ServerFile, (ConvertTo-Json -InputObject ([ordered]@{ port = $server.Port; token = $Token; pid = $PID; url = $url })), $Utf8)
Write-Host "Hopover: $url" -ForegroundColor Cyan
Write-Host 'Leave this window open while Hopover works. Closing it stops Hopover, and anything it is doing.'
if (-not $NoBrowser) { Start-Process "$url#token=$Token" }
try {
    Invoke-LocalServer $server.Listener { param($ctx) Invoke-Request $ctx } { $true } {
        if ($script:Picker -and $script:Picker.Idle.Elapsed.TotalSeconds -ge 120) { Close-Picker }
    }
} finally {
    Close-Picker
    Remove-Item -LiteralPath $ServerFile -Force -ErrorAction SilentlyContinue
}
