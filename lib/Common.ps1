# lib\Common.ps1: helpers shared by the scripts in the tool root.
#
#     $scriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
#     . (Join-Path $scriptDir 'lib\Common.ps1')
#     $DataDir = Resolve-DataDir $DataDir
#     $Config  = Get-Options $DataDir
#
# Works in Windows PowerShell 5.1 (what a fresh install has) and PowerShell 7.

$ToolRoot = Split-Path -Parent $PSScriptRoot
$Utf8     = New-Object System.Text.UTF8Encoding($false)

# powershell -File passes "a,b" as one string; split list parameters ourselves.
function Split-List([string[]]$Values) {
    @($Values | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
}

function Test-IsAdmin {
    ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# The data folder holds one person's exports and config, apart from the tool:
# -DataDir, else $env:HOPOVER_DATA, else .\data next to the scripts.
function Resolve-DataDir([string]$DataDir) {
    if (-not $DataDir) { $DataDir = $env:HOPOVER_DATA }
    if (-not $DataDir) { $DataDir = Join-Path $ToolRoot 'data' }
    return [IO.Path]::GetFullPath([Environment]::ExpandEnvironmentVariables($DataDir)).TrimEnd('\')
}

# %VARS% and a leading ~ expanded.
function Expand-ConfigPath([string]$Path) {
    if (-not $Path) { return $Path }
    $p = [Environment]::ExpandEnvironmentVariables($Path)
    if ($p -eq '~' -or $p.StartsWith('~\') -or $p.StartsWith('~/')) { $p = $env:USERPROFILE + $p.Substring(1) }
    return $p
}

# The reverse, so archived paths still work for a different user name or drive layout.
function Compress-EnvPath([string]$Path) {
    foreach ($v in 'LOCALAPPDATA', 'APPDATA', 'ProgramFiles(x86)', 'ProgramFiles', 'ProgramData', 'USERPROFILE') {
        $val = [Environment]::GetEnvironmentVariable($v)
        if ($val -and $Path.StartsWith($val.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)) { return "%$v%" + $Path.Substring($val.TrimEnd('\').Length) }
        if ($val -and $Path -eq $val.TrimEnd('\')) { return "%$v%" }
    }
    return $Path
}

# ConvertFrom-Json gives PSCustomObjects (and 5.1 has no -AsHashtable); configs are easier as hashtables.
function ConvertTo-PlainHashtable($Value) {
    if ($null -eq $Value) { return $null }
    if ($Value -is [System.Management.Automation.PSCustomObject]) {
        $h = [ordered]@{}
        foreach ($p in $Value.PSObject.Properties) { $h[$p.Name] = ConvertTo-PlainHashtable $p.Value }
        return $h
    }
    if ($Value -is [System.Collections.IEnumerable] -and $Value -isnot [string]) {
        return , @($Value | ForEach-Object { ConvertTo-PlainHashtable $_ })
    }
    return $Value
}

# Defaults for every Option. See config.example.json for what each one means.
function Get-ConfigDefaults {
    [ordered]@{
        devRoot           = 'C:\dev'
        repoDepth         = 3
        useOnlyRepos      = @()
        migrationRoot     = ''
        wipedDrives       = @()
        excludedTypeRoots = @('%USERPROFILE%\Downloads')
        maxFileMB         = 1024
        portableRoots     = @('%USERPROFILE%\OneDrive\Documents', '%USERPROFILE%\Documents', '%USERPROFILE%\Desktop', '%USERPROFILE%\Downloads',
                              '%USERPROFILE%\Portable', '%USERPROFILE%\Apps', '%USERPROFILE%\Tools')
        appData           = [ordered]@{ include = @(); exclude = @(); custom = @() }
        backup            = [ordered]@{ provider = 'auto'; maxRemainingMB = 1024 }
        confirm           = @()
        linux             = [ordered]@{ devRoot = '~/dev'; prefer = @('vendor', 'distro', 'portable', 'flatpak'); aur = 'auto'; flatpak = $true; nodeMajor = 24; wipedDrives = @() }
    }
}

# Where Hopover keeps its Options on this PC: %LOCALAPPDATA%\Hopover\options.json, or the file
# HOPOVER_OPTIONS names. The elevated helper (Invoke-AdminSteps.ps1) sets that to the user's file:
# it runs as whoever approved the administrator prompt, whose own LOCALAPPDATA may be another
# account's. restore_linux.py's options_path follows the same rule.
function Get-OptionsPath {
    if ($env:HOPOVER_OPTIONS) { return $env:HOPOVER_OPTIONS }
    $base = $env:LOCALAPPDATA
    if (-not $base) { $base = Join-Path $env:USERPROFILE 'AppData\Local' }
    return Join-Path $base 'Hopover\options.json'
}

# One options file's keys over $Options, one level deep for the nested sections. $schema and
# _comment keys are skipped at both levels. restore_linux.py's load_options follows the same rule.
function Merge-OptionsFile($Options, [string]$File) {
    if (-not (Test-Path -LiteralPath $File)) { return $false }
    $user = ConvertTo-PlainHashtable (Read-JsonFile $File)
    foreach ($k in @($user.Keys)) {
        if ($k.StartsWith('$') -or $k.StartsWith('_')) { continue }
        if ($Options[$k] -is [System.Collections.IDictionary] -and $user[$k] -is [System.Collections.IDictionary]) {
            foreach ($k2 in @($user[$k].Keys)) {
                if ($k2.StartsWith('$') -or $k2.StartsWith('_')) { continue }
                $Options[$k][$k2] = $user[$k][$k2]
            }
        } else {
            $Options[$k] = $user[$k]
        }
    }
    return $true
}

# Hopover's Options, in layers: the defaults, then the data folder's config.json (the layout
# from before Options), then options.json in the per-user Hopover folder. A later layer wins key
# by key, so a config.json key that options.json doesn't set still applies.
# _file is the file to edit: options.json when it exists, else the data folder's config.json,
# which survives the wipe with the data folder (options.json sits on the Windows drive).
function Get-Options([string]$DataDir) {
    $opt = Get-ConfigDefaults
    $configFile  = if ($DataDir) { Join-Path $DataDir 'config.json' } else { '' }
    $optionsFile = Get-OptionsPath
    $hasConfig  = $configFile -and (Merge-OptionsFile $opt $configFile)
    $hasOptions = Merge-OptionsFile $opt $optionsFile
    $opt['_file']   = if ($configFile -and -not $hasOptions) { $configFile } else { $optionsFile }
    $opt['_exists'] = [bool]($hasConfig -or $hasOptions)
    return $opt
}

# Sets one Option in this user's options file (Get-OptionsPath), keeping the file's other keys.
# The data folder's config.json is only ever read: options.json, the later layer, wins.
function Set-OptionsValue([string]$Key, $Value) {
    $file = Get-OptionsPath
    $user = [ordered]@{}
    if (Test-Path -LiteralPath $file -PathType Leaf) {
        # As UTF-8: Windows PowerShell 5.1 reads a file without a BOM in the ANSI code page, and
        # this one is written back.
        $read = ConvertTo-PlainHashtable (Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json)
        if ($read -is [System.Collections.IDictionary]) { $user = $read }
    }
    $user[$Key] = $Value
    New-Item -ItemType Directory -Path (Split-Path -Parent $file) -Force | Out-Null
    $tmp = "$file.tmp"
    [IO.File]::WriteAllText($tmp, (ConvertTo-Json -InputObject $user -Depth 10), $Utf8)
    Move-Item -LiteralPath $tmp -Destination $file -Force
}

# Drive letters that will be erased by the reinstall: the Windows drive always, plus the
# wipedDrives Option. Letters come back upper-case and without a colon, each once. $SystemDrive
# names the Windows drive (the Ready check passes the system probe's).
function Get-WipedDrives($Options, [string[]]$SystemDrive = @($env:SystemDrive)) {
    $letters = @($SystemDrive) + @($Options['wipedDrives']) |
        Where-Object { $_ } | ForEach-Object { ([string]$_).Trim().TrimEnd('\', '/', ':').ToUpper() } | Where-Object { $_ -match '^[A-Z]$' }
    $seen = @{}
    return @($letters | Where-Object { -not $seen.ContainsKey($_) -and ($seen[$_] = $true) })
}

# A setting that must be set before a script can run.
function Assert-ConfigValue($Config, [string]$Name, [string]$Why) {
    if (-not $Config[$Name]) {
        throw "Set ""$Name"" in $($Config['_file']) ($Why). config.example.json in the tool folder lists every option."
    }
}

# Read as UTF-8, as Hopover writes it ($Utf8, no BOM): Windows PowerShell 5.1's Get-Content would
# read such a file in the ANSI code page, garbling a name like "Sam's Phone" with a typographic
# apostrophe.
# .NET resolves a relative path from the process's folder, not PowerShell's: resolve it first.
function Read-JsonFile([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    return ([IO.File]::ReadAllText((Resolve-Path -LiteralPath $Path).ProviderPath) | ConvertFrom-Json)
}
# A text file Hopover wrote ($Utf8, as Export-Settings.ps1's PATH and extension lists), as its
# lines, read as UTF-8 for the same reason as Read-JsonFile; no lines when it isn't there.
function Read-TextLines([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return @() }
    return [IO.File]::ReadAllLines((Resolve-Path -LiteralPath $Path).ProviderPath)
}
# PS 5.1 returns a top-level JSON array as one object; this always yields the elements.
function Read-JsonList([string]$Path) { $p = Read-JsonFile $Path; if ($null -eq $p) { return @() }; return @($p | ForEach-Object { $_ }) }

function Get-LinuxSource([string]$DataDir) {
    if (-not $DataDir) { return }
    $parent = Split-Path -Parent ([IO.Path]::GetFullPath($DataDir))
    if (-not $parent) { return }
    $source = Read-JsonFile (Join-Path $parent 'hopover.json')
    if ($source.sourceOs -eq 'linux') { return $source }
}

# Only a key in the local catalog can select a winget id. A raw Linux launcher is for display.
function Get-WindowsApps($Source) {
    $catalog = Read-JsonFile (Join-Path $ToolRoot 'catalog\linux-packages.json')
    $seen = @{}
    foreach ($app in $Source.apps) {
        $key = [string]$app.catalogKey
        $entry = if ($key) { $catalog.packages.PSObject.Properties[$key] }
        if (-not $key) {
            $key = [string]($app.PSObject.Properties | Where-Object Name -NE 'catalogKey' | Select-Object -First 1 -ExpandProperty Value)
        }
        if (-not $key -or $seen.ContainsKey($key)) { continue }
        $seen[$key] = $true
        $id = $null
        $alternative = $null
        if ($entry -and $entry.Value.methods) {
            $id = $catalog.windows.winget.($entry.Name)
            if (-not $id -and $entry.Name -match '^[A-Za-z0-9_-]+\.') { $id = $entry.Name }
            $alternative = $catalog.windows.alternatives.($entry.Name)
        }
        $name = if ($entry.Value.name) { $entry.Value.name } else { $key }
        $detail = if ($id) { "winget: $id" }
            elseif ($alternative) { "Try $alternative on Windows." }
            else { 'No matching winget package. Check for a Windows installer by hand.' }
        [pscustomobject]@{ Key = $key; Name = $name; Id = $id; Detail = $detail }
    }
}

# A Backup's passwords and keys (GLOSSARY.md) sit in its own part, secrets\, beside data\: the
# values of the secret environment variables (env-user.json, env-machine.json, as { Variables })
# and, under settings\, the original of each exported file the settings export redacted, at the
# same path as its redacted copy under data\settings\. Only an encrypted Backup that includes
# passwords and keys has one. The folder of the data folder $DataDir's Backup, or $null when
# $DataDir isn't a Backup's (a data folder kept in git never has one) or the Backup has none.
# restore_linux.py's secrets_dir follows the same rule.
function Get-SecretsDir([string]$DataDir) {
    if (-not $DataDir) { return $null }
    $root = Split-Path -Parent ([IO.Path]::GetFullPath($DataDir))
    if (-not $root -or -not (Test-Path -LiteralPath (Join-Path $root 'hopover.json') -PathType Leaf)) { return $null }
    $dir = Join-Path $root 'secrets'
    if (Test-Path -LiteralPath $dir -PathType Container) { return $dir }
    return $null
}

# The MCP servers the settings export found (claude\mcp-servers.json, { user, projects }): whole,
# as a Backup with passwords and keys keeps them in $Secrets (Get-SecretsDir), or as the export
# under $Settings (a data folder's settings\) wrote them, their header and env values redacted.
function Read-McpServers([string]$Settings, $Secrets) {
    $whole = if ($Secrets) { Join-Path $Secrets 'settings\claude\mcp-servers.json' } else { $null }
    if ($whole -and (Test-Path -LiteralPath $whole -PathType Leaf)) { return (Read-JsonFile $whole) }
    return (Read-JsonFile (Join-Path $Settings 'claude\mcp-servers.json'))
}

# How Restore.ps1 adds the user MCP server $Name, read by Read-McpServers, with
# `claude mcp add-json <name> - --scope user`: the server's JSON for its standard input (Json),
# which no cmd.exe rewrites (the npm claude is claude.cmd), with its type filled in when the export
# has none; what it prints instead (Shown), which says how many header and env values it passes,
# never what they are, nor a command's arguments; and what Customize lists (Detail). $null when it
# can't add it: a value the export withheld (a Backup without passwords and keys), a name that
# isn't letters, digits, -, _ or . (it is still an argument), or neither a URL nor a command.
# restore_linux.py's mcp_add builds the same for Linux.
function Get-McpAdd([string]$Name, $Server) {
    if ($Name -cnotmatch '\A[A-Za-z0-9_.-]+\z') { return $null }
    $count = 0
    foreach ($key in 'headers', 'env') {
        $set = $Server.$key
        if ($null -eq $set) { continue }
        foreach ($p in @($set.PSObject.Properties)) {
            if ([string]$p.Value -match '<redacted') { return $null }
            $count++
        }
    }
    if ($Server.url) {
        $type = if ($Server.type) { [string]$Server.type } else { 'http' }
        $command = @(); $detail = "$type $($Server.url)"; $shown = "claude mcp add-json $Name --scope user: $type $($Server.url)"
    } elseif ($Server.command) {
        $type = if ($Server.type) { [string]$Server.type } else { 'stdio' }
        $detail = "$type $($Server.command)"
        $command = @([string]$Server.command) + @($Server.args | Where-Object { $null -ne $_ } | ForEach-Object { [string]$_ })
        $shown = "claude mcp add-json $Name --scope user: $type $($command[0])" + $(if ($command.Count -gt 1) { " ($($command.Count - 1) argument(s) not shown)" } else { '' })
    } else { return $null }
    if ($count) { $shown += " (with $count header and env value(s), not shown)"; $detail += ' (with its passwords and keys, kept in this Backup)' }
    # The entry as the export has it, with its type first when it had none.
    $entry = [ordered]@{}
    if (-not $Server.type) { $entry.type = $type }
    foreach ($p in @($Server.PSObject.Properties)) { $entry[$p.Name] = $p.Value }
    return [pscustomobject]@{ Json = (ConvertTo-Json -InputObject $entry -Depth 10 -Compress); Shown = $shown; Detail = $detail }
}

# The groups of a Backup (catalog\groups.json), in the order the page shows them: each with its id
# and the restore steps it owns on Windows and on Linux.
$script:GroupsCache = $null
function Get-Groups {
    if ($null -eq $script:GroupsCache) { $script:GroupsCache = @((Read-JsonFile (Join-Path $ToolRoot 'catalog\groups.json')).groups) }
    return $script:GroupsCache
}

# The group that owns a step of the Windows restore, or $null for a step no group names.
function Get-StepGroup([string]$Step) {
    foreach ($g in Get-Groups) { if (@($g.windows) -contains $Step) { return [string]$g.id } }
    return $null
}

# The folder Back up suggests in a synced folder, which Restore searches too; Google Drive's drive,
# known by its label, refuses a folder at its top level, so there it goes in My Drive.
$SyncedBackupFolder = 'Hopover Backups'
$GoogleDriveLabel = 'Google Drive'
$GoogleMyDrive = 'My Drive'
function Get-SyncedBackupFolder([string]$Service, [string]$Path) {
    # Path text, not Join-Path: Windows PowerShell 5.1's refuses a drive that isn't there.
    $folder = $Path.TrimEnd('\')
    if ($Service -eq 'google-drive' -and $folder -match '^[A-Za-z]:$') { $folder += "\$GoogleMyDrive" }
    return "$folder\$SyncedBackupFolder"
}

# Proton Drive 3.2.0 registered ProtonDrive!SID!UserId!MappingId. In the Windows
# observation for #127, pausing and resuming left both paths and mapping Status
# unchanged. Status 1 means setup completed, not that uploads completed.
# Stale registrations are modelled by mismatched accounts, missing folders or
# a disconnected provider. A live sign-out was not tested. Never infer that a
# copy is safe from these fields or use this list to exclude personal files.
function Get-ProtonRegistrations {
    $manager = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\SyncRootManager'
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    foreach ($key in @(Get-ChildItem -LiteralPath $manager -ErrorAction Stop | Where-Object PSChildName -Like "ProtonDrive!$sid!*" | Select-Object -First 32)) {
        $roots = $key.OpenSubKey('UserSyncRoots')
        if ($roots) {
            try { [pscustomobject]@{ name = $key.PSChildName; path = $roots.GetValue($sid) } }
            finally { $roots.Dispose() }
        }
    }
}

# CF_SYNC_ROOT_INFO_PROVIDER (cfapi.h): status followed by two WCHAR[256] fields.
# A connected provider is evidence about this location only, never the upload.
function Get-ProtonProviderState([string]$Path) {
    if (-not ('Hopover.CloudFiles' -as [type])) {
        Add-Type -ErrorAction Stop -TypeDefinition @'
using System.Runtime.InteropServices;
namespace Hopover {
    public static class CloudFiles {
        [DllImport("cldapi.dll", CharSet=CharSet.Unicode, ExactSpelling=true)]
        public static extern int CfGetSyncRootInfoByPath(string path, int kind,
            [Out] byte[] buffer, int size, out int length);
    }
}
'@
    }
    $buffer = New-Object byte[] 1028
    $length = 0
    $hr = [Hopover.CloudFiles]::CfGetSyncRootInfoByPath($Path, 2, $buffer, $buffer.Length, [ref]$length)
    if ($hr -eq 0 -and $length -eq $buffer.Length -and
        [Text.Encoding]::Unicode.GetString($buffer, 4, 512).Split([char]0)[0] -match '^Proton ?Drive$') {
        return [BitConverter]::ToUInt32($buffer, 0)
    }
}

function Get-ProtonDriveFolders {
    try {
        $dir = Join-Path $env:LOCALAPPDATA 'Proton\Proton Drive'
        foreach ($file in 'UserSettings.json', 'Mappings.json') {
            $info = [IO.FileInfo]::new("$dir\$file")
            if (-not $info.Exists -or $info.Length -gt 1MB -or ($info.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return }
        }
        $userId = (Read-JsonFile "$dir\UserSettings.json").UserId
        if ($userId -isnot [string] -or -not $userId -or $userId.Contains('!')) { return }
        $maps = (Read-JsonFile "$dir\Mappings.json").Mappings
        if ($maps -isnot [array] -or $maps.Count -gt 32) { return }
        $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        $seen = @{}
        foreach ($reg in Get-ProtonRegistrations) {
            foreach ($map in $maps) {
                if ($map.Id -isnot [long] -and $map.Id -isnot [int]) { continue }
                if ($reg.name -cne "ProtonDrive!$sid!$userId!$($map.Id)") { continue }
                $folder = $map.Local.RootFolderPath
                # Accept only the writable My files mapping shape observed on 3.2.
                $fields = @($map.Status, $map.Type, $map.SyncMethod, $map.Remote.RootItemType)
                if (@($fields | Where-Object { ($_ -isnot [int] -and $_ -isnot [long]) -or $_ -ne 1 }).Count) { continue }
                if ($map.Remote.IsReadOnly -isnot [bool] -or $map.Remote.IsReadOnly) { continue }
                if ($folder -isnot [string] -or $folder -notmatch '^[A-Za-z]:\\[^\\]' -or
                    $folder -ne $reg.path -or $seen[$folder] -or [IO.Path]::GetFullPath($folder) -ne $folder) { continue }
                if ([IO.DriveInfo]::new($folder.Substring(0, 1)).DriveType -ne 'Fixed' -or
                    -not [IO.Directory]::Exists($folder)) { continue }
                # UserSettings can remember the previous account after sign-out.
                # Require Windows to report the provider connected and idle (1).
                # Disconnected (0), errors and unfamiliar states give no credit.
                if ((Get-ProtonProviderState $folder) -eq 1) {
                    $seen[$folder] = $true
                    $folder
                }
            }
        }
    } catch { return }
}

# Each Dropbox account's folder, from Dropbox's own info.json in LOCALAPPDATA or APPDATA. A file that
# isn't JSON gives none, so a damaged one never stops the probe or Restore's search.
function Get-DropboxFolders {
    foreach ($base in @($env:LOCALAPPDATA, $env:APPDATA) | Where-Object { $_ }) {
        try { $info = Read-JsonFile (Join-Path $base 'Dropbox\info.json') } catch { continue }
        foreach ($account in @($info.PSObject.Properties | Where-Object { $_.Value.path })) { [string]$account.Value.path }
    }
}

# Your files (GLOSSARY.md): the user's own folders, in the order the page shows them, each with
# where this account keeps it. Windows tracks them as Known Folders, which follow a move to another
# drive or into OneDrive; .NET names five of them, and Downloads is read from the registry.
$UserFolderNames = @('Desktop', 'Documents', 'Pictures', 'Music', 'Videos', 'Downloads')
function Get-UserFolders {
    $special = @{ Desktop = 'Desktop'; Documents = 'MyDocuments'; Pictures = 'MyPictures'; Music = 'MyMusic'; Videos = 'MyVideos' }
    $downloadsId = '{374DE290-123F-4565-9164-39C4925E467B}'
    $out = [ordered]@{}
    foreach ($n in $UserFolderNames) {
        if ($n -eq 'Downloads') {
            $p = (Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders' -Name $downloadsId -ErrorAction SilentlyContinue).$downloadsId
            $out[$n] = if ($p) { [Environment]::ExpandEnvironmentVariables([string]$p) } else { Join-Path $env:USERPROFILE 'Downloads' }
        } else {
            $out[$n] = [Environment]::GetFolderPath($special[$n], 'DoNotVerify')
        }
    }
    return $out
}

# Your files' archives are made and opened with .NET, not Windows' tar: tar reads a file list in
# the ANSI code page and can't extract a UTF-8 name, so a name like "Cafe" with an accent would be
# lost. Entries are stored (photos and videos are compressed already, and the Backup is again);
# .NET writes zip64 for a file over 4 GB. Returns what was written and what couldn't be read.
function Write-FolderZip([string]$Zip, [string]$Root, [string[]]$RelPaths) {
    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
    $written = 0; $failed = @()
    $fs = [IO.File]::Open($Zip, [IO.FileMode]::Create)
    try {
        $archive = New-Object IO.Compression.ZipArchive($fs, [IO.Compression.ZipArchiveMode]::Create)
        try {
            foreach ($rel in $RelPaths) {
                try {
                    [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, (Join-Path $Root $rel), $rel.Replace('\', '/'), [IO.Compression.CompressionLevel]::NoCompression)
                    $written++
                } catch { $failed += "${rel}: $($_.Exception.InnerException.Message)" }
            }
        } finally { $archive.Dispose() }
    } finally { $fs.Dispose() }
    [pscustomobject]@{ Written = $written; Failed = $failed }
}

# Extracts a Your files archive into $Into, never replacing a file already there. Entries leading
# out of $Into are ignored, and so are those in the folders inside it that $Skip names. -DryRun
# counts without writing. Returns what it wrote and what it kept.
function Expand-FolderZip([string]$Zip, [string]$Into, [string[]]$Skip = @(), [switch]$DryRun) {
    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
    $root = [IO.Path]::GetFullPath($Into).TrimEnd('\') + '\'
    $written = 0; $kept = 0
    $archive = [IO.Compression.ZipFile]::OpenRead($Zip)
    try {
        foreach ($e in $archive.Entries) {
            if (-not $e.Name) { continue }   # a folder entry
            $top = $e.FullName.Replace('\', '/').Split('/')[0]
            if ($e.FullName.Replace('\', '/').Contains('/') -and ($Skip | Where-Object { $_ -eq $top })) { continue }
            $target = [IO.Path]::GetFullPath((Join-Path $root $e.FullName.Replace('/', '\')))
            if (-not $target.StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) { continue }
            if (Test-Path -LiteralPath $target) { $kept++; continue }
            if (-not $DryRun) {
                New-Item -ItemType Directory -Path (Split-Path -Parent $target) -Force | Out-Null
                [IO.Compression.ZipFileExtensions]::ExtractToFile($e, $target)
            }
            $written++
        }
    } finally { $archive.Dispose() }
    [pscustomobject]@{ Written = $written; Kept = $kept }
}

# ---------------------------------------------------------------------------
# Wi-Fi networks: Windows' own profile files, which netsh exports and adds back. They are read,
# not netsh's printed text, which Windows translates. $Netsh is netsh, or a stand-in for tests
# (tests\fixtures\Stub-Netsh.ps1). restore_linux.py's wifi step reads the same files.
# ---------------------------------------------------------------------------

# What a profile file says: the network's name and SSID, whether it is hidden, its security, and
# its key when the file holds it in clear text (netsh's key=clear), else ''.
function Read-WifiProfile([string]$Path) {
    $x = New-Object System.Xml.XmlDocument
    $x.Load($Path)
    $p = $x.DocumentElement
    $ssid = $p['SSIDConfig']
    $auth = $p['MSM']['security']['authEncryption']
    $shared = $p['MSM']['security']['sharedKey']
    $key = ''
    if ($shared -and $shared['protected'] -and $shared['protected'].InnerText -eq 'false' -and $shared['keyMaterial']) { $key = $shared['keyMaterial'].InnerText }
    [pscustomobject]@{
        Name       = $p['name'].InnerText
        Ssid       = $(if ($ssid['SSID']['name']) { $ssid['SSID']['name'].InnerText } else { '' })
        Hidden     = [bool]($ssid['nonBroadcast'] -and $ssid['nonBroadcast'].InnerText -eq 'true')
        Security   = $auth['authentication'].InnerText
        Encryption = $auth['encryption'].InnerText
        OneX       = [bool]($auth['useOneX'] -and $auth['useOneX'].InnerText -eq 'true')
        Key        = $key
    }
}

# Exports every saved network's profile into $Folder, with its key in clear text when -WithKeys,
# and returns each one read (Read-WifiProfile) with its file's name (File). None when the PC has no
# Wi-Fi, or its WLAN service isn't running.
function Export-WifiNetworks([string]$Folder, [switch]$WithKeys, $Netsh = 'netsh') {
    New-Item -ItemType Directory -Path $Folder -Force | Out-Null
    $netshArgs = @('wlan', 'export', 'profile', "folder=$Folder")
    if ($WithKeys) { $netshArgs += 'key=clear' }
    & $Netsh @netshArgs 2>&1 | Out-Null
    foreach ($f in @(Get-ChildItem -LiteralPath $Folder -Filter *.xml -File | Sort-Object Name)) {
        $p = Read-WifiProfile $f.FullName
        $p | Add-Member -NotePropertyName File -NotePropertyValue $f.Name
        $p
    }
}

# The browsers a Back up takes bookmarks and extension lists from (lib\Browsers.ps1), in the order
# they're listed, with the name the page and the to-do list show.
$BrowserNames = [ordered]@{ chrome = 'Chrome'; edge = 'Edge'; firefox = 'Firefox' }

# The printers to set up again (the settings export's windows\printers.json): each printer
# Get-Printer gives, { name; driver; port; shared (\\server\name, for one connected from another
# PC) }, leaving out those Windows makes itself (Print to PDF, XPS, OneNote, Fax).
function ConvertTo-PrinterList($Printers) {
    # OneNote for Windows 10's printer uses Microsoft Software Printer Driver, and the printers an
    # app adds of itself (a print support app's, such as OneNote's protected one) the Virtual Print
    # Class Driver: they come back with the app.
    $own = '^(Microsoft Print To PDF|Microsoft XPS Document Writer|Send to Microsoft OneNote|Microsoft Shared Fax Driver|Microsoft Software Printer Driver|Microsoft Virtual Print Class Driver)'
    foreach ($p in @($Printers | Sort-Object Name)) {
        if (-not $p -or [string]$p.DriverName -match $own) { continue }
        [ordered]@{ name = [string]$p.Name; driver = [string]$p.DriverName; port = [string]$p.PortName; shared = $(if ([string]$p.Type -eq 'Connection') { [string]$p.Name } else { '' }) }
    }
}

# How to set a printer of that list up again: connect to a shared one, or its driver and port.
function Get-PrinterHow($Printer) {
    if ($Printer.shared) { "connect to $($Printer.shared)" } else { "$($Printer.driver), on $($Printer.port)" }
}

# Whether this PC has a Wi-Fi adapter Windows can use (an 802.11 one, whatever its name).
function Test-WifiAdapter {
    [bool]@(Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object { $_.NdisPhysicalMedium -eq 9 }).Count
}

# Adds a Back up's networks ($Networks, the wifi item's list) from its archive $Zip for every user
# of this PC, leaving out those $Skip names and keeping any network the PC already has by that
# name. -DryRun says what it would add. With no Wi-Fi adapter ($HasAdapter) it adds nothing.
# Returns the names it was to add (Wanted), those added (or that would be), kept and failed, and
# whether there was no adapter.
function Add-WifiNetworks([string]$Zip, $Networks, [string[]]$Skip = @(), [switch]$DryRun, $Netsh = 'netsh', [scriptblock]$HasAdapter = { Test-WifiAdapter }) {
    $wanted = @(@($Networks) | Where-Object { $_ -and -not $_.LeftOut -and $Skip -notcontains [string]$_.Name })
    $result = [pscustomobject]@{ Wanted = @($wanted | ForEach-Object { [string]$_.Name }); Added = @(); Kept = @(); Failed = @(); NoAdapter = $false }
    if (-not $wanted.Count) { return $result }
    if (-not (& $HasAdapter)) { $result.NoAdapter = $true; return $result }
    $work = Join-Path ([IO.Path]::GetTempPath()) "hopover-wifi-$([guid]::NewGuid().ToString('N'))"
    try {
        # The profiles hold their keys in clear text: extracted only for as long as this runs.
        if (-not $DryRun) { [void](Expand-FolderZip $Zip $work) }
        foreach ($n in $wanted) {
            $name = [string]$n.Name
            & $Netsh wlan show profile "name=$name" 2>&1 | Out-Null
            if ($LASTEXITCODE -eq 0) { $result.Kept += $name; continue }
            if ($DryRun) { Write-Host "  would: add Wi-Fi network $name" -ForegroundColor DarkCyan; $result.Added += $name; continue }
            Write-Host "  add Wi-Fi network $name" -ForegroundColor Gray
            & $Netsh wlan add profile "filename=$(Join-Path $work ([string]$n.File))" 'user=all' 2>&1 | Out-Null
            if ($LASTEXITCODE -eq 0) { $result.Added += $name } else { $result.Failed += $name }
        }
    } finally {
        Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
    }
    $result
}

# Windows PowerShell 5.1's .NET has no ArgumentList: one command line, each argument quoted for
# CreateProcess.
function Join-ProcessArguments([string[]]$Arguments) {
    (@($Arguments) | ForEach-Object { if ($_ -match '[\s"]' -or $_ -eq '') { '"' + ($_ -replace '(\\*)"', '$1$1\"' -replace '(\\+)$', '$1$1') + '"' } else { $_ } }) -join ' '
}

# Asks Docker something and waits only so long: with Docker Desktop open but its engine stuck, the
# client waits for ever. Returns the State, 'ok', 'failed' (it ended with an error), 'missing' (no
# docker command) or 'no-answer', and what it printed, as Lines, only when it's 'ok'. A docker run
# can take as long as the volume needs while the engine still answers.
function Invoke-Docker([string[]]$Arguments, [string]$Docker = 'docker', [int]$Seconds = 30) {
    $container = $null
    if ($Arguments[0] -eq 'run') {
        $container = 'hopover-' + [guid]::NewGuid().ToString('N')
        $Arguments = @('run', '--name', $container) + $Arguments[1..($Arguments.Count - 1)]
    }
    $command = Get-Command $Docker -CommandType Application, ExternalScript -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $command) { return [pscustomobject]@{ State = 'missing'; Lines = @() } }
    $start = New-Object System.Diagnostics.ProcessStartInfo
    $start.FileName = $command.Source
    if ($start.FileName -like '*.ps1') {
        $Arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $start.FileName) + $Arguments
        $start.FileName = (Get-Process -Id $PID).Path
    }
    $start.Arguments = Join-ProcessArguments $Arguments
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    try { $process = [System.Diagnostics.Process]::Start($start) } catch { return [pscustomobject]@{ State = 'failed'; Lines = @() } }
    try {
        $clock = [System.Diagnostics.Stopwatch]::StartNew()
        $output = $process.StandardOutput.ReadToEndAsync()
        $null = $process.StandardError.ReadToEndAsync()
        # A process the client started can hold its output open after it ends, so wait for both.
        while (-not $process.WaitForExit($Seconds * 1000)) {
            if (-not $container) { break }
            $probe = Invoke-Docker 'info' -Docker $Docker -Seconds $Seconds
            if ($probe.State -ne 'ok') { break }
        }
        $answered = $process.HasExited -and $output.Wait([math]::Max(1000, $Seconds * 1000 - $clock.ElapsedMilliseconds))
        if (-not $answered) {
            # With what it started, which Process.Kill leaves behind in Windows PowerShell 5.1. Not
            # with &, which would leave taskkill's exit code for a caller to take as the script's.
            $kill = New-Object System.Diagnostics.ProcessStartInfo (Join-Path $env:SystemRoot 'System32\taskkill.exe'), "/T /F /PID $($process.Id)"
            $kill.UseShellExecute = $false
            $kill.CreateNoWindow = $true
            $kill.RedirectStandardOutput = $true
            $kill.RedirectStandardError = $true
            [System.Diagnostics.Process]::Start($kill).WaitForExit()
            if ($container) { $null = Invoke-Docker 'rm', '-f', $container -Docker $Docker -Seconds $Seconds }
            return [pscustomobject]@{ State = 'no-answer'; Lines = @() }
        }
        if ($process.ExitCode -ne 0) { return [pscustomobject]@{ State = 'failed'; Lines = @() } }
        return [pscustomobject]@{ State = 'ok'; Lines = @($output.Result -split '\r?\n' | Where-Object { $_ }) }
    } finally { $process.Dispose() }
}

# Docker's volumes by name, as Names, with the State 'ok'; else why they can't be listed: Docker is
# 'missing' or 'stopped', gave 'no-answer', or answered but gave 'no-list'. A list that never came
# is not an empty one: a Back up would call itself whole, and a restore would restore over volumes
# already here. docker_volume_names in linux/export_settings.py is the same.
function Get-DockerVolumes([string]$Docker = 'docker', [int]$Seconds = 30) {
    $up = Invoke-Docker 'info', '--format', '{{.ServerVersion}}' -Docker $Docker -Seconds $Seconds
    # Older clients end without an error when Docker is stopped, but give no version.
    $state = if ($up.State -in 'missing', 'no-answer') { $up.State } elseif ($up.State -ne 'ok' -or -not $up.Lines) { 'stopped' } else { 'ok' }
    $names = @()
    if ($state -eq 'ok') {
        $listed = Invoke-Docker 'volume', 'ls', '--format', '{{.Name}}' -Docker $Docker -Seconds $Seconds
        if ($listed.State -eq 'ok') { $names = @($listed.Lines) } else { $state = 'no-list' }
    }
    return [pscustomobject]@{ State = $state; Names = $names }
}

# Folders never searched for repos: build output and package caches.
$RepoSkipDirs = @('node_modules', '.git', 'bin', 'obj', '.venv', 'venv', 'target', 'dist', 'build', '.next', '.turbo', '.cache')

# The repos at or below $Dir, at most $Depth folders down; a repo's own subfolders aren't searched.
function Find-Repos([string]$Dir, [int]$Depth) {
    if (Test-Path -LiteralPath (Join-Path $Dir '.git')) { return $Dir }
    if ($Depth -le 0) { return }
    Get-ChildItem -LiteralPath $Dir -Directory -Force -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -notin $RepoSkipDirs } |
        ForEach-Object { Find-Repos $_.FullName ($Depth - 1) }
}

# What a repo holds that its remotes don't: uncommitted changes, unpushed commits and stashes.
# Changes under $IgnorePath (a folder inside the repo) aren't counted. Readable is false when git
# couldn't read it (a repo it doesn't trust, say), and the counts are then 0.
function Get-RepoState([string]$Repo, [string]$IgnorePath) {
    # Windows PowerShell 5.1 makes a native command's stderr an error under ErrorAction Stop.
    $ErrorActionPreference = 'Continue'
    $remotes = @(git -C $Repo remote 2>$null)
    $url     = if ($remotes.Count) { [string](git -C $Repo remote get-url $remotes[0] 2>$null) } else { '' }
    $branch  = [string](git -C $Repo branch --show-current 2>$null)
    $status  = @(git -C $Repo status --porcelain 2>$null)
    $readable = $LASTEXITCODE -eq 0
    if ($IgnorePath -and $IgnorePath.StartsWith($Repo.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)) {
        $ignoreRel = $IgnorePath.Substring($Repo.TrimEnd('\').Length + 1).Replace('\', '/').TrimEnd('/') + '/'
        $status = @($status | Where-Object { -not ($_.Substring(3).Trim('"')).StartsWith($ignoreRel, [StringComparison]::OrdinalIgnoreCase) })
    }
    # A branch whose remote/pushRemote is a URL (e.g. a fork) has no remote-tracking ref, so
    # --remotes can't see it. Ask the URL for the branch tip and count it as pushed if we have that
    # commit.
    $pushedTips = @()
    foreach ($b in @(git -C $Repo for-each-ref --format='%(refname:short)' refs/heads 2>$null)) {
        $bRemote = git -C $Repo config --get "branch.$b.pushremote" 2>$null
        if (-not $bRemote) { $bRemote = git -C $Repo config --get "branch.$b.remote" 2>$null }
        if ($bRemote -notmatch '://|^git@') { continue }
        $refs = @("refs/heads/$b")
        $bMerge = git -C $Repo config --get "branch.$b.merge" 2>$null
        if ($bMerge -and $bMerge -ne $refs[0]) { $refs += $bMerge }
        foreach ($line in @(git -C $Repo ls-remote $bRemote @refs 2>$null)) {
            $sha = ($line -split '\s+')[0]
            git -C $Repo cat-file -e "$sha^{commit}" 2>$null
            if ($LASTEXITCODE -eq 0) { $pushedTips += $sha }
        }
    }
    # After --not, plain SHAs are excluded too.
    $unpushed = @(git -C $Repo log --branches --not --remotes @pushedTips --oneline 2>$null).Count
    $stashes  = @(git -C $Repo stash list 2>$null).Count
    if (-not $readable) { $status = @(); $unpushed = 0; $stashes = 0 }
    [pscustomobject]@{
        Readable = $readable; Remotes = $remotes; Url = $url; Branch = $branch
        Uncommitted = $status.Count; Unpushed = $unpushed; Stashes = $stashes
    }
}
