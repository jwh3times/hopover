# Jobs: a Back up, a Restore, a Ready check or a scan runs as a job in a child process, never in
# the server's request handling. The job appends progress events, one JSON object per line, to its
# events.jsonl; the server reads that file, so a page opened again reconnects by reading it again.
#
#   %LOCALAPPDATA%\Hopover\jobs\<id>\job.json       what was asked: kind, name, started, and a Back
#                                                   up's destination, a Restore's backup (its path)
#                                                   or a Ready check's copies
#                                    events.jsonl   the events, in order (an event's index is its line)
#                                    staging\       the job's working copy, removed when it ends
#                                    scan\          a scan's findings (only the latest scan's is kept)
#                                    ready.json     what a Ready check found, which the page judges
#
# An event is { type, time, step?, code?, details?, percent?, ok? }. Types: job-started,
# step-started, step-finished, copy-created, item, percent, message, job-finished. Codes name a message in the
# page's string table; details fill it in.

function Get-HopoverHome { Split-Path -Parent (Get-OptionsPath) }
function Get-JobsRoot { Join-Path (Get-HopoverHome) 'jobs' }
$JobIdPattern = '^\d{8}-\d{6}-[0-9a-f]{6}$'

# Explain known capture problems and keep the general warning for any others.
function Add-CaptureProblem($EventLog, $Step, $ExitCode, $Folder, $Fallback) {
    if (-not $EventLog) { return }
    if ($Step -eq 'extras') {
        $manifest = Read-JsonFile (Join-Path $Folder 'extras\manifest.json')
        $bad = @($manifest.Items | Where-Object { $_.Status -in 'FAILED', 'PARTIAL', 'NOT RUN' })
        $explained = 0
        foreach ($item in $bad) {
            if ($item.DockerProblem) {
                Add-JobEvent -Path $EventLog -Type 'message' -Step $Step -Code 'docker-volumes-left-out' -Details @{ reason = $item.DockerProblem }
                $explained++
            } elseif ($item.Name -eq 'wifi') {
                Add-JobEvent -Path $EventLog -Type 'message' -Step $Step -Code 'wifi-export-failed'
                $explained++
            }
        }
        if ($explained -and $explained -eq $bad.Count) { return }
    }
    Add-JobEvent -Path $EventLog -Type 'message' -Step $Step -Code $Fallback -Details @{ exitCode = $ExitCode }
}

# Appends one event. The job and the server both write to the file, so each event is one append.
# A job killed part-way through writing leaves a line without its end: the next event starts on a
# line of its own, and readers skip the broken one.
function Add-JobEvent {
    [CmdletBinding(PositionalBinding = $false)]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Type,
        [string]$Step,
        [string]$Code,
        $Details,
        [int]$Percent = -1,
        $Ok
    )
    $e = [ordered]@{ type = $Type; time = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ') }
    if ($Step) { $e.step = $Step }
    if ($Code) { $e.code = $Code }
    if ($null -ne $Details) { $e.details = $Details }
    if ($Percent -ge 0) { $e.percent = $Percent }
    if ($null -ne $Ok) { $e.ok = [bool]$Ok }
    $line = (ConvertTo-Json -InputObject $e -Depth 6 -Compress) + "`n"
    for ($try = 0; ; $try++) {
        try {
            $fs = New-Object System.IO.FileStream($Path, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::ReadWrite)
            try {
                $text = $line
                if ($fs.Length -gt 0) {
                    [void]$fs.Seek(-1, [IO.SeekOrigin]::End)
                    if ($fs.ReadByte() -ne 10) { $text = "`n" + $line }
                }
                [void]$fs.Seek(0, [IO.SeekOrigin]::End)
                $bytes = $Utf8.GetBytes($text)
                $fs.Write($bytes, 0, $bytes.Length)
            } finally { $fs.Close() }
            return
        } catch [System.IO.IOException] {
            if ($try -ge 40) { throw }
            Start-Sleep -Milliseconds 50
        }
    }
}

# The events from line $Since on: Raw holds each one's JSON text as written, Events the same
# parsed, and Next the line to ask for next time. A last line without its newline is still being
# written, so it waits for the next read; a line that isn't an event (one a killed job left
# unfinished) is skipped.
function Read-JobEvents([string]$Path, [int]$Since = 0) {
    $raw = @(); $events = @()
    $next = $Since
    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        $fs = New-Object System.IO.FileStream($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
        try { $text = (New-Object System.IO.StreamReader($fs, $Utf8)).ReadToEnd() } finally { $fs.Close() }
        $lines = $text.Split("`n")
        $complete = $lines.Count - 1
        for ($i = [math]::Max(0, $Since); $i -lt $complete; $i++) {
            $l = $lines[$i].TrimEnd("`r")
            try { $e = $l | ConvertFrom-Json } catch { continue }
            if ($e -isnot [System.Management.Automation.PSCustomObject] -or -not $e.type) { continue }
            $raw += $l; $events += $e
        }
        $next = [math]::Max($Since, $complete)
    }
    [pscustomobject]@{ Raw = $raw; Events = $events; Next = $next }
}

# What a job was asked to do (kind, name, destination, started), or $null when that record can't
# be read.
function Read-Job([string]$Dir) {
    try { $job = Read-JsonFile (Join-Path $Dir 'job.json') } catch { return $null }
    if ($job -isnot [System.Management.Automation.PSCustomObject] -or $job.id -notmatch $JobIdPattern) { return $null }
    return $job
}
function Get-JobEventsPath([string]$Dir) { Join-Path $Dir 'events.jsonl' }

# A job's status from its events: running until a job-finished event says how it ended. A
# Restore that stopped for Windows to restart is waiting for it (restart) until it's carried on
# (its last event then says so) or stopped.
function Get-JobStatusFromEvents($Events) {
    $end = @($Events | Where-Object { $_.type -eq 'job-finished' }) | Select-Object -Last 1
    if (-not $end) { return 'running' }
    if ($end.ok) { return 'finished' }
    if ($end.code -eq 'job-stopped') { return 'stopped' }
    if ($end.code -eq 'restore-restart-needed') { return 'restart' }
    return 'failed'
}

# ---------------------------------------------------------------------------
# Carrying on after a restart: a RunOnce entry starts Hopover once, as the user signs in again,
# with -Resume, so a Restore that waited for the restart carries on by itself. Windows removes the
# entry as it runs it; Hopover removes it when the Restore is stopped, or carried on another way.
# ---------------------------------------------------------------------------
$DefaultRunOnceKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce'
function Get-RunOnceCommand { """$(Join-Path $ToolRoot 'Hopover.cmd')"" -Resume" }
function Set-HopoverRunOnce([string]$Key = $DefaultRunOnceKey) {
    if (-not (Test-Path -LiteralPath $Key)) { New-Item -Path $Key -Force | Out-Null }
    New-ItemProperty -LiteralPath $Key -Name 'Hopover' -Value (Get-RunOnceCommand) -PropertyType String -Force | Out-Null
}
function Remove-HopoverRunOnce([string]$Key = $DefaultRunOnceKey) {
    if (Test-Path -LiteralPath $Key) { Remove-ItemProperty -LiteralPath $Key -Name 'Hopover' -ErrorAction SilentlyContinue }
}
function Test-HopoverRunOnce([string]$Key = $DefaultRunOnceKey) {
    [bool](Get-ItemProperty -LiteralPath $Key -Name 'Hopover' -ErrorAction SilentlyContinue)
}

function New-JobId { "$(Get-Date -Format 'yyyyMMdd-HHmmss')-$([guid]::NewGuid().ToString('N').Substring(0, 6))" }

function Get-JobDir([string]$Id) {
    if ($Id -notmatch $JobIdPattern) { return $null }
    $dir = Join-Path (Get-JobsRoot) $Id
    if (Read-Job $dir) { return $dir }
    return $null
}

# Every job's folder whose record can be read, newest first. Open and Restore can start in
# the same second. Break ties with the time job.json was written, since the id suffix is random.
function Get-JobDirs {
    $root = Get-JobsRoot
    if (-not (Test-Path -LiteralPath $root)) { return @() }
    @(Get-ChildItem -LiteralPath $root -Directory | Where-Object { $_.Name -match $JobIdPattern -and (Read-Job $_.FullName) } |
        Sort-Object { $_.Name.Substring(0, 15) }, { [IO.File]::GetLastWriteTimeUtc((Join-Path $_.FullName 'job.json')) } -Descending |
        ForEach-Object FullName)
}

# Removes a job's staging folder: New-Backup.ps1 removes what it made inside it, and whatever a job
# that was ended left there is an unencrypted copy of everything.
function Remove-JobStaging([string]$Dir) {
    $staging = Join-Path $Dir 'staging'
    for ($try = 0; $try -lt 20 -and (Test-Path -LiteralPath $staging); $try++) {
        Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue
        if (Test-Path -LiteralPath $staging) { Start-Sleep -Milliseconds 250 }
    }
}

# Records how a job that ended without saying so ended ($Code, a job-finished message), and clears
# what it left behind: its staging folder (an unencrypted copy of everything) and, for a Back up
# that hadn't finished packing, the pieces of the Backup it was writing. The Backup's name was
# checked to be free when the job started, so any file of that name is the job's own; once packing
# finished the Backup is whole, and is kept. Does nothing for a job that already said how it ended,
# and says whether it recorded the end.
function Close-EndedJob([string]$Dir, [string]$Code, $Details) {
    $job = Read-Job $Dir
    $events = Get-JobEventsPath $Dir
    $read = Read-JobEvents $events
    if (@($read.Events | Where-Object { $_.type -eq 'job-finished' }).Count) { return $false }
    Remove-JobStaging $Dir
    $finished = @($read.Events | Where-Object { $_.type -eq 'step-finished' })
    $packed = $finished | Where-Object { $_.step -eq 'pack' -and $_.ok } | Select-Object -Last 1
    if ($job.kind -eq 'backup' -and $packed.details.path) {
        if (-not $Details) { $Details = @{} }
        $Details.path = $packed.details.path
        $copyTo = $packed.details.copyTo
        $copyEnd = $finished | Where-Object { $_.step -eq 'copy' } | Select-Object -Last 1
        if ($copyTo -and -not $copyEnd.ok) {
            $Details.copyTo = $copyTo
            # The child cannot run its catch after a hard stop. Clear only files it opened
            # with CreateNew, and only until it reported the result of its own cleanup.
            $created = @($read.Events | Where-Object { $_.type -eq 'copy-created' })
            if (-not $copyEnd -and $created.Count -and (Test-Path -LiteralPath $copyTo -PathType Container)) {
                foreach ($file in @(Get-BackupFiles $copyTo $job.name)) {
                    if ($file.Name -cin $created.details.name) { Remove-Item -LiteralPath $file.FullName -Force -ErrorAction SilentlyContinue }
                }
                if ($created[0].details.madeFolder) {
                    try { [IO.Directory]::Delete($copyTo) } catch { Write-Verbose "Could not remove $copyTo" }
                }
            }
        }
    }
    if ($job.kind -eq 'backup' -and -not $packed -and $job.destination -and $job.name -and (Test-Path -LiteralPath $job.destination)) {
        # FullName: in Windows PowerShell 5.1 a file from Get-ChildItem turns into its bare name.
        foreach ($f in @(Get-BackupFiles $job.destination $job.name)) { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue }
    }
    # A Restore or an Open ended part-way through unpacking leaves half a copy, unencrypted and of no use.
    if ($job.kind -in $CopyJobKinds -and $job.backup) {
        $folder = Get-UnpackFolder $job.backup
        $marker = Read-JsonFile (Join-Path $folder '.hopover-unpacked.json')
        if ($marker -and -not $marker.complete) { Remove-Item -LiteralPath $folder -Recurse -Force -ErrorAction SilentlyContinue }
    }
    Add-JobEvent -Path $events -Type 'job-finished' -Ok $false -Code $Code -Details $Details
    return $true
}

# A kill-on-close Windows job object. Every process in it, and every process those start, ends
# when the server holding the handle ends: closing Hopover's window stops the job, 7-Zip included,
# which runs in a console of its own.
function Initialize-JobObjectType {
    if ('Hopover.JobObject' -as [type]) { return }
    Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
namespace Hopover {
    public static class JobObject {
        [StructLayout(LayoutKind.Sequential)]
        struct BasicLimits {
            public long PerProcessUserTimeLimit; public long PerJobUserTimeLimit; public uint LimitFlags;
            public UIntPtr MinimumWorkingSetSize; public UIntPtr MaximumWorkingSetSize; public uint ActiveProcessLimit;
            public UIntPtr Affinity; public uint PriorityClass; public uint SchedulingClass;
        }
        [StructLayout(LayoutKind.Sequential)]
        struct IoCounters { public ulong R, W, O, RB, WB, OB; }
        [StructLayout(LayoutKind.Sequential)]
        struct ExtendedLimits {
            public BasicLimits Basic; public IoCounters Io; public UIntPtr ProcessMemoryLimit;
            public UIntPtr JobMemoryLimit; public UIntPtr PeakProcessMemoryUsed; public UIntPtr PeakJobMemoryUsed;
        }
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern IntPtr CreateJobObject(IntPtr attributes, string name);
        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool SetInformationJobObject(IntPtr job, int infoClass, IntPtr info, uint length);
        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool AssignProcessToJobObject(IntPtr job, IntPtr process);
        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool TerminateJobObject(IntPtr job, uint exitCode);

        public static IntPtr Create() {
            IntPtr job = CreateJobObject(IntPtr.Zero, null);
            if (job == IntPtr.Zero) throw new Win32Exception();
            ExtendedLimits limits = new ExtendedLimits();
            limits.Basic.LimitFlags = 0x2000; // JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
            int size = Marshal.SizeOf(typeof(ExtendedLimits));
            IntPtr buffer = Marshal.AllocHGlobal(size);
            try {
                Marshal.StructureToPtr(limits, buffer, false);
                if (!SetInformationJobObject(job, 9, buffer, (uint)size)) throw new Win32Exception();
            } finally { Marshal.FreeHGlobal(buffer); }
            return job;
        }
        public static void Assign(IntPtr job, IntPtr process) { if (!AssignProcessToJobObject(job, process)) throw new Win32Exception(); }
        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool CloseHandle(IntPtr handle);
        public static void Terminate(IntPtr job) { TerminateJobObject(job, 1); }
        // Closing the last handle ends whatever is still in the job: close it once they've exited.
        public static void Close(IntPtr job) { CloseHandle(job); }
    }
}
'@
}

# Starts a job's script in the same PowerShell, its password (if any) on standard input and never
# on the command line, in a kill-on-close job object. Its console output goes to Hopover's window.
# The script is in the job object before it reads its password, so before it starts anything.
# How to run one of Hopover's scripts in the same PowerShell as this one.
function New-ScriptStartInfo([string]$ScriptPath, [string[]]$Arguments) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = (Get-Process -Id $PID).Path
    $psi.Arguments = Join-ProcessArguments (@('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $ScriptPath) + @($Arguments))
    $psi
}

function Start-JobProcess([string]$ScriptPath, [string[]]$Arguments, [securestring]$Password) {
    Initialize-JobObjectType
    $psi = New-ScriptStartInfo $ScriptPath $Arguments
    $psi.CreateNoWindow = $false
    $handle = [Hopover.JobObject]::Create()
    $p = Start-InputProcess $psi
    try { [Hopover.JobObject]::Assign($handle, $p.Handle) }
    catch { try { $p.Kill() } catch { }; [Hopover.JobObject]::Close($handle); throw }
    Send-ProcessPassword $p $Password
    [pscustomobject]@{ Process = $p; Handle = $handle }
}

# ---------------------------------------------------------------------------
# Administrator rights: a job runs as the user who started it, so what it writes belongs to them.
# The steps that need administrator rights run in one elevated helper, Invoke-AdminSteps.ps1,
# started through the administrator prompt (UAC) once per job. It writes to the job's event log.
# ---------------------------------------------------------------------------

# The steps of each kind of job that need administrator rights. A Restore's two are its elevated
# passes, before the apps and after them (Restore.ps1 -Pass first, -Pass last).
$JobAdminSteps = @{ backup = @('drivers'); restore = @('admin-first', 'admin-last') }

# The kinds of job that unpack a Backup into its copy and work from it: a Restore, and an Open
# (Restore-Backup.ps1 -OpenOnly), which unpacks it so what comes back can be chosen first.
$CopyJobKinds = @('restore', 'open')

# Points this process, and every process it starts, at the user's options file. The helper runs as
# whoever approved the administrator prompt, possibly another account with Options of its own, so
# it is handed the user's file and reads only that.
function Use-UserOptions([string]$OptionsFile) { if ($OptionsFile) { $env:HOPOVER_OPTIONS = $OptionsFile } }

# Runs $Steps in the elevated helper, and waits for it. The helper puts each step's files in
# $StagingDir, reads the user's Options and the data folder $DataDir, and ends if this process
# does (a stopped job). Its window closes when it ends, so it writes what its steps printed to Log
# too: beside the job's event log, or in this user's TEMP. $AdminHelper, for tests, is a script
# run in its place without the prompt. Ran is false when the prompt was declined (or the helper
# couldn't start: Reason says why). Ran says the helper ran, not that its steps did: Done lists the
# steps whose folder it left in $StagingDir.
function Invoke-AdminHelper {
    [CmdletBinding(PositionalBinding = $false)]
    param(
        [Parameter(Mandatory)][string[]]$Steps,
        [Parameter(Mandatory)][string]$DataDir,
        [Parameter(Mandatory)][string]$StagingDir,
        [string]$EventLog,
        [string]$AdminHelper
    )
    $helper = Start-AdminHelper -Steps $Steps -DataDir $DataDir -StagingDir $StagingDir -EventLog $EventLog -AdminHelper $AdminHelper
    if (-not $helper.Ran) { return $helper }
    return (Wait-AdminHelper $helper)
}

# Starts the elevated helper as Invoke-AdminHelper does, without waiting for it: Windows asks for
# the rights now. With -Signals (a folder) and -MigrationRoot (a Restore's unpacked copy) it holds
# each step until Invoke-HeldAdminStep says it's due; -After carries a Restore's first pass on
# after that step, and -RestartAfter (for tests) acts as though that step needed a restart. Ran is
# false when the prompt was declined, or the helper couldn't start (Reason says why).
function Start-AdminHelper {
    [CmdletBinding(PositionalBinding = $false)]
    param(
        [Parameter(Mandatory)][string[]]$Steps,
        [Parameter(Mandatory)][string]$DataDir,
        [Parameter(Mandatory)][string]$StagingDir,
        [string]$MigrationRoot,
        [string]$Signals,
        [string]$EventLog,
        [string]$AdminHelper,
        [string]$After,
        [string]$RestartAfter
    )
    $helperScript = if ($AdminHelper) { $AdminHelper } else { Join-Path $ToolRoot 'Invoke-AdminSteps.ps1' }
    $log = if ($EventLog) { Join-Path (Split-Path -Parent $EventLog) 'admin-steps.log' } else { Join-Path $env:TEMP "hopover-admin-steps-$(Get-Date -Format 'yyyyMMdd-HHmmss').log" }
    $arguments = @('-Steps', ($Steps -join ','), '-DataDir', $DataDir, '-StagingDir', $StagingDir,
        '-OptionsFile', (Get-OptionsPath), '-JobPid', $PID, '-LogFile', $log)
    if ($EventLog) { $arguments += @('-EventLog', $EventLog) }
    if ($MigrationRoot) { $arguments += @('-MigrationRoot', $MigrationRoot) }
    if ($After) { $arguments += @('-After', $After) }
    if ($RestartAfter) { $arguments += @('-RestartAfter', $RestartAfter) }
    if ($Signals) {
        New-Item -ItemType Directory -Path $Signals -Force | Out-Null
        $arguments += @('-Signals', $Signals)
    }
    $psi = New-ScriptStartInfo $helperScript $arguments
    if ($AdminHelper) {
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
    } else {
        $psi.UseShellExecute = $true
        $psi.Verb = 'runas'
        $psi.WindowStyle = [System.Diagnostics.ProcessWindowStyle]::Minimized
    }
    # 1223 (ERROR_CANCELLED) is what Windows gives when the prompt is declined.
    try { $p = [System.Diagnostics.Process]::Start($psi) }
    catch {
        $e = $_.Exception.GetBaseException()
        $reason = if ($e -is [System.ComponentModel.Win32Exception] -and $e.NativeErrorCode -eq 1223) { '' } else { $e.Message }
        return [pscustomobject]@{ Ran = $false; ExitCode = $null; Reason = $reason; Log = $null; Done = @() }
    }
    # The tests' stand-in declines the prompt by exiting at once with the same error.
    if ($AdminHelper -and $p.WaitForExit(1500) -and $p.ExitCode -eq 1223) {
        $p.Dispose()
        return [pscustomobject]@{ Ran = $false; ExitCode = 1223; Reason = ''; Log = $null; Done = @() }
    }
    [pscustomobject]@{ Ran = $true; Process = $p; Steps = $Steps; StagingDir = $StagingDir; Signals = $Signals; Log = $log; ExitCode = $null; Reason = ''; Done = @() }
}

# Waits for a helper Start-AdminHelper started to end. Done lists the steps whose folder it left in
# the staging folder, or with -Signals the steps it said it finished.
function Wait-AdminHelper($Helper) {
    try {
        $Helper.Process.WaitForExit()
        $exit = $Helper.Process.ExitCode
    } finally { $Helper.Process.Dispose() }
    if ($exit -eq 1223) { return [pscustomobject]@{ Ran = $false; ExitCode = $exit; Reason = ''; Log = $null; Done = @() } }
    $done = if ($Helper.Signals) { @($Helper.Steps | Where-Object { Test-Path -LiteralPath (Join-Path $Helper.Signals "done-$_") }) }
            else { @($Helper.Steps | Where-Object { Test-Path -LiteralPath (Join-Path $Helper.StagingDir $_) -PathType Container }) }
    [pscustomobject]@{ Ran = $true; ExitCode = $exit; Reason = ''; Log = $Helper.Log; Done = $done }
}

# Lets a held step of the helper run, and waits for it: its exit code, or $null when the helper
# ended without running it. A Restore waits as long as its step takes (installing apps can take an
# hour); -TimeoutSeconds, for tests, gives up after that long, and throws.
function Invoke-HeldAdminStep($Helper, [string]$Step, [int]$TimeoutSeconds = 0) {
    $done = Join-Path $Helper.Signals "done-$Step"
    [IO.File]::WriteAllText((Join-Path $Helper.Signals "go-$Step"), '')
    $deadline = if ($TimeoutSeconds -gt 0) { (Get-Date).AddSeconds($TimeoutSeconds) } else { [datetime]::MaxValue }
    while (-not (Test-Path -LiteralPath $done)) {
        if ($Helper.Process.HasExited) { if (Test-Path -LiteralPath $done) { break }; return $null }
        if ((Get-Date) -gt $deadline) { throw "The helper didn't finish $Step within $TimeoutSeconds seconds." }
        Start-Sleep -Milliseconds 250
    }
    for ($try = 0; $try -lt 20; $try++) {
        try { return [int](Get-Content -LiteralPath $done -Raw -ErrorAction Stop).Trim() } catch { Start-Sleep -Milliseconds 100 }
    }
    # It ran, but how it went can't be read: say there was a problem rather than that it went well.
    return 1
}

# Tells a helper holding steps that none of the rest are coming.
function Stop-HeldAdminSteps($Helper) { if ($Helper -and $Helper.Signals) { [IO.File]::WriteAllText((Join-Path $Helper.Signals 'quit'), '') } }

# Runs a step's script in a process of its own, in a kill-on-close job object, with what it prints
# going to $LogFile as well as this window once it ends. Returns the running step: Wait-StepProcess
# waits for it.
function Start-StepProcess([string]$ScriptPath, [string[]]$Arguments, [string]$LogFile) {
    $psi = New-ScriptStartInfo $ScriptPath $Arguments
    Start-CapturedProcess $psi $LogFile
}

# The native picker needs an STA in Windows PowerShell even when the server uses PowerShell 7.
function Start-PickerProcess([string]$ScriptPath, [string]$Kind, [string]$Start) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $psi.Arguments = Join-ProcessArguments @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', $ScriptPath, '-Kind', $Kind)
    $psi.EnvironmentVariables['HOPOVER_PICK_START'] = $Start
    Start-CapturedProcess $psi
}

# Drain both pipes while the child runs. Closing the server closes the job handle too.
function Start-CapturedProcess($psi, [string]$LogFile) {
    Initialize-JobObjectType
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = $Utf8
    $psi.StandardErrorEncoding = $Utf8
    $handle = [Hopover.JobObject]::Create()
    $p = $null
    try {
        $p = [System.Diagnostics.Process]::Start($psi)
        [Hopover.JobObject]::Assign($handle, $p.Handle)
    } catch {
        if ($p) { try { $p.Kill() } catch { }; $p.Dispose() }
        [Hopover.JobObject]::Close($handle)
        throw
    }
    [pscustomobject]@{ Process = $p; Handle = $handle; Out = $p.StandardOutput.ReadToEndAsync(); Err = $p.StandardError.ReadToEndAsync(); Log = $LogFile }
}

# Waits for a step started by Start-StepProcess, ending it early when & $Abandon says to. Returns
# its exit code, or $null when it was ended. Either way, what it printed is shown and logged.
function Wait-StepProcess($Step, [scriptblock]$Abandon) {
    while (-not $Step.Process.WaitForExit(500)) {
        if (& $Abandon) { Stop-JobProcess $Step; return $null }
    }
    if ($Step.Out.Wait(10000) -and $Step.Err.Wait(10000)) {
        $text = $Step.Out.Result + $Step.Err.Result
        if ($text) { Write-Host $text.TrimEnd() }
        if ($Step.Log) { [IO.File]::AppendAllText($Step.Log, $text, $Utf8) }
    }
    $exit = $Step.Process.ExitCode
    Close-JobProcess $Step
    return $exit
}

# Ends a job's processes, all of them, and waits for its own to exit.
function Stop-JobProcess($Running) {
    [Hopover.JobObject]::Terminate($Running.Handle)
    try { [void]$Running.Process.WaitForExit(10000) } catch { }
    [Hopover.JobObject]::Close($Running.Handle)
}

# Lets go of a job whose process has exited.
function Close-JobProcess($Running) { [Hopover.JobObject]::Close($Running.Handle) }
