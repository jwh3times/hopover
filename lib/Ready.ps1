# lib\Ready.ps1: the Ready check, the go/no-go test before wiping (GLOSSARY.md). Dot-source it
# after lib\Common.ps1 and lib\Backup.ps1.
#
# The check reads the machine only through a system probe (lib\Probe.ps1's Get-SystemProbe, or a
# test's fixture). Each result is { status, rule, code, details }: status is pass, fail, warn or
# info (confirm for what only the user can confirm), rule names the rule, and code is the message
# code a front end words, filled in by details. Any fail means no-go.
#
# Works in Windows PowerShell 5.1 (what a fresh install has) and PowerShell 7.

function New-ReadyResult([string]$Status, [string]$Rule, [string]$Code, $Details = @{}) {
    return [pscustomobject]@{ status = $Status; rule = $Rule; code = $Code; details = [pscustomobject]$Details }
}

# The drive letter a path is on, upper-case; $null for a network path.
function Get-PathDrive([string]$Path) {
    if ($Path -match '^([A-Za-z]):') { return $Matches[1].ToUpper() }
    return $null
}

# hopover.json's created time in UTC, or $null. PowerShell 7's ConvertFrom-Json has already made
# it a date; Windows PowerShell 5.1's leaves the ISO 8601 text.
function ConvertTo-UtcTime($Value) {
    if ($Value -is [datetime]) { return $Value.ToUniversalTime() }
    # TryParse alone fills in today's date for a time without a date.
    if ($Value -isnot [string] -or $Value -cnotmatch '^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(\.\d+)?(Z|[+-]\d\d:\d\d)?$') { return $null }
    $t = [datetime]::MinValue
    if ([datetime]::TryParse([string]$Value, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]'AdjustToUniversal, AssumeUniversal', [ref]$t)) { return $t }
    return $null
}

# The probe's synced folder that holds $Path, or $null.
function Get-SyncedFolder([string]$Path, $Probe) {
    foreach ($s in @($Probe.syncedFolders)) {
        $folder = ([string]$s.path).TrimEnd('\', '/')
        if (-not $folder) { continue }
        if ($Path.StartsWith($folder + '\', [StringComparison]::OrdinalIgnoreCase) -or $Path.StartsWith($folder + '/', [StringComparison]::OrdinalIgnoreCase)) { return $s }
    }
    return $null
}

# Tests each copy where it is saved with the password typed again, and reads its hopover.json:
# { path, result (Test-Backup's or newer), message,
# and, when its hopover.json could be read, created (UTC, ISO 8601), groups and identity }. A check
# saves these, so it can be judged again (other drives marked wiped, a later time) without the
# password and without 7-Zip.
function Test-ReadyCopies {
    [CmdletBinding(PositionalBinding = $false)]
    param(
        [Parameter(Mandatory)][string[]]$Copies,
        [securestring]$Password,
        [string]$SevenZip
    )
    # 7-Zip only when there is a file to test: a missing copy needs none.
    if (-not $SevenZip -and @($Copies | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf }).Count) { $SevenZip = Get-SevenZip }
    foreach ($c in $Copies) {
        $t = Test-Backup -Path $c -Password $Password -SevenZip $SevenZip
        $copy = [ordered]@{ path = $c; result = $t.Result; message = $t.Message; created = $null; groups = @(); identity = $null }
        if ($t.Result -eq 'ok') {
            $m = Read-BackupManifest -Path $c -Password $Password -SevenZip $SevenZip
            $copy.result = $m.Result
            $copy.message = $m.Message
            if ($m.Result -eq 'ok') {
                $created = ConvertTo-UtcTime $m.Manifest.created
                $copy.created = if ($created) { $created.ToString('o') } else { $null }
                $copy.groups = @($m.Manifest.groups | Where-Object { $_ })
                $copy.identity = Get-BackupIdentity $m.Raw
            }
        }
        [pscustomobject]$copy
    }
}

# Runs every rule of the Ready check on the copies of one Backup. $Copies are the paths of its
# copies (a split Backup's first piece), $Password the password the user typed again, $Probe the
# system probe, $Now the time to judge its age by. $Tested holds copies Test-ReadyCopies already
# tested, which aren't tested again. Returns { ready, wiped (the drive letters judged wiped),
# results, confirm }.
function Test-ReadyCheck {
    [CmdletBinding(PositionalBinding = $false)]
    param(
        [Parameter(Mandatory)][string[]]$Copies,
        [securestring]$Password,
        [object[]]$Tested,
        [Parameter(Mandatory)]$Options,
        [Parameter(Mandatory)]$Probe,
        [datetime]$Now = (Get-Date),
        # How old the Backup may be.
        [int]$MaxAgeHours = 24,
        [string]$CheckId,
        [string[]]$ConfirmedIds,
        [string]$SevenZip
    )
    $results = New-Object System.Collections.Generic.List[object]
    $confirm = New-Object System.Collections.Generic.List[object]

    # The Backup survives the wipe: a copy on a drive that isn't wiped, on a network share, or in a
    # synced folder, which the user confirms has finished uploading.
    # A probe that couldn't list the drives still leaves the Windows drive wiped.
    $system = @(@($Probe.drives) | Where-Object { $_.system } | ForEach-Object { $_.letter })
    if (-not $system.Count) { $system = @($env:SystemDrive) }
    $wiped = @(Get-WipedDrives $Options $system)
    $pending = @()
    $uploads = @()
    $confirmed = @()
    $surviving = @(foreach ($c in $Copies) {
        $synced = Get-SyncedFolder $c $Probe
        if ($synced.service -eq 'proton-drive') {
            if ($wiped -notcontains (Get-PathDrive $c)) { $c; continue }
            if ($synced.uploadFailed) { continue }
            $item = New-ReadyResult 'confirm' 'survives-wipe' 'confirm-upload' @{ path = $c; service = $synced.service; job = $CheckId }
            $uploads += $item
            if ($CheckId -and $ConfirmedIds -contains (Get-TodoId $item.code $item.details)) { $confirmed += $c }
            else { $pending += $c }
            continue
        }
        if ($synced) { $confirm.Add((New-ReadyResult 'confirm' 'survives-wipe' 'confirm-upload' @{ path = $c; service = $synced.service })) }
        # A network path has no drive letter, so it is never on a wiped drive.
        if ($synced -or $wiped -notcontains (Get-PathDrive $c)) { $c }
    })
    # A surviving independent copy needs no Proton upload. Keep a confirmed
    # copy visible so the user can untick it without confirming other uploads.
    if (-not $surviving.Count) {
        foreach ($upload in $uploads) {
            if (-not $confirmed.Count -or $confirmed -contains $upload.details.path) { $confirm.Add($upload) }
        }
    }
    $surviving += $confirmed
    if ($surviving.Count) {
        $results.Add((New-ReadyResult 'pass' 'survives-wipe' 'backup-survives' @{ copies = $surviving }))
    } elseif ($pending.Count) {
        $results.Add((New-ReadyResult 'warn' 'survives-wipe' 'upload-pending'))
    } else {
        $results.Add((New-ReadyResult 'fail' 'survives-wipe' 'all-copies-wiped' @{ copies = @($Copies); wiped = $wiped }))
    }

    # The Backup opens with the password typed again, where it is saved: every copy that survives,
    # or every copy when none does, since the password is worth knowing either way.
    $toTest = @(if ($surviving.Count) { $surviving } elseif ($pending.Count) { $pending } else { $Copies })
    $byPath = @{}
    foreach ($t in @($Tested | Where-Object { $_ })) { $byPath[[string]$t.path] = $t }
    $untested = @($toTest | Where-Object { -not $byPath.ContainsKey($_) })
    if ($untested.Count) { foreach ($t in @(Test-ReadyCopies -Copies $untested -Password $Password -SevenZip $SevenZip)) { $byPath[[string]$t.path] = $t } }
    $opened = @()
    foreach ($c in $toTest) {
        $t = $byPath[$c]
        if ($t.result -eq 'ok' -and -not $t.identity) {
            # Older checks saved an archive test as a success even if the manifest failed.
            $results.Add((New-ReadyResult 'fail' 'opens' 'copy-damaged' @{ path = $c; message = 'Run the Ready check again to verify hopover.json' }))
        } elseif ($t.result -eq 'ok') {
            $results.Add((New-ReadyResult 'pass' 'opens' 'copy-opens' @{ path = $c }))
            $opened += $t
        } else {
            $results.Add((New-ReadyResult 'fail' 'opens' "copy-$($t.result)" @{ path = $c; message = [string]$t.message }))
        }
    }
    # Copies of one Backup: a copy of an older one would pass for the Backup just made.
    if (@($opened | ForEach-Object identity | Select-Object -Unique).Count -gt 1) {
        $results.Add((New-ReadyResult 'fail' 'same-backup' 'copies-differ' @{ copies = @($opened | ForEach-Object path) }))
    }
    $first = if ($opened.Count) { $opened[0] } else { $null }

    # The Backup is recent, going by when it was made (a copied file can carry any date).
    $created = if ($first) { ConvertTo-UtcTime $first.created } else { $null }
    $utcNow = $Now.ToUniversalTime()
    if (-not $first) {
        $results.Add((New-ReadyResult 'info' 'recent' 'backup-age-unknown'))
    } elseif ($null -eq $created) {
        $results.Add((New-ReadyResult 'fail' 'recent' 'backup-date-invalid'))
    } elseif (($created - $utcNow).TotalMinutes -gt 5) {
        $results.Add((New-ReadyResult 'fail' 'recent' 'backup-future'))
    } else {
        $hours = [math]::Round([math]::Max(0.0, ($utcNow - $created).TotalHours), 1)
        $age = @{ hours = $hours; limit = $MaxAgeHours; created = $created.ToString('o') }
        if ($hours -gt $MaxAgeHours) { $results.Add((New-ReadyResult 'fail' 'recent' 'backup-old' $age)) }
        else { $results.Add((New-ReadyResult 'pass' 'recent' 'backup-recent' $age)) }
    }

    # Your files are kept: in the Backup, or by a cloud backup service that has caught up. A
    # Backup that can't be read counts as leaving them out.
    $cloud = $Probe.cloudBackup
    if ($first -and @($first.groups) -contains 'your-files') {
        $results.Add((New-ReadyResult 'pass' 'your-files' 'your-files-in-backup'))
    } elseif (-not $cloud) {
        $results.Add((New-ReadyResult 'fail' 'your-files' 'no-cloud-backup'))
    } elseif (-not $cloud.supported) {
        $results.Add((New-ReadyResult 'warn' 'your-files' 'cloud-backup-unsupported' @{ service = $cloud.service }))
    } elseif (-not $cloud.readable) {
        $results.Add((New-ReadyResult 'fail' 'your-files' 'cloud-backup-unreadable' @{ service = $cloud.service }))
    } else {
        $limit = [long]$Options['backup']['maxRemainingMB'] * 1MB
        $upload = @{ service = $cloud.service; remainingBytes = [long]$cloud.remainingBytes; remainingFiles = [long]$cloud.remainingFiles; limitBytes = $limit; volumes = @($cloud.volumes) }
        if ($cloud.remainingBytes -gt $limit) { $results.Add((New-ReadyResult 'fail' 'your-files' 'cloud-backup-behind' $upload)) }
        else { $results.Add((New-ReadyResult 'pass' 'your-files' 'cloud-backup-caught-up' $upload)) }
        if ($cloud.serviceStatus -ne 'Running') {
            $results.Add((New-ReadyResult 'fail' 'your-files' 'cloud-backup-stopped' @{ service = $cloud.service; serviceStatus = [string]$cloud.serviceStatus }))
        }
        $reported = [math]::Round(($Now.ToUniversalTime() - ([datetime]$cloud.reportTime).ToUniversalTime()).TotalHours, 1)
        if ($reported -gt 2) { $results.Add((New-ReadyResult 'warn' 'your-files' 'cloud-backup-stale' @{ service = $cloud.service; hours = $reported })) }
    }

    # Repos under the dev root are committed and pushed, apart from the use-only ones. One git can't
    # read may hold anything, so it fails too.
    $useOnly = @(Split-List $Options['useOnlyRepos'])
    $repos = @(@($Probe.repos) | Where-Object { $_ -and $useOnly -notcontains $_.name })
    foreach ($r in $repos) {
        $state = @{ path = $r.path; name = $r.name }
        if (-not $r.readable) { $results.Add((New-ReadyResult 'fail' 'repos' 'repo-unreadable' $state)); continue }
        if ($r.uncommitted -or $r.unpushed -or $r.stashes -or -not $r.remotes) {
            foreach ($k in 'uncommitted', 'unpushed', 'stashes', 'remotes') { $state[$k] = [int]$r.$k }
            $results.Add((New-ReadyResult 'fail' 'repos' 'repo-unsaved' $state))
        }
    }
    if ($repos.Count -and -not @($results | Where-Object { $_.rule -eq 'repos' }).Count) {
        $results.Add((New-ReadyResult 'pass' 'repos' 'repos-saved' @{ count = $repos.Count }))
    }

    # Installer media to reinstall from: only a warning, since it can be made on another PC.
    $media = @(@($Probe.installerMedia) | Where-Object { $_ })
    if ($media.Count) { $results.Add((New-ReadyResult 'pass' 'installer-media' 'installer-found' @{ drives = @($media | ForEach-Object letter) })) }
    else { $results.Add((New-ReadyResult 'warn' 'installer-media' 'no-installer')) }

    # A removable drive holding the Backup is safest unplugged while the installer runs.
    $backupDrives = @($surviving | ForEach-Object { Get-PathDrive $_ } | Where-Object { $_ } | Select-Object -Unique)
    foreach ($d in @(@($Probe.drives) | Where-Object { $_.removable -and $backupDrives -contains $_.letter })) {
        $results.Add((New-ReadyResult 'info' 'survives-wipe' 'unplug-drive' @{ drive = $d.letter; label = [string]$d.label }))
    }

    # A volume spanning dynamic disks (a software RAID) survives only if setup leaves its disks alone.
    foreach ($d in @($Probe.drives)) {
        $disks = @($d.dynamicDisks | Where-Object { $null -ne $_ })
        if ($disks.Count) { $results.Add((New-ReadyResult 'info' 'dynamic-volumes' 'dynamic-volume' @{ drive = $d.letter; disks = $disks })) }
    }

    # What no probe can see, for the user to confirm.
    $builtIn = @('confirm-password-manager', 'confirm-recovery-codes')
    if ($cloud) { $builtIn += 'confirm-cloud-backup-account' }
    $builtIn += 'confirm-bitlocker-key', 'confirm-microsoft-account', 'confirm-sync-clients', 'confirm-licences'
    foreach ($c in $builtIn) { $confirm.Add((New-ReadyResult 'confirm' 'confirm-yourself' $c)) }
    foreach ($text in @(@($Options['confirm']) | Where-Object { $_ } | Select-Object -Unique)) {
        $confirm.Add((New-ReadyResult 'confirm' 'confirm-yourself' 'confirm-custom' @{ text = [string]$text }))
    }

    return [pscustomobject]@{
        ready   = ($surviving.Count -gt 0) -and -not @($results | Where-Object { $_.status -eq 'fail' }).Count
        wiped   = $wiped
        results = $results.ToArray()
        confirm = $confirm.ToArray()
    }
}

# ---------------------------------------------------------------------------
# The Ready check on Hopover's page. A check from the page runs as a job (Test-WipeReady.ps1
# -ResultFile), which saves the probe it took and the copies it tested in the job's ready.json:
#
#     { copies, checked (UTC), maxAgeHours, probe, tested (Test-ReadyCopies' results) }
#
# The page's server judges that record again whenever it's asked, with the Options as they are
# then (a drive just marked wiped) and the time then, and without the password. The ticks of the
# "confirm yourself" items are kept by id in %LOCALAPPDATA%\Hopover\ready-confirmed.json, so they
# are remembered between visits. An item's id comes from its code and details (Get-TodoId in
# lib\Todo.ps1, which the server dot-sources).
# ---------------------------------------------------------------------------

function Get-ReadyConfirmedPath { Join-Path (Split-Path -Parent (Get-OptionsPath)) 'ready-confirmed.json' }

# The ids of the items the user ticked.
function Read-ReadyConfirmed {
    $file = Get-ReadyConfirmedPath
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { return @() }
    try { $saved = Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json } catch { return @() }
    return @($saved.done | Where-Object { $_ } | ForEach-Object { [string]$_ })
}

# Ticks or unticks the item $Id.
function Set-ReadyConfirmed([string]$Id, [bool]$Done) {
    $ids = @(Read-ReadyConfirmed | Where-Object { $_ -ne $Id })
    if ($Done) { $ids += $Id }
    $file = Get-ReadyConfirmedPath
    New-Item -ItemType Directory -Path (Split-Path -Parent $file) -Force | Out-Null
    $tmp = "$file.tmp"
    [IO.File]::WriteAllText($tmp, (ConvertTo-Json -InputObject ([ordered]@{ done = @($ids) }) -Depth 3), $Utf8)
    Move-Item -LiteralPath $tmp -Destination $file -Force
}

# Marks a drive as wiped or not in the wipedDrives Option. The Windows drive isn't in the Option:
# it is always wiped.
function Set-WipedDrive($Options, [string]$Letter, [bool]$Wiped) {
    $letter = $Letter.Trim().TrimEnd('\', '/', ':').ToUpper()
    $listed = @(Get-WipedDrives $Options @() | Where-Object { $_ -ne $letter })
    if ($Wiped) { $listed += $letter }
    Set-OptionsValue 'wipedDrives' @($listed)
}

# What the page shows for a check's record $Record (ready.json, with the job's id and name added),
# judged with $Options at $Now: { check, drives }. check is $null before a check has run; else it
# has the check's results, and its confirm items each with an id and done. drives are the probe's,
# each with whether it is judged wiped.
function Get-ReadyView($Record, $Options, [datetime]$Now = (Get-Date)) {
    if (-not $Record) { return [ordered]@{ check = $null; drives = @() } }
    $maxAge = if ($Record.maxAgeHours) { [int]$Record.maxAgeHours } else { 24 }
    $ticked = @(Read-ReadyConfirmed)
    $check = Test-ReadyCheck -Copies @($Record.copies) -Tested @($Record.tested) -Options $Options -Probe $Record.probe -Now $Now -MaxAgeHours $maxAge -CheckId $Record.job -ConfirmedIds $ticked
    $confirm = @(foreach ($c in $check.confirm) {
        $id = Get-TodoId $c.code $c.details
        [ordered]@{ id = $id; status = $c.status; rule = $c.rule; code = $c.code; details = $c.details; done = $ticked -contains $id }
    })
    $drives = @(foreach ($d in @($Record.probe.drives | Where-Object { $_ })) {
        $name = ([string]$d.letter + ': ' + [string]$d.label).TrimEnd()
        [ordered]@{ id = [string]$d.letter; name = $name; letter = [string]$d.letter; label = [string]$d.label; sizeBytes = [long]$d.sizeBytes; system = [bool]$d.system; removable = [bool]$d.removable
            wiped = @($check.wiped) -contains ([string]$d.letter).ToUpper() }
    })
    return [ordered]@{
        check  = [ordered]@{ job = $Record.job; name = $Record.name; checked = $Record.checked; copies = @($Record.copies)
            ready = $check.ready; wiped = @($check.wiped); results = @($check.results); confirm = $confirm }
        drives = $drives
    }
}
