<#
    Restore-Backup.ps1
    Restores a Backup onto this PC in one go, with one administrator prompt: Restore on Hopover's
    page runs it. It opens the Backup with its password (refusing a wrong one, or a Backup made by
    a newer Hopover, before anything else), asks Windows for administrator rights once, unpacks the
    Backup to %LOCALAPPDATA%\Hopover\restore\<Backup name> (or reuses that copy), then runs
    Restore.ps1 three times: the steps that need administrator rights, then your own steps as you,
    then the app data that needs administrator rights, once the apps it belongs to are installed.

        powershell -ExecutionPolicy Bypass -File .\Restore-Backup.ps1 -Backup "E:\Laptop 2026-11-27.hopover.7z"

    It asks for the password (or reads it from a pipe). Say No when Windows asks, and only your
    own steps run; the to-do list says what was left.

    What's left for you to do (sign in, install what no installer covers) goes on the to-do list
    Hopover's page shows (lib\Todo.ps1). The unpacked copy, which holds the Backup's files
    unencrypted, stays until you click I'm done or tick the last to-do item.

    When a step needs Windows to restart, the restore stops after it: it records where it stopped
    in its job's folder (restart.json), with what's on the to-do list so far, and adds a RunOnce
    entry that starts Hopover again as you sign in (Hopover.cmd -Resume), which carries on from
    the next step (-FromCopy -After).

    Restore.ps1 is the step-by-step command line: one prompt's pass at a time, and -Steps.

    Options:
        -Backup         the Backup: <name>.hopover.7z, a split one's .001, or a renamed one
        -EventLog       append progress events to this job event log (lib\Jobs.ps1)
    For Hopover's page:
        -OpenOnly       open the Backup and unpack it into its copy, then stop, restoring nothing:
                        the page's Open, before choosing what comes back over the copy
        -FromCopy       restore from the copy this Backup was unpacked to before, without opening
                        the Backup or asking for its password
        -After p:step   with -FromCopy: carry on after this step of this pass (first, user, last),
                        as after a restart
        -Carried <file> with -After: the restart.json of the Restore this one carries on, whose
                        to-do items it keeps
        -Only <step>    with -FromCopy and -EventLog: run only this step again, to finish its
                        to-do items ("I've opened it, finish it"); -Elevated when it ran with
                        administrator rights
        -RunOnceKey     the registry key for the RunOnce entry (tests give a scratch one)
    For tests:
        -Steps a,b      only these steps in the pass that runs as you
        -AdminHelper    a script run in place of the administrator helper, without asking for
                        administrator rights (same parameters as Invoke-AdminSteps.ps1)
        -RestartAfter   act as though this step needed Windows to restart

    Run it from a normal PowerShell, not one opened as administrator: your own steps must run
    as you, so what they write belongs to you.
#>

[CmdletBinding(PositionalBinding = $false)]
param(
    [Parameter(Mandatory)][string]$Backup,
    [string[]]$Steps = @('all'),
    [string]$EventLog,
    [string]$AdminHelper,
    [switch]$OpenOnly,
    [switch]$FromCopy,
    [string]$After,
    [string]$Carried,
    [string]$Only,
    [switch]$Elevated,
    [string]$RunOnceKey,
    [string]$RestartAfter
)

$ErrorActionPreference = 'Stop'
$scriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
. (Join-Path $scriptDir 'lib\Common.ps1')
. (Join-Path $scriptDir 'lib\Backup.ps1')
. (Join-Path $scriptDir 'lib\Jobs.ps1')
. (Join-Path $scriptDir 'lib\Todo.ps1')

function Send-Event { if ($EventLog) { Add-JobEvent -Path $EventLog @args } }
$helper = $null
trap {
    Stop-HeldAdminSteps $helper
    Send-Event -Type 'job-finished' -Ok $false -Code 'restore-failed' -Details @{ reason = $_.Exception.Message }
    break
}
if (-not $RunOnceKey) { $RunOnceKey = $DefaultRunOnceKey }

$Steps = @(Split-List $Steps | ForEach-Object { $_.ToLower() })
$name = Get-BackupName $Backup
$work = if ($EventLog) { Split-Path -Parent $EventLog } else { Join-Path $env:TEMP "hopover-restore-$(Get-Date -Format 'yyyyMMdd-HHmmss')-$PID" }
$signals = Join-Path $work 'admin'
New-Item -ItemType Directory -Path $signals -Force | Out-Null
$userStepsAsUser = $AdminHelper -or -not (Test-IsAdmin)
if (-not $userStepsAsUser) {
    Write-Host 'This PowerShell has administrator rights, so your own steps would belong to Administrators. Start Hopover normally (double-click Hopover.cmd), or run this from a normal PowerShell. Nothing was restored.' -ForegroundColor Red
    Send-Event -Type 'job-finished' -Ok $false -Code 'restore-elevated'
    exit 1
}

# Which passes run, and from where: all three, those after -After's, or the one -Only's step is in.
# A step that ran elevated runs again in the last pass's helper, unless this PowerShell is itself
# elevated (then the pass as you is elevated too, as on a test runner).
$afterPass, $afterStep = if ($After) { $After.ToLower().Split(':', 2) } else { $null, $null }
$passOrder = @('first', 'user', 'last')
if ($After -and ($passOrder -notcontains $afterPass -or -not $afterStep)) { throw "-After takes <pass>:<step>, the pass being first, user or last: not ""$After""." }
$onlyLast = $Only -and $Elevated -and -not (Test-IsAdmin)
if ($onlyLast -and $Only -ne 'app-data') { throw "Only app-data runs again with administrator rights, not $Only." }
function Test-PassRuns([string]$Pass) {
    if ($Only) { return $Pass -eq $(if ($script:onlyLast) { 'last' } else { 'user' }) }
    if (-not $After) { return $true }
    $at = $passOrder.IndexOf($afterPass)
    $here = $passOrder.IndexOf($Pass)
    # The last pass is one step: after it, nothing of it is left.
    return $here -gt $at -or ($here -eq $at -and $Pass -ne 'last')
}
function Get-PassAfter([string]$Pass) { if ($After -and $Pass -eq $afterPass) { $afterStep } else { $null } }

# Each part is an equal share of the progress: opening, unpacking, the three passes.
$total = if ($OpenOnly) { 2 } else { 5 }
$done = 0
function Step-Progress { $script:done++; Send-Event -Type 'percent' -Percent ([int](100 * $script:done / $total)) }

if ($FromCopy) {
    # The copy a Restore of this Backup unpacked, whole: no password needed, nothing to unpack.
    $folder = Get-UnpackFolder $Backup
    $marker = Read-JsonFile (Join-Path $folder '.hopover-unpacked.json')
    if (-not ($marker -and $marker.complete)) {
        Write-Host "The unpacked copy of $name is gone, so nothing was restored. Restore the Backup again." -ForegroundColor Red
        Send-Event -Type 'job-finished' -Ok $false -Code 'restore-copy-gone' -Details @{ name = $name; path = $Backup }
        exit 1
    }
    $unpacked = [pscustomobject]@{ Folder = $folder; Reused = $true }
    $done = 2
} else {
    # The password: from standard input when something pipes it in (the page does), else typed.
    $password = $null
    if ([Console]::IsInputRedirected) {
        $line = ConvertFrom-PipedPassword ([Console]::In.ReadLine())
        if ($line) { $password = (New-Object System.Net.NetworkCredential('', $line)).SecurePassword }
    }

    Write-Host "== Restore: opening $Backup" -ForegroundColor Cyan
    Send-Event -Type 'step-started' -Step 'open'
    $sevenZip = Get-SevenZip
    $checked = Read-BackupManifest -Path $Backup -Password $password -SevenZip $sevenZip
    if ($checked.Result -eq 'password-needed' -and -not $password -and -not [Console]::IsInputRedirected) {
        $password = Read-BackupPassword "Password for $name"
        $checked = Read-BackupManifest -Path $Backup -Password $password -SevenZip $sevenZip
    }
    if ($checked.Result -ne 'ok') {
        Write-Host "$($checked.Message) Nothing was restored." -ForegroundColor Red
        Send-Event -Type 'step-finished' -Step 'open' -Ok $false
        Send-Event -Type 'job-finished' -Ok $false -Code "backup-$($checked.Result)" -Details @{ name = $name; path = $Backup }
        exit 1
    }
    Send-Event -Type 'step-finished' -Step 'open' -Ok $true
    Step-Progress
}
$copy = if ($FromCopy) { $unpacked.Folder } else { Get-UnpackFolder $Backup }

# Windows asks for the rights now, while you're here, and once: the helper holds its steps until
# each is due. Only the passes still to run ask for them.
# Open restores nothing, so it asks for none.
$adminSteps = @(@(@{ Step = 'admin-first'; Pass = 'first' }, @{ Step = 'admin-last'; Pass = 'last' }) | Where-Object { -not $OpenOnly -and (Test-PassRuns $_.Pass) } | ForEach-Object { $_.Step })
$skipped = $null
if ($adminSteps.Count) {
    Write-Host ''
    Write-Host '== Restore: asking Windows for administrator rights, once, for the steps that need them' -ForegroundColor Cyan
    $helper = Start-AdminHelper -Steps $adminSteps -DataDir (Join-Path $copy 'data') -StagingDir $signals -MigrationRoot $copy -Signals $signals -EventLog $EventLog -AdminHelper $AdminHelper `
        -After (Get-PassAfter 'first') -RestartAfter $RestartAfter
    if (-not $helper.Ran) {
        $skipped = @{ steps = $adminSteps }
        if ($helper.Reason) { $skipped.reason = $helper.Reason }
        $helper = $null
    }
}

if (-not $FromCopy) {
    Write-Host ''
    Write-Host "== Restore: unpacking $name" -ForegroundColor Cyan
    Send-Event -Type 'step-started' -Step 'unpack'
    $unpacked = Expand-Backup -Path $Backup -Password $password -Checked $checked -SevenZip $sevenZip
    Write-Host "  $(if ($unpacked.Reused) { 'already unpacked in' } else { 'unpacked to' }) $($unpacked.Folder)"
    [void](Save-RestoreTodo $Backup $unpacked.Folder $null)
    Send-Event -Type 'step-finished' -Step 'unpack' -Ok $true
    Step-Progress
}
if ($OpenOnly) {
    Write-Host "== Opened $($name): choose what comes back, then restore it from $copy" -ForegroundColor Green
    Send-Event -Type 'job-finished' -Ok $true -Code 'backup-opened' -Details @{ name = $name; path = $Backup }
    exit 0
}

$problems = New-Object System.Collections.Generic.List[string]
# Runs one of the helper's held steps, and records a problem when it reported one or the helper
# ended without it (then the rest of its steps can't run either).
function Invoke-AdminPass([string]$Step) {
    if (-not $script:helper) { return }
    $exit = Invoke-HeldAdminStep $script:helper $Step
    if ($exit) { $script:problems.Add("The $Step step, with administrator rights, reported a problem (exit $exit); the details are in $($script:helper.Log).") }
    if ($null -ne $exit) { return }
    $ended = Wait-AdminHelper $script:helper
    $script:helper = $null
    $missed = @($adminSteps | Where-Object { $ended.Done -notcontains $_ })
    if (-not $ended.Ran) {
        $script:skipped = @{ steps = $missed }
    } else {
        Send-Event -Type 'message' -Code 'admin-failed' -Details @{ steps = $missed; log = $ended.Log }
        $script:problems.Add("The administrator helper stopped before: $($missed -join ', '). The details are in $($ended.Log).")
    }
}

# What the passes left for you to do: the Restore this one carries on, then each pass that ran.
$userTodo = Join-Path $work 'todo-user.json'
function Get-PassItems {
    $items = New-Object System.Collections.Generic.List[object]
    if ($Carried) { foreach ($i in @((Read-JsonFile $Carried).items | Where-Object { $_ })) { $items.Add($i) } }
    foreach ($f in (Join-Path $signals 'todo-admin-first.json'), $userTodo, (Join-Path $signals 'todo-admin-last.json')) {
        foreach ($i in @(Read-JsonList $f)) { $items.Add($i) }
    }
    # The comma keeps the list a list: returned bare, PowerShell would hand back its items.
    return , $items
}

# When the pass that just ran stopped for a restart: record where, and what's to do so far, add
# the RunOnce entry that carries on after you sign in, and end the job waiting for the restart.
# A step run again to finish a to-do item has nothing after it to wait: its restart is left to
# the next one.
function Stop-ForRestart([string]$Pass, [string]$File) {
    $asked = Read-JsonFile $File
    if (-not $asked -or $Only) { return }
    Stop-HeldAdminSteps $script:helper
    $items = Get-PassItems
    $record = [ordered]@{ backup = $Backup; name = $name; copy = $copy; after = "${Pass}:$($asked.step)"; step = [string]$asked.step; why = [string]$asked.why
        steps = @($Steps); items = @($items.ToArray()) }
    [IO.File]::WriteAllText((Join-Path $work 'restart.json'), (ConvertTo-Json -InputObject $record -Depth 8), $Utf8)
    [void](Save-RestoreTodo $Backup $copy $items.ToArray())
    Set-HopoverRunOnce $RunOnceKey
    Write-Host ''
    Write-Host "Windows needs to restart to finish $($asked.step). Restart it: once you sign in again, Hopover opens and carries on from the next step." -ForegroundColor Yellow
    Send-Event -Type 'job-finished' -Ok $false -Code 'restore-restart-needed' -Details @{ name = $name; step = [string]$asked.step; why = [string]$asked.why }
    exit 0
}

if (Test-PassRuns 'first') {
    Invoke-AdminPass 'admin-first'
    Stop-ForRestart 'first' (Join-Path $signals 'restart-admin-first.json')
}
Step-Progress

# Your own steps, as you, in a process of their own so a step that ends the PowerShell it runs
# in ends only that.
if (Test-PassRuns 'user') {
    Write-Host ''
    Write-Host '== Restore: your own steps' -ForegroundColor Cyan
    $restartUser = Join-Path $work 'restart-user.json'
    if (Test-Path -LiteralPath $restartUser) { Remove-Item -LiteralPath $restartUser -Force }
    $arguments = @('-Pass', 'user', '-DataDir', (Join-Path $copy 'data'), '-MigrationRoot', $copy, '-TodoFile', $userTodo, '-RestartFile', $restartUser)
    if ($EventLog) { $arguments += @('-EventLog', $EventLog) }
    $userSteps = if ($Only) { @($Only) } else { $Steps }
    if ($userSteps -notcontains 'all') { $arguments += @('-Steps', "$($userSteps -join ','),") }
    if (Get-PassAfter 'user') { $arguments += @('-After', (Get-PassAfter 'user')) }
    if ($RestartAfter) { $arguments += @('-RestartAfter', $RestartAfter) }
    $run = Start-StepProcess (Join-Path $scriptDir 'Restore.ps1') $arguments (Join-Path $work 'restore-user.log')
    $exit = Wait-StepProcess $run { $false }
    if ($exit) { $problems.Add("Your own steps ended with exit code $exit; the details are in $(Join-Path $work 'restore-user.log').") }
    Stop-ForRestart 'user' $restartUser
}
Step-Progress

if (Test-PassRuns 'last') {
    Invoke-AdminPass 'admin-last'
    Stop-ForRestart 'last' (Join-Path $signals 'restart-admin-last.json')
}
if ($helper) { [void](Wait-AdminHelper $helper); $helper = $null }
Step-Progress
# Nothing waits for a restart now.
Remove-HopoverRunOnce $RunOnceKey

# The to-do list: what each pass left for you, and the administrator steps, if they didn't run.
$items = Get-PassItems
if ($skipped) {
    $skippedText = "Administrator rights weren't given, so these didn't run: $($skipped.steps -join ', '). Start Restore again and choose Yes when Windows asks."
    Send-Event -Type 'message' -Code 'restore-admin-skipped' -Details $skipped
    $items.Insert(0, [pscustomobject]@{ code = 'todo-admin-skipped'; details = @{ steps = @($skipped.steps) }; text = $skippedText })
    $problems.Add($skippedText)
}

if ($Only) {
    # One step ran again. Only when it finished well are the items it left in that pass and leaves
    # no more ticked; ticking the last one deletes the copy, as ticking it on the page does. A step
    # that failed, or a pass that didn't get to it, leaves the list as it was.
    $finished = @((Read-JobEvents $EventLog).Events | Where-Object { $_.type -eq 'step-finished' -and $_.step -eq $Only }) | Select-Object -Last 1
    if ($finished -and $finished.ok) {
        $todo = Save-RestoreTodo $Backup $unpacked.Folder $items.ToArray() -Step $Only -Elevated:$Elevated
        $left = @($todo.items | Where-Object { $_.step -eq $Only -and [bool]$_.elevated -eq [bool]$Elevated -and -not $_.done })
        if (-not @($todo.items | Where-Object { -not $_.done }).Count) { [void](Remove-RestoreCopy) }
    } else {
        $left = @($Only)
    }
    Write-Host ''
    Write-Host "$(if ($left.Count) { "Ran $Only again: it still waits on something" } else { "Ran $Only again: done" })." -ForegroundColor Green
    foreach ($p in $problems) { Write-Host "  [!] $p" -ForegroundColor Yellow }
    Send-Event -Type 'percent' -Percent 100
    Send-Event -Type 'job-finished' -Ok $true -Code 'restore-finished-step' -Details @{ name = $name; step = $Only; done = (-not $left.Count) }
    exit 0
}

$todo = Save-RestoreTodo $Backup $unpacked.Folder $items.ToArray()

Write-Host ''
Write-Host "Restored from $name." -ForegroundColor Green
foreach ($p in $problems) { Write-Host "  [!] $p" -ForegroundColor Yellow }
if (@($todo.items).Count) { Write-Host 'Still to do by hand (Hopover''s page keeps this list):' -ForegroundColor Cyan }
foreach ($text in @($items | ForEach-Object { [string]$_.text } | Select-Object -Unique)) { Write-Host "  [ ] $text" }
Write-Host "The unpacked copy in $($unpacked.Folder) holds the Backup's files unencrypted. Hopover deletes it when you click I'm done, or tick the last to-do item." -ForegroundColor Yellow
Send-Event -Type 'percent' -Percent 100
Send-Event -Type 'job-finished' -Ok $true -Code 'restore-made' -Details @{ name = $name; copy = $unpacked.Folder; todo = @($todo.items).Count }
