# The to-do list a Restore leaves: what only the user can do (sign in, install what no installer
# covers, and so on), kept in %LOCALAPPDATA%\Hopover\todo.json so the page shows it every time
# Hopover opens, until each item is ticked. It also names the Backup's unpacked copy, which holds
# the Backup's files unencrypted, passwords and keys included: the copy is kept so steps can run
# again, and deleted on "I'm done" or when the last item is ticked.
#
#   { "backup": { "name", "path" }, "restored": "<UTC time>", "copy": "<folder>" | null, "copyBytes": n,
#     "items": [ { "id", "code", "details", "done", "step", "elevated", "finish" } ] }
#
# An item's code names a message in the page's string table, and its details fill it in. step is
# the restore step that left it, elevated whether that step ran with administrator rights, and
# finish whether running the step again, once you've opened or installed what it waits on,
# finishes it ("I've opened it, finish it" on the page). A list from before these fields has none.
# Restore.ps1 -TodoFile writes the items of one pass; Restore-Backup.ps1 gathers the passes here.
# Needs lib\Common.ps1 and lib\Backup.ps1.

function Get-TodoPath { Join-Path (Split-Path -Parent (Get-OptionsPath)) 'todo.json' }

# An item's id: the same for the same thing to do, so a second Restore keeps what was ticked. It
# comes from the code and the details, key by key in order, never from any wording.
function Get-TodoId([string]$Code, $Details) {
    $parts = @($Code)
    if ($null -ne $Details) {
        $pairs = if ($Details -is [System.Collections.IDictionary]) { @($Details.Keys | ForEach-Object { [pscustomobject]@{ Name = [string]$_; Value = $Details[$_] } }) }
                 else { @($Details.PSObject.Properties | ForEach-Object { [pscustomobject]@{ Name = $_.Name; Value = $_.Value } }) }
        foreach ($p in @($pairs | Sort-Object Name)) { $parts += "$($p.Name)=$(@($p.Value) -join [char]31)" }
    }
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($Utf8.GetBytes($parts -join [char]30))) -replace '-', '').Substring(0, 12).ToLowerInvariant() } finally { $sha.Dispose() }
}

# An item as the list keeps it. One from before the step fields has a null step.
function ConvertTo-TodoItem([string]$Id, $Item, [bool]$Done) {
    $details = if ($null -ne $Item.details) { $Item.details } else { @{} }
    [ordered]@{ id = $Id; code = [string]$Item.code; details = $details; done = $Done
        step = $(if ($Item.step) { [string]$Item.step } else { $null }); elevated = [bool]$Item.elevated; finish = [bool]$Item.finish }
}

function Read-Todo {
    $file = Get-TodoPath
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { return $null }
    try { $todo = Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json } catch { return $null }
    if ($todo -isnot [System.Management.Automation.PSCustomObject]) { return $null }
    return $todo
}

function Write-Todo($Todo) {
    $file = Get-TodoPath
    New-Item -ItemType Directory -Path (Split-Path -Parent $file) -Force | Out-Null
    $tmp = "$file.tmp"
    [IO.File]::WriteAllText($tmp, (ConvertTo-Json -InputObject $Todo -Depth 8), $Utf8)
    Move-Item -LiteralPath $tmp -Destination $file -Force
}

# The size of a folder's files, in bytes.
function Get-FolderBytes([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Container)) { return [long]0 }
    [long](@(Get-ChildItem -LiteralPath $Path -Recurse -File -Force -ErrorAction SilentlyContinue) | Measure-Object Length -Sum).Sum
}

# The to-do list of a Restore of $Backup (its path) from the unpacked copy $Copy. $Items are the
# passes' items ({ code, details, text }); one listed twice is kept once. An item already on the
# list keeps its tick. With no $Items ($null) the list keeps the items it has: a Restore records
# its copy as soon as it's unpacked, so a Restore that ends early still leaves it for I'm done; an
# Open records it the same way. Those items are kept only for the same Backup: another Backup's
# items aren't this one's to finish. The list names one copy: an earlier Restore's copy of another Backup is deleted here, since
# nothing would ever delete it otherwise (that Backup unpacks again if it's restored again).
# With -Step, only that step ran again, in one pass (with administrator rights when -Elevated):
# the other items stay as they were, and those that step left in that pass and leaves no more are
# ticked. app-data runs in two passes, and leaves an item in each.
function Save-RestoreTodo([string]$Backup, [string]$Copy, $Items, [string]$Step, [switch]$Elevated) {
    $before = @{}
    $old = Read-Todo
    if ($old) { foreach ($i in @($old.items)) { if ($i.id) { $before[[string]$i.id] = [bool]$i.done } } }
    if ($old -and $old.copy -and $Copy -and [string]$old.copy -ne $Copy -and (Test-UnpackedCopy ([string]$old.copy))) {
        Remove-Item -LiteralPath ([string]$old.copy) -Recurse -Force -ErrorAction SilentlyContinue
    }
    $list = New-Object System.Collections.Generic.List[object]
    $ids = @{}
    $new = @{}
    foreach ($i in @($Items | Where-Object { $_ -and $_.code })) { $new[(Get-TodoId $i.code $i.details)] = $true }
    $sameBackup = $old -and $old.backup -and [string]::Equals([string]$old.backup.path, $Backup, [StringComparison]::OrdinalIgnoreCase)
    if ((($null -eq $Items -and $sameBackup) -or $Step) -and $old) {
        foreach ($i in @($old.items | Where-Object { $_.id })) {
            $id = [string]$i.id
            $done = [bool]$i.done
            # The step ran again and left this no more: done.
            if ($Step -and [string]$i.step -eq $Step -and [bool]$i.elevated -eq [bool]$Elevated -and -not $new.ContainsKey($id)) { $done = $true }
            $ids[$id] = $true
            $list.Add((ConvertTo-TodoItem $id $i $done))
        }
    }
    foreach ($i in @($Items | Where-Object { $_ -and $_.code })) {
        $id = Get-TodoId $i.code $i.details
        if ($ids.ContainsKey($id)) { continue }
        $ids[$id] = $true
        $list.Add((ConvertTo-TodoItem $id $i ([bool]$before[$id])))
    }
    $todo = [ordered]@{
        backup    = [ordered]@{ name = (Get-BackupName $Backup); path = $Backup }
        restored  = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
        copy      = $(if ($Copy -and (Test-Path -LiteralPath $Copy -PathType Container)) { $Copy } else { $null })
        copyBytes = $(if ($Copy) { Get-FolderBytes $Copy } else { 0 })
        items     = $list.ToArray()
    }
    Write-Todo $todo
    return $todo
}

# Is $Folder a copy Hopover unpacked, inside its restore folder? Only such a folder is ever deleted.
function Test-UnpackedCopy([string]$Folder) {
    if (-not $Folder -or -not (Test-Path -LiteralPath (Join-Path $Folder '.hopover-unpacked.json') -PathType Leaf)) { return $false }
    # Both written out the same way: GetFullPath writes a short 8.3 name (RUNNER~1) out in full.
    try { $root = [IO.Path]::GetFullPath((Get-RestoreRoot)).TrimEnd('\') + '\'; $full = [IO.Path]::GetFullPath($Folder) } catch { return $false }
    return $full.StartsWith($root, [StringComparison]::OrdinalIgnoreCase) -and $full.Length -gt $root.Length
}

# Deletes the unpacked copy the list names, when it is one Hopover made, and records that it's gone.
# Returns $null when it went (or there was none), else why it couldn't.
function Remove-RestoreCopy {
    $todo = Read-Todo
    if (-not $todo -or -not $todo.copy) { return $null }
    $copy = [string]$todo.copy
    if (Test-UnpackedCopy $copy) {
        Remove-Item -LiteralPath $copy -Recurse -Force -ErrorAction SilentlyContinue
        if (Test-Path -LiteralPath $copy) { return "Couldn't delete all of $copy." }
    } elseif (Test-Path -LiteralPath $copy) {
        # Not Hopover's to delete: forget it, and leave it alone.
        $todo.copy = $null
        Write-Todo $todo
        return "$copy wasn't unpacked by Hopover, so Hopover leaves it alone."
    }
    $todo.copy = $null
    $todo.copyBytes = 0
    Write-Todo $todo
    return $null
}

# Ticks (or unticks) one item. Ticking the last one deletes the unpacked copy, unless -KeepCopy
# (a Restore is running from it; I'm done deletes it later). Returns $false when the list has no
# such item.
function Set-TodoItem([string]$Id, [bool]$Done, [switch]$KeepCopy) {
    $todo = Read-Todo
    if (-not $todo) { return $false }
    $item = @($todo.items | Where-Object { [string]$_.id -eq $Id }) | Select-Object -First 1
    if (-not $item) { return $false }
    $item.done = $Done
    Write-Todo $todo
    if (-not $KeepCopy -and -not @($todo.items | Where-Object { -not $_.done }).Count) { [void](Remove-RestoreCopy) }
    return $true
}

# The list as the page shows it, or $null once there is nothing left to show: every item ticked
# and the copy gone. The copy is null once it's gone, whoever deleted it.
function Get-TodoState {
    $todo = Read-Todo
    if (-not $todo) { return $null }
    $copy = $null
    if ($todo.copy -and (Test-UnpackedCopy ([string]$todo.copy))) { $copy = [ordered]@{ path = [string]$todo.copy; bytes = [long]$todo.copyBytes } }
    $items = @($todo.items | ForEach-Object { [ordered]@{ id = [string]$_.id; code = [string]$_.code; details = $_.details; done = [bool]$_.done
        step = $(if ($_.step) { [string]$_.step } else { $null }); finish = [bool]$_.finish } })
    if (-not $copy -and -not @($items | Where-Object { -not $_.done }).Count) { return $null }
    [ordered]@{ backup = $todo.backup; restored = $todo.restored; copy = $copy; items = $items }
}
