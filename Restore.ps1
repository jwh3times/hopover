<#
    Restore.ps1
    Sets up the new PC from a Backup (-Backup <file>.hopover.7z, made by New-Backup.ps1), or from
    the data folder (settings\, winget export, plan) and the migration drive (<migrationRoot>:
    extras archives and drivers). Every step is safe to rerun.

        powershell -ExecutionPolicy Bypass -File .\Restore.ps1 -Backup "E:\Laptop 2026-11-27.hopover.7z"

    With -Backup it asks for the Backup's password (or reads it from a pipe), refuses a wrong one
    or a Backup made by a newer Hopover before unpacking anything, then unpacks it to
    %LOCALAPPDATA%\Hopover\restore\<Backup name> and restores from there. A rerun reuses that
    copy. -DryRun unpacks it too, and changes nothing else.

    Steps that need admin run only from an elevated prompt; the rest run only
    from a normal prompt (so repos and config end up owned by you, not by
    Administrators). Run it both ways; the order between them doesn't matter
    except that app data under Program Files needs the app installed first.

        # 1. elevated: drivers, Wi-Fi, drive letters, machine prefs, Chocolatey, machine env, hosts
        powershell -ExecutionPolicy Bypass -File .\Restore.ps1
        # 2. normal: winget apps, Wi-Fi again (keeps what's there), Your files, env, git, repos, dev tools, VS Code, Terminal, Claude, Codex, app data
        powershell -ExecutionPolicy Bypass -File .\Restore.ps1
        # 3. elevated again once apps are installed: app data under Program Files
        powershell -ExecutionPolicy Bypass -File .\Restore.ps1 -Steps app-data

    Options:
        -Steps a,b      run only these steps (see -List); runs them even if the plan turns them off
        -DryRun         report what would change, change nothing
        -NoOverwrite    leave existing config files alone (default: back them up, then replace)
        -List           list the steps, with their groups, and exit (-AsJson for lib\Plan.ps1)
        -IgnorePlan     restore everything, ignoring restore-plan.json

    For Restore on Hopover's page (Restore-Backup.ps1), which runs it three times with one
    administrator prompt:
        -Pass first     elevated, before the apps: this prompt's steps but app-data
        -Pass user      as you: this prompt's steps
        -Pass last      elevated, once the apps are installed: app-data only
        -EventLog       append each step's progress to this job event log (lib\Jobs.ps1)
        -TodoFile       write what's left for you to do here, as message codes (lib\Todo.ps1)
        -RestartFile    when a step needs Windows to restart, write { step, why } here
        -After <step>   carry on after this step, as the page does after a restart
        -RestartAfter   for tests: act as though this step needed Windows to restart
    Each pass keeps to the plan, and says nothing about running again from another prompt.

    When a step needs Windows to restart (a driver or a Windows feature says so, or an installer
    exits with 3010), the run stops after it: restart, then restore again. Every step is safe to
    run again, and Restore on Hopover's page carries on by itself after you sign in.

    <data>\restore-plan.json (written by Show-RestorePlan.ps1) lists steps and
    items to skip. Anything it doesn't list is restored.
#>

[CmdletBinding(PositionalBinding = $false)]
param(
    # A Backup to restore from (<name>.hopover.7z, or a split one's .001), instead of -DataDir and -MigrationRoot.
    [string]$Backup,
    [string[]]$Steps = @('all'),
    # Data folder (default: $env:HOPOVER_DATA, else .\data).
    [string]$DataDir,
    # Defaults: migrationRoot and devRoot from the Options.
    [string]$MigrationRoot,
    [string]$DevRoot,
    [switch]$DryRun,
    [switch]$NoOverwrite,
    [switch]$List,
    [switch]$AsJson,
    [string]$Plan,
    [switch]$IgnorePlan,
    [ValidateSet('', 'first', 'user', 'last')][string]$Pass = '',
    [string]$EventLog,
    [string]$TodoFile,
    [string]$RestartFile,
    [string]$After,
    [string]$RestartAfter,
    # Tests keep transcripts with the rest of their scratch files.
    [string]$LogDir = $env:USERPROFILE,
    # For tests: Your files' folders on this PC (name -> path; default Get-UserFolders)...
    [System.Collections.IDictionary]$UserFolders,
    # ...netsh, or a stand-in for it (tests\fixtures\Stub-Netsh.ps1)...
    [string]$Netsh = 'netsh',
    # ...whether this PC has a Wi-Fi adapter (default Test-WifiAdapter in lib\Common.ps1)...
    [scriptblock]$WifiAdapter = { Test-WifiAdapter },
    # ...and how Chrome and Edge look here: installed, running, and their user data folders
    # (default Get-BrowserState in lib\Browsers.ps1).
    [scriptblock]$BrowserState = { Get-BrowserState },
    # How long to wait for Docker's answers (Invoke-Docker in lib\Common.ps1); tests wait less.
    [int]$DockerSeconds = 30
)

$ErrorActionPreference = 'Continue'
$Steps = @($Steps | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim().ToLower() } | Where-Object { $_ })
$scriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
. (Join-Path $scriptDir 'lib\Common.ps1')
. (Join-Path $scriptDir 'lib\Browsers.ps1')
# Opening a Backup (-Backup), and Start-InputProcess for claude mcp add-json's standard input.
. (Join-Path $scriptDir 'lib\Backup.ps1')

# From a Backup: check it opens and is one this Hopover can read, unpack it (or reuse the copy a
# previous run unpacked), and restore from that copy as a data folder plus migration root. A dry
# run with no copy to reuse unpacks into a temporary folder and removes it at the end: the copy
# holds the Backup's files unencrypted.
$dryRunCopy = $null
$unpackedCopy = $null
function Remove-DryRunCopy {
    if ($script:dryRunCopy -and (Test-Path -LiteralPath $script:dryRunCopy)) { Remove-Item -LiteralPath $script:dryRunCopy -Recurse -Force -ErrorAction SilentlyContinue }
}
trap { Remove-DryRunCopy; break }
if ($Backup -and -not $List) {
    if ($DataDir -or $MigrationRoot) { Write-Host '-Backup restores from the Backup itself; leave out -DataDir and -MigrationRoot.' -ForegroundColor Red; exit 1 }
    try {
        $sevenZip = Get-SevenZip
        $backupPassword = $null
        $checked = Read-BackupManifest -Path $Backup -SevenZip $sevenZip
        if ($checked.Result -eq 'password-needed') {
            $backupPassword = Read-BackupPassword "Password for $(Get-BackupName $Backup)"
            $checked = Read-BackupManifest -Path $Backup -Password $backupPassword -SevenZip $sevenZip
        }
        if ($checked.Result -ne 'ok') { throw $checked.Message }
        $madeOn = if ($checked.Manifest.created) { ([datetime]$checked.Manifest.created).ToLocalTime().ToString('yyyy-MM-dd HH:mm') } else { 'an unknown date' }
        Write-Host "Backup: $Backup (made on $($checked.Manifest.computerName), $madeOn)" -ForegroundColor Cyan
        $folder = Get-UnpackedBackup $Backup $checked
        if ($folder) {
            Write-Host "  already unpacked in $folder" -ForegroundColor Cyan
        } elseif ($DryRun) {
            $dryRunCopy = Join-Path ([IO.Path]::GetTempPath()) "hopover-dryrun-$PID"
            $folder = (Expand-Backup -Path $Backup -Password $backupPassword -RestoreRoot $dryRunCopy -Checked $checked -SevenZip $sevenZip).Folder
            Write-Host "  unpacked for this dry run to $folder (removed at the end)" -ForegroundColor Cyan
        } else {
            $folder = (Expand-Backup -Path $Backup -Password $backupPassword -Checked $checked -SevenZip $sevenZip).Folder
            Write-Host "  unpacked to $folder" -ForegroundColor Cyan
        }
    } catch {
        Remove-DryRunCopy
        Write-Host "$($_.Exception.Message) Nothing was restored." -ForegroundColor Red
        exit 1
    }
    $unpackedCopy = if ($dryRunCopy) { $null } else { $folder }
    $DataDir = Join-Path $folder 'data'
    $MigrationRoot = $folder
}

$DataDir  = Resolve-DataDir $DataDir
$Config   = Get-Options $DataDir
if (-not $MigrationRoot) { $MigrationRoot = Expand-ConfigPath $Config.migrationRoot }
if (-not $MigrationRoot) { $MigrationRoot = '(migrationRoot not set in the Options)' }
if (-not $DevRoot) { $DevRoot = Expand-ConfigPath $Config.devRoot }
$S        = Join-Path $DataDir 'settings'
# A Backup's passwords and keys, when it holds them: the secret environment variables' values,
# and the originals of the exports that were redacted (Get-SecretsDir in lib\Common.ps1).
$Secrets  = Get-SecretsDir $DataDir
$LinuxSource = if (-not $List) { Get-LinuxSource $DataDir }
$Extras   = Join-Path $MigrationRoot 'extras'
$Tar      = Join-Path $env:windir 'System32\tar.exe'
$Stamp    = Get-Date -Format 'yyyyMMdd-HHmmss'
$IsAdmin  = Test-IsAdmin
$Results  = New-Object System.Collections.Generic.List[object]
$Manual   = New-Object System.Collections.Generic.List[string]
$script:TodoList = New-Object System.Collections.Generic.List[object]

# Something only you can do: printed at the end, and with -TodoFile kept for the page's to-do list
# as a message code and its details (the page's string table words it), with the step it came from
# and whether it ran elevated. -Finish marks one that waits on you opening or installing something:
# once you have, running that step again finishes it ("I've opened it, finish it" on the page).
# The list is named by its scope: PowerShell looks names up through the callers, and a step's own
# $todo would hide it.
$script:CurrentStep = $null
# -AsUser: an item of a step that runs in both prompts, whose finish runs it again as the user
# (Restore-Backup.ps1 -Only runs only app-data again with administrator rights).
function Add-Todo([string]$Code, $Details, [string]$Text, [switch]$Finish, [switch]$AsUser) {
    $Manual.Add($Text)
    $script:TodoList.Add([ordered]@{ code = $Code; details = $(if ($null -ne $Details) { $Details } else { @{} }); text = $Text
        step = $script:CurrentStep; elevated = ([bool]$IsAdmin -and -not $AsUser); finish = [bool]$Finish })
}

# A step that needs Windows to restart before what follows it can work says why (a message code's
# detail: drivers, features, installer). The run stops after that step.
$script:RestartWhy = $null
function Request-Restart([string]$Why) { if (-not $DryRun) { $script:RestartWhy = $Why } }
if ($EventLog) { . (Join-Path $scriptDir 'lib\Jobs.ps1') }
function Send-Event { if ($EventLog) { Add-JobEvent -Path $EventLog @args } }

# ---------------------------------------------------------------------------
# Restore plan: steps and items to skip, by group id and key (see Show-RestorePlan.ps1).
# ---------------------------------------------------------------------------
if (-not $Plan) { $Plan = Join-Path $DataDir 'restore-plan.json' }
$PlanData = $null
if (-not $IgnorePlan -and (Test-Path -LiteralPath $Plan)) { $PlanData = Read-JsonFile $Plan }
$PlanSkip = @{}
$PlanSkipSteps = @()
if ($PlanData) {
    $PlanSkipSteps = @(@($PlanData.SkipSteps) | Where-Object { $_ } | ForEach-Object { ([string]$_).ToLower() })
    # A plan written by hand may have no Skip: its properties are then $null, not an empty list.
    foreach ($g in @($PlanData.Skip.PSObject.Properties | Where-Object { $_ })) {
        $set = New-Object 'System.Collections.Generic.HashSet[string]' -ArgumentList ([StringComparer]::OrdinalIgnoreCase)
        foreach ($v in @($g.Value)) { if ($null -ne $v) { [void]$set.Add([string]$v) } }
        $PlanSkip[$g.Name] = $set
    }
}
$script:PlanHits = 0

# False when the plan skips this item (and counts it for the step's summary).
function Test-Planned([string]$Group, [string]$Key) {
    $set = $PlanSkip[$Group]
    if ($set -and $set.Contains($Key)) { $script:PlanHits++; return $false }
    return $true
}

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
function Write-Step([string]$Text) { Write-Host "  $Text" }

# Runs a change, or just reports it under -DryRun. Returns $true if it ran (or would run).
function Invoke-Change([string]$What, [scriptblock]$Do) {
    if ($DryRun) { Write-Host "  would: $What" -ForegroundColor DarkCyan; return $true }
    Write-Host "  $What" -ForegroundColor Gray
    # Out-Host shows the command's output live and keeps it out of the return value.
    try { & $Do | Out-Host; return $true } catch { Write-Host "    failed: $($_.Exception.Message)" -ForegroundColor Yellow; return $false }
}

function Test-Tool([string]$Name) { [bool](Get-Command $Name -ErrorAction SilentlyContinue) }

# Adds the user MCP server $Name with `claude mcp add-json <name> - --scope user`, $Json on its
# standard input as UTF-8 with no BOM, so no cmd.exe reads the values (the npm claude is a .cmd).
# What claude prints may hold them, so it is read and dropped. Returns claude's exit code.
function Add-McpServerJson([string]$Name, [string]$Json) {
    # claude.exe (the native installer) or claude.cmd (npm), never npm's claude.ps1 or its sh script.
    $claude = @(Get-Command claude -CommandType Application -All -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in '.exe', '.cmd', '.bat' })[0]
    if (-not $claude) { return 127 }
    $si = New-Object System.Diagnostics.ProcessStartInfo
    $si.FileName = $claude.Source
    $si.Arguments = "mcp add-json $Name - --scope user"
    $si.RedirectStandardOutput = $true
    $si.RedirectStandardError = $true
    $si.CreateNoWindow = $true
    $p = Start-InputProcess $si
    $err = $p.StandardError.ReadToEndAsync()
    $out = $p.StandardOutput.ReadToEndAsync()
    try {
        $bytes = $Utf8.GetBytes($Json)
        $p.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length)
        $p.StandardInput.BaseStream.Flush()
        $p.StandardInput.Close()
    } catch [System.IO.IOException] { }
    [void]$out.Result; [void]$err.Result
    $p.WaitForExit()
    $exit = $p.ExitCode
    $p.Dispose()
    return $exit
}

# Reload PATH so tools installed earlier in this run are found.
function Update-SessionPath {
    $env:Path = ([Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User'))
}

# PS 5.1 returns a top-level JSON array as one object; this always yields the elements.
function Read-Json([string]$Path) { Read-JsonFile $Path }
function Read-JsonArray([string]$Path) { $p = Read-Json $Path; if ($null -eq $p) { return @() }; return @($p | ForEach-Object { $_ }) }

# The original of an export the settings export redacted, kept with the Backup's passwords and
# keys at the same path under settings\, or $null.
function Get-SecretCopy([string]$Rel) {
    if (-not $Secrets) { return $null }
    $copy = Join-Path $Secrets "settings\$Rel"
    if (Test-Path -LiteralPath $copy -PathType Leaf) { return $copy }
    return $null
}

# A credential helper is scoped to its section, including a per-host credential section.
# Leave paths to Linux programs and files in the reference copy.
function ConvertFrom-LinuxGitConfig([string]$Path) {
    $section = ''
    $skipSection = $false
    $lines = foreach ($line in Read-TextLines $Path) {
        if ($line -match '^\s*\[([^\s\]"]+)') {
            $section = $Matches[1]
            $skipSection = $section -eq 'includeIf' -and $line -match 'gitdir(/i)?:/'
        }
        if ($skipSection) { continue }
        if ($section -eq 'credential' -and $line -match '^\s*helper\s*=') { '    helper = manager'; continue }
        if ($section -eq 'core' -and $line -match '^\s*excludesfile\s*=') { '    excludesfile = ~/.gitignore_global'; continue }
        if ($line -match '=\s*"?/(usr|home|bin|etc|opt|run|var|snap|tmp)/') { continue }
        $line
    }
    return ($lines -join "`n") + "`n"
}

# Copies one config file: identical -> nothing; existing -> backed up then replaced (or kept with -NoOverwrite).
# An export the Backup also holds whole, with its passwords and keys, is copied from that original.
function Copy-Config([string]$Src, [string]$Dst) {
    # Plan keys for files are paths under settings\ with forward slashes. The original is there
    # even when the leak scan took the redacted copy out.
    $rel = if ($Src.StartsWith($S + '\', [StringComparison]::OrdinalIgnoreCase)) { $Src.Substring($S.Length + 1) } else { $null }
    $whole = if ($rel) { Get-SecretCopy $rel } else { $null }
    if (-not $whole -and -not (Test-Path -LiteralPath $Src -PathType Leaf)) { return 'missing' }
    if ($rel) {
        if (-not (Test-Planned 'files' $rel.Replace('\', '/'))) { return 'skipped by plan' }
        if ($whole) { $Src = $whole }
    }
    $note = ''
    $converted = $null
    if ($LinuxSource -and $rel -eq 'dev\gitconfig') {
        $converted = ConvertFrom-LinuxGitConfig $Src
        $reference = "$Dst.linux"
        if (-not (Test-Path -LiteralPath $reference)) {
            [void](Invoke-Change "keep Linux Git settings in $reference" { [IO.File]::Copy($Src, $reference) })
        }
    } elseif ($LinuxSource -and ($Src -like '*.sh' -or ($Src -like '*.json' -and
        [IO.File]::ReadAllText($Src) -match '"/(home|usr|bin|etc|opt|snap)/'))) {
        $Dst += '.linux'
        Add-Todo 'todo-linux-reference' @{ file = $Dst } "Review Linux settings in $Dst."
    }
    if ((Get-Content -LiteralPath $Src -Raw -ErrorAction SilentlyContinue) -match '<redacted') { $note = ' (has <redacted> values to fill in)' }
    if (Test-Path -LiteralPath $Dst -PathType Leaf) {
        if ($null -ne $converted) {
            if ($converted -ceq [IO.File]::ReadAllText($Dst)) { return 'same' }
        } elseif ((Get-FileHash -LiteralPath $Src).Hash -eq (Get-FileHash -LiteralPath $Dst).Hash) { return 'same' }
        if ($NoOverwrite) { return 'kept existing' }
        [void](Invoke-Change "back up $Dst" { Copy-Item -LiteralPath $Dst -Destination "$Dst.pre-restore-$Stamp" -Force })
    }
    [void](Invoke-Change "copy $(Split-Path -Leaf $Src) -> $Dst$note" {
        New-Item -ItemType Directory -Path (Split-Path -Parent $Dst) -Force | Out-Null
        if ($null -ne $converted) { [IO.File]::WriteAllText($Dst, $converted, $Utf8) }
        else { Copy-Item -LiteralPath $Src -Destination $Dst -Force }
    })
    return "copied$note"
}

function Copy-ConfigDir([string]$SrcDir, [string]$DstDir) {
    if (-not (Test-Path -LiteralPath $SrcDir -PathType Container)) { return 0 }
    $n = 0
    foreach ($f in @(Get-ChildItem -LiteralPath $SrcDir -Recurse -File)) {
        $r = Copy-Config $f.FullName (Join-Path $DstDir $f.FullName.Substring($SrcDir.TrimEnd('\').Length + 1))
        if ($r -like 'copied*') { $n++ }
    }
    return $n
}

function Get-ExtrasItems {
    $m = Read-Json (Join-Path $Extras 'manifest.json')
    if ($null -eq $m) { return @() }
    return @($m.Items | ForEach-Object { $_ })
}
# The extras items there are to restore. A scan (Measure-Backup.ps1) lists what a Back up would
# archive as "listed": a dry run of one previews restoring those too, and a real run never would.
$ArchivedStatus = if ($DryRun) { @('ok', 'PARTIAL', 'listed') } else { @('ok', 'PARTIAL') }

# File lists use the same Unicode ZIP reader as Your files. Keep tar for whole folders and patches.
function Expand-Extra([string]$Zip, [string]$Into, [switch]$FileList) {
    return (Invoke-Change "extract $(Split-Path -Leaf $Zip) -> $Into" {
        if ($FileList) {
            [void](Expand-FolderZip $Zip $Into)
            return
        }
        & $Tar -x -k -f $Zip -C $Into 2>&1 | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] -and $_.ToString() -notmatch 'File exists|Already exists' } |
            Select-Object -First 3 | ForEach-Object { Write-Host "    tar: $_" -ForegroundColor Yellow }
    })
}

# ---------------------------------------------------------------------------
# Steps
# ---------------------------------------------------------------------------
$StepList = @(
@{ Name = 'drivers'; Admin = $true; Text = 'Install exported drivers'; Run = {
    $dir = Join-Path $MigrationRoot 'drivers'
    if (-not @(Get-ChildItem -LiteralPath $dir -Recurse -Filter *.inf -ErrorAction SilentlyContinue).Count) { return "skipped: no drivers in $dir" }
    [void](Invoke-Change "pnputil /add-driver $dir\*.inf /subdirs /install" {
        pnputil /add-driver "$dir\*.inf" /subdirs /install | Select-Object -Last 4 | ForEach-Object { Write-Host "    $_" }
        # 3010: ERROR_SUCCESS_REBOOT_REQUIRED, a driver that finishes installing after a restart.
        if ($LASTEXITCODE -eq 3010) { Request-Restart 'drivers' }
    })
    Add-Todo 'todo-drivers' @{} 'Drivers: install current GPU and chipset drivers from the vendors; the exported copies are a fallback.'
    'done' } }

@{ Name = 'wifi'; Admin = $null; Text = 'Wi-Fi networks, with their keys, for every user'; Run = {
    # Early in the first pass, after the drivers (the adapter's may be among them), so the PC is
    # online before the apps install. Adding a network needs no administrator rights, so it runs as
    # the user too: there it keeps what the first pass added, and its to-do item's finish runs it
    # again as the user.
    $item = @(Get-ExtrasItems | Where-Object { $_.Name -eq 'wifi' -and $_.File -and $_.Status -in $ArchivedStatus } | Where-Object { Test-Planned 'extras' $_.Name })[0]
    if (-not $item) { return "skipped: no Wi-Fi networks in $Extras\manifest.json" }
    $skip = @(@($item.Networks) | Where-Object { $_ -and -not $_.LeftOut } | ForEach-Object { [string]$_.Name } | Where-Object { -not (Test-Planned 'wifi' $_) })
    # A scan's item has no archive yet: a dry run of one only says what it would add.
    $r = Add-WifiNetworks (Join-Path $Extras $item.File) $item.Networks -Skip $skip -DryRun:$DryRun -Netsh $Netsh -HasAdapter $WifiAdapter
    if ($r.NoAdapter) {
        Add-Todo 'todo-wifi-no-adapter' @{ names = @($r.Wanted) } "Wi-Fi: this PC has no working Wi-Fi adapter yet. Install its driver, then restore again to add: $($r.Wanted -join ', ')." -Finish -AsUser
        return 'skipped: no Wi-Fi adapter'
    }
    if ($r.Failed.Count) {
        Add-Todo 'todo-wifi-by-hand' @{ names = @($r.Failed) } "Wi-Fi: join these networks by hand, since Windows didn't take them: $($r.Failed -join ', ')." -AsUser
    }
    $verb = if ($DryRun) { 'would add' } else { 'added' }
    "$verb $($r.Added.Count) network(s)$(if ($r.Kept.Count) { "; $($r.Kept.Count) already there, kept" })$(if ($r.Failed.Count) { "; $($r.Failed.Count) failed" })" } }

@{ Name = 'drive-letters'; Admin = $true; Text = 'Reassign drive letters by label'; Run = {
    $saved = Read-JsonArray (Join-Path $S 'windows\drives.json')
    if (-not $saved.Count) { return 'skipped: no drives.json' }
    $msgs = @()
    foreach ($d in $saved) {
        if (-not $d.Label -or $d.Letter -eq 'C') { continue }
        if (-not (Test-Planned 'drive-letters' $d.Label)) { continue }
        $vol = @(Get-Volume | Where-Object { $_.FileSystemLabel -eq $d.Label })
        if ($vol.Count -ne 1) { $msgs += "$($d.Label): $($vol.Count) volumes with that label"; continue }
        $cur = [string]$vol[0].DriveLetter
        if ($cur -eq $d.Letter) { continue }
        if (Get-Volume -DriveLetter $d.Letter -ErrorAction SilentlyContinue) { $msgs += "$($d.Label): $($d.Letter): is taken"; continue }
        $part = if ($cur) { Get-Partition -DriveLetter $cur -ErrorAction SilentlyContinue } else { $null }
        if ($part) {
            [void](Invoke-Change "$($d.Label): ${cur}: -> $($d.Letter):" { $part | Set-Partition -NewDriveLetter $d.Letter })
        } else {
            # Dynamic (LDM) volumes have no basic partition; diskpart can still assign the letter.
            $dp = Join-Path $env:TEMP "letter-$($d.Letter).txt"
            $sel = if ($cur) { "select volume $cur" } else { "select volume `"$($d.Label)`"" }
            [void](Invoke-Change "$($d.Label): assign $($d.Letter): with diskpart" {
                [IO.File]::WriteAllText($dp, "$sel`r`nassign letter=$($d.Letter)`r`n")
                diskpart /s $dp | Select-Object -Last 2 | ForEach-Object { Write-Host "    $_" }
            })
        }
    }
    if ($msgs.Count) { 'partly: ' + ($msgs -join '; ') } else { 'done' } } }

@{ Name = 'prefs'; Admin = $null; Text = 'Windows preferences (user part normally, machine part elevated)'; Run = {
    if (-not (Test-Path -LiteralPath (Join-Path $S 'windows\preferences.json'))) { return 'skipped: no preferences.json' }
    # Registry keys are "Path|Name"; features are passed as "feature:Name".
    $skip = @()
    if ($PlanSkip['prefs'])    { $skip += @($PlanSkip['prefs']) }
    if ($PlanSkip['features']) { $skip += @($PlanSkip['features'] | ForEach-Object { "feature:$_" }) }
    $script:PlanHits += $skip.Count
    if ($DryRun) { Write-Host '  would: Set-WindowsPreferences.ps1 -Apply' -ForegroundColor DarkCyan; return 'dry run' }
    $applied = & (Join-Path $scriptDir 'Set-WindowsPreferences.ps1') -Apply -Dir (Join-Path $S 'windows') -Skip $skip
    if (@($applied | Where-Object { $_.RestartNeeded }).Count) { Request-Restart 'features' }
    'done' } }

@{ Name = 'winget'; Admin = $false; Text = 'Install apps with winget'; Run = {
    if ($LinuxSource) {
        $installed = 0
        $manualApps = 0
        foreach ($app in Get-WindowsApps $LinuxSource) {
            if (-not (Test-Planned 'linux-packages' $app.Key)) { continue }
            $detail = $app.Detail
            if ($app.Id) {
                $ok = Invoke-Change "winget install --id $($app.Id) --exact" {
                    winget install --id $app.Id --exact --source winget --accept-package-agreements --accept-source-agreements --disable-interactivity
                    if ($LASTEXITCODE -in 3010, -1978334967, -1978334966) { Request-Restart 'installer' }
                    elseif ($LASTEXITCODE -ne 0) { throw 'Check whether the app is already installed.' }
                }
                if ($ok) { $installed++; continue }
                $detail = "Check whether $($app.Id) is installed, then install it by hand if needed."
            }
            $manualApps++
            Add-Todo 'todo-windows-app' @{ app = $app.Name; detail = $detail } "$($app.Name): $detail"
        }
        Update-SessionPath
        return "$installed app(s) with winget, $manualApps to check by hand"
    }
    if (-not (Test-Tool winget)) { return 'FAILED: winget missing; install App Installer from the Microsoft Store' }
    $file = Join-Path $DataDir 'winget-packages.json'
    if (-not (Test-Path -LiteralPath $file)) { return "skipped: no $file (run Catalog-InstalledApps.ps1 on the old PC)" }
    if ($PlanSkip['winget'] -and $PlanSkip['winget'].Count) {
        # winget import takes a file, so write a copy without the skipped apps.
        $w = Read-JsonFile $file
        $kept = 0
        foreach ($src in @($w.Sources)) {
            $src.Packages = @(@($src.Packages) | Where-Object { Test-Planned 'winget' $_.PackageIdentifier })
            $kept += $src.Packages.Count
        }
        if (-not $kept) { return 'skipped: every app is unticked in the plan' }
        $w.Sources = @(@($w.Sources) | Where-Object { @($_.Packages).Count })
        $file = Join-Path $env:TEMP "winget-plan-$Stamp.json"
        [IO.File]::WriteAllText($file, (ConvertTo-Json -InputObject $w -Depth 10), $Utf8)
    }
    [void](Invoke-Change "winget import $(Split-Path -Leaf $file) (already-installed apps are skipped)" {
        winget import -i $file --accept-package-agreements --accept-source-agreements --disable-interactivity | Tee-Object -Variable said
        # An installer that needs a restart to finish: winget's own codes for it (0x8A150109,
        # 0x8A15010A), Windows' 3010, or its words when import reports the apps one by one.
        if ($LASTEXITCODE -in 3010, -1978334967, -1978334966 -or (@($said) -match 'restart (your|the) (PC|computer|device)').Count) { Request-Restart 'installer' }
    })
    Update-SessionPath
    Add-Todo 'todo-apps-by-hand' @{ file = (Join-Path $DataDir 'Installed-Apps-Catalog.md') } 'Apps: install the "Not Available via winget" list in Installed-Apps-Catalog.md by hand.'
    'done' } }

@{ Name = 'choco'; Admin = $true; Text = 'Install Chocolatey packages'; Run = {
    $cfg = Join-Path $S 'dev\choco-packages.config'
    if (-not (Test-Path -LiteralPath $cfg)) { return 'skipped: no choco-packages.config' }
    if (-not (Test-Tool choco)) {
        [void](Invoke-Change 'install Chocolatey with winget' { winget install --id Chocolatey.Chocolatey -e --accept-package-agreements --accept-source-agreements --disable-interactivity })
        Update-SessionPath
        if (-not (Test-Tool choco) -and -not $DryRun) { return 'FAILED: Chocolatey not installed; restore again (it starts a new elevated prompt)' }
    }
    # Skip Windows hotfixes and Chocolatey's own plumbing; dependencies come back on their own.
    $ids = @(([xml](Get-Content -LiteralPath $cfg -Raw)).packages.package | ForEach-Object id |
        Where-Object { $_ -notmatch '^(KB\d+|chocolatey|chocolatey-.*\.extension|.+\.install)$' } | Where-Object { Test-Planned 'choco' $_ })
    $have = if (Test-Tool choco) { @(choco list --limit-output 2>$null | ForEach-Object { ($_ -split '\|')[0] }) } else { @() }
    $todo = @($ids | Where-Object { $have -notcontains $_ })
    if (-not $todo.Count) { return 'done: all installed' }
    [void](Invoke-Change "choco install $($todo -join ' ')" {
        choco install @todo -y --no-progress | Select-Object -Last 5 | ForEach-Object { Write-Host "    $_" }
        # 3010 and 1641: a package that needs, or started, a restart.
        if ($LASTEXITCODE -in 3010, 1641) { Request-Restart 'installer' }
    })
    Update-SessionPath
    'done' } }

@{ Name = 'your-files'; Admin = $false; Text = 'Your files: Desktop, Documents, Pictures, Music, Videos, Downloads'; Run = {
    $items = @(Get-ExtrasItems | Where-Object { $_.Name -like 'files-*' -and $_.File -and $_.Status -in $ArchivedStatus } | Where-Object { Test-Planned 'extras' $_.Name })
    if (-not $items.Count) { return "skipped: no folders in $Extras\manifest.json" }
    # This account's own folders, wherever it keeps them: the user name may have changed, and
    # Documents may have moved to another drive.
    $folders = if ($UserFolders) { $UserFolders } else { Get-UserFolders }
    $skipped = $PlanSkip['your-files']
    $written = 0; $kept = 0; $n = 0
    foreach ($i in $items) {
        $into = [string]$folders[[string]$i.Folder]
        if (-not $into) { Write-Step "$($i.Name): this PC has no $($i.Folder) folder"; continue }
        # The folders inside it that the plan unticks, by name.
        $skip = @(if ($skipped) { foreach ($k in $skipped) { if ($k.StartsWith("$($i.Folder)/", [StringComparison]::OrdinalIgnoreCase)) { $script:PlanHits++; $k.Substring($i.Folder.Length + 1) } } })
        $zip = Join-Path $Extras $i.File
        if ($DryRun) { Write-Host "  would: put back $($i.File) -> $into" -ForegroundColor DarkCyan } else { Write-Host "  put back $($i.File) -> $into" -ForegroundColor Gray }
        # A scan's items have no archive yet: a dry run of one only says where they would go.
        if (-not (Test-Path -LiteralPath $zip -PathType Leaf)) { $n++; continue }
        try { $r = Expand-FolderZip $zip $into -Skip $skip -DryRun:$DryRun } catch { Write-Host "    failed: $($_.Exception.Message)" -ForegroundColor Yellow; continue }
        $written += $r.Written; $kept += $r.Kept; $n++
    }
    $verb = if ($DryRun) { 'would restore' } else { 'restored' }
    "$verb $written file(s) into $n folder(s)$(if ($kept) { "; $kept already there, kept" })" } }

@{ Name = 'browsers'; Admin = $false; Text = 'Browser bookmarks and extension lists'; Run = {
    # After Your files, so Documents is back for the files it saves there.
    $item = @(Get-ExtrasItems | Where-Object { $_.Name -eq 'browsers' -and $_.File -and $_.Status -in $ArchivedStatus } | Where-Object { Test-Planned 'extras' $_.Name })[0]
    if (-not $item) { return "skipped: no browser profiles in $Extras\manifest.json" }
    $skip = @(@($item.Profiles) | Where-Object { $_ -and -not $_.LeftOut } | ForEach-Object { [string]$_.Key } | Where-Object { -not (Test-Planned 'browsers' $_) })
    $folders = if ($UserFolders) { $UserFolders } else { Get-UserFolders }
    $docs = [string]$folders['Documents']
    if (-not $docs) { return 'skipped: this PC has no Documents folder' }
    $zip = Join-Path $Extras $item.File
    # A scan's item has no archive yet: only a dry run of one goes on.
    if (-not $DryRun -and -not (Test-Path -LiteralPath $zip -PathType Leaf)) { return "skipped: $zip isn't there" }
    $saveTo = Join-Path $docs 'Bookmarks from your old PC'
    $r = Restore-BrowserProfiles $zip $item.Profiles -SaveTo $saveTo -State (& $BrowserState) -Skip $skip -DryRun:$DryRun
    foreach ($t in $r.Todos) { Add-Todo $t.Code $t.Details $t.Text }
    $verb = if ($DryRun) { @('would import', 'would save') } else { @('imported', 'saved') }
    "$($verb[0]) $($r.Imported.Count) profile(s)' bookmarks; $($verb[1]) $($r.Written) file(s) in $saveTo$(if ($r.Kept) { "; $($r.Kept) already there, kept" })" } }

@{ Name = 'printers'; Admin = $false; Text = 'Printers, put on the to-do list to set up again'; Run = {
    $list = @(Read-JsonList (Join-Path $S 'windows\printers.json'))
    if (-not $list.Count) { return "skipped: no printers in $S\windows\printers.json" }
    $n = 0
    foreach ($p in $list) {
        if (-not (Test-Planned 'printers' ([string]$p.name))) { continue }
        Add-Todo 'todo-printer' ([ordered]@{ name = [string]$p.name; driver = [string]$p.driver; port = [string]$p.port; shared = [string]$p.shared }) "Printers: set up $($p.name) ($(Get-PrinterHow $p))"
        $n++
    }
    "$n printer(s) on the to-do list" } }

@{ Name = 'env-machine'; Admin = $true; Text = 'Machine environment variables and PATH'; Run = { Restore-Env 'Machine' } }
@{ Name = 'env-user';    Admin = $false; Text = 'User environment variables and PATH'; Run = { Restore-Env 'User' } }

@{ Name = 'hosts'; Admin = $true; Text = 'Custom hosts file lines'; Run = {
    $saved = @(Get-Content -LiteralPath (Join-Path $S 'windows\hosts') -ErrorAction SilentlyContinue | Where-Object { $_ -notmatch '^\s*(#|$)' } | ForEach-Object { $_.Trim() } |
        Where-Object { Test-Planned 'hosts' (($_ -replace '\s+', ' ').Trim()) })
    if (-not $saved.Count) { return 'skipped: no custom lines' }
    $hostsFile = Join-Path $env:windir 'System32\drivers\etc\hosts'
    $current = @(Get-Content -LiteralPath $hostsFile | ForEach-Object { ($_ -replace '\s+', ' ').Trim() })
    $add = @($saved | Where-Object { $current -notcontains (($_ -replace '\s+', ' ').Trim()) })
    if (-not $add.Count) { return 'done: already present' }
    [void](Invoke-Change "add $($add.Count) hosts line(s): $($add -join ' | ')" {
        Copy-Item -LiteralPath $hostsFile -Destination "$hostsFile.pre-restore-$Stamp"
        Add-Content -LiteralPath $hostsFile -Value $add
    })
    'done' } }

@{ Name = 'git-config'; Admin = $false; Text = 'Git and npm config'; Run = {
    $r1 = Copy-Config (Join-Path $S 'dev\gitconfig') (Join-Path $env:USERPROFILE '.gitconfig')
    $r2 = Copy-Config (Join-Path $S 'dev\gitignore_global') (Join-Path $env:USERPROFILE '.gitignore_global')
    $npm = Join-Path $S 'dev\npmrc'
    $npmrc = 'missing'
    if ((Test-Path -LiteralPath $npm) -or (Get-SecretCopy 'dev\npmrc')) {
        # A Backup that holds its auth token puts .npmrc back whole; without it, a redacted .npmrc
        # would only break npm, so it stays a to-do.
        if (Get-SecretCopy 'dev\npmrc') { $npmrc = Copy-Config $npm (Join-Path $env:USERPROFILE '.npmrc') }
        else { Add-Todo 'todo-npm-login' @{} 'npm: run "npm login" (the auth token was not exported).' }
    }
    if (Test-Tool gh) {
        gh auth status 2>$null | Out-Null
        if ($LASTEXITCODE -ne 0) { Add-Todo 'todo-gh-login' @{} 'GitHub: run "gh auth login" before the repos step if cloning prompts for credentials.' }
    }
    "gitconfig $r1; gitignore_global $r2" + $(if ($npmrc -ne 'missing') { "; npmrc $npmrc" } else { '' }) } }

@{ Name = 'repos'; Admin = $false; Text = "Clone repos into $DevRoot"; Run = {
    $repos = Read-JsonArray (Join-Path $S 'dev\repos.json')
    $cloned = 0; $skipped = 0; $notes = @()
    foreach ($r in $repos) {
        if (-not (Test-Planned 'repos' $r.Path)) { continue }
        if (-not $r.Url) { $notes += "$($r.Path): no remote"; continue }
        $target = Join-Path $DevRoot $r.Path
        if (Test-Path -LiteralPath (Join-Path $target '.git')) { $skipped++; continue }
        if (-not (Test-Tool git)) { return 'FAILED: git missing (winget step installs it)' }
        $ok = Invoke-Change "git clone $($r.Url) $target" {
            New-Item -ItemType Directory -Path (Split-Path -Parent $target) -Force | Out-Null
            git clone $r.Url $target 2>&1 | Select-Object -Last 1 | ForEach-Object { Write-Host "    $_" }
            if ($LASTEXITCODE -ne 0) { throw "clone failed" }
        }
        if ($ok) { $cloned++ }
        if ($ok -and -not $DryRun -and $r.Branch) {
            $cur = git -C $target branch --show-current 2>$null
            if ($cur -ne $r.Branch) {
                git -C $target checkout $r.Branch 2>$null | Out-Null
                if ($LASTEXITCODE -ne 0) { $notes += "$($r.Path): was on $($r.Branch), not on origin; check it out from where you pushed it" }
            }
        }
    }
    # The dev-extras step puts them back; say so only when this run doesn't run it.
    if ($repos.Count -and $RunNames -notcontains 'dev-extras') {
        Add-Todo 'todo-repos-local-files' @{ file = (Join-Path $S 'dev\repos.md') } "Repos: put back gitignored local files by restoring again (they're listed in settings\dev\repos.md)."
    }
    "cloned $cloned, already there $skipped" + $(if ($notes.Count) { '; ' + ($notes -join '; ') } else { '' }) } }

@{ Name = 'dev-extras'; Admin = $false; Text = 'Untracked dev folders, local .env files, patches'; Run = {
    $items = @(Get-ExtrasItems | Where-Object { $_.Name -like 'dev-*' -and $_.File -and $_.Status -in $ArchivedStatus } | Where-Object { Test-Planned 'extras' $_.Name })
    if (-not $items.Count) { return "skipped: no dev items in $Extras\manifest.json" }
    $n = 0
    foreach ($i in $items) {
        $zip = Join-Path $Extras $i.File
        if ($i.Name -eq 'dev-uncommitted') {
            $into = Join-Path $DevRoot '_restored-patches'
            if (-not $DryRun) { New-Item -ItemType Directory -Path $into -Force -ErrorAction SilentlyContinue | Out-Null }
            if (Expand-Extra $zip $into) { $n++ }
            Add-Todo 'todo-patches' @{ path = $into } "Uncommitted changes from the old PC are in $into; apply with: git -C <repo> apply <file>.patch"
            continue
        }
        if (-not $DryRun) { New-Item -ItemType Directory -Path $DevRoot -Force -ErrorAction SilentlyContinue | Out-Null }
        if (Expand-Extra $zip $DevRoot -FileList) { $n++ }
    }
    "restored $n archive(s)" } }

@{ Name = 'dev-packages'; Admin = $false; Text = 'npm, .NET, Go, Cargo, uv, PowerShell packages'; Run = {
    $p = Read-Json (Join-Path $S 'dev\packages.json')
    if ($null -eq $p) { return 'skipped: no packages.json' }
    Update-SessionPath
    $npmList    = @(@($p.Npm)        | Where-Object { $_ -and (Test-Planned 'npm' $_) })
    $dotnetList = @(@($p.Dotnet)     | Where-Object { $_ -and (Test-Planned 'dotnet' $_) })
    $goList     = @(@($p.Go)         | Where-Object { $_ -and (Test-Planned 'go' $_) })
    $cargoList  = @(@($p.Cargo)      | Where-Object { $_ -and (Test-Planned 'cargo' $_) })
    $uvList     = @(@($p.Uv)         | Where-Object { $_ -and (Test-Planned 'uv' $_) })
    $psList     = @(@($p.PowerShell) | Where-Object { $_ -and (Test-Planned 'psmodules' $_) })
    $done = @(); $missing = @()
    if ($npmList.Count) {
        if (Test-Tool npm) {
            $have = @()
            try { $have = @((npm ls -g --depth=0 --json 2>$null | Out-String | ConvertFrom-Json).dependencies.PSObject.Properties.Name) } catch { }
            $todo = @($npmList | Where-Object { $have -notcontains $_ })
            if ($todo.Count) { [void](Invoke-Change "npm install -g $($todo -join ' ')" { npm install -g @todo 2>&1 | Select-Object -Last 2 | ForEach-Object { Write-Host "    $_" } }) }
            $done += "npm $($todo.Count) new"
        } else { $missing += 'npm (Node.js)' }
    }
    if ($dotnetList.Count) {
        if (Test-Tool dotnet) {
            $have = @(dotnet tool list -g 2>$null | Select-Object -Skip 2 | ForEach-Object { ($_ -split '\s+')[0] })
            $todo = @($dotnetList | Where-Object { $have -notcontains $_ })
            foreach ($t in $todo) { [void](Invoke-Change "dotnet tool install -g $t" { dotnet tool install -g $t | Out-Null }) }
            $done += "dotnet $($todo.Count) new"
        } else { $missing += '.NET SDK' }
    }
    if ($goList.Count) {
        if (Test-Tool go) {
            $gobin = Join-Path (go env GOPATH) 'bin'
            $todo = @($goList | Where-Object { -not (Test-Path -LiteralPath (Join-Path $gobin ((Split-Path -Leaf $_) + '.exe'))) })
            foreach ($m in $todo) { [void](Invoke-Change "go install $m@latest" { go install "$m@latest" }) }
            $done += "go $($todo.Count) new"
        } else { $missing += 'Go' }
    }
    if ($cargoList.Count) {
        if (Test-Tool cargo) {
            $have = @(cargo install --list 2>$null | Where-Object { $_ -match '^(\S+) v' } | ForEach-Object { ($_ -split ' ')[0] })
            $todo = @($cargoList | Where-Object { $have -notcontains $_ })
            if ($todo.Count) { [void](Invoke-Change "cargo install $($todo -join ' ')" { cargo install @todo }) }
            $done += "cargo $($todo.Count) new"
        } else { $missing += 'Rust (cargo)' }
    }
    if ($uvList.Count) {
        if (Test-Tool uv) { foreach ($t in $uvList) { [void](Invoke-Change "uv tool install $t" { uv tool install $t }) }; $done += 'uv' } else { $missing += 'uv' }
    }
    foreach ($m in $psList) {
        if (-not (Get-Module -ListAvailable -Name $m)) { [void](Invoke-Change "Install-Module $m -Scope CurrentUser" { Install-Module $m -Scope CurrentUser -Force }) }
    }
    if ($missing.Count) { Add-Todo 'todo-dev-tools' @{ tools = @($missing) } "Dev packages: install $($missing -join ', '), then restore again." -Finish }
    ($done -join ', ') + $(if ($missing.Count) { "; waiting on: $($missing -join ', ')" } else { '' }) } }

@{ Name = 'vscode'; Admin = $false; Text = 'VS Code extensions and settings'; Run = {
    Update-SessionPath
    $user = Join-Path $env:APPDATA 'Code\User'
    $res = @()
    foreach ($f in 'settings.json', 'keybindings.json', 'mcp.json', 'tasks.json') {
        $r = Copy-Config (Join-Path $S "vscode\$f") (Join-Path $user $f)
        if ($r -ne 'missing') { $res += "$f $r" }
    }
    $sn = Copy-ConfigDir (Join-Path $S 'vscode\snippets') (Join-Path $user 'snippets')
    $pr = Copy-ConfigDir (Join-Path $S 'vscode\prompts')  (Join-Path $user 'prompts')
    if (-not (Test-Tool code)) { return (($res -join '; ') + '; extensions waiting on VS Code (winget step)') }
    $want = @(Read-TextLines (Join-Path $S 'vscode\extensions.txt') | Where-Object { $_ -and (Test-Planned 'vscode-extensions' $_) })
    $have = @(code --list-extensions 2>$null)
    $todo = @($want | Where-Object { $have -notcontains $_ })
    foreach ($e in $todo) { [void](Invoke-Change "code --install-extension $e" { code --install-extension $e --force 2>&1 | Out-Null }) }
    ($res -join '; ') + "; $sn snippet(s), $pr prompt(s); $($todo.Count) extension(s) installed" } }

@{ Name = 'terminal'; Admin = $false; Text = 'Windows Terminal settings'; Run = {
    $dst = Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState'
    if (-not (Test-Path -LiteralPath $dst)) {
        Add-Todo 'todo-open-terminal' @{} 'Windows Terminal: open it once, then restore again for its settings.' -Finish
        return 'skipped: open Windows Terminal once, then restore again'
    }
    Copy-Config (Join-Path $S 'terminal\settings.json') (Join-Path $dst 'settings.json') } }

@{ Name = 'claude'; Admin = $false; Text = 'Claude Code config, memory, MCP servers'; Run = {
    $c = Join-Path $env:USERPROFILE '.claude'
    $res = @()
    foreach ($f in 'CLAUDE.md', 'settings.json', 'keybindings.json') {
        $r = Copy-Config (Join-Path $S "claude\$f") (Join-Path $c $f)
        if ($r -ne 'missing') { $res += "$f $r" }
    }
    $n = 0
    foreach ($d in 'hooks', 'themes', 'agents', 'commands') { $n += Copy-ConfigDir (Join-Path $S "claude\$d") (Join-Path $c $d) }
    $mem = 0
    foreach ($proj in @(Get-ChildItem -LiteralPath (Join-Path $S 'claude\memory') -Directory -ErrorAction SilentlyContinue)) {
        $mem += Copy-ConfigDir $proj.FullName (Join-Path $c "projects\$($proj.Name)\memory")
    }
    $r = Copy-Config (Join-Path $S 'claude\claude_desktop_config.json') (Join-Path $env:APPDATA 'Claude\claude_desktop_config.json')

    # User MCP servers, with their header and env values from the original a Backup with
    # passwords and keys keeps (Read-McpServers); one Get-McpAdd can't add, or claude refuses, is
    # left to you.
    $mcp = Read-McpServers $S $Secrets
    $added = 0; $byHand = @()
    if ($mcp -and (Test-Tool claude)) {
        $existing = (claude mcp list 2>$null) -join "`n"
        foreach ($prop in @($mcp.user.PSObject.Properties)) {
            if ($existing -match [regex]::Escape($prop.Name) -or -not (Test-Planned 'mcp' $prop.Name)) { continue }
            $add = Get-McpAdd $prop.Name $prop.Value
            if ($null -eq $add) { $byHand += $prop.Name; continue }
            $mcpName = $prop.Name; $mcpJson = $add.Json
            $done = Invoke-Change $add.Shown {
                $exit = Add-McpServerJson $mcpName $mcpJson
                if ($exit) { throw "claude mcp add-json exited with $exit" }
            }
            if ($done) { $added++ } else { $byHand += $prop.Name }
        }
    }
    if ($byHand.Count) {
        Add-Todo 'todo-mcp-servers' @{ names = @($byHand) } "Claude Code: add these MCP servers by hand (see settings\claude\mcp-servers.json): $($byHand -join ', ')"
    }
    if (Test-Path -LiteralPath (Join-Path $S 'claude')) {
        Add-Todo 'todo-claude' @{} 'Claude Code: sign in, reinstall skills (settings\claude\skills.md) and plugins (settings\claude\plugins), and re-add project MCP servers from settings\claude\mcp-servers.json.'
    }
    ($res -join '; ') + "; $n hook/theme file(s); $mem memory file(s); desktop config $r; $added MCP server(s) added" } }

@{ Name = 'codex'; Admin = $false; Text = 'Codex config'; Run = {
    $c = Join-Path $env:USERPROFILE '.codex'
    $res = @()
    foreach ($f in @(Get-ChildItem -LiteralPath (Join-Path $S 'codex') -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'skills.md' })) {
        $res += "$($f.Name) $(Copy-Config $f.FullName (Join-Path $c $f.Name))"
    }
    $n = Copy-ConfigDir (Join-Path $S 'codex\rules') (Join-Path $c 'rules')
    if (Test-Path -LiteralPath (Join-Path $S 'codex')) {
        Add-Todo 'todo-codex' @{} 'Codex: sign in (auth.json was not exported) and reinstall skills listed in settings\codex\skills.md.'
    }
    ($res -join '; ') + "; $n rule file(s)" } }

@{ Name = 'app-data'; Admin = $null; Text = 'App data and excluded file types from the extras archive'; Run = {
    $items = @(Get-ExtrasItems | Where-Object { ($_.Name -like 'app-*' -or $_.Name -like 'excluded-types-*') -and $_.File -and $_.Status -in $ArchivedStatus } | Where-Object { Test-Planned 'extras' $_.Name })
    if (-not $items.Count) { return "skipped: no app items in $Extras\manifest.json" }
    $done = @(); $waiting = @(); $waitingNames = @(); $other = 0
    foreach ($i in $items) {
        # Program Files items need admin; everything else is restored as you, not as Administrators.
        if ([bool]$i.Admin -ne $IsAdmin) { $other++; continue }
        $target = if ($LinuxSource -and $i.Name -eq 'app-ssh') { Join-Path $env:USERPROFILE '.ssh' }
            else { [Environment]::ExpandEnvironmentVariables($i.RestoreTo).TrimEnd('\') }
        $into   = if ($i.Kind -eq 'folder') { Split-Path -Parent $target } else { $target }
        if ($into -match '^[A-Za-z]:$') { $into += '\' }
        if (-not (Test-Path -LiteralPath $into)) { $waiting += "$($i.Name) (needs $into)"; $waitingNames += $i.Name; continue }
        if (Expand-Extra (Join-Path $Extras $i.File) $into -FileList:($i.Kind -eq 'files')) { $done += $i.Name }
    }
    if ($waiting.Count) {
        Add-Todo 'todo-app-data-waiting' @{ items = @($waitingNames); elevated = $IsAdmin } "App data waiting on the app or drive: $($waiting -join ', '). Install it (or open it once), then restore again." -Finish
    }
    $otherNote = if ($other) { "; $other item(s) for the $(if ($IsAdmin) { 'normal' } else { 'elevated' }) pass" } else { '' }
    "restored $($done.Count)$(if ($waiting.Count) { ", waiting on $($waiting.Count)" })$otherNote" } }

@{ Name = 'docker-volumes'; Admin = $false; Text = 'Docker named volumes'; Run = {
    $dir = Join-Path $Extras 'docker-volumes'
    $tgz = @(Get-ChildItem -LiteralPath $dir -Filter *.tgz -File -ErrorAction SilentlyContinue)
    if (-not $tgz.Count) { return 'skipped: no volume archives' }
    $listed = Get-DockerVolumes -Seconds $DockerSeconds
    if ($listed.State -in 'no-answer', 'no-list') {
        Add-Todo 'todo-docker-no-answer' @{ volumes = $tgz.Count } "Docker didn't answer: wait until Docker Desktop is running, or restart it, then restore again for its volumes." -Finish
        return "skipped: Docker didn't answer; wait until it's running, or restart it, then restore again"
    }
    if ($listed.State -ne 'ok') {
        Add-Todo 'todo-start-docker' @{ volumes = $tgz.Count } 'Docker: start Docker Desktop, then restore again for its volumes.' -Finish
        return 'skipped: start Docker Desktop, then restore again'
    }
    $have = @($listed.Names)
    $n = 0; $failed = @()
    $pendingDir = Join-Path (Split-Path -Parent (Get-OptionsPath)) 'docker-pending'
    foreach ($t in $tgz) {
        $v = $t.BaseName
        if (-not (Test-Planned 'docker-volumes' $v)) { continue }
        if ($v -notmatch '^[a-zA-Z0-9][a-zA-Z0-9_.-]*$') { $failed += $v; continue }
        $pending = Join-Path $pendingDir "volume-$v.txt"
        if ($have -ccontains $v) {
            if ($DryRun -or -not (Test-Path -LiteralPath $pending -PathType Leaf)) { continue }
            # A previous attempt may have lost contact with Docker before it could remove its
            # unfinished volume. Never remove an existing volume without both proofs of ownership.
            $owner = Invoke-Docker 'volume', 'inspect', '--format', '{{.Labels.hopover_restore}}', $v -Seconds $DockerSeconds
            if ($owner.State -ne 'ok') { $failed += $v; continue }
            if (-not $owner.Lines -or $owner.Lines[0] -cne [IO.File]::ReadAllText($pending)) { continue }
            if ((Invoke-Docker 'volume', 'rm', $v -Seconds $DockerSeconds).State -ne 'ok') { $failed += $v; continue }
        }
        if (Invoke-Change "restore volume $v" {
            $token = [guid]::NewGuid().ToString('N')
            New-Item -ItemType Directory -Path $pendingDir -Force | Out-Null
            [IO.File]::WriteAllText($pending, $token)
            $created = Invoke-Docker 'volume', 'create', '--label', "hopover_restore=$token", $v -Seconds $DockerSeconds
            $owner = Invoke-Docker 'volume', 'inspect', '--format', '{{.Labels.hopover_restore}}', $v -Seconds $DockerSeconds
            if ($owner.Lines[0] -cne $token) { throw "Cannot confirm creation of $v." }
            $filled = $false
            if ($created.State -eq 'ok') {
                $result = Invoke-Docker 'run', '--rm', '-v', "${v}:/data", '-v', "${dir}:/backup:ro", 'alpine', 'tar', 'xzf', "/backup/$($t.Name)", '-C', '/data' -Seconds $DockerSeconds
                $filled = $result.State -eq 'ok'
            }
            if (-not $filled) {
                $owner = Invoke-Docker 'volume', 'inspect', '--format', '{{.Labels.hopover_restore}}', $v -Seconds $DockerSeconds
                if ($owner.Lines[0] -ceq $token -and (Invoke-Docker 'volume', 'rm', $v -Seconds $DockerSeconds).State -eq 'ok') {
                    Remove-Item -LiteralPath $pending
                }
                throw "Could not fill $v."
            }
            Remove-Item -LiteralPath $pending
        }) { $n++ } else { $failed += $v }
    }
    if ($failed.Count) {
        Add-Todo 'todo-docker-failed' @{ names = $failed } "Check Docker and restore again for these volumes: $($failed -join ', ')." -Finish
        return "restored $n of $($tgz.Count); failed: $($failed -join ', ')"
    }
    "restored $n of $($tgz.Count)" } }
)

# Environment restore, shared by env-user and env-machine.
function Restore-Env([string]$Scope) {
    $lower = $Scope.ToLower()
    $data = Read-Json (Join-Path $S "windows\env-$lower.json")
    if ($null -eq $data) { return "skipped: no env-$lower.json" }
    $set = 0
    foreach ($prop in @($data.Variables.PSObject.Properties)) {
        if (-not (Test-Planned "env-$lower" $prop.Name)) { continue }
        $cur = [Environment]::GetEnvironmentVariable($prop.Name, $Scope)
        if ($cur -eq $prop.Value) { continue }
        if (Invoke-Change "set $Scope env $($prop.Name)" { [Environment]::SetEnvironmentVariable($prop.Name, [string]$prop.Value, $Scope) }) { $set++ }
    }
    # PATH: keep the new PC's entries, append the old ones it lacks.
    $saved = @(Read-TextLines (Join-Path $S "windows\path-$lower.txt") | Where-Object { $_ -and (Test-Planned "path-$lower" $_) })
    $current = @(([Environment]::GetEnvironmentVariable('Path', $Scope)) -split ';' | Where-Object { $_ })
    $norm = @($current | ForEach-Object { $_.TrimEnd('\').ToLower() })
    $add = @($saved | Where-Object { $norm -notcontains $_.TrimEnd('\').ToLower() })
    if ($add.Count) {
        [void](Invoke-Change "append $($add.Count) $Scope PATH entr(ies): $($add -join '; ')" {
            [Environment]::SetEnvironmentVariable('Path', (@($current + $add) -join ';'), $Scope)
        })
        Update-SessionPath
    }
    # The secret ones, from the Backup's passwords and keys when it holds them; the rest go on the
    # to-do list, to set from your password manager.
    $secretValues = if ($Secrets) { Read-Json (Join-Path $Secrets "env-$lower.json") } else { $null }
    $setSecrets = @()
    foreach ($prop in @($secretValues.Variables.PSObject.Properties)) {
        if (-not (Test-Planned "env-$lower" $prop.Name)) { continue }
        if ([Environment]::GetEnvironmentVariable($prop.Name, $Scope) -ceq [string]$prop.Value) { $setSecrets += $prop.Name; continue }
        # The name only: the value is a secret, and the console and the job's log keep what's printed.
        if (Invoke-Change "set $Scope env $($prop.Name) (secret)" { [Environment]::SetEnvironmentVariable($prop.Name, [string]$prop.Value, $Scope) }) { $set++; $setSecrets += $prop.Name }
    }
    $missingSecrets = @(@($data.SecretNames) | Where-Object { $_ -and $setSecrets -notcontains $_ -and -not [Environment]::GetEnvironmentVariable($_, $Scope) })
    if ($missingSecrets.Count) { Add-Todo 'todo-secrets' @{ scope = $lower; names = @($missingSecrets) } "Secrets: set $Scope env vars from your password manager: $($missingSecrets -join ', ')" }
    "$set var(s) set, $($add.Count) PATH entr(ies) added" + $(if ($missingSecrets.Count) { "; $($missingSecrets.Count) secret(s) to set" } else { '' })
}

# ---------------------------------------------------------------------------
# Run
# ---------------------------------------------------------------------------
# Note: loop variables must not be $s; PowerShell names are case-insensitive and $S is the settings path.
if ($List) {
    if ($AsJson) {
        return (ConvertTo-Json -Depth 3 -InputObject @($StepList | ForEach-Object { [ordered]@{ name = $_.Name; admin = $_.Admin; text = $_.Text; group = (Get-StepGroup $_.Name) } }))
    }
    foreach ($step in $StepList) {
        $who = if ($null -eq $step.Admin) { 'both' } elseif ($step.Admin) { 'elevated' } else { 'normal' }
        Write-Host ("{0,-15} {1,-9} {2,-16} {3}" -f $step.Name, $who, (Get-StepGroup $step.Name), $step.Text)
    }
    return
}

$known = @($StepList | ForEach-Object { $_.Name })
$unknown = @($Steps + @($After, $RestartAfter | Where-Object { $_ } | ForEach-Object { $_.ToLower() }) | Where-Object { $_ -ne 'all' -and $known -notcontains $_ })
if ($unknown.Count) { throw "Unknown step(s): $($unknown -join ', '). Run with -List." }
# -After: the steps up to that one ran before a restart.
$afterIndex = if ($After) { $known.IndexOf($After.ToLower()) } else { -1 }

if (-not (Test-Path -LiteralPath $S)) { throw "No settings folder at $S. Put your data folder there (or pass -DataDir / set HOPOVER_DATA)." }
if (-not (Test-Path -LiteralPath $MigrationRoot)) {
    $drive = if ($MigrationRoot -match '^([A-Za-z]:)') { $Matches[1] } else { '' }
    $why = if ($drive -and -not (Test-Path -LiteralPath "$drive\")) { "$drive isn't connected" } else { "$MigrationRoot doesn't exist" }
    Write-Host "${why}; steps that need the extras or drivers will be skipped." -ForegroundColor Yellow
}

$log = Join-Path $LogDir "restore-$Stamp-$([guid]::NewGuid().ToString('N'))$(if ($IsAdmin) { '-admin' }).log"
if (-not $DryRun) { Start-Transcript -Path $log | Out-Null }

Write-Host "Restore from $DataDir  ($(if ($IsAdmin) { 'elevated' } else { 'normal' }) prompt$(if ($DryRun) { ', DRY RUN' }))" -ForegroundColor Cyan
if ($PlanData) {
    $nItems = 0; foreach ($set in $PlanSkip.Values) { $nItems += $set.Count }
    Write-Host "Plan: $Plan ($($PlanSkipSteps.Count) step(s) off, $nItems item(s) unticked; -IgnorePlan restores everything)" -ForegroundColor Cyan
} elseif ($IgnorePlan) {
    Write-Host 'Plan: ignored (-IgnorePlan); restoring everything' -ForegroundColor Cyan
} else {
    Write-Host 'Plan: none (no restore-plan.json); restoring everything' -ForegroundColor Cyan
}
$explicit = $Steps -notcontains 'all'
# The steps after the apps: app data under Program Files needs its app installed first, so
# Hopover's page runs them in a last elevated pass.
$AfterApps = @('app-data')
$deferred = @()
$RunNames = @()
$Restart = $null
foreach ($step in $StepList) {
    if ($known.IndexOf($step.Name) -le $afterIndex) { continue }
    if ($explicit -and $Steps -notcontains $step.Name) { continue }
    if ($Pass -eq 'first' -and $AfterApps -contains $step.Name) { continue }
    if ($Pass -eq 'last' -and $AfterApps -notcontains $step.Name) { continue }
    # Naming a step with -Steps runs it even when the plan turns it off.
    if (-not $explicit -and $PlanSkipSteps -contains $step.Name) { $Results.Add([pscustomobject]@{ Step = $step.Name; Status = 'skipped by plan' }); continue }
    if ($null -ne $step.Admin -and $step.Admin -ne $IsAdmin) { $deferred += $step.Name; continue }
    $RunNames += $step.Name
}
foreach ($step in @($StepList | Where-Object { $RunNames -contains $_.Name })) {
    Write-Host ''
    Write-Host "== $($step.Name): $($step.Text)" -ForegroundColor Cyan
    Send-Event -Type 'step-started' -Step $step.Name
    $script:PlanHits = 0
    $script:CurrentStep = $step.Name
    try { $status = [string](& $step.Run | Select-Object -Last 1) } catch { $status = "FAILED: $($_.Exception.Message)" }
    $script:CurrentStep = $null
    if (-not $status) { $status = 'done' }
    if ($script:PlanHits) { $status += "; $($script:PlanHits) item(s) skipped by plan" }
    $Results.Add([pscustomobject]@{ Step = $step.Name; Status = $status })
    Write-Host "  -> $status" -ForegroundColor $(if ($status -like 'FAILED*') { 'Red' } elseif ($status -like 'skipped*' -or $status -like 'partly*') { 'Yellow' } else { 'Green' })
    $failed = $status -like 'FAILED*'
    if ($failed) { Send-Event -Type 'message' -Step $step.Name -Code 'restore-step-failed' -Details @{ status = $status } }
    Send-Event -Type 'step-finished' -Step $step.Name -Ok (-not $failed)
    # What comes next may need what this step finishes only once Windows restarts.
    $why = if ($script:RestartWhy) { $script:RestartWhy } elseif ($RestartAfter -and $step.Name -eq $RestartAfter.ToLower()) { 'test' } else { $null }
    if ($why) {
        $Restart = [ordered]@{ step = $step.Name; why = $why }
        Send-Event -Type 'message' -Step $step.Name -Code 'restore-restart-needed' -Details $Restart
        if ($RestartFile) { [IO.File]::WriteAllText($RestartFile, (ConvertTo-Json -InputObject $Restart), $Utf8) }
        break
    }
}
if ($Restart) {
    Write-Host ''
    Write-Host "Windows needs to restart to finish $($Restart.step) ($($Restart.why)), so the steps after it wait. Restart, then restore again: every step is safe to run again, and Restore on Hopover's page carries on by itself after you sign in." -ForegroundColor Yellow
}
if ($TodoFile) { [IO.File]::WriteAllText($TodoFile, (ConvertTo-Json -InputObject @($script:TodoList.ToArray()) -Depth 6), $Utf8) }

Write-Host ''
Write-Host 'Summary' -ForegroundColor Cyan
foreach ($r in $Results) { Write-Host ("  {0,-15} {1}" -f $r.Step, $r.Status) }
if ($deferred.Count -and -not $Pass) {
    $how = if ($IsAdmin) { 'a normal (non-elevated) prompt' } else { 'an elevated prompt' }
    Write-Host ''
    Write-Host "Run again from $how for: $($deferred -join ', ')" -ForegroundColor Yellow
}
if ($Manual.Count) {
    Write-Host ''
    Write-Host 'Still to do by hand:' -ForegroundColor Cyan
    $Manual | Sort-Object -Unique | ForEach-Object { Write-Host "  [ ] $_" }
}
if (-not $DryRun) { Stop-Transcript | Out-Null; Write-Host "Log: $log" }
Remove-DryRunCopy
if ($unpackedCopy) {
    # Hopover's page lists it, with its size, until I'm done deletes it.
    . (Join-Path $scriptDir 'lib\Todo.ps1')
    [void](Save-RestoreTodo $Backup $unpackedCopy $null)
    Write-Host ''
    Write-Host "The unpacked copy in $unpackedCopy holds this Backup's files unencrypted, passwords and keys included." -ForegroundColor Yellow
    Write-Host "Your next runs reuse it. Once the restore is finished, click I'm done on Hopover's page (Hopover.cmd), or delete it yourself: Remove-Item -Recurse -LiteralPath '$unpackedCopy'" -ForegroundColor Yellow
}
