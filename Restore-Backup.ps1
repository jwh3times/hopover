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

    Restore.ps1 is the step-by-step command line: one prompt's pass at a time, and -Steps.

    Options:
        -Backup         the Backup: <name>.hopover.7z, a split one's .001, or a renamed one
        -Steps a,b      for tests: only these steps in the pass that runs as you
        -EventLog       append progress events to this job event log (lib\Jobs.ps1)
        -AdminHelper    for tests: a script run in place of the administrator helper, without
                        asking for administrator rights (same parameters as Invoke-AdminSteps.ps1)

    Run it from a normal PowerShell, not one opened as administrator: your own steps must run
    as you, so what they write belongs to you.
#>

[CmdletBinding(PositionalBinding = $false)]
param(
    [Parameter(Mandatory)][string]$Backup,
    [string[]]$Steps = @('all'),
    [string]$EventLog,
    [string]$AdminHelper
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

# Each part is an equal share of the progress: opening, unpacking, the three passes.
$total = 5
$done = 0
function Step-Progress { $script:done++; Send-Event -Type 'percent' -Percent ([int](100 * $script:done / $total)) }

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

# Windows asks for the rights now, while you're here, and once: the helper holds its two steps
# until each is due.
$copy = Get-UnpackFolder $Backup
$adminSteps = $JobAdminSteps['restore']
Write-Host ''
Write-Host '== Restore: asking Windows for administrator rights, once, for the steps that need them' -ForegroundColor Cyan
$helper = Start-AdminHelper -Steps $adminSteps -DataDir (Join-Path $copy 'data') -StagingDir $signals -MigrationRoot $copy -Signals $signals -EventLog $EventLog -AdminHelper $AdminHelper
$skipped = $null
if (-not $helper.Ran) {
    $skipped = @{ steps = $adminSteps }
    if ($helper.Reason) { $skipped.reason = $helper.Reason }
    $helper = $null
}

Write-Host ''
Write-Host "== Restore: unpacking $name" -ForegroundColor Cyan
Send-Event -Type 'step-started' -Step 'unpack'
$unpacked = Expand-Backup -Path $Backup -Password $password -Checked $checked -SevenZip $sevenZip
Write-Host "  $(if ($unpacked.Reused) { 'already unpacked in' } else { 'unpacked to' }) $($unpacked.Folder)"
[void](Save-RestoreTodo $Backup $unpacked.Folder $null)
Send-Event -Type 'step-finished' -Step 'unpack' -Ok $true
Step-Progress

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

Invoke-AdminPass 'admin-first'
Step-Progress

# Your own steps, as you, in a process of their own so a step that ends the PowerShell it runs
# in ends only that.
Write-Host ''
Write-Host '== Restore: your own steps' -ForegroundColor Cyan
$userTodo = Join-Path $work 'todo-user.json'
$arguments = @('-Pass', 'user', '-DataDir', (Join-Path $copy 'data'), '-MigrationRoot', $copy, '-TodoFile', $userTodo)
if ($EventLog) { $arguments += @('-EventLog', $EventLog) }
if ($Steps -notcontains 'all') { $arguments += @('-Steps', "$($Steps -join ','),") }
$run = Start-StepProcess (Join-Path $scriptDir 'Restore.ps1') $arguments (Join-Path $work 'restore-user.log')
$exit = Wait-StepProcess $run { $false }
if ($exit) { $problems.Add("Your own steps ended with exit code $exit; the details are in $(Join-Path $work 'restore-user.log').") }
Step-Progress

Invoke-AdminPass 'admin-last'
if ($helper) { [void](Wait-AdminHelper $helper); $helper = $null }
Step-Progress

# The to-do list: what each pass left for you, and the administrator steps, if they didn't run.
$items = New-Object System.Collections.Generic.List[object]
foreach ($f in (Join-Path $signals 'todo-admin-first.json'), $userTodo, (Join-Path $signals 'todo-admin-last.json')) {
    foreach ($i in @(Read-JsonList $f)) { $items.Add($i) }
}
if ($skipped) {
    $skippedText = "Administrator rights weren't given, so these didn't run: $($skipped.steps -join ', '). Start Restore again and choose Yes when Windows asks."
    Send-Event -Type 'message' -Code 'restore-admin-skipped' -Details $skipped
    $items.Insert(0, [pscustomobject]@{ code = 'todo-admin-skipped'; details = @{ steps = @($skipped.steps) }; text = $skippedText })
    $problems.Add($skippedText)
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
