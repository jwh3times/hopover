<#
    Backup-Extras.ps1
    Archives what cloud backups usually skip, plus things worth restoring in one
    step, to a drive that survives the reinstall (<migrationRoot>\extras):

      - app data of the apps in catalog\app-data.json that are installed here
        (some live under Program Files, which most cloud backups exclude),
        plus your own entries from the appData.custom option
      - files with commonly excluded extensions (.exe, .msi, .dll, .iso, ...)
        under the folders in the excludedTypeRoots option: portable apps, installers
      - the dev root: folders not in git, loose root files, gitignored local
        files (.env and friends) and uncommitted changes as patches
      - Docker named volumes (Docker must be running)
      - Your files: Desktop, Documents, Pictures, Music, Videos and Downloads, one
        archive each (files-documents), leaving out folders a cloud service syncs
        unless the plan's Include ticks them, and the dev root
      - Wi-Fi networks, each with its key (one of the passwords and keys, so only
        a Backup that includes them carries it; a scan lists the names alone)

    Restore.ps1 -Steps app-data,dev-extras,docker-volumes,your-files,wifi reads
    manifest.json and puts each archive back where it came from (Your files into
    the new account's own folders, and Wi-Fi networks for every user of the PC).

    Usage:
        powershell -ExecutionPolicy Bypass -File .\Backup-Extras.ps1
        powershell -ExecutionPolicy Bypass -File .\Backup-Extras.ps1 -Only docker-*          # rerun one group
        powershell -ExecutionPolicy Bypass -File .\Backup-Extras.ps1 -Include app-thunderbird-*  # add optional items

    Defaults come from the Options; parameters override them.
#>

[CmdletBinding(PositionalBinding = $false)]
param(
    # Data folder (default: $env:HOPOVER_DATA, else .\data).
    [string]$DataDir,

    # Default: <migrationRoot>\extras from the Options.
    [string]$Destination,
    [string]$DevRoot,

    # Folders scanned for commonly excluded file types (default: config excludedTypeRoots).
    [string[]]$ExcludedTypeRoots,

    # Skip individual excluded-type files larger than this (they're listed in the manifest).
    [int]$MaxFileMB,

    # Optional app-data items to include as well (wildcards), on top of config appData.include.
    [string[]]$Include = @(),

    # Only run items whose name matches one of these wildcards.
    [string[]]$Only = @('*'),

    # Repos (relative to DevRoot) whose uncommitted changes you don't care about.
    [string[]]$UseOnlyRepos,

    # List each item with what it would archive (its files and their size) and archive nothing:
    # the scan Hopover's page runs before a Back up. It lists what the plan turns off as well.
    [switch]$ListOnly,

    # Leave out the items that hold passwords and keys ($SecretExtras in lib\Backup.ps1:
    # dev-local-files, app-ssh, wifi), as New-Backup.ps1 does for a Backup made without them.
    [switch]$NoPasswordsAndKeys,

    # For tests: Your files' folders (name -> path, default Get-UserFolders in lib\Common.ps1)...
    [System.Collections.IDictionary]$UserFolders,
    # ...and the folders a cloud service syncs ({ service; path }, default the system probe's).
    [object[]]$SyncedFolders,
    # For tests: netsh, or a stand-in for it (tests\fixtures\Stub-Netsh.ps1).
    [string]$Netsh = 'netsh',
    [scriptblock]$WifiAdapter = { Test-WifiAdapter },
    # For tests: a stand-in for the Docker CLI, and a shorter wait for its answers.
    [string]$Docker = 'docker',
    [int]$DockerSeconds = 30,
    # For tests: where each browser keeps its profiles (chrome, edge: the user data folder;
    # firefox: the folder holding profiles.ini), default Get-BrowserRoots in lib\Browsers.ps1.
    [System.Collections.IDictionary]$BrowserRoots
)

$ErrorActionPreference = 'Continue'
$scriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
. (Join-Path $scriptDir 'lib\Common.ps1')
. (Join-Path $scriptDir 'lib\Plan.ps1')
. (Join-Path $scriptDir 'lib\Backup.ps1')
. (Join-Path $scriptDir 'lib\Browsers.ps1')
$DataDir = Resolve-DataDir $DataDir
$Config  = Get-Options $DataDir
# What the plan turns off isn't archived: a restore wouldn't put it back.
$Plan    = Read-PlanFile $DataDir

if (-not $Destination) {
    Assert-ConfigValue $Config 'migrationRoot' 'a folder on a drive that will not be wiped'
    $Destination = Join-Path (Expand-ConfigPath $Config.migrationRoot) 'extras'
}
if (-not $DevRoot) { $DevRoot = Expand-ConfigPath $Config.devRoot }
if (-not $PSBoundParameters.ContainsKey('ExcludedTypeRoots')) { $ExcludedTypeRoots = @($Config.excludedTypeRoots | ForEach-Object { Expand-ConfigPath $_ }) }
if (-not $PSBoundParameters.ContainsKey('MaxFileMB')) { $MaxFileMB = [int]$Config.maxFileMB }
if (-not $PSBoundParameters.ContainsKey('UseOnlyRepos')) { $UseOnlyRepos = @($Config.useOnlyRepos) }
$Only              = Split-List $Only
$Include           = @(Split-List $Include) + @($Config.appData.include | Where-Object { $_ })
$ExcludedTypeRoots = Split-List $ExcludedTypeRoots
$UseOnlyRepos      = Split-List $UseOnlyRepos
$Tar  = Join-Path $env:windir 'System32\tar.exe'
if (-not (Test-Path -LiteralPath $Tar)) { throw 'tar.exe not found (needs Windows 10 1803 or later).' }

$destDrive = [IO.Path]::GetPathRoot($Destination)
if (-not (Test-Path -LiteralPath $destDrive)) { throw "Destination drive $destDrive isn't connected." }
New-Item -ItemType Directory -Path $Destination -Force | Out-Null
$Work = Join-Path $env:TEMP "backup-extras-$PID"
New-Item -ItemType Directory -Path $Work -Force | Out-Null

$ExcludedExt = @('.exe', '.msi', '.dll', '.iso', '.cab', '.sys', '.vhd', '.vhdx', '.vmdk', '.wim', '.dmg', '.dl_', '.drk', '.mem', '.ost', '.vdi')
$SkipDirs    = @('node_modules', '.git', 'bin', 'obj', '.venv', 'venv', 'target', 'dist', 'build', '.next', '.turbo', '.cache')
$SkipPattern = '\\(\$RECYCLE\.BIN|System Volume Information|node_modules|\.git)\\'

# Load the previous manifest so -Only reruns keep the other entries.
$manifestPath = Join-Path $Destination 'manifest.json'
$entries = [ordered]@{}
if (Test-Path -LiteralPath $manifestPath) {
    foreach ($e in @((Read-JsonFile $manifestPath).Items)) { $entries[$e.Name] = $e }
}

function Test-Wanted([string]$Name) { foreach ($p in $Only) { if ($Name -like $p) { return $true } }; return $false }

# True, with the item recorded as skipped, when the plan unticks it or turns its step off in
# every restore that puts it back (Get-ExtrasStep in lib\Plan.ps1).
function Test-LeftOut([string]$Name, [string]$Kind, [string]$RestoreTo, [bool]$Admin) {
    if ($NoPasswordsAndKeys -and $SecretExtras -contains $Name) {
        Save-Entry $Name $Kind $null $RestoreTo $Admin 0 'skipped' 'left out: passwords and keys'
        return $true
    }
    if ($ListOnly) { return $false }
    $step = Get-ExtrasStep $Name
    if (-not (Test-PlanLeavesOut $Plan $step.Windows 'extras' $Name -LinuxStep $step.Linux)) { return $false }
    Save-Entry $Name $Kind $null $RestoreTo $Admin 0 'skipped' 'left out by the plan'
    return $true
}

# $Bytes is what a listed item would archive; an archived one's is its archive's size.
function Save-Entry($Name, $Kind, $File, $RestoreTo, [bool]$Admin, $Count, $Status, $Note, $Bytes = $null) {
    $path = if ($File) { Join-Path $Destination $File } else { $null }
    if ($null -eq $Bytes) { $Bytes = if ($path -and (Test-Path -LiteralPath $path -PathType Leaf)) { (Get-Item -LiteralPath $path).Length } else { 0 } }
    $mb = [math]::Round($Bytes / 1MB, 1)
    $entries[$Name] = [pscustomobject]@{
        Name = $Name; Kind = $Kind; File = $File; RestoreTo = $RestoreTo; Admin = $Admin
        Files = $Count; SizeMB = $mb; Bytes = [long]$Bytes; Status = $Status; Note = $Note; Created = (Get-Date -Format 'yyyy-MM-dd HH:mm')
    }
    $color = if ($Status -eq 'ok') { 'Green' } elseif ($Status -like 'skipped*') { 'DarkGray' } else { 'Yellow' }
    Write-Host ("  {0,-34} {1,-10} {2,8} MB  {3}" -f $Name, $Status, $mb, $Note) -ForegroundColor $color
}

# Runs tar; returns $true when the archive exists and lists at least one entry.
function Invoke-Tar([string]$Zip, [string[]]$TarArgs) {
    if (Test-Path -LiteralPath $Zip) { Remove-Item -LiteralPath $Zip -Force }
    $err = & $Tar @TarArgs 2>&1 | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] } | ForEach-Object { $_.ToString() }
    $script:TarErrors = @($err)
    if (-not (Test-Path -LiteralPath $Zip)) { return $false }
    $listed = @(& $Tar -tf $Zip 2>$null).Count
    return ($listed -gt 0)
}

# Zips a folder so it extracts as <leaf>\... under its parent.
function Backup-Folder([string]$Name, [string]$Source, [bool]$Admin, [string[]]$Exclude = @()) {
    if (-not (Test-Wanted $Name)) { return }
    if (Test-LeftOut $Name 'folder' $Source $Admin) { return }
    $src = [Environment]::ExpandEnvironmentVariables($Source)
    if (-not (Test-Path -LiteralPath $src -PathType Container)) { Save-Entry $Name 'folder' $null $Source $Admin 0 'skipped' 'not found'; return }
    $found = @(Get-ChildItem -LiteralPath $src -Recurse -File -Force -ErrorAction SilentlyContinue)
    $count = $found.Count
    if ($count -eq 0) { Save-Entry $Name 'folder' $null $Source $Admin 0 'skipped' 'empty'; return }
    $file = "$Name.zip"
    if ($ListOnly) { Save-Entry $Name 'folder' $file $Source $Admin $count 'listed' '' ([long]($found | Measure-Object Length -Sum).Sum); return }
    $zip  = Join-Path $Destination $file
    $tarArgs = @('-a', '-c', '-f', $zip)
    foreach ($x in $Exclude) { $tarArgs += @('--exclude', $x) }
    $tarArgs += @('-C', (Split-Path -Parent $src), (Split-Path -Leaf $src))
    $ok = Invoke-Tar $zip $tarArgs
    $note = if ($script:TarErrors.Count) { "$($script:TarErrors.Count) tar warning(s): $($script:TarErrors[0])" } else { '' }
    Save-Entry $Name 'folder' $file $Source $Admin $count $(if ($ok) { 'ok' } else { 'FAILED' }) $note
}

# Zips a list of files, stored relative to $Root.
function Backup-FileList([string]$Name, [string]$Kind, [string]$Root, [string[]]$RelPaths, [string]$RestoreTo, [string]$Note) {
    if (-not (Test-Wanted $Name)) { return }
    if (Test-LeftOut $Name $Kind $RestoreTo $false) { return }
    if (-not $RelPaths.Count) { Save-Entry $Name $Kind $null $RestoreTo $false 0 'skipped' 'nothing to archive'; return }
    if ($ListOnly) {
        $bytes = [long](@($RelPaths | ForEach-Object { Get-Item -LiteralPath (Join-Path $Root $_) -Force -ErrorAction SilentlyContinue }) | Measure-Object Length -Sum).Sum
        Save-Entry $Name $Kind "$Name.zip" $RestoreTo $false $RelPaths.Count 'listed' $Note $bytes
        return
    }
    $file = "$Name.zip"
    $status = 'FAILED'
    try {
        $made = Write-FolderZip (Join-Path $Destination $file) ($Root + '\') $RelPaths
        $status = if (-not $made.Written) { 'FAILED' } elseif ($made.Failed.Count) { 'PARTIAL' } else { 'ok' }
        if ($made.Failed.Count) { $Note = "$($made.Written) of $($RelPaths.Count) files archived; $Note couldn't read $($made.Failed[0])" }
    } catch { $Note = "$Note $($_.Exception.Message)" }
    Save-Entry $Name $Kind $file $RestoreTo $false $RelPaths.Count $status $Note
}

Write-Host "Backing up to $Destination" -ForegroundColor Cyan

# ---------------------------------------------------------------------------
# 1. App data
# ---------------------------------------------------------------------------
Write-Host 'App data:' -ForegroundColor Cyan

function Test-Like([string]$Name, [string[]]$Patterns) { foreach ($p in $Patterns) { if ($p -and $Name -like $p) { return $true } }; return $false }

# Folders matching one app-data pattern. "?:" stands for any drive letter; "*" is a
# wildcard whose first match fills {1} in the item name.
function Find-AppDataFolders([string]$Pattern) {
    $expanded = [Environment]::ExpandEnvironmentVariables($Pattern)
    $roots = if ($expanded.StartsWith('?:')) {
        @(Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue | Where-Object { $_.Name.Length -eq 1 } | ForEach-Object { "$($_.Name):" + $expanded.Substring(2) })
    } else { @($expanded) }
    $rx = '^' + ([regex]::Escape($expanded) -replace '^\\\?:', '[A-Za-z]:' -replace '\\\*', '([^\\]*)') + '$'
    foreach ($r in $roots) {
        foreach ($m in @(Resolve-Path -Path $r -ErrorAction SilentlyContinue)) {
            if (-not (Test-Path -LiteralPath $m.ProviderPath -PathType Container)) { continue }
            $mm = [regex]::Match($m.ProviderPath, $rx, 'IgnoreCase')
            [pscustomobject]@{ Path = $m.ProviderPath; Tag = $(if ($mm.Success -and $mm.Groups.Count -gt 1) { $mm.Groups[1].Value } else { '' }) }
        }
    }
}

$library = @((Read-JsonFile (Join-Path $ToolRoot 'catalog\app-data.json')).items) + @($Config.appData.custom | Where-Object { $_ -and $_.name -ne 'app-example' })
$seen = @{}
foreach ($item in $library) {
    $iname = [string]$item.name
    if (Test-Like $iname @($Config.appData.exclude)) { continue }
    if ($item.optional -and -not (Test-Like $iname $Include)) { continue }
    $found = @()
    foreach ($pat in @($item.paths)) { $found = @(Find-AppDataFolders $pat); if ($found.Count) { break } }
    foreach ($f in $found) {
        $tag = ($f.Tag.Trim('_').ToLower() -replace '[^a-z0-9]+', '-').Trim('-')
        $name = if ($iname -match '\{1\}') { $iname.Replace('{1}', $tag) -replace '--+', '-' } else { $iname }
        if ($seen[$name]) { continue }
        $seen[$name] = $true
        # Stored with %VARS% so the restore works for another user name.
        Backup-Folder $name (Compress-EnvPath $f.Path) ([bool]$item.admin)
    }
}

# ---------------------------------------------------------------------------
# 2. Commonly excluded file types on the drives being wiped
# ---------------------------------------------------------------------------
Write-Host 'Excluded file types (.exe, .msi, .dll, .iso, ...):' -ForegroundColor Cyan
foreach ($root in $ExcludedTypeRoots) {
    if (-not (Test-Path -LiteralPath $root)) { continue }
    $rootFull = (Resolve-Path -LiteralPath $root).Path.TrimEnd('\')
    $tag  = ($rootFull -replace '^([A-Za-z]):$', '$1-drive' -replace '^([A-Za-z]):\\', '$1-' -replace '[\\ ]', '-').ToLower()
    $name = "excluded-types-$tag"
    if (-not (Test-Wanted $name)) { continue }
    $files = @(Get-ChildItem -LiteralPath ($rootFull + '\') -Recurse -File -Force -ErrorAction SilentlyContinue |
        Where-Object { $ExcludedExt -contains $_.Extension.ToLower() -and $_.FullName -notmatch $SkipPattern })
    $big   = @($files | Where-Object { $_.Length -gt $MaxFileMB * 1MB })
    $keep  = @($files | Where-Object { $_.Length -le $MaxFileMB * 1MB })
    $rel   = @($keep | ForEach-Object { $_.FullName.Substring($rootFull.Length + 1) })
    $note  = if ($big.Count) { "skipped $($big.Count) file(s) over $MaxFileMB MB: " + (($big | ForEach-Object { "$($_.Name) ($([math]::Round($_.Length / 1GB, 1)) GB)" }) -join ', ') } else { '' }
    Backup-FileList $name 'files' $rootFull $rel ($rootFull + '\') $note
}

# ---------------------------------------------------------------------------
# 3. C:\dev extras
# ---------------------------------------------------------------------------
Write-Host 'Dev extras:' -ForegroundColor Cyan
if (Test-Path -LiteralPath $DevRoot) {
    $devFull = (Resolve-Path -LiteralPath $DevRoot).Path.TrimEnd('\')

    # Folders with no repo at their top: archive everything outside nested repos.
    foreach ($top in @(Get-ChildItem -LiteralPath $devFull -Directory -Force | Sort-Object Name)) {
        if (Test-Path -LiteralPath (Join-Path $top.FullName '.git')) { continue }
        $name = "dev-folder-$($top.Name.ToLower() -replace '[^a-z0-9._-]', '-')"
        if (-not (Test-Wanted $name)) { continue }
        $files = New-Object System.Collections.Generic.List[string]
        $stack = New-Object System.Collections.Stack
        $stack.Push($top.FullName)
        while ($stack.Count) {
            $dir = $stack.Pop()
            foreach ($item in @(Get-ChildItem -LiteralPath $dir -Force -ErrorAction SilentlyContinue)) {
                if ($item.PSIsContainer) {
                    if ($SkipDirs -contains $item.Name) { continue }
                    if (Test-Path -LiteralPath (Join-Path $item.FullName '.git')) { continue }   # nested repo: re-cloned instead
                    $stack.Push($item.FullName)
                } else { $files.Add($item.FullName.Substring($devFull.Length + 1)) }
            }
        }
        Backup-FileList $name 'files' $devFull @($files) ($devFull + '\') 'folder not in git'
    }

    # Loose files in the dev root itself.
    $rootFiles = @(Get-ChildItem -LiteralPath $devFull -File -Force | ForEach-Object Name)
    Backup-FileList 'dev-root-files' 'files' $devFull $rootFiles ($devFull + '\') 'files directly in the dev root'

    # Gitignored local files (.env etc.) from every repo, and uncommitted changes as patches.
    $reposJson = Join-Path $DataDir 'settings\dev\repos.json'
    if (-not (Test-Path -LiteralPath $reposJson)) { Write-Host "  $reposJson missing; run Export-Settings.ps1 first." -ForegroundColor Yellow }
    else {
        $repos = @(Read-JsonList $reposJson)
        $local = @(foreach ($r in $repos) {
            foreach ($f in @($r.LocalFiles)) {
                $rel = (Join-Path $r.Path $f.TrimEnd('/'))
                if (Test-Path -LiteralPath (Join-Path $devFull $rel) -PathType Leaf) { $rel }
            }
        })
        Backup-FileList 'dev-local-files' 'files' $devFull $local ($devFull + '\') 'gitignored .env/.dev.vars/settings.local.json etc. (contains secrets)'

        if ($ListOnly -and (Test-Wanted 'dev-uncommitted')) {
            $dirty = @($repos | Where-Object { $UseOnlyRepos -notcontains $_.Path -and @(git -C (Join-Path $devFull $_.Path) status --porcelain 2>$null).Count })
            if ($dirty.Count) { Save-Entry 'dev-uncommitted' 'patches' 'dev-uncommitted.zip' ($devFull + '\') $false $dirty.Count 'listed' "uncommitted changes in $($dirty.Count) repo(s)" 0 }
            else { Save-Entry 'dev-uncommitted' 'patches' $null ($devFull + '\') $false 0 'skipped' 'no uncommitted changes' }
        } elseif ((Test-Wanted 'dev-uncommitted') -and -not (Test-LeftOut 'dev-uncommitted' 'patches' ($devFull + '\') $false)) {
            $patchDir = Join-Path $Work 'patches'
            New-Item -ItemType Directory -Path $patchDir -Force | Out-Null
            $n = 0
            foreach ($r in $repos) {
                if ($UseOnlyRepos -contains $r.Path) { continue }
                $repo = Join-Path $devFull $r.Path
                $dirty = @(git -C $repo status --porcelain 2>$null)
                if (-not $dirty.Count) { continue }
                $safe = $r.Path -replace '[\\/]', '__'
                # git writes the file itself, so line endings and binary hunks survive.
                $patchFile = Join-Path $patchDir "$safe.patch"
                git -C $repo diff HEAD --binary "--output=$patchFile" 2>$null
                if ((Test-Path -LiteralPath $patchFile) -and (Get-Item -LiteralPath $patchFile).Length -eq 0) { Remove-Item -LiteralPath $patchFile }
                $untracked = @(git -C $repo ls-files --others --exclude-standard 2>$null)
                if ($untracked.Count) {
                    $ulist = Join-Path $Work "$safe-untracked.txt"
                    [IO.File]::WriteAllText($ulist, ($untracked -join "`n") + "`n", $Utf8)
                    & $Tar -a -c -f (Join-Path $patchDir "$safe-untracked.zip") -C $repo -T $ulist 2>$null
                }
                $n++
            }
            if ($n) {
                $file = 'dev-uncommitted.zip'
                $ok = Invoke-Tar (Join-Path $Destination $file) @('-a', '-c', '-f', (Join-Path $Destination $file), '-C', $patchDir, '.')
                Save-Entry 'dev-uncommitted' 'patches' $file ($devFull + '\') $false $n $(if ($ok) { 'ok' } else { 'FAILED' }) "uncommitted changes in $n repo(s); apply with git apply"
            } else {
                Save-Entry 'dev-uncommitted' 'patches' $null ($devFull + '\') $false 0 'skipped' 'no uncommitted changes'
            }
        }
    }
}

# ---------------------------------------------------------------------------
# 4. Docker named volumes
# ---------------------------------------------------------------------------
function Get-DockerVolumeSizes {
    # Ask for just names and sizes. Docker formats sizes in rounded decimal units. A large store can
    # take much longer to measure than to list: past 5 seconds, or when it fails, the sizes stay
    # unknown, and the room check warns for selected volumes.
    $sizes = [Collections.Generic.Dictionary[string,long]]::new([StringComparer]::Ordinal)
    $asked = Invoke-Docker 'system', 'df', '-v', '--format', '{{range .Volumes}}{{println .Name .Size}}{{end}}' -Docker $Docker -Seconds 5
    foreach ($line in $asked.Lines) {
        if ($line -cmatch '^(\S+) ([0-9]+(?:\.[0-9]+)?)([kMGTP]?)B$') {
            $unit = ' kMGTP'.IndexOf($Matches[3])
            $sizes[$Matches[1]] = [long]([double]$Matches[2] * [Math]::Pow(1000, $unit))
        }
    }
    $sizes
}

if ((Test-Wanted 'docker-volumes') -and -not (Test-LeftOut 'docker-volumes' 'docker' '' $false)) {
    Write-Host 'Docker volumes:' -ForegroundColor Cyan
    $listed = Get-DockerVolumes -Docker $Docker -Seconds $DockerSeconds
    # Anonymous volumes have 64-hex names and belong to throwaway containers.
    $named = @($listed.Names | Where-Object { $_ -notmatch '^[0-9a-f]{64}$' })
    $problem = switch ($listed.State) {
        'ok' { $null }
        'no-answer' { 'Docker did not answer: wait until Docker Desktop is running, or restart it' }
        'no-list' { 'Docker did not list its volumes: restart Docker Desktop' }
        default { 'Docker is not running: start Docker Desktop' }
    }
    if ($listed.State -eq 'missing') {
        Save-Entry 'docker-volumes' 'docker' $null '' $false 0 'skipped' 'Docker is not installed'
    } elseif ($problem) {
        Save-Entry 'docker-volumes' 'docker' $null '' $false 0 'NOT RUN' "$problem, then rerun with -Only docker-volumes"
        $entries['docker-volumes'] | Add-Member -NotePropertyName DockerProblem -NotePropertyValue $listed.State
    } elseif ($ListOnly) {
        $vols = $named
        $sizes = if ($vols.Count) { Get-DockerVolumeSizes }
        $bytes = [long]0
        $volumeBytes = @(foreach ($v in $vols) {
            if ($sizes.ContainsKey($v)) { $bytes += $sizes[$v]; $sizes[$v] } else { $null }
        })
        Save-Entry 'docker-volumes' 'docker' 'docker-volumes' '' $false $vols.Count 'listed' "$($vols.Count) named volume(s)" $bytes
        $entries['docker-volumes'] | Add-Member -NotePropertyName Volumes -NotePropertyValue $vols
        $entries['docker-volumes'] | Add-Member -NotePropertyName VolumeBytes -NotePropertyValue $volumeBytes
    } else {
        $volDir = Join-Path $Destination 'docker-volumes'
        New-Item -ItemType Directory -Path $volDir -Force | Out-Null
        $vols = @($named | Where-Object { -not (Test-PlanLeavesOut $Plan 'docker-volumes' 'docker-volumes' $_) })
        $done = 0; $fail = @()
        foreach ($v in $vols) {
            # Restore takes every .tgz, even after an interrupted capture.
            $partName = [guid]::NewGuid().ToString('N') + '.part'
            $partial = Join-Path $volDir $partName
            try {
                $archive = Invoke-Docker 'run', '--rm', '-v', "${v}:/data:ro", '-v', "${volDir}:/backup", 'alpine', 'tar', 'czf', "/backup/$partName", '-C', '/data', '.' -Docker $Docker -Seconds $DockerSeconds
                if ($archive.State -eq 'ok' -and (Test-Path -LiteralPath $partial -PathType Leaf)) {
                    Move-Item -LiteralPath $partial -Destination (Join-Path $volDir "$v.tgz") -Force
                    $done++
                } else { $fail += $v }
            } finally {
                if (Test-Path -LiteralPath $partial -PathType Leaf) { Remove-Item -LiteralPath $partial -Force }
            }
        }
        $note = "$done of $($vols.Count) named volumes" + $(if ($fail.Count) { "; failed: $($fail -join ', ')" } else { '' })
        $entries['docker-volumes'] = [pscustomobject]@{
            Name = 'docker-volumes'; Kind = 'docker'; File = 'docker-volumes'; RestoreTo = ''; Admin = $false
            Files = $done; SizeMB = [math]::Round(((Get-ChildItem -LiteralPath $volDir -File | Measure-Object Length -Sum).Sum) / 1MB, 1)
            Status = $(if ($fail.Count) { 'PARTIAL' } else { 'ok' }); Note = $note; Created = (Get-Date -Format 'yyyy-MM-dd HH:mm')
        }
        Write-Host "  docker-volumes                     $($entries['docker-volumes'].Status)  $note"
    }
}

# ---------------------------------------------------------------------------
# 5. Your files
# ---------------------------------------------------------------------------
# Each of the user's own folders is one item (files-documents), its archive holding the files
# relative to the folder, so a restore puts them into the new account's own folder wherever that
# is. Junctions (Documents' hidden "My Music" and the like) aren't followed.
if (-not $PSBoundParameters.ContainsKey('UserFolders')) { $UserFolders = Get-UserFolders }
# A folder a cloud service syncs comes back when the user signs in, so it is left out unless the
# plan's Include ticks it. The probe's list (lib\Probe.ps1) is the Ready check's; the volumes come
# from CIM, which answers at once where Get-Volume can take many seconds.
if (-not $PSBoundParameters.ContainsKey('SyncedFolders')) {
    . (Join-Path $scriptDir 'lib\Probe.ps1')
    $volumes = @(Get-CimInstance Win32_LogicalDisk -ErrorAction SilentlyContinue | ForEach-Object { [pscustomobject]@{ FileSystemLabel = [string]$_.VolumeName; DriveLetter = ([string]$_.DeviceID).TrimEnd(':') } })
    $SyncedFolders = @(Get-ProbeSyncedFolders $volumes)
}
# A Proton location is useful for finding Backups, never for omitting personal files.
$syncedRoots = @(@($SyncedFolders) | Where-Object { $_ -and $_.path -and $_.service -ne 'proton-drive' } | ForEach-Object { [pscustomobject]@{ Service = [string]$_.service; Path = ([string]$_.path).TrimEnd('\') } })
$devRootFull = if ($DevRoot) { [IO.Path]::GetFullPath($DevRoot).TrimEnd('\') } else { '' }

# The service that syncs $Path (it is a synced folder, or inside one), or ''.
function Get-SyncService([string]$Path) {
    foreach ($s in $syncedRoots) {
        if ($Path -eq $s.Path -or $Path.StartsWith($s.Path + '\', [StringComparison]::OrdinalIgnoreCase)) { return $s.Service }
    }
    return ''
}
# Folders a walk leaves alone: a synced folder deeper down, and the dev root, which the repos and
# dev-extras steps bring back.
function Test-WalkSkips([string]$Path) {
    if ($devRootFull -and $Path -eq $devRootFull) { return $true }
    foreach ($s in $syncedRoots) { if ($Path -eq $s.Path) { return $true } }
    return $false
}

# The files under $Dir, relative to $Root, and their total size.
function Get-FolderFiles([string]$Root, [string]$Dir) {
    $files = New-Object System.Collections.Generic.List[string]
    $bytes = [long]0
    $stack = New-Object System.Collections.Stack
    $stack.Push($Dir)
    while ($stack.Count) {
        foreach ($item in @(Get-ChildItem -LiteralPath $stack.Pop() -Force -ErrorAction SilentlyContinue)) {
            $reparse = [bool]($item.Attributes -band [IO.FileAttributes]::ReparsePoint)
            if ($item.PSIsContainer) { if (-not $reparse -and -not (Test-WalkSkips $item.FullName)) { $stack.Push($item.FullName) }; continue }
            $files.Add($item.FullName.Substring($Root.Length + 1))
            $bytes += $item.Length
        }
    }
    [pscustomobject]@{ Files = $files.ToArray(); Bytes = $bytes }
}

function Backup-UserFolder([string]$Folder, [string]$Path) {
    $name = "files-$($Folder.ToLower())"
    if (-not (Test-Wanted $name)) { return }
    $restoreTo = Compress-EnvPath $Path
    if (Test-LeftOut $name 'user-folder' $restoreTo $false) { return }
    if (-not $Path -or -not (Test-Path -LiteralPath $Path -PathType Container)) { Save-Entry $name 'user-folder' $null $restoreTo $false 0 'skipped' 'not found'; return }
    $full = (Resolve-Path -LiteralPath $Path).ProviderPath.TrimEnd('\')
    $service = Get-SyncService $full
    if ($service -and -not $ListOnly -and -not (Test-PlanIncludes $Plan 'extras' $name)) {
        Save-Entry $name 'user-folder' $null $restoreTo $false 0 'skipped' "left out: synced with $(Get-SyncServiceName $service), so it comes back when you sign in"
        $entries[$name] | Add-Member -NotePropertyName Folder -NotePropertyValue $Folder -Force
        $entries[$name] | Add-Member -NotePropertyName Synced -NotePropertyValue $service -Force
        return
    }
    # Its files directly inside, and each folder inside it: an item of the plan's your-files list
    # (Documents/Taxes) that the plan can untick, or tick in Include when it is synced. A scan lists
    # and sizes them all.
    $files = New-Object System.Collections.Generic.List[string]
    $bytes = [long]0
    $subfolders = @()
    foreach ($child in @(Get-ChildItem -LiteralPath $full -Force -ErrorAction SilentlyContinue | Sort-Object Name)) {
        if (-not $child.PSIsContainer) { $files.Add($child.Name); $bytes += $child.Length; continue }
        if ($child.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
        if ($devRootFull -and $child.FullName -eq $devRootFull) { continue }
        $key = "$Folder/$($child.Name)"
        # Inside a synced folder the whole folder is synced, and ticked as one.
        $subService = if ($service) { '' } else { Get-SyncService $child.FullName }
        $leftOut = -not $ListOnly -and ((Test-PlanLeavesOut $Plan 'your-files' 'your-files' $key -LinuxStep 'your-files') -or
            ($subService -and -not (Test-PlanIncludes $Plan 'your-files' $key)))
        $sub = if ($leftOut) { $null } else { Get-FolderFiles $full $child.FullName }
        if ($sub) { foreach ($f in $sub.Files) { $files.Add($f) }; $bytes += $sub.Bytes }
        $subFiles = 0; $subBytes = 0
        if ($sub) { $subFiles = $sub.Files.Count; $subBytes = $sub.Bytes }
        $subfolders += [pscustomobject]@{ Name = $child.Name; Key = $key; Files = $subFiles; Bytes = $subBytes; LeftOut = [bool]$leftOut; Synced = $subService }
    }
    $found = [pscustomobject]@{ Files = $files.ToArray(); Bytes = $bytes }
    if (-not $found.Files.Count) { Save-Entry $name 'user-folder' $null $restoreTo $false 0 'skipped' 'empty' }
    elseif ($ListOnly) { Save-Entry $name 'user-folder' "$name.zip" $restoreTo $false $found.Files.Count 'listed' '' $found.Bytes }
    else {
        $file = "$name.zip"
        $status = 'FAILED'; $note = ''
        try {
            $made = Write-FolderZip (Join-Path $Destination $file) $full $found.Files
            $status = if (-not $made.Written) { 'FAILED' } elseif ($made.Failed.Count) { 'PARTIAL' } else { 'ok' }
            # A file another program holds open can't be read.
            if ($made.Failed.Count) { $note = "$($made.Written) of $($found.Files.Count) files archived; couldn't read $($made.Failed[0])" }
        } catch { $note = $_.Exception.Message }
        Save-Entry $name 'user-folder' $file $restoreTo $false $found.Files.Count $status $note
    }
    $entries[$name] | Add-Member -NotePropertyName Folder -NotePropertyValue $Folder -Force
    $entries[$name] | Add-Member -NotePropertyName Subfolders -NotePropertyValue @($subfolders) -Force
    $entries[$name] | Add-Member -NotePropertyName Synced -NotePropertyValue $service -Force
}

Write-Host 'Your files:' -ForegroundColor Cyan
foreach ($f in @($UserFolders.Keys)) { Backup-UserFolder ([string]$f) ([string]$UserFolders[$f]) }

# ---------------------------------------------------------------------------
# 6. Wi-Fi networks
# ---------------------------------------------------------------------------
# Each saved network's profile, its key in clear text, in one archive (wifi.zip), and in the
# manifest each network's name and security, which the plan lists and the restores read. A scan
# exports no key: its folder isn't encrypted. The profiles are exported into $Work, which is
# removed at the end, and only the ones the plan keeps are archived.
function Backup-Wifi {
    $name = 'wifi'
    if (-not (Test-Wanted $name)) { return }
    if (Test-LeftOut $name 'wifi' '' $true) { return }
    # Run on its own, onto a drive with nothing encrypted, it archives the keys only when asked
    # (-Include wifi), as a Back up that includes passwords and keys asks ($SecretOptional).
    if (-not (Test-Like $name $Include)) { Save-Entry $name 'wifi' $null '' $true 0 'skipped' 'left out: add -Include wifi to archive the keys'; return }
    $dir = Join-Path $Work 'wifi'
    try {
        $found = @(Export-WifiNetworks $dir -WithKeys:(-not $ListOnly) -Netsh $Netsh)
        $exportExit = $LASTEXITCODE
        # A PC without a wireless adapter can return a nonzero exit and no profiles.
        # Once netsh wrote any profiles, a nonzero exit means the list may be incomplete.
        $note = if ($exportExit) { "Wi-Fi export incomplete (netsh exit $exportExit)" } else { '' }
        if (-not $found.Count) {
            if ($exportExit -and (& $WifiAdapter)) { Save-Entry $name 'wifi' $null '' $true 0 'FAILED' $note }
            else { Save-Entry $name 'wifi' $null '' $true 0 'skipped' 'no Wi-Fi networks saved' }
            return
        }
        $networks = @(foreach ($n in $found) {
            $leftOut = -not $ListOnly -and (Test-PlanLeavesOut $Plan 'wifi' 'wifi' $n.Name -LinuxStep 'wifi')
            [pscustomobject]@{ Name = $n.Name; Security = $n.Security; Encryption = $n.Encryption; Hidden = $n.Hidden; File = $n.File; LeftOut = [bool]$leftOut }
        })
        $kept = @($networks | Where-Object { -not $_.LeftOut })
        $bytes = [long](@($kept | ForEach-Object { (Get-Item -LiteralPath (Join-Path $dir $_.File)).Length }) | Measure-Object -Sum).Sum
        if ($ListOnly) {
            $status = if ($exportExit) { 'PARTIAL' } else { 'listed' }
            Save-Entry $name 'wifi' "$name.zip" '' $true $kept.Count $status $note $bytes
        } elseif (-not $kept.Count) {
            if ($exportExit) { Save-Entry $name 'wifi' $null '' $true 0 'FAILED' $note }
            else { Save-Entry $name 'wifi' $null '' $true 0 'skipped' 'every network unticked' }
        } else {
            $made = Write-FolderZip (Join-Path $Destination "$name.zip") $dir @($kept | ForEach-Object File)
            $status = if ($made.Written -ne $kept.Count) { 'FAILED' } elseif ($exportExit) { 'PARTIAL' } else { 'ok' }
            Save-Entry $name 'wifi' "$name.zip" '' $true $kept.Count $status $note
        }
        $entries[$name] | Add-Member -NotePropertyName Networks -NotePropertyValue @($networks) -Force
    } finally {
        Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Write-Host 'Wi-Fi:' -ForegroundColor Cyan
Backup-Wifi

# ---------------------------------------------------------------------------
# 7. Browser bookmarks and extension lists
# ---------------------------------------------------------------------------
# Each Chrome, Edge and Firefox profile's bookmarks and extension list (lib\Browsers.ps1), in one
# archive (browsers.zip, a folder for each profile), and in the manifest each profile with its
# counts, which the plan lists and the restores read. Nothing else from a profile: no history,
# passwords, cookies or sign-ins.
function Backup-Browsers {
    $name = 'browsers'
    if (-not (Test-Wanted $name)) { return }
    if (Test-LeftOut $name 'browsers' '' $false) { return }
    $roots = if ($BrowserRoots) { $BrowserRoots } else { Get-BrowserRoots }
    $dir = Join-Path $Work 'browsers'
    try {
        $profiles = @(foreach ($p in @(Get-BrowserProfiles $roots)) {
            $leftOut = -not $ListOnly -and (Test-PlanLeavesOut $Plan 'browsers' 'browsers' $p.Key -LinuxStep 'browsers')
            $into = Join-Path $dir $p.Folder
            try { $made = Export-BrowserProfile $p $into -ListOnly:($ListOnly -or $leftOut) } catch {
                Write-Host "  $($p.Key): couldn't read it: $($_.Exception.Message)" -ForegroundColor Yellow
                continue
            }
            if ($made.Problem) { Write-Host "  $($p.Key): $($made.Problem)" -ForegroundColor Yellow }
            if (-not $made.Bookmarks -and -not $made.Extensions) { continue }
            [pscustomobject]@{
                Key = $p.Key; Browser = $p.Browser; Profile = $p.Profile; Name = $p.Name; Folder = $p.Folder
                Bookmarks = $made.Bookmarks; Importable = $made.Importable; Extensions = $made.Extensions; AsOf = $made.AsOf; Bytes = $made.Bytes
                Files = @($made.Files | ForEach-Object { "$($p.Folder)\$_" }); LeftOut = [bool]$leftOut
            }
        })
        if (-not $profiles.Count) { Save-Entry $name 'browsers' $null '' $false 0 'skipped' 'no Chrome, Edge or Firefox profile with bookmarks or extensions'; return }
        $kept = @($profiles | Where-Object { -not $_.LeftOut })
        $bytes = [long](@($kept | ForEach-Object Bytes) | Measure-Object -Sum).Sum
        if ($ListOnly) { Save-Entry $name 'browsers' "$name.zip" '' $false $kept.Count 'listed' '' $bytes }
        elseif (-not $kept.Count) { Save-Entry $name 'browsers' $null '' $false 0 'skipped' 'every profile unticked' }
        else {
            $files = @($kept | ForEach-Object { $_.Files })
            $made = Write-FolderZip (Join-Path $Destination "$name.zip") $dir $files
            $status = if ($made.Written -eq $files.Count) { 'ok' } else { 'FAILED' }
            Save-Entry $name 'browsers' "$name.zip" '' $false $kept.Count $status ''
        }
        $list = @($profiles | ForEach-Object { $_ | Select-Object Key, Browser, Profile, Name, Folder, Bookmarks, Importable, Extensions, AsOf, LeftOut })
        $entries[$name] | Add-Member -NotePropertyName Profiles -NotePropertyValue $list -Force
    } finally {
        Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Write-Host 'Browsers:' -ForegroundColor Cyan
Backup-Browsers

# ---------------------------------------------------------------------------
# Manifest and README
# ---------------------------------------------------------------------------
$items = @($entries.Values | Sort-Object Name)
$manifest = [ordered]@{ Computer = $env:COMPUTERNAME; Updated = (Get-Date -Format 'yyyy-MM-dd HH:mm'); Items = $items }
[IO.File]::WriteAllText($manifestPath, ($manifest | ConvertTo-Json -Depth 5), $Utf8)

$NL = "`r`n"
$md  = "# Hopover extras$NL$NL"
$md += "Made by Backup-Extras.ps1 on $env:COMPUTERNAME, last updated $($manifest.Updated). Restore with ``Restore.ps1`` (reads manifest.json).$NL$NL"
$md += "**dev-local-files.zip holds secrets (.env files).** Keep this drive private.$NL$NL"
$md += "Archives are zip files (made with Windows tar). On Linux, linux/restore-linux.sh reads them too.$NL$NL"
$md += "| Item | Status | Files | MB | Restores to | Note |$NL| --- | --- | --- | --- | --- | --- |$NL"
foreach ($i in $items) { $md += "| $($i.Name) | $($i.Status) | $($i.Files) | $($i.SizeMB) | $($i.RestoreTo)$(if ($i.Admin) { ' (admin)' }) | $(($i.Note -replace '\|', '/')) |$NL" }
[IO.File]::WriteAllText((Join-Path $Destination 'README.md'), $md, $Utf8)

Remove-Item -LiteralPath $Work -Recurse -Force -ErrorAction SilentlyContinue

$bad = @($items | Where-Object { $_.Status -in 'FAILED', 'PARTIAL', 'NOT RUN' })
$total = [math]::Round((($items | Measure-Object SizeMB -Sum).Sum) / 1024, 1)
Write-Host ''
Write-Host "Manifest: $manifestPath  ($($items.Count) items, $total GB)" -ForegroundColor Green
if ($bad.Count) {
    Write-Host "Needs attention: $(($bad | ForEach-Object { "$($_.Name) ($($_.Status))" }) -join ', ')" -ForegroundColor Yellow
    exit 1
}
# Callers read LASTEXITCODE even when this script finishes normally.
exit 0
