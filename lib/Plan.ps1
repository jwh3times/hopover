# lib\Plan.ps1: what a restore would put back, listed for the plan (restore-plan.json): every item
# of every restore step, in the groups of catalog\groups.json, with its size where the exports say
# it. Show-RestorePlan.ps1 and Hopover.ps1's Customize serve it to the page, which unticks items
# and turns steps or whole groups off; the plan keeps those choices in the keys both restores read.
#
#     . (Join-Path $scriptDir 'lib\Common.ps1')
#     . (Join-Path $scriptDir 'lib\Plan.ps1')
#     $catalog = Get-PlanCatalog -DataDir $DataDir -MigrationRoot $MigrationRoot -DevRoot $DevRoot
#     $plan    = Set-PlanGroup -Plan $plan -Catalog $catalog -Group games -Off
#
# Each step's item lists (its "groups" in the catalog) have the plan group ids and keys of the
# Test-Planned calls in Restore.ps1 and ctx.planned in restore_linux.py: change them together.
#
# Works in Windows PowerShell 5.1 (what a fresh install has) and PowerShell 7.

# File views are relative to the data folder, or to the tool folder with a "tool:" prefix.
function Resolve-ViewPath([string]$Path, [string]$DataDir) {
    if ($Path.StartsWith('tool:')) { return @{ Root = $ToolRoot; Rel = $Path.Substring(5) } }
    return @{ Root = $DataDir; Rel = $Path }
}

# ---------------------------------------------------------------------------
# The catalog's parts. The builders below read the variables Get-PlanCatalog sets: $DataDir, $S
# (its settings folder), $MigrationRoot, $Extras, $DevRoot, $UserHome and $Config.
# ---------------------------------------------------------------------------
function Test-Tool([string]$Name) { [bool](Get-Command $Name -ErrorAction SilentlyContinue) }

# $Size is in bytes, or $null where the exports don't say it. $Group is the item's group when it
# isn't its step's (catalog\groups.json).
function New-PlanItem([string]$Key, [string]$Label, [string]$Detail = '', [string]$Status = '', [string]$View = '', [string]$ViewKind = '', $Size = $null, [string]$Group = '') {
    $item = [ordered]@{ key = $Key; label = $Label; detail = $Detail; status = $Status; view = $View; viewKind = $ViewKind; size = $Size }
    if ($Group) { $item.group = $Group }
    $item
}
function New-Group([string]$Id, [string]$Title, $Items, [string]$Note = '') {
    [ordered]@{ id = $Id; title = $Title; note = $Note; items = @($Items | Where-Object { $_ }) }
}
function New-View([string]$Title, [string]$Path) {
    $v = Resolve-ViewPath $Path $DataDir
    if (-not (Test-Path -LiteralPath (Join-Path $v.Root $v.Rel) -PathType Leaf)) { return $null }
    [ordered]@{ title = $Title; path = $Path.Replace('\', '/') }
}
# -Whole marks a step that is only ever on or off (no item list by design).
function New-StepInfo($Groups = @(), $Views = @(), [string]$Note = '', [switch]$Whole) {
    [ordered]@{ note = $Note; whole = [bool]$Whole; views = @($Views | Where-Object { $_ }); groups = @($Groups | Where-Object { $_ -and $_.items.Count }) }
}
function Format-Home([string]$Path) { if ($UserHome -and $Path.StartsWith($UserHome, [StringComparison]::OrdinalIgnoreCase)) { '~' + $Path.Substring($UserHome.Length) } else { $Path } }

function Get-FileStatus([string]$Src, [string]$Dst) {
    if (-not (Test-Path -LiteralPath $Dst -PathType Leaf)) { return 'new' }
    if ((Get-FileHash -LiteralPath $Src).Hash -eq (Get-FileHash -LiteralPath $Dst).Hash) { return 'same' }
    return 'differs'
}

# One config file. The key is its path under settings\ with forward slashes.
function Get-FileItem([string]$Src, [string]$Dst) {
    $rel = $Src.Substring($S.Length + 1).Replace('\', '/')
    $detail = '-> ' + (Format-Home $Dst)
    try { if ((Get-Content -LiteralPath $Src -Raw -ErrorAction Stop) -match '<redacted') { $detail += '  (has <redacted> values to fill in)' } } catch { }
    New-PlanItem -Key $rel -Label $rel -Detail $detail -Status (Get-FileStatus $Src $Dst) -View "settings/$rel" -ViewKind 'file' -Size (Get-Item -LiteralPath $Src).Length
}
# Named files in a settings folder, or (no names) every file under it.
function Get-FileItems([string]$SrcRel, [string]$DstDir, [string[]]$Names) {
    $src = Join-Path $S $SrcRel
    if ($Names) {
        foreach ($n in $Names) { $f = Join-Path $src $n; if (Test-Path -LiteralPath $f -PathType Leaf) { Get-FileItem $f (Join-Path $DstDir $n) } }
    } elseif (Test-Path -LiteralPath $src -PathType Container) {
        foreach ($f in @(Get-ChildItem -LiteralPath $src -Recurse -File)) { Get-FileItem $f.FullName (Join-Path $DstDir $f.FullName.Substring($src.TrimEnd('\').Length + 1)) }
    }
}

# The group an app-data item belongs to when it isn't its step's: its "group" in
# catalog\app-data.json, or in the appData.custom option. A name with {1} matches what filled it.
function Get-AppDataGroup([string]$Name) {
    foreach ($entry in @((Read-JsonFile (Join-Path $ToolRoot 'catalog\app-data.json')).items) + @($Config.appData.custom | Where-Object { $_ })) {
        if (-not $entry.group) { continue }
        $pattern = '^' + [regex]::Escape([string]$entry.name).Replace('\{1}', '.+') + '$'
        if ($Name -match $pattern) { return [string]$entry.group }
    }
    return ''
}

# The extras items of a Back up, or of a scan, which lists them with status "listed" and archives
# nothing: their size is what the folders hold.
function Get-ExtrasManifest { Read-JsonFile (Join-Path $Extras 'manifest.json') }
function Get-ExtrasItems([scriptblock]$Filter) {
    $m = Get-ExtrasManifest
    if ($null -eq $m) { return @() }
    foreach ($i in @($m.Items | ForEach-Object { $_ } | Where-Object $Filter)) {
        if (-not $i.File -or $i.Status -notin 'ok', 'PARTIAL', 'listed') { continue }
        $to = if ($i.RestoreTo) { Format-Home ([Environment]::ExpandEnvironmentVariables($i.RestoreTo)) } else { '' }
        $detail = "$($i.Files) file(s)$(if ($to) { " -> $to" })$(if ($i.Admin) { ' (elevated pass)' })$(if ($i.Note) { "; $($i.Note)" })"
        $status = if ($i.Status -eq 'PARTIAL') { 'differs' } else { '' }
        $bytes = if ($null -ne $i.Bytes) { [long]$i.Bytes } else { [long]([double]$i.SizeMB * 1MB) }
        $view = if ($i.Status -eq 'listed') { '' } else { $i.Name }
        $item = New-PlanItem -Key $i.Name -Label $i.Name -Detail $detail -Status $status -View $view -ViewKind $(if ($view) { 'archive' } else { '' }) -Size $bytes -Group (Get-AppDataGroup $i.Name)
        # The Linux restore's step for it, when that is another (app-ssh's git-config).
        $step = Get-ExtrasStep $i.Name
        if ($step.Linux -and $step.Linux -ne $step.Windows) { $item.linuxStep = $step.Linux }
        $item
    }
}
function Get-ExtrasNote {
    $drive = if ($MigrationRoot -match '^([A-Za-z]:)') { $Matches[1] } else { '' }
    if (-not $drive) { return "Set migrationRoot in $($Config['_file']) to list the archived items." }
    if (-not (Test-Path -LiteralPath "$drive\")) { return "$drive isn't connected, so the archived items can't be listed." }
    if (-not (Test-Path -LiteralPath $MigrationRoot)) { return "Nothing archived in $Extras yet (run Backup-Extras.ps1 on the old PC)." }
    if ($null -eq (Get-ExtrasManifest)) { return "Nothing archived in $Extras yet (run Backup-Extras.ps1 on the old PC)." }
    return ''
}

# Marks a plan item as a synced folder: it starts unticked, and comes back when the user signs in.
$SyncServiceNames = @{ 'onedrive' = 'OneDrive'; 'dropbox' = 'Dropbox'; 'google-drive' = 'Google Drive' }
function Get-SyncServiceName([string]$Service) {
    if ($SyncServiceNames[$Service]) { return $SyncServiceNames[$Service] }
    return $Service
}
function Add-SyncedNote($Item, [string]$Service) {
    $name = Get-SyncServiceName $Service
    $Item.synced = $Service
    $Item.detail = "$($Item.detail); synced with $name, so it comes back when you sign in to $name".TrimStart('; ')
}

# A Wi-Fi network's security in words: its authentication as a profile names it (WPA2PSK, ...).
function Get-WifiSecurityName([string]$Security, [string]$Encryption = '') {
    switch ($Security) {
        'open'     { if ($Encryption -eq 'WEP') { return 'WEP' }; return 'Open' }
        'shared'   { return 'WEP' }
        'WPAPSK'   { return 'WPA-Personal' }
        'WPA2PSK'  { return 'WPA2-Personal' }
        'WPA3SAE'  { return 'WPA3-Personal' }
        'OWE'      { return 'Enhanced Open' }
        default    { return 'Work or school (802.1X)' }
    }
}

$script:FeatureCache = $null
function Get-EnabledFeatures {
    if ($null -eq $script:FeatureCache) {
        $script:FeatureCache = @(Get-CimInstance Win32_OptionalFeature -ErrorAction SilentlyContinue | Where-Object { $_.InstallState -eq 1 } | ForEach-Object Name)
    }
    return $script:FeatureCache
}

function Get-EnvGroups([string]$Scope) {
    $lower = $Scope.ToLower()
    $data = Read-JsonFile (Join-Path $S "windows\env-$lower.json")
    $vars = foreach ($p in @($data.Variables.PSObject.Properties)) {
        $cur = [Environment]::GetEnvironmentVariable($p.Name, $Scope)
        $st = if ($null -eq $cur) { 'new' } elseif ($cur -eq $p.Value) { 'same' } else { 'differs' }
        New-PlanItem -Key $p.Name -Label $p.Name -Detail ([string]$p.Value) -Status $st
    }
    $current = @(([Environment]::GetEnvironmentVariable('Path', $Scope)) -split ';' | Where-Object { $_ } | ForEach-Object { $_.TrimEnd('\').ToLower() })
    $paths = foreach ($e in @(Read-TextLines (Join-Path $S "windows\path-$lower.txt") | Where-Object { $_ })) {
        $st = if ($current -contains $e.TrimEnd('\').ToLower()) { 'same' } else { 'new' }
        New-PlanItem -Key $e -Label $e -Detail '' -Status $st
    }
    # The secret ones the Backup holds with its passwords and keys are items too, their values
    # never shown; the rest are left for you to set.
    $held = if ($Secrets) { Read-JsonFile (Join-Path $Secrets "env-$lower.json") } else { $null }
    $heldNames = @($held.Variables.PSObject.Properties | ForEach-Object Name)
    if ($heldNames.Count) {
        $vars = @(@($vars) + @(foreach ($n in $heldNames) {
            $cur = [Environment]::GetEnvironmentVariable($n, $Scope)
            $st = if ($null -eq $cur) { 'new' } elseif ($cur -ceq [string]$held.Variables.$n) { 'same' } else { 'differs' }
            New-PlanItem -Key $n -Label $n -Detail '(secret, kept in this Backup)' -Status $st
        }) | Where-Object { $null -ne $_ })
    }
    $secrets = @(@($data.SecretNames) | Where-Object { $_ -and $heldNames -notcontains $_ })
    $note = if ($secrets.Count) { "Not exported (set these by hand from your password manager): $($secrets -join ', ')." } else { '' }
    New-StepInfo -Groups @(
        (New-Group "env-$lower" 'Variables' $vars)
        (New-Group "path-$lower" 'PATH entries (added to the end of the new PC''s PATH)' $paths)
    ) -Views @((New-View "$Scope environment" "settings\windows\env-$lower.md")) -Note $note
}

$PlanBuilders = @{
    'drivers' = {
        $dir = Join-Path $MigrationRoot 'drivers'
        $n = @(Get-ChildItem -LiteralPath $dir -Recurse -Filter *.inf -ErrorAction SilentlyContinue).Count
        $note = if ($n) { "$n driver file(s) in $dir; all of them are installed." } else { "No drivers exported to $dir yet (a Back up saves them, with administrator rights)." }
        New-StepInfo -Whole -Views @((New-View 'Drivers' 'settings\windows\drivers.md'), (New-View 'Hardware' 'settings\windows\hardware.md')) -Note $note
    }
    'drive-letters' = {
        $items = foreach ($d in (Read-JsonList (Join-Path $S 'windows\drives.json'))) {
            if (-not $d.Label -or $d.Letter -eq 'C') { continue }
            $vol = @(Get-Volume -ErrorAction SilentlyContinue | Where-Object { $_.FileSystemLabel -eq $d.Label })
            $st = if ($vol.Count -ne 1) { 'waiting' } elseif ([string]$vol[0].DriveLetter -eq $d.Letter) { 'same' } else { 'differs' }
            $detail = "$($d.SizeGB) GB, $($d.Model)" + $(if ($vol.Count -eq 0) { '; no volume with this label here' } elseif ($vol.Count -gt 1) { '; several volumes have this label' } elseif ($st -eq 'differs') { "; now $([string]$vol[0].DriveLetter):" } else { '' })
            New-PlanItem -Key $d.Label -Label "$($d.Letter): $($d.Label)" -Detail $detail -Status $st
        }
        New-StepInfo -Groups @((New-Group 'drive-letters' 'Drives (matched by volume label)' $items)) -Views @((New-View 'Drive layout' 'settings\windows\drives.md'))
    }
    'prefs' = {
        $data = Read-JsonFile (Join-Path $S 'windows\preferences.json')
        if ($null -eq $data) { return (New-StepInfo -Note 'No preferences.json exported.') }
        $reg = foreach ($r in @($data.Registry)) {
            $val = if ($r.Kind -eq 'Binary') { "binary, $(@($r.Value).Count) bytes" } else { @($r.Value) -join ',' }
            $key = Get-Item -LiteralPath $r.Path -ErrorAction SilentlyContinue
            $st = 'new'
            if ($key -and $key.GetValueNames() -contains $r.Name) {
                $cur = $key.GetValue($r.Name, $null, 'DoNotExpandEnvironmentNames')
                $st = if ((@($cur) -join ',') -eq (@($r.Value) -join ',')) { 'same' } else { 'differs' }
            }
            New-PlanItem -Key "$($r.Path)|$($r.Name)" -Label $r.Label -Detail "$val  ($($r.Scope.ToLower())$(if ($r.Scope -eq 'Machine') { ', elevated pass' }))" -Status $st
        }
        $other = @()
        $tz = (Get-TimeZone).Id
        $other += New-PlanItem -Key 'TimeZone' -Label 'Time zone' -Detail $data.TimeZone -Status $(if ($tz -eq $data.TimeZone) { 'same' } else { 'differs' })
        if ($data.PowerPlan) {
            $active = (powercfg /getactivescheme 2>$null) -join ' '
            $other += New-PlanItem -Key 'PowerPlan' -Label 'Power plan' -Detail $data.PowerPlan.Name -Status $(if ($active -match [regex]::Escape("($($data.PowerPlan.Name))")) { 'same' } else { 'differs' })
        }
        if ($data.ClassicContextMenu) {
            $on = Test-Path -LiteralPath 'HKCU:\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}\InprocServer32'
            $other += New-PlanItem -Key 'ClassicContextMenu' -Label 'Classic right-click menu' -Detail 'on' -Status $(if ($on) { 'same' } else { 'new' })
        }
        $enabled = Get-EnabledFeatures
        $feat = foreach ($f in @($data.OptionalFeatures)) { New-PlanItem -Key $f -Label $f -Detail 'elevated pass' -Status $(if ($enabled -contains $f) { 'same' } else { 'new' }) }
        New-StepInfo -Groups @(
            (New-Group 'prefs' 'Registry settings' $reg)
            (New-Group 'prefs' 'Time zone, power plan, context menu' $other)
            (New-Group 'features' 'Optional Windows features' $feat)
        ) -Views @((New-View 'Preferences' 'settings\windows\preferences.md')) -Note "Exported $($data.Exported) from $($data.ComputerName). The computer name isn't applied."
    }
    'winget' = {
        $source = Get-LinuxSource $DataDir
        if ($source) {
            $items = foreach ($app in Get-WindowsApps $source) {
                New-PlanItem -Key $app.Key -Label $app.Name -Detail $app.Detail
            }
            return (New-StepInfo -Groups @((New-Group 'linux-packages' 'Apps' $items)))
        }
        $w = Read-JsonFile (Join-Path $DataDir 'winget-packages.json')
        # winget export lists apps in no useful order; sort them by id.
        $items = foreach ($src in @($w.Sources)) {
            foreach ($p in @($src.Packages | Sort-Object PackageIdentifier)) { New-PlanItem -Key $p.PackageIdentifier -Label $p.PackageIdentifier -Detail $src.SourceDetails.Name }
        }
        $items = @($items | Sort-Object { $_.label })
        New-StepInfo -Groups @((New-Group 'winget' 'Apps' $items)) -Views @((New-View 'Installed apps catalog' 'Installed-Apps-Catalog.md')) `
            -Note 'Apps winget can''t install are listed under "Not Available via winget" in the catalog.'
    }
    'choco' = {
        $cfg = Join-Path $S 'dev\choco-packages.config'
        if (-not (Test-Path -LiteralPath $cfg)) { return (New-StepInfo -Note 'No Chocolatey export.') }
        $ids = @(([xml](Get-Content -LiteralPath $cfg -Raw)).packages.package | ForEach-Object id |
            Where-Object { $_ -notmatch '^(KB\d+|chocolatey|chocolatey-.*\.extension|.+\.install)$' })
        $have = if (Test-Tool choco) { @(choco list --limit-output 2>$null | ForEach-Object { ($_ -split '\|')[0] }) } else { $null }
        $items = foreach ($id in $ids) { New-PlanItem -Key $id -Label $id -Status $(if ($null -eq $have) { '' } elseif ($have -contains $id) { 'same' } else { 'new' }) }
        New-StepInfo -Groups @((New-Group 'choco' 'Packages' $items)) -Views @((New-View 'Package lists' 'settings\dev\packages.md')) `
            -Note 'Windows hotfixes and Chocolatey''s own extensions are left out; dependencies come back on their own.'
    }
    'env-machine' = { Get-EnvGroups 'Machine' }
    'env-user'    = { Get-EnvGroups 'User' }
    'hosts' = {
        $hostsFile = Join-Path $env:windir 'System32\drivers\etc\hosts'
        $current = @(Get-Content -LiteralPath $hostsFile -ErrorAction SilentlyContinue | ForEach-Object { ($_ -replace '\s+', ' ').Trim() })
        $items = foreach ($l in @(Get-Content -LiteralPath (Join-Path $S 'windows\hosts') -ErrorAction SilentlyContinue | Where-Object { $_ -notmatch '^\s*(#|$)' })) {
            $k = ($l -replace '\s+', ' ').Trim()
            New-PlanItem -Key $k -Label $k -Status $(if ($current -contains $k) { 'same' } else { 'new' })
        }
        New-StepInfo -Groups @((New-Group 'hosts' 'Lines added to the hosts file' $items)) -Views @((New-View 'Exported hosts file' 'settings\windows\hosts'))
    }
    'git-config' = {
        # Saved without the leading dot; restored as ~\.gitconfig and ~\.gitignore_global.
        $files = foreach ($n in 'gitconfig', 'gitignore_global') {
            $f = Join-Path $S "dev\$n"
            if (Test-Path -LiteralPath $f -PathType Leaf) { Get-FileItem $f (Join-Path $UserHome ".$n") }
        }
        New-StepInfo -Groups @((New-Group 'files' 'Config files' $files)) -Note '.npmrc isn''t copied (its token was withheld); run "npm login" instead.'
    }
    'repos' = {
        $items = foreach ($r in (Read-JsonList (Join-Path $S 'dev\repos.json'))) {
            $target = Join-Path $DevRoot $r.Path
            $st = if (-not $r.Url) { 'waiting' } elseif (Test-Path -LiteralPath (Join-Path $target '.git')) { 'same' } else { 'new' }
            $detail = if ($r.Url) { "$($r.Url)$(if ($r.Branch) { " ($($r.Branch))" })" } else { 'no remote; not cloned' }
            if (@($r.LocalFiles).Count) { $detail += "; local files from extras: $(@($r.LocalFiles) -join ', ')" }
            New-PlanItem -Key $r.Path -Label $r.Path -Detail $detail -Status $st
        }
        New-StepInfo -Groups @((New-Group 'repos' "Repos cloned into $DevRoot" $items)) -Views @((New-View 'Repo report' 'settings\dev\repos.md'))
    }
    'dev-extras' = {
        $items = Get-ExtrasItems { $_.Name -like 'dev-*' }
        New-StepInfo -Groups @((New-Group 'extras' 'Archives' $items)) -Note (Get-ExtrasNote)
    }
    'dev-packages' = {
        $p = Read-JsonFile (Join-Path $S 'dev\packages.json')
        if ($null -eq $p) { return (New-StepInfo -Note 'No packages.json exported.') }
        $groups = foreach ($pair in @(@('npm', 'Npm', 'npm global packages'), @('dotnet', 'Dotnet', '.NET global tools'), @('go', 'Go', 'Go tools'),
                                     @('cargo', 'Cargo', 'Cargo crates'), @('uv', 'Uv', 'uv tools'), @('psmodules', 'PowerShell', 'PowerShell modules'))) {
            $items = foreach ($n in @($p.($pair[1]) | Where-Object { $_ })) { New-PlanItem -Key $n -Label $n }
            New-Group $pair[0] $pair[2] $items
        }
        New-StepInfo -Groups $groups -Views @((New-View 'Package lists' 'settings\dev\packages.md'))
    }
    'vscode' = {
        $user = Join-Path $env:APPDATA 'Code\User'
        $files = @(Get-FileItems 'vscode' $user @('settings.json', 'keybindings.json', 'mcp.json', 'tasks.json')) +
                 @(Get-FileItems 'vscode\snippets' (Join-Path $user 'snippets')) + @(Get-FileItems 'vscode\prompts' (Join-Path $user 'prompts'))
        $listed = @(Read-TextLines (Join-Path $S 'vscode\extensions.txt') | Where-Object { $_ })
        $have = $null
        if ($listed.Count -and (Test-Tool code)) { $have = @(code --list-extensions 2>$null) }
        $ext = foreach ($e in $listed) {
            New-PlanItem -Key $e -Label $e -Status $(if ($null -eq $have) { '' } elseif ($have -contains $e) { 'same' } else { 'new' })
        }
        New-StepInfo -Groups @((New-Group 'files' 'Config files' $files), (New-Group 'vscode-extensions' 'Extensions' $ext)) -Views @((New-View 'Extensions' 'settings\vscode\extensions.md'))
    }
    'terminal' = {
        $dst = Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState'
        New-StepInfo -Groups @((New-Group 'files' 'Config files' (Get-FileItems 'terminal' $dst @('settings.json'))))
    }
    'claude' = {
        $c = Join-Path $UserHome '.claude'
        $files = @(Get-FileItems 'claude' $c @('CLAUDE.md', 'settings.json', 'keybindings.json'))
        foreach ($d in 'hooks', 'themes', 'agents', 'commands') { $files += @(Get-FileItems "claude\$d" (Join-Path $c $d)) }
        $files += @(Get-FileItems 'claude' (Join-Path $env:APPDATA 'Claude') @('claude_desktop_config.json'))
        $mem = foreach ($proj in @(Get-ChildItem -LiteralPath (Join-Path $S 'claude\memory') -Directory -ErrorAction SilentlyContinue)) {
            Get-FileItems "claude\memory\$($proj.Name)" (Join-Path $c "projects\$($proj.Name)\memory")
        }
        # The servers Restore.ps1 adds (Get-McpAdd in lib\Common.ps1), and those it leaves to you.
        $mcp = Read-McpServers $S $Secrets
        $servers = @(); $manual = @()
        foreach ($prop in @($mcp.user.PSObject.Properties)) {
            $add = Get-McpAdd $prop.Name $prop.Value
            if ($null -eq $add) { $manual += $prop.Name; continue }
            $servers += New-PlanItem -Key $prop.Name -Label $prop.Name -Detail $add.Detail
        }
        $note = 'Skills, plugins and sign-in are done by hand (see the list Restore.ps1 prints).'
        if ($manual.Count) { $note += " MCP servers to add by hand: $($manual -join ', ')." }
        New-StepInfo -Groups @((New-Group 'files' 'Config files' $files), (New-Group 'files' 'Memory' $mem), (New-Group 'mcp' 'User MCP servers' $servers)) `
            -Views @((New-View 'Skills' 'settings\claude\skills.md'), (New-View 'Plugins' 'settings\claude\plugins\installed_plugins.json'), (New-View 'All MCP servers' 'settings\claude\mcp-servers.json')) -Note $note
    }
    'codex' = {
        $c = Join-Path $UserHome '.codex'
        $names = @(Get-ChildItem -LiteralPath (Join-Path $S 'codex') -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'skills.md' } | ForEach-Object Name)
        $files = @(Get-FileItems 'codex' $c $names) + @(Get-FileItems 'codex\rules' (Join-Path $c 'rules'))
        New-StepInfo -Groups @((New-Group 'files' 'Config files' $files)) -Views @((New-View 'Skills' 'settings\codex\skills.md'))
    }
    'app-data' = {
        $items = Get-ExtrasItems { $_.Name -like 'app-*' -or $_.Name -like 'excluded-types-*' }
        New-StepInfo -Groups @((New-Group 'extras' 'Archives' $items)) -Note (Get-ExtrasNote)
    }
    'your-files' = {
        # Each folder (list extras), and the folders inside each (list your-files, keyed
        # Documents/Taxes). A synced one starts unticked: the plan's Include ticks it.
        $man = @((Get-ExtrasManifest).Items | ForEach-Object { $_ } | Where-Object { $_.Name -like 'files-*' })
        $folders = @(foreach ($item in @(Get-ExtrasItems { $_.Name -like 'files-*' })) {
            $entry = @($man | Where-Object Name -EQ $item.key)[0]
            if ($entry.Folder) { $item.label = [string]$entry.Folder }
            if ($entry.Synced) { Add-SyncedNote $item ([string]$entry.Synced) }
            $item
        })
        # A synced folder is ticked as a whole, so the folders inside it aren't listed.
        $lists = foreach ($entry in @($man | Where-Object { $_.Status -in 'ok', 'PARTIAL', 'listed' -and $_.File -and -not $_.Synced })) {
            $inside = foreach ($sub in @($entry.Subfolders | Where-Object { $_ -and -not $_.LeftOut })) {
                $item = New-PlanItem -Key $sub.Key -Label $sub.Key.Replace('/', '\') -Detail "$($sub.Files) file(s)" -Size ([long]$sub.Bytes)
                if ($sub.Synced) { Add-SyncedNote $item ([string]$sub.Synced) }
                $item
            }
            New-Group 'your-files' "Folders in $($entry.Folder)" $inside
        }
        New-StepInfo -Groups @(@((New-Group 'extras' 'Folders' $folders)) + @($lists)) -Note (Get-ExtrasNote)
    }
    'wifi' = {
        # Each network a Back up carries, or a scan found (list wifi, keyed by its name). Only a
        # Backup that includes passwords and keys carries them.
        $entry = @((Get-ExtrasManifest).Items | ForEach-Object { $_ } | Where-Object { $_.Name -eq 'wifi' -and $_.File -and $_.Status -in 'ok', 'PARTIAL', 'listed' })[0]
        $items = @(foreach ($n in @(@($entry.Networks) | Where-Object { $_ -and -not $_.LeftOut } | Sort-Object Name)) {
            $detail = (Get-WifiSecurityName ([string]$n.Security) ([string]$n.Encryption)) + $(if ($n.Hidden) { '; hidden' })
            New-PlanItem -Key ([string]$n.Name) -Label ([string]$n.Name) -Detail $detail
        })
        $note = if ($items.Count) { 'Added for every user of the PC, early in the restore, so it gets online by itself.' } else { (Get-ExtrasNote) + ' No Wi-Fi networks in this Backup (only one that includes passwords and keys carries them).' }
        New-StepInfo -Groups @((New-Group 'wifi' 'Networks' $items)) -Note $note.Trim()
    }
    'browsers' = {
        # Each browser profile a Back up carries, or a scan found (list browsers, keyed
        # chrome/Default), with its counts, and for Firefox the date of the bookmark backup taken.
        $entry = @((Get-ExtrasManifest).Items | ForEach-Object { $_ } | Where-Object { $_.Name -eq 'browsers' -and $_.File -and $_.Status -in 'ok', 'PARTIAL', 'listed' })[0]
        $items = @(foreach ($p in @(@($entry.Profiles) | Where-Object { $_ -and -not $_.LeftOut })) {
            $detail = "$($p.Bookmarks) bookmark(s), $($p.Extensions) extension(s)" + $(if ($p.AsOf) { "; bookmarks as of $($p.AsOf)" } else { '' })
            New-PlanItem -Key ([string]$p.Key) -Label "$($BrowserNames[[string]$p.Browser]): $($p.Name)" -Detail $detail
        })
        $note = if ($items.Count) { 'Bookmarks go into a browser that has none yet; otherwise, and with each extension list, they are saved in Documents for you to import.' } else { (Get-ExtrasNote) + ' No browser profiles in this Backup.' }
        New-StepInfo -Groups @((New-Group 'browsers' 'Browser profiles' $items)) -Note $note.Trim()
    }
    'printers' = {
        $items = foreach ($p in @(Read-JsonList (Join-Path $S 'windows\printers.json'))) {
            New-PlanItem -Key ([string]$p.name) -Label ([string]$p.name) -Detail (Get-PrinterHow $p)
        }
        New-StepInfo -Groups @((New-Group 'printers' 'Printers' $items)) -Note 'Never installed: each one goes on the to-do list to set up again.'
    }
    'docker-volumes' = {
        # A Back up's archives, or the named volumes and available sizes from a scan.
        $dir = Join-Path $Extras 'docker-volumes'
        $items = @(foreach ($t in @(Get-ChildItem -LiteralPath $dir -Filter *.tgz -File -ErrorAction SilentlyContinue)) {
            New-PlanItem -Key $t.BaseName -Label $t.BaseName -Detail ('{0:N1} MB' -f ($t.Length / 1MB)) -Size $t.Length
        })
        if (-not $items.Count) {
            $entry = @((Get-ExtrasManifest).Items | Where-Object { $_.Name -eq 'docker-volumes' -and $_.Status -eq 'listed' })
            $items = @(foreach ($scan in $entry) { Get-ScannedVolumes $scan })
        }
        $note = if ($items.Count) { 'Needs Docker Desktop running on the new PC.' } else { (Get-ExtrasNote) + ' No volume archives found.' }
        New-StepInfo -Groups @((New-Group 'docker-volumes' 'Volumes' $items)) -Views @((New-View 'WSL and Docker' 'settings\dev\wsl-docker.md')) -Note $note.Trim()
    }
}

# ---------------------------------------------------------------------------
# The catalog: every restore step with its items, the reports to read, and the groups.
# ---------------------------------------------------------------------------
function Get-PlanCatalog {
    [CmdletBinding(PositionalBinding = $false)]
    param(
        [Parameter(Mandatory)][string]$DataDir,
        [string]$MigrationRoot,
        [string]$DevRoot,
        $Config,
        # The plan to show (default: the data folder's restore-plan.json).
        [string]$PlanPath
    )
    # The builders read these.
    if ($null -eq $Config) { $Config = Get-Options $DataDir }
    if (-not $MigrationRoot) { $MigrationRoot = '(migrationRoot not set in the Options)' }
    $S        = Join-Path $DataDir 'settings'
    $Secrets  = Get-SecretsDir $DataDir
    $Extras   = Join-Path $MigrationRoot 'extras'
    $UserHome = $env:USERPROFILE
    $script:FeatureCache = $null
    $planPath = if ($PlanPath) { $PlanPath } else { Join-Path $DataDir 'restore-plan.json' }

    $stepList = (& (Join-Path $ToolRoot 'Restore.ps1') -List -AsJson -DataDir $DataDir) | ConvertFrom-Json
    $steps = foreach ($st in @($stepList | ForEach-Object { $_ })) {
        $info = $null
        try {
            $b = $PlanBuilders[$st.name]
            $info = if ($b) { & $b } else { New-StepInfo -Note 'This step has no item list.' }
        } catch {
            $info = New-StepInfo -Note "Couldn't list this step: $($_.Exception.Message)"
        }
        [ordered]@{ name = $st.name; admin = $st.admin; text = $st.text; group = $st.group; note = $info.note; whole = $info.whole; views = $info.views; groups = $info.groups }
    }

    $reports = @(
        (New-View 'README' 'tool:README.md'), (New-View 'Checklist' 'tool:CHECKLIST.md'), (New-View 'Your notes' 'NOTES.md'),
        (New-View 'Installed apps catalog' 'Installed-Apps-Catalog.md'), (New-View 'Settings export' 'settings\README.md')
    )
    foreach ($f in @(Get-ChildItem -LiteralPath $S -Recurse -File -Filter *.md -ErrorAction SilentlyContinue | Where-Object { $_.FullName -notlike "$S\claude\memory\*" -and $_.FullName -ne "$S\README.md" } | Sort-Object FullName)) {
        $rel = $f.FullName.Substring($DataDir.Length + 1)
        $reports += New-View ($rel.Substring(9).Replace('\', '/') -replace '\.md$', '') $rel
    }

    $prefs = Read-JsonFile (Join-Path $S 'windows\preferences.json')
    $man = Get-ExtrasManifest
    $planText = if (Test-Path -LiteralPath $planPath) { [IO.File]::ReadAllText($planPath) } else { $null }
    $catalog = [ordered]@{
        meta = [ordered]@{
            computer       = $env:COMPUTERNAME
            exportedFrom   = $prefs.ComputerName
            exported       = $prefs.Exported
            isAdmin        = Test-IsAdmin
            shell          = "PowerShell $($PSVersionTable.PSVersion)"
            repo           = $DataDir
            migrationRoot  = $MigrationRoot
            migrationUp    = [bool]($MigrationRoot -match '^[A-Za-z]:' -and (Test-Path -LiteralPath ($MigrationRoot.Substring(0, 2) + '\')))
            extrasUpdated  = $(if ($man) { $man.Updated } else { $null })
            extrasCount    = $(if ($man) { @($man.Items).Count } else { 0 })
            planFile       = 'restore-plan.json'
        }
        planText = $planText
        steps    = @($steps)
        reports  = @($reports | Where-Object { $_ })
    }
    $catalog.groups = @(Get-PlanGroups $catalog (ConvertFrom-PlanText $planText))
    $catalog
}

# ---------------------------------------------------------------------------
# The plan, and the groups in it
# ---------------------------------------------------------------------------

# A plan as an ordered hashtable with its three lists of keys always there; $null or text that
# isn't a plan gives an empty one, which restores everything.
function ConvertFrom-PlanText([string]$Text) {
    $plan = [ordered]@{}
    if ($Text) { try { $plan = ConvertTo-PlainHashtable ($Text | ConvertFrom-Json) } catch { $plan = [ordered]@{} } }
    return (ConvertTo-Plan $plan)
}
function ConvertTo-Plan($Plan) {
    $out = [ordered]@{}
    if ($Plan) { foreach ($k in @($Plan.Keys)) { $out[$k] = $Plan[$k] } }
    foreach ($k in 'SkipSteps', 'LinuxSkipSteps') { $out[$k] = @(@($out[$k]) | Where-Object { $_ } | ForEach-Object { ([string]$_).ToLower() }) }
    $skip = [ordered]@{}
    if ($out['Skip']) { foreach ($g in @($out['Skip'].Keys)) { $skip[$g] = @(@($out['Skip'][$g]) | Where-Object { $null -ne $_ } | ForEach-Object { [string]$_ }) } }
    $out['Skip'] = $skip
    # Include: the items that start off (a synced folder) which the user ticked, by list as in Skip.
    # It is written only once it names one.
    if ($out.Contains('Include')) {
        $include = [ordered]@{}
        if ($out['Include']) { foreach ($g in @($out['Include'].Keys)) { $include[$g] = @(@($out['Include'][$g]) | Where-Object { $null -ne $_ } | ForEach-Object { [string]$_ }) } }
        $out['Include'] = $include
    }
    return $out
}

# Whether the plan ticks an item that starts off: a synced folder, which comes back when the user
# signs in, so a Back up leaves it out unless the user ticked it.
function Test-PlanIncludes($Plan, [string]$List, [string]$Key) {
    $Plan = ConvertTo-Plan $Plan
    if (-not $Plan.Contains('Include')) { return $false }
    return [bool](@($Plan.Include[$List]) | Where-Object { $_ -eq $Key })
}

# What a group holds in a catalog: the steps it owns on each restore, and each item that is its
# own, as { list = the item's plan group id; key }. A step that also holds another group's items
# can't be turned off for this group: its own items are unticked one by one instead. So is an item
# the Linux restore puts back in a step of another group (linuxStep, as app-ssh in git-config),
# since turning this group's steps off wouldn't leave it out of a Back up. linux/plan.py's
# group_parts is the same from Linux' side.
function Get-GroupParts($Catalog, $Group) {
    $foreign = @{}   # step -> $true when it holds an item of another group
    $mine = New-Object System.Collections.Generic.List[object]
    foreach ($st in @($Catalog.steps)) {
        foreach ($list in @($st.groups)) {
            foreach ($i in @($list.items)) {
                $owner = if ($i.group) { $i.group } else { $st.group }
                if ($owner -ne $st.group) { $foreign[$st.name] = $true }
                if ($owner -eq $Group.id) {
                    $elsewhere = [bool]$i.linuxStep -and @($Group.linux) -notcontains $i.linuxStep
                    $mine.Add([pscustomobject]@{ Step = $st.name; List = $list.id; Key = [string]$i.key; Size = $i.size; Elsewhere = $elsewhere; Synced = [bool]$i.synced })
                }
            }
        }
    }
    $windows = @(@($Group.windows) | Where-Object { $_ -and -not $foreign[$_] })
    $all = $mine.ToArray()   # @() of an empty generic list breaks the [pscustomobject] cast below
    $items = @($all | Where-Object { -not ($windows -contains $_.Step) -or $_.Elsewhere })
    [pscustomobject]@{ Windows = $windows; Linux = @(@($Group.linux) | Where-Object { $_ }); Items = $items; All = $all }
}

function Test-PlanSkips($Plan, [string]$List, [string]$Key) { @($Plan.Skip[$List]) -contains $Key }

# Each group of catalog\groups.json in a catalog: found (it holds an item), its items and their
# total size, and its state in the plan: on, off, or some (partly unticked).
function Get-PlanGroups($Catalog, $Plan) {
    $Plan = ConvertTo-Plan $Plan
    foreach ($g in Get-Groups) {
        $parts = Get-GroupParts $Catalog $g
        # A synced folder the plan doesn't include is left out as it starts, so it counts neither
        # toward the group's size nor as a choice that makes the group partly on.
        $counted = @($parts.All | Where-Object { -not $_.Synced -or (Test-PlanIncludes $Plan $_.List $_.Key) })
        $parts = [pscustomobject]@{ Windows = $parts.Windows; Linux = $parts.Linux; Items = @($parts.Items | Where-Object { $counted -contains $_ }); All = $counted; Found = $parts.All.Count }
        $size = [long]0
        foreach ($p in $parts.All) { if ($null -ne $p.Size) { $size += [long]$p.Size } }
        $offSteps = @($parts.Windows | Where-Object { $Plan.SkipSteps -contains $_ }).Count + @($parts.Linux | Where-Object { $Plan.LinuxSkipSteps -contains $_ }).Count
        $steps = $parts.Windows.Count + $parts.Linux.Count
        # An item is off when the plan unticks it or turns its step off.
        $isOff = { param($p) ($Plan.SkipSteps -contains $p.Step) -or (Test-PlanSkips $Plan $p.List $p.Key) }
        $offItems = @($parts.All | Where-Object { & $isOff $_ }).Count
        $state = if ($offSteps -eq 0 -and $offItems -eq 0) { 'on' }
                 elseif ($offSteps -eq $steps -and @($parts.Items | Where-Object { -not (& $isOff $_) }).Count -eq 0) { 'off' }
                 else { 'some' }
        [ordered]@{ id = [string]$g.id; found = [bool]$parts.Found; state = $state; items = $parts.All.Count; size = $size; steps = @($g.windows) }
    }
}

# The plan with a group turned off (-Off) or back on, in the plan's own keys: the steps it owns in
# SkipSteps and LinuxSkipSteps, and its items in other groups' steps in Skip. Turning it on takes
# out exactly those, so another group's choices stay as they were.
function Set-PlanGroup {
    [CmdletBinding(PositionalBinding = $false)]
    param([Parameter(Mandatory)]$Plan, [Parameter(Mandatory)]$Catalog, [Parameter(Mandatory)][string]$Group, [switch]$Off)
    $g = @(Get-Groups | Where-Object { $_.id -eq $Group })[0]
    if (-not $g) { throw "Unknown group: $Group" }
    $plan = ConvertTo-Plan $Plan
    $parts = Get-GroupParts $Catalog $g
    $plan.SkipSteps = @(@($plan.SkipSteps | Where-Object { $parts.Windows -notcontains $_ }) + $(if ($Off) { $parts.Windows } else { @() }) | Sort-Object -Unique)
    $plan.LinuxSkipSteps = @(@($plan.LinuxSkipSteps | Where-Object { $parts.Linux -notcontains $_ }) + $(if ($Off) { $parts.Linux } else { @() }) | Sort-Object -Unique)
    foreach ($list in @($parts.Items | ForEach-Object List | Select-Object -Unique)) {
        $keys = @($parts.Items | Where-Object List -EQ $list | ForEach-Object Key)
        $kept = @(@($plan.Skip[$list]) | Where-Object { $_ -and $keys -notcontains $_ })
        $plan.Skip[$list] = @(@($kept) + $(if ($Off) { $keys } else { @() }) | Sort-Object -Unique)
        if (-not $plan.Skip[$list].Count) { $plan.Skip.Remove($list) }
    }
    return $plan
}

# Whether a Back up leaves something out because the plan turns it off: an item the plan unticks
# ($List and $Key, as in Skip), or anything of a step off for every restore that has it. The Linux
# restore puts the same thing back in $LinuxStep (by default the step of the same name); while
# that step is on there (catalog\groups.json), it stays in until LinuxSkipSteps turns it off.
# linux/plan.py's leaves_out is the same rule from Linux' side.
function Test-PlanLeavesOut($Plan, [string]$Step, [string]$List = '', [string]$Key = '', [string]$LinuxStep = '') {
    $Plan = ConvertTo-Plan $Plan
    if ($List -and $Key -and (@($Plan.Skip[$List]) | Where-Object { $_ -eq $Key })) { return $true }
    if ($Plan.SkipSteps -notcontains $Step) { return $false }
    $stepOnLinux = if ($LinuxStep) { $LinuxStep } else { $Step }
    $onLinux = [bool](@(Get-Groups | Where-Object { @($_.linux) -contains $stepOnLinux }).Count)
    return (-not $onLinux -or $Plan.LinuxSkipSteps -contains $stepOnLinux)
}

# The restore steps that put an extras item back, which the plan can turn off as a whole: Windows'
# (Restore.ps1) and Linux' (restore_linux.py), $null for an item the Linux restore doesn't put
# back (Windows app data). linux/plan.py's extras_step is the same map from Linux' side.
function Get-ExtrasStep([string]$Name) {
    if ($Name -like 'dev-*') { return [pscustomobject]@{ Windows = 'dev-extras'; Linux = 'dev-extras' } }
    if ($Name -eq 'docker-volumes') { return [pscustomobject]@{ Windows = 'docker-volumes'; Linux = 'docker-volumes' } }
    if ($Name -like 'files-*') { return [pscustomobject]@{ Windows = 'your-files'; Linux = 'your-files' } }
    if ($Name -eq 'wifi') { return [pscustomobject]@{ Windows = 'wifi'; Linux = 'wifi' } }
    if ($Name -eq 'browsers') { return [pscustomobject]@{ Windows = 'browsers'; Linux = 'browsers' } }
    # The SSH keys: Restore.ps1 puts them back in app-data, restore_linux.py in git-config.
    if ($Name -eq 'app-ssh') { return [pscustomobject]@{ Windows = 'app-data'; Linux = 'git-config' } }
    return [pscustomobject]@{ Windows = 'app-data'; Linux = $null }
}

# Keep the scan's original list of names. Sizes follow it in order, with null for an unknown
# size. Older scans have no sizes at all.
function Get-ScannedVolumes($Entry) {
    for ($index = 0; $index -lt $Entry.Volumes.Count; $index++) {
        $name = $Entry.Volumes[$index]
        $bytes = if ($index -lt $Entry.VolumeBytes.Count) { $Entry.VolumeBytes[$index] }
        New-PlanItem -Key $name -Label $name -Size $bytes
    }
}

# What a Back up would carry, in bytes before compression, from a scan's extras manifest and the
# plan: each extras item the plan keeps (a synced folder only once ticked, less the folders inside
# one that the plan unticks, or that are synced and not ticked), with the drivers when their step
# runs. The catalog and the settings export are small: the room check's margin covers them.
function Get-BackupEstimate($Manifest, $Plan, [string[]]$Steps, [long]$DriverBytes = 0) {
    $Plan = ConvertTo-Plan $Plan
    $total = [long]0
    if ($Steps -contains 'drivers') { $total += $DriverBytes }
    if ($Steps -notcontains 'extras') { return $total }
    foreach ($i in @(@($Manifest.Items) | Where-Object { $_ -and $_.Status -in 'listed', 'ok', 'PARTIAL' })) {
        $name = [string]$i.Name
        $step = Get-ExtrasStep $name
        if (Test-PlanLeavesOut $Plan $step.Windows 'extras' $name -LinuxStep $step.Linux) { continue }
        if ($i.Synced -and -not (Test-PlanIncludes $Plan 'extras' $name)) { continue }
        if ($name -eq 'docker-volumes' -and $i.Status -eq 'listed') {
            $unknown = 0
            foreach ($volume in Get-ScannedVolumes $i) {
                if (Test-PlanSkips $Plan $name $volume.key) { continue }
                if ($null -eq $volume.size) { $unknown++ } else { $total += [long]$volume.size }
            }
            if ($unknown) {
                $noun = if ($unknown -eq 1) { 'volume' } else { 'volumes' }
                Write-Warning "The space estimate leaves out $unknown Docker $noun of unknown size. The Backup may need more space."
            }
            continue
        }
        $bytes = if ($null -ne $i.Bytes) { [long]$i.Bytes } else { [long]([double]$i.SizeMB * 1MB) }
        foreach ($sub in @(@($i.Subfolders) | Where-Object { $_ -and -not $_.LeftOut })) {
            $key = [string]$sub.Key
            if ((Test-PlanSkips $Plan 'your-files' $key) -or ($sub.Synced -and -not (Test-PlanIncludes $Plan 'your-files' $key))) { $bytes -= [long]$sub.Bytes }
        }
        $total += $bytes
    }
    return $total
}

# The plan a data folder holds (restore-plan.json), or an empty one.
function Read-PlanFile([string]$DataDir) {
    $file = Join-Path $DataDir 'restore-plan.json'
    $text = if (Test-Path -LiteralPath $file) { [IO.File]::ReadAllText($file) } else { $null }
    return (ConvertFrom-PlanText $text)
}

# ---------------------------------------------------------------------------
# The plan's part of a page server's API, shared by Show-RestorePlan.ps1 and Hopover.ps1 (it uses
# lib\Server.ps1's Send-* functions): the catalog, a file or an archive's contents to view, saving
# the plan, turning a group off or on, and the dry run. $Source says what is being planned:
# @{ DataDir; MigrationRoot; DevRoot; PlanPath; Config }, or $null when there is nothing to plan
# yet (Hopover.ps1 before its first scan). $Text is the request's body. Returns $false for a path
# that isn't the plan's.
# ---------------------------------------------------------------------------
$script:PlanCache = $null   # @{ Key; Catalog }
# The plan's paths, and the method each takes.
$PlanRoutes = @{ '/api/data' = 'GET'; '/api/file' = 'GET'; '/api/archive' = 'GET'; '/api/plan' = 'POST'; '/api/plan/group' = 'POST'; '/api/dryrun' = 'POST' }

function Get-SourceCatalog($Source, [switch]$Refresh) {
    $key = "$($Source.DataDir)|$($Source.PlanPath)"
    if ($Refresh -or -not $script:PlanCache -or $script:PlanCache.Key -ne $key) {
        $catalog = Get-PlanCatalog -DataDir $Source.DataDir -MigrationRoot $Source.MigrationRoot -DevRoot $Source.DevRoot -Config $Source.Config -PlanPath $Source.PlanPath
        $script:PlanCache = @{ Key = $key; Catalog = $catalog }
    }
    return $script:PlanCache.Catalog
}

# Writes the plan's text, reads it back (a write that "succeeded" but can't be parsed is worse
# than an error), and brings the cached catalog's plan and groups up to date.
function Save-PlanText($Source, [string]$Text) {
    $dir = Split-Path -Parent $Source.PlanPath
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [IO.File]::WriteAllText($Source.PlanPath, $Text.TrimEnd() + "`n", $Utf8)
    $saved = [IO.File]::ReadAllText($Source.PlanPath)
    $null = $saved | ConvertFrom-Json
    Write-Host "Saved $($Source.PlanPath)" -ForegroundColor Green
    $catalog = Get-SourceCatalog $Source
    $catalog.planText = $saved
    $catalog.groups = @(Get-PlanGroups $catalog (ConvertFrom-PlanText $saved))
    return $catalog
}

function Invoke-PlanRequest($Ctx, [string]$Method, [string]$Path, [string]$Text, $Source) {
    if (-not $PlanRoutes.ContainsKey($Path)) { return $false }
    if ($PlanRoutes[$Path] -ne $Method) { Send-Error $Ctx 405 'wrong-method'; return $true }
    if ($null -eq $Source) { Send-Error $Ctx 404 'scan-needed'; return $true }
    $req = $Ctx.Request
    $extras = Join-Path $Source.MigrationRoot 'extras'
    switch ($Path) {
        '/api/data' { Send-Json $Ctx (Get-SourceCatalog $Source -Refresh:([bool]$req.QueryString['refresh'])) }
        '/api/file' {
            $rel = [string]$req.QueryString['path']
            $full = ''; $root = ''
            if ($rel) {
                $v = Resolve-ViewPath $rel $Source.DataDir
                # GetFullPath expands short 8.3 names. Compare both paths in that form.
                try {
                    $root = [IO.Path]::GetFullPath($v.Root).TrimEnd('\')
                    $full = [IO.Path]::GetFullPath((Join-Path $v.Root $v.Rel))
                } catch { }
            }
            # Only files inside the data folder (or the tool folder for tool:), never anything under .git.
            $ok = $rel -and $full -and $full.StartsWith($root + '\', [StringComparison]::OrdinalIgnoreCase) -and $full -notmatch '\\\.git(\\|$)' -and (Test-Path -LiteralPath $full -PathType Leaf)
            if (-not $ok) { Send-Text $Ctx 404 'text/plain' 'Not found'; return $true }
            if ((Get-Item -LiteralPath $full).Length -gt 4MB) { Send-Text $Ctx 413 'text/plain' 'File too large to show'; return $true }
            Send-Text $Ctx 200 'text/plain; charset=utf-8' ([IO.File]::ReadAllText($full))
        }
        '/api/archive' {
            $name = [string]$req.QueryString['name']
            $m = Read-JsonFile (Join-Path $extras 'manifest.json')
            $item = @($m.Items | ForEach-Object { $_ } | Where-Object { $_.Name -eq $name -and $_.File }) | Select-Object -First 1
            if (-not $item) { Send-Text $Ctx 404 'text/plain' 'Not in the extras manifest'; return $true }
            $zip = Join-Path $extras $item.File
            if (-not (Test-Path -LiteralPath $zip -PathType Leaf)) { Send-Text $Ctx 404 'text/plain' "Archive missing: $zip"; return $true }
            $lines = @(& (Join-Path $env:windir 'System32\tar.exe') -tf $zip 2>$null | Select-Object -First 5001)
            $list = ($lines | Select-Object -First 5000) -join "`n"
            if ($lines.Count -gt 5000) { $list += "`n... (first 5000 entries shown)" }
            Send-Text $Ctx 200 'text/plain; charset=utf-8' "$zip`n$($item.Files) file(s), $($item.SizeMB) MB, archived $($item.Created)`n`n$list"
        }
        '/api/plan' {
            try { $p = $Text | ConvertFrom-Json } catch { Send-Error $Ctx 400 'not-json'; return $true }
            $names = @($p.PSObject.Properties.Name)
            if ($names -notcontains 'SkipSteps' -or $names -notcontains 'Skip') { Send-Error $Ctx 400 'plan-invalid'; return $true }
            $catalog = Save-PlanText $Source $Text
            Send-Json $Ctx ([ordered]@{ ok = $true; path = $Source.PlanPath; groups = $catalog.groups })
        }
        '/api/plan/group' {
            try { $b = $Text | ConvertFrom-Json } catch { Send-Error $Ctx 400 'not-json'; return $true }
            $id = [string]$b.group
            if (-not (@(Get-Groups | Where-Object { $_.id -eq $id }).Count)) { Send-Error $Ctx 400 'group-unknown' @{ group = $id }; return $true }
            $catalog = Get-SourceCatalog $Source
            $plan = Set-PlanGroup -Plan (ConvertFrom-PlanText $catalog.planText) -Catalog $catalog -Group $id -Off:($b.off -eq $true)
            if (-not $plan.Contains('Note')) { $plan.Note = 'Written by Hopover. Restore.ps1 skips the steps in SkipSteps and the items in Skip (by group), restore_linux.py the steps in LinuxSkipSteps and the same items; everything else is restored, and a Back up leaves out only some of what they skip. A synced folder is left out unless Include names it.' }
            $plan.Updated = (Get-Date -Format 'yyyy-MM-dd HH:mm')
            $catalog = Save-PlanText $Source (ConvertTo-Json -Depth 6 -InputObject $plan)
            Send-Json $Ctx ([ordered]@{ ok = $true; planText = $catalog.planText; groups = $catalog.groups })
        }
        '/api/dryrun' {
            $exe = (Get-Process -Id $PID).Path
            Write-Host 'Running Restore.ps1 -DryRun...' -ForegroundColor Cyan
            $out = & $exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $ToolRoot 'Restore.ps1') -DryRun -DataDir $Source.DataDir -MigrationRoot $Source.MigrationRoot -DevRoot $Source.DevRoot -Plan $Source.PlanPath 2>&1 | Out-String
            Send-Text $Ctx 200 'text/plain; charset=utf-8' ($out -replace "\x1b\[[0-9;?]*[A-Za-z]", '')
        }
    }
    return $true
}
