# lib\Backup.ps1: the Backup module (docs/adr/0002-one-encrypted-backup-file.md). Dot-source it
# after lib\Common.ps1.
#
# Works in Windows PowerShell 5.1 (what a fresh install has) and PowerShell 7.

# The pinned 7-Zip: lib\7zip.json (version, url, sha256).
function Get-SevenZipPin {
    return Read-JsonFile (Join-Path $PSScriptRoot '7zip.json')
}

# The path of a 7zr.exe whose SHA-256 matches the pin: the one the release zip carries beside
# this file (lib\7zr.exe, -BundleDir), so a PC with no network yet can open a Backup; else the
# cached one (%LOCALAPPDATA%\Hopover\bin by default, -CacheDir), downloaded into the cache when it
# isn't there or no longer matches. A copy whose hash differs, bundled or downloaded, is refused:
# nothing that fails the check is ever run.
function Get-SevenZip([string]$CacheDir, $Pin, [string]$BundleDir = $PSScriptRoot) {
    if (-not $Pin) { $Pin = Get-SevenZipPin }
    $refused = ''
    $bundled = Join-Path $BundleDir '7zr.exe'
    if (Test-Path -LiteralPath $bundled) {
        $hash = (Get-FileHash -LiteralPath $bundled -Algorithm SHA256).Hash
        if ($hash -eq $Pin.sha256) { return $bundled }
        $refused = "Refused $bundled`: its SHA-256 is $hash, not the pinned $($Pin.sha256)."
        Write-Warning "$refused Using a downloaded 7zr.exe instead."
    }
    if (-not $CacheDir) { $CacheDir = Join-Path (Split-Path -Parent (Get-OptionsPath)) 'bin' }
    $exe = Join-Path $CacheDir "7zr-$($Pin.version).exe"
    if ((Test-Path -LiteralPath $exe) -and (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash -eq $Pin.sha256) { return $exe }

    New-Item -ItemType Directory -Path $CacheDir -Force | Out-Null
    $part = Join-Path $CacheDir "7zr-$([guid]::NewGuid().ToString('N')).download"
    try {
        # Windows PowerShell 5.1 on an older .NET may not offer TLS 1.2 unless asked.
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $ProgressPreference = 'SilentlyContinue'
        try { Invoke-WebRequest -Uri $Pin.url -OutFile $part -UseBasicParsing }
        catch {
            if (-not $refused) { throw }
            throw "$refused And downloading $($Pin.url) failed: $($_.Exception.Message)"
        }
        $hash = (Get-FileHash -LiteralPath $part -Algorithm SHA256).Hash
        if ($hash -ne $Pin.sha256) {
            throw "$(if ($refused) { "$refused " })Refused $($Pin.url): its SHA-256 is $hash, not the pinned $($Pin.sha256)."
        }
        Move-Item -LiteralPath $part -Destination $exe -Force
    } finally {
        Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue
    }
    return $exe
}

# The suffix every Backup's file name ends with (split Backups add .001, .002, ...).
$BackupSuffix = '.hopover.7z'

# The hopover.json format this Hopover writes, and the newest it can restore. Every older one
# stays readable; raise this only with a reader for the new format.
$BackupFormatVersion = 1

# A password read from a pipe, as a SecureString. Windows PowerShell 5.1 on a UTF-8 console puts
# a BOM (U+FEFF) in front of what it pipes to another program: it isn't part of the password.
function ConvertFrom-PipedPassword([string]$Line) {
    if ($null -eq $Line) { return $null }
    $text = $Line.TrimStart([char]0xFEFF)
    if (-not $text) { return $null }
    return (New-Object System.Net.NetworkCredential('', $text)).SecurePassword
}

# A Backup's password: one line from standard input when a program pipes it in, else typed once.
function Read-BackupPassword([string]$Prompt = 'Password') {
    if ([Console]::IsInputRedirected) { return ConvertFrom-PipedPassword ([Console]::In.ReadLine()) }
    return Read-Host $Prompt -AsSecureString
}

# Plain text from a SecureString, for 7-Zip's standard input only.
function ConvertFrom-BackupPassword([securestring]$Password) {
    if (-not $Password) { return $null }
    return (New-Object System.Net.NetworkCredential('', $Password)).Password
}

# Starts a process whose standard input is redirected, with nothing written to that input yet.
# PowerShell 7's .NET takes the encoding to write it in. Windows PowerShell 5.1's .NET writes the
# console input encoding's preamble the moment the process starts: under code page 65001 a UTF-8
# BOM, which the program would take as the start of the password. So for the start only, make that
# encoding the same code page without a preamble.
function Start-InputProcess([System.Diagnostics.ProcessStartInfo]$StartInfo) {
    $StartInfo.UseShellExecute = $false
    $StartInfo.RedirectStandardInput = $true
    $consoleEncoding = $null
    if ($StartInfo.PSObject.Properties.Name -contains 'StandardInputEncoding') {
        $StartInfo.StandardInputEncoding = $Utf8
    } elseif ([Console]::InputEncoding.GetPreamble().Length) {
        $consoleEncoding = [Console]::InputEncoding
        [Console]::InputEncoding = $Utf8
    }
    try { return [System.Diagnostics.Process]::Start($StartInfo) }
    finally { if ($consoleEncoding) { [Console]::InputEncoding = $consoleEncoding } }
}

# Writes the password, if any, as one UTF-8 line to a process's standard input, then closes it.
function Send-ProcessPassword([System.Diagnostics.Process]$Process, [securestring]$Password) {
    try {
        if ($Password) {
            # Write the bytes ourselves: 5.1's ProcessStartInfo has no StandardInputEncoding.
            $bytes = $Utf8.GetBytes((ConvertFrom-BackupPassword $Password) + "`n")
            $Process.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length)
            $Process.StandardInput.BaseStream.Flush()
        }
        $Process.StandardInput.Close()
    } catch [System.IO.IOException] {
        # The program exited before reading its input (an unencrypted archive needs none).
    }
}

# Runs 7-Zip with the password, if any, on standard input: never on its command line, where other
# programs could read it. 7-Zip reads it as UTF-8 because of -sccUTF-8. With no password, standard
# input is closed at once, so a prompt for one ends the run instead of waiting.
function Invoke-SevenZip([string]$SevenZip, [string[]]$Arguments, [securestring]$Password, [string]$WorkingDirectory) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $SevenZip
    $psi.Arguments = Join-ProcessArguments $Arguments
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = $Utf8
    $psi.StandardErrorEncoding = $Utf8
    if ($WorkingDirectory) { $psi.WorkingDirectory = $WorkingDirectory }
    # Nothing but the password may reach 7-Zip's input.
    $p = Start-InputProcess $psi
    try {
        $stdout = $p.StandardOutput.ReadToEndAsync()
        $stderr = $p.StandardError.ReadToEndAsync()
        Send-ProcessPassword $p $Password
        $p.WaitForExit()
        return [pscustomobject]@{ ExitCode = $p.ExitCode; Output = $stdout.Result + $stderr.Result; Stdout = $stdout.Result }
    } finally {
        # Stopped part-way (Ctrl+C, an error): don't leave 7-Zip writing on its own.
        if (-not $p.HasExited) { try { $p.Kill() } catch { } }
    }
}

# Extras items that hold passwords and keys (Backup-Extras.ps1 and catalog\app-data.json name
# them): gitignored .env files and the like, ~\.ssh, and the Wi-Fi networks' keys. Only an
# encrypted Backup that includes passwords and keys carries them, with its secrets\ part
# (Get-SecretsDir in lib\Common.ps1).
$SecretExtras = @('dev-local-files', 'app-ssh', 'wifi')
# Of those, the optional app-data items (catalog\app-data.json) such a Backup adds of itself:
# Backup-Extras.ps1 run on its own, onto a drive with nothing encrypted, archives them only when
# asked (appData.include, -Include)...
$SecretAppData = @('app-ssh')
# ...and every item it adds of itself that way, the Wi-Fi networks too, which New-Backup.ps1 and
# Measure-Backup.ps1 pass to Backup-Extras.ps1 as -Include.
$SecretOptional = @($SecretAppData) + @('wifi')

# Let the destination decide whether two spellings are the same. Check every piece number
# present, since even a .002 left without its .001 would stop 7-Zip.
function Test-BackupNameTaken([string]$Folder, [string]$Name) {
    $archive = Join-Path $Folder ($Name + $BackupSuffix)
    if ([IO.File]::Exists($archive)) { return $true }
    foreach ($file in Get-ChildItem -LiteralPath $Folder -File -Force -ErrorAction SilentlyContinue) {
        if ($file.Name -match '\.hopover\.7z\.\d{3}$' -and [IO.File]::Exists($archive + $file.Extension)) { return $true }
    }
    return $false
}

# Cleanup deletes these files. Match only the exact spelling and a single piece number.
function Get-BackupFiles([string]$Folder, [string]$Name) {
    $archive = $Name + $BackupSuffix
    return @(Get-ChildItem -LiteralPath $Folder -File -ErrorAction SilentlyContinue | Where-Object {
        $_.Name.Equals($archive) -or ($_.Extension -match '^\.\d{3}$' -and $_.BaseName.Equals($archive))
    } | Sort-Object Name)
}

# Keeps a Backup free of passwords and keys: deletes the staging tree's secrets\ part and the
# secret extras items' archives, and drops those items from its manifest. Returns the names left
# out: the items', and "secrets" for the part.
function Remove-BackupSecrets([string]$Source) {
    $out = @()
    $file = Join-Path $Source 'extras\manifest.json'
    $m = Read-JsonFile $file
    if ($null -ne $m) {
        $items = @(@($m.Items) | Where-Object { $SecretExtras -contains $_.Name })
        foreach ($i in $items) { if ($i.File) { Remove-Item -LiteralPath (Join-Path $Source "extras\$($i.File)") -Force -ErrorAction SilentlyContinue } }
        if ($items.Count) {
            $m.Items = @(@($m.Items) | Where-Object { $SecretExtras -notcontains $_.Name })
            [IO.File]::WriteAllText($file, (ConvertTo-Json -InputObject $m -Depth 8), $Utf8)
            $out += @($items | ForEach-Object Name)
        }
    }
    $part = Join-Path $Source 'secrets'
    if (Test-Path -LiteralPath $part) {
        $held = @(Get-ChildItem -LiteralPath $part -Recurse -File -Force -ErrorAction SilentlyContinue).Count
        Remove-Item -LiteralPath $part -Recurse -Force
        # A Backup that can't be made without them is better than one that leaks them.
        if (Test-Path -LiteralPath $part) { throw "Couldn't remove $part, which holds passwords and keys. Nothing was backed up." }
        if ($held) { $out += 'secrets' }
    }
    return $out
}

# True when the staging tree holds any passwords and keys: a secret extras item or a secrets\ part.
function Test-BackupSecrets([string]$Source) {
    $m = Read-JsonFile (Join-Path $Source 'extras\manifest.json')
    if (@(@($m.Items) | Where-Object { $SecretExtras -contains $_.Name -and $_.File }).Count) { return $true }
    return [bool](Get-ChildItem -LiteralPath (Join-Path $Source 'secrets') -Recurse -File -Force -ErrorAction SilentlyContinue | Select-Object -First 1)
}

# The version of Hopover running, in the form a tag has (v0.2.6). The release zip is `git archive`
# of the tag, which fills lib\version.txt's $Format:...$ placeholder with the tag (export-subst in
# .gitattributes). A clone keeps the placeholder, so git describe answers (v0.2.6-3-g1a2b3c4 past
# the tag). With neither, the VERSION file's release line is the best there is.
function Get-HopoverVersion([string]$Root = $ToolRoot) {
    $stamped = Join-Path $Root 'lib\version.txt'
    if (Test-Path -LiteralPath $stamped) {
        $v = [string](Get-Content -LiteralPath $stamped -Raw)
        $v = $v.Trim()
        if ($v -and -not $v.StartsWith('$Format:')) { return $v }
    }
    if (Test-Path -LiteralPath (Join-Path $Root '.git')) {
        # In Windows PowerShell 5.1 a native command's stderr is an error under ErrorAction Stop,
        # even when redirected: a git that complains must not stop a Backup.
        try { $v = git -C $Root describe --tags --always 2>$null } catch { $v = $null }
        if ($LASTEXITCODE -eq 0 -and $v) { return [string]$v }
    }
    $file = Join-Path $Root 'VERSION'
    if (Test-Path -LiteralPath $file) { return (Get-Content -LiteralPath $file -Raw).Trim() }
    return 'unknown'
}

# A Windows app's catalog key, the same on every OS (GLOSSARY.md), the way restore_linux.py's
# Catalog.lookup finds it: a package key, then an alias, then a pattern; a Windows-only app has
# none. $Id is a winget id or choco:<id>. Returns @{ Key; WindowsOnly }.
function Resolve-CatalogKey([string]$Id, $Catalog, [int]$Hops = 0) {
    $lower = $Id.ToLower()
    foreach ($k in $Catalog.packages.PSObject.Properties.Name) { if ($k.ToLower() -eq $lower) { return @{ Key = $k; WindowsOnly = $false } } }
    # An alias names another id; a chain of more than a few is a loop in the catalog, not an app.
    if ($Hops -lt 5) {
        foreach ($a in $Catalog.aliases.PSObject.Properties) {
            if ($a.Name.ToLower() -eq $lower) { $found = Resolve-CatalogKey $a.Value $Catalog ($Hops + 1); if ($found.Key) { return $found } }
        }
    }
    foreach ($p in @($Catalog.patterns)) {
        $rx = '^' + [regex]::Escape($p.match.ToLower()).Replace('\*', '(.*?)') + '$'
        if ($lower -match $rx -and $Catalog.packages.PSObject.Properties.Name -contains $p.use) { return @{ Key = $p.use; WindowsOnly = $false } }
    }
    foreach ($w in @($Catalog.windowsOnly)) { if ($lower -like $w.ToLower()) { return @{ Key = $null; WindowsOnly = $true } } }
    return @{ Key = $null; WindowsOnly = $false }
}

# The apps in a staging data folder (its winget export and Chocolatey list), each with its
# catalog key when the catalog knows it.
function Get-BackupApps([string]$DataDir) {
    $catalog = Read-JsonFile (Join-Path $ToolRoot 'catalog\linux-packages.json')
    $ids = @()
    $w = Read-JsonFile (Join-Path $DataDir 'winget-packages.json')
    foreach ($src in @($w.Sources)) { foreach ($p in @($src.Packages)) { if ($p.PackageIdentifier) { $ids += , @('winget', $p.PackageIdentifier) } } }
    $pk = Read-JsonFile (Join-Path $DataDir 'settings\dev\packages.json')
    foreach ($c in @($pk.Choco)) { if ($c) { $ids += , @('choco', $c) } }
    foreach ($pair in $ids) {
        $found = Resolve-CatalogKey $(if ($pair[0] -eq 'choco') { "choco:$($pair[1])" } else { $pair[1] }) $catalog
        $app = [ordered]@{}
        if ($found.Key) { $app['catalogKey'] = $found.Key }
        $app[$pair[0]] = $pair[1]
        if ($found.WindowsOnly) { $app['windowsOnly'] = $true }
        $app
    }
}

# The groups (GLOSSARY.md) a staging tree holds, as far as its contents show them.
function Get-BackupGroups([string]$Source, $Apps) {
    $data = Join-Path $Source 'data'
    $groups = @()
    if (@($Apps).Count) { $groups += 'apps' }
    # Your files: a folder the Back up archived (a synced one left out has no archive).
    $extras = @((Read-JsonFile (Join-Path $Source 'extras\manifest.json')).Items)
    if (@($extras | Where-Object { $_.Name -like 'files-*' -and $_.Status -in 'ok', 'PARTIAL' }).Count) { $groups += 'your-files' }
    if (@('windows', 'vscode', 'terminal') | Where-Object { Test-Path -LiteralPath (Join-Path $data "settings\$_") }) { $groups += 'settings' }
    $dev = @('dev\repos.json', 'claude', 'codex') | Where-Object { Test-Path -LiteralPath (Join-Path $data "settings\$_") }
    $devExtras = @($extras | Where-Object { $_.Name -like 'dev-*' -or $_.Name -eq 'docker-volumes' })
    if (@($dev).Count -or $devExtras.Count) { $groups += 'developer-tools' }
    return $groups
}

# hopover.json, at the root of every Backup: what it is and what it holds.
function Write-BackupManifest([string]$Source, [bool]$Encrypted, [bool]$PasswordsAndKeys, [string[]]$Captured) {
    $apps = @(Get-BackupApps (Join-Path $Source 'data'))
    $m = [ordered]@{
        formatVersion            = $BackupFormatVersion
        hopoverVersion           = Get-HopoverVersion
        created                  = (Get-Date).ToUniversalTime().ToString('o')
        sourceOs                 = 'windows'
        computerName             = $env:COMPUTERNAME
        encrypted                = $Encrypted
        includesPasswordsAndKeys = $PasswordsAndKeys
        captured                 = @($Captured)
        groups                   = @(Get-BackupGroups $Source $apps)
        apps                     = $apps
    }
    [IO.File]::WriteAllText((Join-Path $Source 'hopover.json'), (ConvertTo-Json -InputObject $m -Depth 6), $Utf8)
}

# Makes <Destination>\<Name>.hopover.7z from everything in the staging folder $Source. With a
# password the archive is AES-256 and its file names are encrypted too (-mhe=on); -NoEncryption
# makes an unprotected one. An unprotected Backup never holds passwords and keys, and
# -NoPasswordsAndKeys leaves them out of an encrypted one too: the staging tree's secrets\ part and
# its secret extras items (LeftOut names what was left out).
# -SplitBytes > 0 writes pieces of that size (.001, .002, ...). Refuses to touch a Backup of that
# name that already exists, and removes its own pieces when it fails.
function New-Backup {
    [CmdletBinding(PositionalBinding = $false)]
    param(
        [Parameter(Mandatory)][string]$Source,
        [Parameter(Mandatory)][string]$Destination,
        [Parameter(Mandatory)][string]$Name,
        [securestring]$Password,
        [switch]$NoEncryption,
        [switch]$NoPasswordsAndKeys,
        [long]$SplitBytes = 0,
        # What the staging tree holds, recorded in hopover.json (catalog, settings, extras, drivers).
        [string[]]$Captured = @(),
        [string]$SevenZip
    )
    $plain = ConvertFrom-BackupPassword $Password
    if (-not $NoEncryption -and -not $plain) { throw 'A Backup needs a password, or -NoEncryption to make an unprotected one.' }
    if ($plain -match "[`r`n]") { throw 'A password cannot contain a line break.' }
    if (-not $SevenZip) { $SevenZip = Get-SevenZip }
    $archive = Join-Path $Destination ($Name + $BackupSuffix)
    if (Test-BackupNameTaken $Destination $Name) { throw "There is already a Backup called ""$Name"" in $Destination. Choose another name." }

    $leftOut = if ($NoEncryption -or $NoPasswordsAndKeys) { @(Remove-BackupSecrets $Source) } else { @() }
    Write-BackupManifest -Source $Source -Encrypted (-not $NoEncryption) -PasswordsAndKeys ((-not $NoEncryption) -and (Test-BackupSecrets $Source)) -Captured $Captured
    $arguments = @('a', '-t7z', '-sccUTF-8', '-bd', '-y')
    if (-not $NoEncryption) { $arguments += @('-p', '-mhe=on') }
    if ($SplitBytes -gt 0) { $arguments += "-v$($SplitBytes)b" }
    $arguments += @($archive, '*')
    $done = $false
    try {
        $r = Invoke-SevenZip -SevenZip $SevenZip -Arguments $arguments -Password $(if ($NoEncryption) { $null } else { $Password }) -WorkingDirectory $Source
        if ($r.ExitCode -ne 0) {
            # Exit 1 is 7-Zip's "some files couldn't be read": a Backup missing files isn't one to trust.
            throw "7-Zip couldn't make the Backup (exit $($r.ExitCode)): $(Get-SevenZipWords $r)"
        }
        $done = $true
    } finally {
        if (-not $done) { Get-BackupFiles $Destination $Name | Remove-Item -Force -ErrorAction SilentlyContinue }
    }
    $first = if ($SplitBytes -gt 0) { "$archive.001" } else { $archive }
    return [pscustomobject]@{ Path = $first; Files = @(Get-BackupFiles $Destination $Name | ForEach-Object FullName); Encrypted = -not $NoEncryption; LeftOut = $leftOut }
}

# The free space and the file system of a drive (its root, as C:\), or $null and '' when they
# can't be read: a network share, or a drive that isn't ready.
function Get-FreeBytes([string]$Root) {
    try { return [long]([IO.DriveInfo]::new($Root)).AvailableFreeSpace } catch { return $null }
}
function Get-FileSystem([string]$Root) {
    try { return [string]([IO.DriveInfo]::new($Root)).DriveFormat } catch { return '' }
}

# Whether a Back up of about $Bytes fits, checked before anything is staged. Each place (the
# staging folder, the save folder) needs $Bytes and a tenth more, at least 1 GB more, and places
# on one drive need their sum: the unencrypted staging copy and the Backup are there at once.
# Returns each drive short of room as { Drive; Needed; Free }, in bytes; a place whose free space
# can't be read isn't checked.
function Test-BackupRoom([long]$Bytes, [string[]]$Places, [scriptblock]$FreeBytes = { param($Root) Get-FreeBytes $Root }) {
    $each = $Bytes + [math]::Max([long][math]::Ceiling($Bytes * 0.1), [long]1GB)
    $needs = [ordered]@{}
    foreach ($p in $Places) {
        $root = [IO.Path]::GetPathRoot([IO.Path]::GetFullPath($p)).ToUpper()
        if ($needs.Contains($root)) { $needs[$root] += $each } else { $needs[$root] = $each }
    }
    foreach ($root in @($needs.Keys)) {
        $free = & $FreeBytes $root
        if ($null -ne $free -and [long]$free -lt $needs[$root]) { [pscustomobject]@{ Drive = $root; Needed = [long]$needs[$root]; Free = [long]$free } }
    }
}

# The size of each piece of a Backup saved on drives of these file systems (the save folder's, and
# the second copy's): -SplitMB when given, else 4000 MB when any is FAT32 (no file there can pass
# 4 GB), else 0, for one whole file.
function Get-AutoSplitBytes([string[]]$FileSystem, [int]$SplitMB = 0) {
    if ($SplitMB -gt 0) { return [long]$SplitMB * 1MB }
    if (@($FileSystem) -contains 'FAT32') { return [long]4000MB }
    return [long]0
}

# Copies a Backup's files (every piece of a split one) into a second folder, made if missing, and
# tests the copy there with its password (none for an unencrypted Backup). Returns { Ok; Path (the
# copy's first file); Files } or, when the copy or its test fails, { Ok = $false; Path; Reason },
# with whatever it copied removed again, and the folder too when it made it. -Damage, for tests, cuts the copy's last byte before the
# test, as a failing drive might.
function Copy-BackupTo {
    [CmdletBinding(PositionalBinding = $false)]
    param(
        [Parameter(Mandatory)][string[]]$Files,
        [Parameter(Mandatory)][string]$Destination,
        [securestring]$Password,
        [string]$SevenZip,
        [switch]$Damage,
        [scriptblock]$OnCreated
    )
    $first = Join-Path $Destination (Split-Path -Leaf $Files[0])
    $copied = New-Object System.Collections.Generic.List[string]
    $madeFolder = $false
    try {
        if (-not (Test-Path -LiteralPath $Destination -PathType Container)) {
            New-Item -ItemType Directory -Path $Destination | Out-Null
            $madeFolder = $true
            if ($OnCreated) { & $OnCreated '' $madeFolder }
        }
        foreach ($f in $Files) {
            $leaf = Split-Path -Leaf $f
            $to = Join-Path $Destination $leaf
            # A file can appear after the name check. Claim only a file we created, and
            # record it before writing its contents in case the process is stopped.
            $source = [IO.File]::OpenRead($f)
            try {
                $target = [IO.File]::Open($to, 'CreateNew', 'Write')
                try {
                    $copied.Add($to)
                    if ($OnCreated) { & $OnCreated $leaf $madeFolder }
                    $source.CopyTo($target)
                } finally { $target.Dispose() }
            } finally { $source.Dispose() }
            [IO.File]::SetLastWriteTimeUtc($to, [IO.File]::GetLastWriteTimeUtc($f))
        }
        if ($Damage) {
            $last = $copied[$copied.Count - 1]
            $stream = [IO.File]::Open($last, 'Open', 'ReadWrite')
            try { $stream.SetLength([Math]::Max(0, $stream.Length - 1)) } finally { $stream.Dispose() }
        }
        $test = Test-Backup -Path $first -Password $Password -SevenZip $SevenZip
        if ($test.Result -ne 'ok') { throw "the copy didn't pass its test ($($test.Result)): $($test.Message)" }
        return [pscustomobject]@{ Ok = $true; Path = $first; Files = @($copied) }
    } catch {
        $reason = $_.Exception.Message
        foreach ($c in $copied) { Remove-Item -LiteralPath $c -Force -ErrorAction SilentlyContinue }
        if ($madeFolder -and -not @(Get-ChildItem -LiteralPath $Destination -Force -ErrorAction SilentlyContinue).Count) {
            Remove-Item -LiteralPath $Destination -Force -ErrorAction SilentlyContinue
        }
        return [pscustomobject]@{ Ok = $false; Path = $first; Reason = $reason }
    }
}

# The size of the driver packages Save-Drivers.ps1 saves (every one not Windows' own, oem*.inf),
# read from the driver store without administrator rights; 0 when it can't be read.
function Get-DriverStoreBytes {
    $total = [long]0
    try {
        $repo = Join-Path $env:SystemRoot 'System32\DriverStore\FileRepository'
        foreach ($k in @(Get-ChildItem -LiteralPath 'HKLM:\SYSTEM\DriverDatabase\DriverInfFiles' -ErrorAction Stop | Where-Object { $_.PSChildName -like 'oem*.inf' })) {
            # The package of that name in use (Active), else the last one installed.
            $id = [string]$k.GetValue('Active')
            if (-not $id) { $id = [string](@($k.GetValue('')) | Select-Object -Last 1) }
            if (-not $id) { continue }
            $dir = Join-Path $repo $id
            if (-not (Test-Path -LiteralPath $dir)) { continue }
            $sum = (Get-ChildItem -LiteralPath $dir -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
            if ($sum) { $total += [long]$sum }
        }
    } catch { Write-Verbose "Couldn't size the drivers: $($_.Exception.Message)" }
    return $total
}

# The file Hopover writes in each Hopover folder it leaves beside a Backup: only a folder holding
# it is one Hopover replaces.
$ToolCopyMarker = '.hopover-copy'

# The tool, left in a Hopover folder beside a Backup so a new PC can open it with no network: what
# the release zip holds, with the pinned 7-Zip as lib\7zr.exe and the version written into
# lib\version.txt. From a clone that is what git archive gives, under the rules .gitattributes sets
# for the zip; a clone git can't read gets no folder (an error), never a copy of its whole tree.
# From a release copy it is every file, less its data folder (and -DataDir, when it is inside),
# its save folders, its Backups and the Hopover folders it holds. A Hopover folder already there is replaced only
# when Hopover wrote it ($ToolCopyMarker) and it holds no data folder; any other is left alone.
# The new folder is built beside the old one and swapped in once whole. Returns
# { Written; Path; Reason }.
function Copy-ToolFolder([string]$Destination, [string]$ToolRoot, [string]$SevenZip, [string]$DataDir, [string[]]$SaveFolders) {
    $tool = Join-Path $Destination 'Hopover'
    $from = (Resolve-Path -LiteralPath $ToolRoot).ProviderPath.TrimEnd('\')
    # Never replace the running tool, even when reached through a short 8.3 name.
    if ([IO.Path]::GetFullPath($from).TrimEnd('\') -eq [IO.Path]::GetFullPath($tool).TrimEnd('\')) {
        return [pscustomobject]@{ Written = $true; Path = $tool; Reason = 'running-from-it' }
    }
    if (Test-Path -LiteralPath $tool) {
        $ours = (Test-Path -LiteralPath (Join-Path $tool $ToolCopyMarker) -PathType Leaf) -and -not (Test-Path -LiteralPath (Join-Path $tool 'data'))
        if (-not $ours) { return [pscustomobject]@{ Written = $false; Path = $tool; Reason = 'not-hopover' } }
    }
    $new = Join-Path $Destination "Hopover.partial-$PID"
    $zip = Join-Path $env:TEMP "hopover-tool-$PID.zip"
    try {
        if (Test-Path -LiteralPath $new) { Remove-Item -LiteralPath $new -Recurse -Force }
        New-Item -ItemType Directory -Path $new | Out-Null
        if (Test-Path -LiteralPath (Join-Path $from '.git')) {
            # In Windows PowerShell 5.1 a native command's stderr is an error under ErrorAction Stop,
            # even redirected: git's exit says whether it worked, not a warning it prints.
            $ErrorActionPreference = 'Continue'
            $global:LASTEXITCODE = 0
            try { git -C $from archive --format=zip -o $zip HEAD 2>$null } catch { $global:LASTEXITCODE = 1 }
            $ErrorActionPreference = 'Stop'
            if ($LASTEXITCODE -or -not (Test-Path -LiteralPath $zip -PathType Leaf)) { throw "git couldn't give the tool's files in $from" }
            Add-Type -AssemblyName System.IO.Compression.FileSystem
            [IO.Compression.ZipFile]::ExtractToDirectory($zip, $new)
        } else {
            # Compare long paths and prune before descending, including the temporary copy
            # inside a save folder. Saving in the tool root itself still copies its files.
            $from = [IO.Path]::GetFullPath($from)
            $skip = foreach ($folder in (@($Destination, $DataDir) + $SaveFolders)) {
                if ($folder -and (Test-Path -LiteralPath $folder)) {
                    [IO.Path]::GetFullPath((Resolve-Path -LiteralPath $folder).ProviderPath).TrimEnd('\')
                }
            }
            $pending = New-Object 'System.Collections.Generic.Stack[string]'
            $pending.Push($from)
            while ($pending.Count) {
                $here = $pending.Pop()
                foreach ($f in Get-ChildItem -LiteralPath $here -Force) {
                    if ($here -eq $from -and ($f.Name -in 'data', '.git', 'START HERE.txt', 'Hopover' -or $f.Name -like 'Hopover.partial-*')) { continue }
                    if ($f.PSIsContainer) {
                        if ($f.FullName -notin $skip -and -not ($f.Attributes -band [IO.FileAttributes]::ReparsePoint)) { $pending.Push($f.FullName) }
                        continue
                    }
                    if ($f.Name -match '\.hopover\.7z(\.\d{3})?$') { continue }
                    $dst = Join-Path $new $f.FullName.Substring($from.Length + 1)
                    $dir = Split-Path -Parent $dst
                    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
                    Copy-Item -LiteralPath $f.FullName -Destination $dst -Force
                }
            }
        }
        New-Item -ItemType Directory -Path (Join-Path $new 'lib') -Force | Out-Null
        Copy-Item -LiteralPath $SevenZip -Destination (Join-Path $new 'lib\7zr.exe') -Force
        [IO.File]::WriteAllText((Join-Path $new 'lib\version.txt'), (Get-HopoverVersion $from), $Utf8)
        [IO.File]::WriteAllText((Join-Path $new $ToolCopyMarker), "Hopover saved this copy of itself beside a Backup. It replaces this folder when it saves another Backup here.`r`n", $Utf8)
        if (Test-Path -LiteralPath $tool) { Remove-Item -LiteralPath $tool -Recurse -Force }
        Rename-Item -LiteralPath $new -NewName 'Hopover'
    } catch {
        Remove-Item -LiteralPath $new -Recurse -Force -ErrorAction SilentlyContinue
        throw
    } finally {
        Remove-Item -LiteralPath $zip -Force -ErrorAction SilentlyContinue
    }
    return [pscustomobject]@{ Written = $true; Path = $tool; Reason = '' }
}

# START HERE.txt beside the Backups in a folder: each one there, with when it was made, and how to
# put one back on Windows and on Linux, from the Hopover folder beside them, or from the download
# when neither this run nor an earlier one left a copy. Each Back up writes it again.
function Write-StartHere([string]$Destination, [bool]$ToolThere) {
    $backups = @(Get-ChildItem -LiteralPath $Destination -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '\.hopover\.7z(\.001)?$' } | Sort-Object LastWriteTime)
    $lines = @('Hopover Backups', '===============', '', 'This folder holds these Backups of a PC, made by Hopover:', '')
    foreach ($b in $backups) {
        $pieces = if ($b.Name.EndsWith('.001')) { ' (the first of its pieces: keep them all together)' } else { '' }
        $lines += "  $($b.Name)   made $($b.LastWriteTime.ToString('yyyy-MM-dd HH:mm'))$pieces"
    }
    $lines += ''
    $folder = Join-Path $Destination 'Hopover'
    if ($ToolThere -or (Test-Path -LiteralPath (Join-Path $folder $ToolCopyMarker) -PathType Leaf)) {
        $lines += @(
            'To put one back on a fresh Windows PC:',
            '  1. Open the Hopover folder beside this file.',
            '  2. Double-click Hopover.cmd. Your browser opens Hopover''s page.',
            '  3. Choose Restore. It lists the Backups in this folder; if one isn''t listed,',
            '     use Choose file... and pick it here.')
        if (-not (Test-Path -LiteralPath (Join-Path $folder 'lib\7zr.exe') -PathType Leaf)) {
            $lines += '  Hopover downloads 7-Zip there the first time, so that PC needs the network.'
        }
        $lines += @(
            '',
            'To put one back on Linux, open a terminal in this folder and run:',
            '  bash Hopover/hopover.sh',
            'then choose Restore in the page it opens.',
            '',
            'If Restore says the Backup needs a newer Hopover, download the latest from',
            '  https://github.com/jwh3times/hopover/releases/latest')
    } else {
        $lines += @(
            'Download Hopover from',
            '  https://github.com/jwh3times/hopover/releases/latest',
            'and unzip it. On Windows, double-click Hopover.cmd in it; on Linux, run bash hopover.sh',
            'in it. Then choose Restore, and Choose file... to pick a Backup from this folder.')
    }
    $lines += @('', 'A Backup made with a password is locked with it. Without that password nobody can open',
        'it, and a forgotten password can''t be recovered.')
    [IO.File]::WriteAllText((Join-Path $Destination 'START HERE.txt'), (($lines -join "`r`n") + "`r`n"), $Utf8)
}

# Every Backup under the given folders, at most -Depth folders down: files named *.hopover.7z, or
# a split Backup's first piece (*.hopover.7z.001), whose Size is all its pieces together. Nothing
# inside a Backup can be read without its password, so Backups are recognized by name.
function Find-Backup {
    [CmdletBinding(PositionalBinding = $false)]
    param(
        [Parameter(Mandatory)][string[]]$Root,
        [int]$Depth = 2
    )
    foreach ($r in $Root) {
        if (-not (Test-Path -LiteralPath $r -PathType Container)) { continue }
        foreach ($f in @(Get-ChildItem -LiteralPath $r -Recurse -Depth $Depth -File -Filter ('*' + $BackupSuffix + '*') -ErrorAction SilentlyContinue)) {
            $split = $f.Name.EndsWith($BackupSuffix + '.001', [StringComparison]::OrdinalIgnoreCase)
            if (-not $split -and -not $f.Name.EndsWith($BackupSuffix, [StringComparison]::OrdinalIgnoreCase)) { continue }
            $name = $f.Name.Substring(0, $f.Name.Length - $BackupSuffix.Length - $(if ($split) { 4 } else { 0 }))
            $size = $f.Length
            if ($split) { $size = ((Get-BackupFiles $f.DirectoryName $name) | Measure-Object Length -Sum).Sum }
            [pscustomobject]@{ Name = $name; Path = $f.FullName; Size = [long]$size; Split = $split; Modified = $f.LastWriteTime }
        }
    }
}

# Where Restore looks for Backups without the user browsing, each with how deep: the root (0) and
# the Hopover folder (1) of every fixed and removable drive, the Desktop, Documents and Downloads
# folders and the OneDrive folder (2), the Hopover Backups folder Back up suggests in My Drive on
# a Google Drive drive and in each Dropbox account (1), and the folder Hopover was started from (1)
# with the one above it (0), where a Backup sits beside the copy of Hopover written next to it.
# Network drives are left out: a disconnected one can hold the search up for a long time; Choose
# file reaches them. -Drives stands in for [IO.DriveInfo]::GetDrives() in tests.
function Get-BackupSearchPlaces([string]$StartedFrom, [object[]]$Drives = [IO.DriveInfo]::GetDrives()) {
    $places = New-Object System.Collections.Generic.List[object]
    $add = { param($Path, $Depth) if ($Path) { $places.Add([pscustomobject]@{ Path = [string]$Path; Depth = $Depth }) } }
    foreach ($d in @($Drives | Where-Object { [string]$_.DriveType -in 'Fixed', 'Removable' -and $_.IsReady })) {
        $root = [string]$d.RootDirectory.FullName
        & $add $root 0
        # Path text, not Join-Path: Windows PowerShell 5.1's refuses a drive that isn't there.
        & $add ($root.TrimEnd('\') + '\Hopover') 1
        if ([string]$d.VolumeLabel -eq $GoogleDriveLabel) { & $add (Get-SyncedBackupFolder 'google-drive' $root) 1 }
    }
    foreach ($p in @(Get-ProtonDriveFolders)) { & $add (Get-SyncedBackupFolder 'proton-drive' $p) 1 }
    foreach ($p in @(Get-DropboxFolders)) { & $add (Get-SyncedBackupFolder 'dropbox' $p) 1 }
    # DoNotVerify: PowerShell 7's .NET returns nothing for these folders when they don't exist,
    # where 5.1's returns their path; Find-Backup skips a missing folder either way.
    & $add ([Environment]::GetFolderPath('Desktop', 'DoNotVerify')) 2
    & $add ([Environment]::GetFolderPath('MyDocuments', 'DoNotVerify')) 2
    $downloads = $null
    try { $downloads = (Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Shell Folders' -ErrorAction Stop).'{374DE290-123F-4565-9164-39C4925E467B}' } catch { }
    if (-not $downloads -and $env:USERPROFILE) { $downloads = Join-Path $env:USERPROFILE 'Downloads' }
    & $add $downloads 2
    foreach ($o in @($env:OneDrive, $env:OneDriveConsumer, $env:OneDriveCommercial | Where-Object { $_ } | Select-Object -Unique)) { & $add $o 2 }
    if ($StartedFrom) {
        & $add $StartedFrom 1
        & $add (Split-Path -Parent $StartedFrom) 0
    }
    return $places.ToArray()
}

# Every Backup in those places (Get-BackupSearchPlaces' shape), each once, newest first.
function Find-BackupInPlaces($Places) {
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' -ArgumentList ([StringComparer]::OrdinalIgnoreCase)
    $found = foreach ($p in @($Places)) {
        foreach ($b in @(Find-Backup -Root $p.Path -Depth $p.Depth)) { if ($seen.Add($b.Path)) { $b } }
    }
    @($found | Sort-Object Modified -Descending)
}

# Opens a Backup and checks every file in it. Result: ok, wrong-password, password-needed,
# missing, or damaged (with 7-Zip's words in Message).
function Test-Backup {
    [CmdletBinding(PositionalBinding = $false)]
    param(
        [Parameter(Mandatory)][string]$Path,
        [securestring]$Password,
        [string]$SevenZip
    )
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return [pscustomobject]@{ Result = 'missing'; Message = "No file at $Path" } }
    if (-not $SevenZip) { $SevenZip = Get-SevenZip }
    $r = Invoke-SevenZip -SevenZip $SevenZip -Arguments @('t', '-sccUTF-8', '-bd', $Path) -Password $Password
    return [pscustomobject]@{ Result = (Get-SevenZipResult $r $Password); Message = (Get-SevenZipWords $r -Last 3) }
}

# What a 7-Zip run on a Backup came to: ok, wrong-password, password-needed or damaged.
function Get-SevenZipResult($Run, [securestring]$Password) {
    if ($Run.ExitCode -eq 0) { return 'ok' }
    if ($Run.Output -match 'Wrong password') { if ($Password) { return 'wrong-password' } else { return 'password-needed' } }
    if ($Run.Output -match 'Break signaled|Enter password') { return 'password-needed' }
    return 'damaged'
}

# 7-Zip's own words about a run, for a message: its error lines, or with -Last its final lines.
function Get-SevenZipWords($Run, [int]$Last = 0) {
    $lines = @($Run.Output.Trim() -split "`r?`n" | Where-Object { $_.Trim() })
    $pick = if ($Last) { $lines | Select-Object -Last $Last } else { $lines | Where-Object { $_ -match 'error' } | Select-Object -First 3 }
    return (@($pick) -join ' ')
}

# The Backup's name: its file name without .hopover.7z (or .hopover.7z.001); a renamed file keeps
# its own name, less the extension. Made safe as a folder name; "Backup" when nothing usable is left.
function Get-BackupName([string]$Path) {
    $leaf = Split-Path -Leaf $Path
    $name = $null
    foreach ($end in ($BackupSuffix + '.001'), $BackupSuffix) {
        if ($leaf.EndsWith($end, [StringComparison]::OrdinalIgnoreCase)) { $name = $leaf.Substring(0, $leaf.Length - $end.Length); break }
    }
    # Parenthesised: inside a method's brackets, -replace's comma would split it into two arguments.
    if ($null -eq $name) { $name = [IO.Path]::GetFileNameWithoutExtension(($leaf -replace '\.\d{3}$', '')) }
    foreach ($c in [IO.Path]::GetInvalidFileNameChars()) { $name = $name.Replace([string]$c, '_') }
    $name = $name.Trim().Trim('.').Trim()
    if (-not $name) { return 'Backup' }
    return $name
}

# Reads a Backup's hopover.json without unpacking anything (7-Zip streams it to standard output).
# Result: ok (with Manifest and Raw, its exact text), wrong-password, password-needed, missing,
# damaged, or newer when a newer Hopover made it; Message says it in plain words.
function Read-BackupManifest {
    [CmdletBinding(PositionalBinding = $false)]
    param(
        [Parameter(Mandatory)][string]$Path,
        [securestring]$Password,
        [string]$SevenZip
    )
    $name = Get-BackupName $Path
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return [pscustomobject]@{ Result = 'missing'; Manifest = $null; Raw = $null; Message = "There is no Backup at $Path." } }
    if (-not $SevenZip) { $SevenZip = Get-SevenZip }
    $r = Invoke-SevenZip -SevenZip $SevenZip -Arguments @('e', '-so', '-sccUTF-8', '-bd', $Path, 'hopover.json') -Password $Password
    $result = Get-SevenZipResult $r $Password
    $manifest = $null
    if ($result -eq 'ok') {
        try { $manifest = $r.Stdout | ConvertFrom-Json } catch { $manifest = $null }
        $version = 0
        if ($null -eq $manifest -or -not [int]::TryParse([string]$manifest.formatVersion, [ref]$version)) { $result = 'damaged' }
        elseif ($version -gt $BackupFormatVersion) { $result = 'newer' }
    }
    $message = switch ($result) {
        'ok'              { "$name opens." }
        'wrong-password'  { "That password doesn't open the Backup ""$name""." }
        'password-needed' { "The Backup ""$name"" is encrypted: it needs its password." }
        'newer'           { 'This Backup was made by a newer Hopover; download the latest.' }
        default           { "$Path isn't a Backup Hopover can open: $(Get-SevenZipWords $r -Last 2)" }
    }
    return [pscustomobject]@{ Result = $result; Manifest = $manifest; Raw = $r.Stdout; Message = $message }
}

# Which Backup a hopover.json belongs to: the SHA-256 of its exact text. Parsing would lose detail
# (PowerShell 7 turns `created` into a date and drops its fractions of a second).
function Get-BackupIdentity([string]$ManifestText) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($Utf8.GetBytes($ManifestText))) -replace '-', '') } finally { $sha.Dispose() }
}

# Where a Backup is (or would be) unpacked: <RestoreRoot>\<its name>, the restore root being
# %LOCALAPPDATA%\Hopover\restore by default.
function Get-RestoreRoot { Join-Path (Split-Path -Parent (Get-OptionsPath)) 'restore' }
function Get-UnpackFolder([string]$Path, [string]$RestoreRoot) {
    if (-not $RestoreRoot) { $RestoreRoot = Get-RestoreRoot }
    return Join-Path $RestoreRoot (Get-BackupName $Path)
}

# The complete unpacked copy of this Backup, if an earlier run left one; $null otherwise. $Checked
# is Read-BackupManifest's ok result for it. Unpacks nothing.
function Get-UnpackedBackup([string]$Path, $Checked, [string]$RestoreRoot) {
    $folder = Get-UnpackFolder $Path $RestoreRoot
    $marker = Read-JsonFile (Join-Path $folder '.hopover-unpacked.json')
    if ($marker -and $marker.complete -and $marker.backup -eq (Get-BackupIdentity $Checked.Raw)) { return $folder }
    return $null
}

# Unpacks a Backup into <RestoreRoot>\<its name>, for Restore.ps1 to run against. Refuses a wrong
# password or a newer Backup before unpacking anything. A rerun for the same Backup reuses the
# complete copy (Reused). A different Backup with the same name, or a copy an earlier run left
# half-done, is unpacked again. Only a folder carrying Hopover's marker is ever replaced: the marker
# is written before unpacking starts and marked complete when it ends. $Checked passes in a
# Read-BackupManifest result the caller already has, so hopover.json isn't read twice.
function Expand-Backup {
    [CmdletBinding(PositionalBinding = $false)]
    param(
        [Parameter(Mandatory)][string]$Path,
        [securestring]$Password,
        [string]$RestoreRoot,
        $Checked,
        [string]$SevenZip
    )
    if (-not $SevenZip) { $SevenZip = Get-SevenZip }
    if (-not $Checked) { $Checked = Read-BackupManifest -Path $Path -Password $Password -SevenZip $SevenZip }
    if ($Checked.Result -ne 'ok') { throw $Checked.Message }

    $folder = Get-UnpackFolder $Path $RestoreRoot
    if (Get-UnpackedBackup $Path $Checked $RestoreRoot) {
        return [pscustomobject]@{ Folder = $folder; Manifest = $Checked.Manifest; Reused = $true }
    }
    $markerFile = Join-Path $folder '.hopover-unpacked.json'
    if (Test-Path -LiteralPath $folder) {
        if (-not (Test-Path -LiteralPath $markerFile)) { throw "$folder is in the way and wasn't unpacked by Hopover; move it, then try again." }
        Remove-Item -LiteralPath $folder -Recurse -Force
    }
    New-Item -ItemType Directory -Path $folder -Force | Out-Null
    $marker = [ordered]@{ backup = (Get-BackupIdentity $Checked.Raw); from = $Path; complete = $false; unpacked = $null }
    [IO.File]::WriteAllText($markerFile, (ConvertTo-Json -InputObject $marker), $Utf8)
    $done = $false
    try {
        $run = Invoke-SevenZip -SevenZip $SevenZip -Arguments @('x', '-y', '-sccUTF-8', '-bd', "-o$folder", $Path) -Password $Password
        if ($run.ExitCode -ne 0) { throw "7-Zip couldn't unpack the Backup (exit $($run.ExitCode)): $(Get-SevenZipWords $run)" }
        $marker.complete = $true
        $marker.unpacked = (Get-Date).ToUniversalTime().ToString('o')
        [IO.File]::WriteAllText($markerFile, (ConvertTo-Json -InputObject $marker), $Utf8)
        $done = $true
    } finally {
        # Failed or stopped part-way: a half copy is no use, and it holds unencrypted files.
        if (-not $done) { Remove-Item -LiteralPath $folder -Recurse -Force -ErrorAction SilentlyContinue }
    }
    return [pscustomobject]@{ Folder = $folder; Manifest = $Checked.Manifest; Reused = $false }
}
