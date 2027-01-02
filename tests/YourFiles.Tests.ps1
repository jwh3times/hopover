# Pester 6 tests for Your files (GLOSSARY.md): the user's own folders in a Back up (Backup-Extras.ps1),
# in the plan Customize shows (lib\Plan.ps1), and put back by the Windows restore (Restore.ps1).
# CI runs them in Windows PowerShell 5.1 and PowerShell 7.

BeforeDiscovery {
    # -Skip is read while Pester discovers the tests, before any BeforeAll runs.
    . (Join-Path (Split-Path -Parent $PSScriptRoot) 'lib\Common.ps1')
    $ElevatedAtDiscovery = Test-IsAdmin
}

BeforeAll {
    $root = Split-Path -Parent $PSScriptRoot
    . (Join-Path $root 'lib\Common.ps1')
    . (Join-Path $root 'lib\Plan.ps1')

    # A profile's own folders on scratch paths, handed to Backup-Extras.ps1 with -UserFolders, and
    # the folders a cloud service syncs with -SyncedFolders. -Only keeps the PC's real app data and
    # dev root out of the test.
    function New-Profile {
        $pc = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        foreach ($f in 'Documents\Taxes', 'Documents\Recipes', 'Pictures\Trips') { New-Item -ItemType Directory -Path (Join-Path $pc $f) -Force | Out-Null }
        foreach ($f in 'Documents\letter.txt', 'Documents\Taxes\2025.txt', 'Documents\Recipes\soup.txt', 'Pictures\Trips\beach.jpg') {
            [IO.File]::WriteAllText((Join-Path $pc $f), "contents of $f", $Utf8)
        }
        $pc
    }
    function Invoke-YourFiles([string]$Pc, $Plan = @{ SkipSteps = @(); Skip = @{} }, $Synced = @(), [switch]$ListOnly, [string]$DevRoot) {
        $data = Join-Path $Pc 'data'
        New-Item -ItemType Directory -Path $data -Force | Out-Null
        $dev = if ($DevRoot) { $DevRoot } else { Join-Path $Pc 'no-dev' }
        $config = [ordered]@{ devRoot = $dev; excludedTypeRoots = @(); appData = [ordered]@{ custom = @() } }
        [IO.File]::WriteAllText((Join-Path $data 'config.json'), (ConvertTo-Json -Depth 5 -InputObject $config), $Utf8)
        [IO.File]::WriteAllText((Join-Path $data 'restore-plan.json'), (ConvertTo-Json -Depth 5 -InputObject $Plan), $Utf8)
        $out = Join-Path $Pc 'extras'
        $folders = [ordered]@{ Documents = (Join-Path $Pc 'Documents'); Pictures = (Join-Path $Pc 'Pictures'); Music = (Join-Path $Pc 'Music') }
        & (Join-Path $root 'Backup-Extras.ps1') -DataDir $data -Destination $out -Only 'files-*' -UserFolders $folders -SyncedFolders $Synced -ListOnly:$ListOnly *>&1 | Out-Null
        $items = @((Read-JsonFile (Join-Path $out 'manifest.json')).Items)
        $byName = @{}
        foreach ($i in $items) { $byName[$i.Name] = $i }
        [pscustomobject]@{ Items = $byName; Folder = $out }
    }
    # The files an archive holds, with forward slashes, sorted.
    function Get-ZipFiles([string]$Zip) { @(& (Join-Path $env:windir 'System32\tar.exe') -tf $Zip | Where-Object { $_ -notmatch '/$' } | Sort-Object) }
}

Describe 'Your files in a Back up' {
    It 'keeps selected files under Proton Drive in both scan and capture' {
        $pc = New-Profile
        $synced = @([pscustomobject]@{ service = 'proton-drive'; path = $pc })
        $scan = Invoke-YourFiles $pc -Synced $synced -ListOnly
        $scan.Items['files-documents'].Status | Should -Be 'listed'
        $scan.Items['files-documents'].Synced | Should -BeNullOrEmpty
        $backup = Invoke-YourFiles $pc -Synced $synced
        Get-ZipFiles (Join-Path $backup.Folder 'files-documents.zip') | Should -Contain 'letter.txt'
    }


    It 'archives each folder as one item, its files stored relative to the folder' {
        $r = Invoke-YourFiles (New-Profile)
        $doc = $r.Items['files-documents']
        $doc.Status | Should -Be 'ok'
        $doc.Folder | Should -Be 'Documents'
        $doc.Files | Should -Be 3
        Get-ZipFiles (Join-Path $r.Folder $doc.File) | Should -Be @('letter.txt', 'Recipes/soup.txt', 'Taxes/2025.txt')
        $r.Items['files-pictures'].Status | Should -Be 'ok'
        $r.Items['files-music'].Status | Should -Be 'skipped' -Because 'a folder that isn''t there has nothing to archive'
    }

    It 'keeps file names that aren''t ASCII' {
        $pc = New-Profile
        $cafe = 'Caf' + [char]0x00E9 + ' ' + [char]0x65E5 + [char]0x672C + '.txt'
        [IO.File]::WriteAllText((Join-Path $pc "Documents\Recipes\$cafe"), 'menu', $Utf8)
        $r = Invoke-YourFiles $pc
        $r.Items['files-documents'].Status | Should -Be 'ok'
        $out = Join-Path $pc 'unpacked'
        (Expand-FolderZip (Join-Path $r.Folder 'files-documents.zip') $out).Written | Should -Be 4
        [IO.File]::ReadAllText((Join-Path $out "Recipes\$cafe")) | Should -Be 'menu'
    }

    It 'leaves out a folder inside one that the plan unticks' {
        $r = Invoke-YourFiles (New-Profile) @{ SkipSteps = @(); Skip = @{ 'your-files' = @('Documents/Taxes') } }
        $r.Items['files-documents'].Status | Should -Be 'ok'
        Get-ZipFiles (Join-Path $r.Folder 'files-documents.zip') | Should -Be @('letter.txt', 'Recipes/soup.txt')
    }

    It 'leaves out a folder a cloud service syncs, until the plan''s Include ticks it' {
        $pc = New-Profile
        $synced = @([pscustomobject]@{ service = 'onedrive'; path = $pc })
        $r = Invoke-YourFiles $pc -Synced $synced
        $r.Items['files-documents'].Status | Should -Be 'skipped'
        $r.Items['files-documents'].Synced | Should -Be 'onedrive'
        Test-Path -LiteralPath (Join-Path $r.Folder 'files-documents.zip') | Should -BeFalse
        $r = Invoke-YourFiles $pc @{ SkipSteps = @(); Skip = @{}; Include = @{ extras = @('files-documents') } } -Synced $synced
        $r.Items['files-documents'].Status | Should -Be 'ok'
        $r.Items['files-pictures'].Status | Should -Be 'skipped' -Because 'Include ticks only the folder it names'
    }

    It 'leaves out a synced folder inside one, until the plan''s Include ticks it' {
        $pc = New-Profile
        $synced = @([pscustomobject]@{ service = 'dropbox'; path = (Join-Path $pc 'Documents\Recipes') })
        $r = Invoke-YourFiles $pc -Synced $synced
        Get-ZipFiles (Join-Path $r.Folder 'files-documents.zip') | Should -Be @('letter.txt', 'Taxes/2025.txt')
        (@($r.Items['files-documents'].Subfolders) | Where-Object Key -EQ 'Documents/Recipes').Synced | Should -Be 'dropbox'
        $r = Invoke-YourFiles $pc @{ SkipSteps = @(); Skip = @{}; Include = @{ 'your-files' = @('Documents/Recipes') } } -Synced $synced
        Get-ZipFiles (Join-Path $r.Folder 'files-documents.zip') | Should -Be @('letter.txt', 'Recipes/soup.txt', 'Taxes/2025.txt')
    }

    It 'leaves out the dev root, which the repos and dev-extras steps bring back, however deep it is' {
        $pc = New-Profile
        New-Item -ItemType Directory -Path (Join-Path $pc 'Documents\Recipes\dev\site') -Force | Out-Null
        [IO.File]::WriteAllText((Join-Path $pc 'Documents\Recipes\dev\site\index.html'), '<p>', $Utf8)
        $r = Invoke-YourFiles $pc -DevRoot (Join-Path $pc 'Documents\Recipes\dev')
        Get-ZipFiles (Join-Path $r.Folder 'files-documents.zip') | Should -Be @('letter.txt', 'Recipes/soup.txt', 'Taxes/2025.txt')
        $r = Invoke-YourFiles $pc -DevRoot (Join-Path $pc 'Documents\Taxes')
        Get-ZipFiles (Join-Path $r.Folder 'files-documents.zip') | Should -Not -Contain 'Taxes/2025.txt'
        @($r.Items['files-documents'].Subfolders | ForEach-Object Key) | Should -Not -Contain 'Documents/Taxes' -Because 'Customize doesn''t offer the dev root'
    }

    It 'lists and sizes every folder in a scan, synced or unticked, and archives nothing' {
        $pc = New-Profile
        $synced = @([pscustomobject]@{ service = 'dropbox'; path = (Join-Path $pc 'Documents\Recipes') })
        $r = Invoke-YourFiles $pc @{ SkipSteps = @(); Skip = @{ 'your-files' = @('Documents/Taxes') } } -Synced $synced -ListOnly
        $doc = $r.Items['files-documents']
        $doc.Status | Should -Be 'listed'
        $doc.Bytes | Should -Be ((Get-ChildItem -LiteralPath (Join-Path $pc 'Documents') -Recurse -File | Measure-Object Length -Sum).Sum)
        $taxes = @($doc.Subfolders | Where-Object Key -EQ 'Documents/Taxes')[0]
        $taxes.Bytes | Should -Be (Get-Item -LiteralPath (Join-Path $pc 'Documents\Taxes\2025.txt')).Length
        (@($doc.Subfolders | Where-Object Key -EQ 'Documents/Recipes')[0]).Synced | Should -Be 'dropbox'
        @(Get-ChildItem -LiteralPath $r.Folder -Filter *.zip).Count | Should -Be 0
    }

    It 'lists a whole folder a cloud service syncs in a scan, so Customize can tick it' {
        $pc = New-Profile
        $r = Invoke-YourFiles $pc -Synced @([pscustomobject]@{ service = 'onedrive'; path = (Join-Path $pc 'Pictures') }) -ListOnly
        $r.Items['files-pictures'].Status | Should -Be 'listed'
        $r.Items['files-pictures'].Synced | Should -Be 'onedrive'
    }

    It 'archives none once the your-files step is off in both restores, and only then' {
        $pc = New-Profile
        (Invoke-YourFiles $pc @{ SkipSteps = @('app-data'); LinuxSkipSteps = @('git-config'); Skip = @{} }).Items['files-documents'].Status | Should -Be 'ok' -Because 'Your files has a step of its own'
        (Invoke-YourFiles $pc @{ SkipSteps = @('your-files'); Skip = @{} }).Items['files-documents'].Status | Should -Be 'ok' -Because 'the Linux restore still puts it back'
        (Invoke-YourFiles $pc @{ SkipSteps = @('your-files'); LinuxSkipSteps = @('your-files'); Skip = @{} }).Items['files-documents'].Status | Should -Be 'skipped'
    }
}

Describe 'Your files in Customize' {
    BeforeAll {
        # A scan of a profile whose Documents\Recipes Dropbox syncs, and the catalog Customize shows.
        function Get-ScanCatalog([string]$PlanText) {
            $pc = New-Profile
            [IO.File]::WriteAllBytes((Join-Path $pc 'Documents\Recipes\soup.txt'), (New-Object byte[] 5000))
            $synced = @([pscustomobject]@{ service = 'dropbox'; path = (Join-Path $pc 'Documents\Recipes') })
            $null = Invoke-YourFiles $pc -Synced $synced -ListOnly
            $plan = Join-Path $pc 'data\restore-plan.json'
            [IO.File]::WriteAllText($plan, $(if ($PlanText) { $PlanText } else { '{ "SkipSteps": [], "Skip": {} }' }), $Utf8)
            Get-PlanCatalog -DataDir (Join-Path $pc 'data') -MigrationRoot $pc -DevRoot (Join-Path $pc 'no-dev')
        }
        function Get-List($Catalog, [string]$Id) { @(@($Catalog.steps | Where-Object name -EQ 'your-files')[0].groups | Where-Object id -EQ $Id) }
    }

    It 'lists each folder, and the folders inside it, with their sizes' {
        $catalog = Get-ScanCatalog
        $folders = @((Get-List $catalog 'extras').items)
        @($folders | ForEach-Object key) | Should -Be @('files-documents', 'files-pictures')
        $inside = @((Get-List $catalog 'your-files') | ForEach-Object { $_.items } | Where-Object key -EQ 'Documents/Recipes')[0]
        $inside.size | Should -Be 5000
        $inside.synced | Should -Be 'dropbox'
        $inside.detail | Should -Match 'comes back when you sign in to Dropbox'
    }

    It 'counts a synced folder as left out until the plan includes it, in the group''s state and size' {
        $g = @((Get-ScanCatalog).groups | Where-Object id -EQ 'your-files')[0]
        $g.found | Should -BeTrue
        $g.state | Should -Be 'on' -Because 'a synced folder starts unticked, and that is how the group starts'
        $without = $g.size
        $g = @((Get-ScanCatalog '{ "SkipSteps": [], "Skip": {}, "Include": { "your-files": [ "Documents/Recipes" ] } }').groups | Where-Object id -EQ 'your-files')[0]
        $g.size | Should -Be ($without + 5000)
        $g = @((Get-ScanCatalog '{ "SkipSteps": [], "Skip": { "your-files": [ "Documents/Taxes" ] } }').groups | Where-Object id -EQ 'your-files')[0]
        $g.state | Should -Be 'some'
    }

    It 'still finds the group when all it holds is synced, so the user can tick it' {
        $pc = New-Profile
        Remove-Item -LiteralPath (Join-Path $pc 'Pictures') -Recurse
        $null = Invoke-YourFiles $pc -Synced @([pscustomobject]@{ service = 'onedrive'; path = (Join-Path $pc 'Documents') }) -ListOnly
        $catalog = Get-PlanCatalog -DataDir (Join-Path $pc 'data') -MigrationRoot $pc -DevRoot (Join-Path $pc 'no-dev')
        $g = @($catalog.groups | Where-Object id -EQ 'your-files')[0]
        $g.found | Should -BeTrue
        $g.size | Should -Be 0
    }

    It 'turns the group off and on in both restores, never ticking a synced folder' {
        $catalog = Get-ScanCatalog
        $off = Set-PlanGroup -Plan (ConvertFrom-PlanText $catalog.planText) -Catalog $catalog -Group 'your-files' -Off
        $off.SkipSteps | Should -Contain 'your-files'
        $off.LinuxSkipSteps | Should -Contain 'your-files'
        $on = Set-PlanGroup -Plan $off -Catalog $catalog -Group 'your-files'
        $on.SkipSteps | Should -Not -Contain 'your-files'
        $on.LinuxSkipSteps | Should -Not -Contain 'your-files'
        $on.Contains('Include') | Should -BeFalse
    }
}

Describe 'Your files put back by the Windows restore' {
    BeforeAll {
        $Restore = Join-Path $root 'Restore.ps1'
        # A Backup's unpacked copy holding Documents (made on an account called "olduser") and
        # Pictures, and the new account's own folders, somewhere else entirely.
        function New-Copy {
            $base = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
            $copy = Join-Path $base 'copy'
            New-Item -ItemType Directory -Path (Join-Path $copy 'data\settings'), (Join-Path $copy 'extras') -Force | Out-Null
            $src = Join-Path $base 'olduser'
            foreach ($f in 'Documents\letter.txt', 'Documents\Taxes\2025.txt', 'Pictures\beach.jpg') {
                New-Item -ItemType Directory -Path (Split-Path -Parent (Join-Path $src $f)) -Force | Out-Null
                [IO.File]::WriteAllText((Join-Path $src $f), "old $f", $Utf8)
            }
            $items = foreach ($folder in 'Documents', 'Pictures') {
                $dir = Join-Path $src $folder
                $rel = @(Get-ChildItem -LiteralPath $dir -Recurse -File | ForEach-Object { $_.FullName.Substring($dir.Length + 1) })
                [void](Write-FolderZip (Join-Path $copy "extras\files-$($folder.ToLower()).zip") $dir $rel)
                [ordered]@{ Name = "files-$($folder.ToLower())"; Kind = 'user-folder'; File = "files-$($folder.ToLower()).zip"; RestoreTo = "C:\Users\olduser\$folder"
                    Admin = $false; Files = $rel.Count; SizeMB = 0; Bytes = 10; Status = 'ok'; Folder = $folder }
            }
            [IO.File]::WriteAllText((Join-Path $copy 'extras\manifest.json'), (ConvertTo-Json -Depth 4 -InputObject ([ordered]@{ Computer = 'OLD-PC'; Items = @($items) })), $Utf8)
            $new = Join-Path $base 'newuser'
            [pscustomobject]@{ Copy = $copy; New = $new; Folders = [ordered]@{ Documents = (Join-Path $new 'Docs on D'); Pictures = (Join-Path $new 'Pictures') } }
        }
        function Invoke-RestoreFiles($C, [switch]$DryRun, [string]$Plan) {
            $planArgs = if ($Plan) { $p = Join-Path $C.Copy 'plan.json'; [IO.File]::WriteAllText($p, $Plan, $Utf8); @{ Plan = $p } } else { @{ IgnorePlan = $true } }
            & $Restore -LogDir $TestDrive -Steps your-files -DataDir (Join-Path $C.Copy 'data') -MigrationRoot $C.Copy -DevRoot (Join-Path $C.Copy 'dev') -UserFolders $C.Folders -DryRun:$DryRun @planArgs *>&1 | Out-String -Width 4096
        }
    }

    # your-files is a step of the normal pass, which an elevated prompt (GitHub's runners) defers.
    It 'leaves Your files to the normal prompt when run elevated, and writes nothing' -Skip:(-not $ElevatedAtDiscovery) {
        $c = New-Copy
        $out = Invoke-RestoreFiles $c
        Test-Path -LiteralPath $c.New | Should -BeFalse
        $out | Should -Match 'Run again from a normal \(non-elevated\) prompt for: your-files'
    }

    It 'puts each folder into the new account''s own folder, wherever that is' -Skip:$ElevatedAtDiscovery {
        $c = New-Copy
        $out = Invoke-RestoreFiles $c
        [IO.File]::ReadAllText((Join-Path $c.Folders.Documents 'Taxes\2025.txt')) | Should -Be 'old Documents\Taxes\2025.txt'
        [IO.File]::ReadAllText((Join-Path $c.Folders.Pictures 'beach.jpg')) | Should -Be 'old Pictures\beach.jpg'
        $out | Should -Match 'your-files\s+restored 3 file\(s\) into 2 folder\(s\)'
    }

    It 'never replaces a file already there, and counts it' -Skip:$ElevatedAtDiscovery {
        $c = New-Copy
        New-Item -ItemType Directory -Path $c.Folders.Documents -Force | Out-Null
        [IO.File]::WriteAllText((Join-Path $c.Folders.Documents 'letter.txt'), 'newer letter', $Utf8)
        $out = Invoke-RestoreFiles $c
        [IO.File]::ReadAllText((Join-Path $c.Folders.Documents 'letter.txt')) | Should -Be 'newer letter'
        $out | Should -Match 'restored 2 file\(s\) into 2 folder\(s\); 1 already there, kept'
    }

    It 'changes nothing in a dry run' -Skip:$ElevatedAtDiscovery {
        $c = New-Copy
        $out = Invoke-RestoreFiles $c -DryRun
        Test-Path -LiteralPath $c.New | Should -BeFalse
        $out | Should -Match ([regex]::Escape("would: put back files-documents.zip -> $($c.Folders.Documents)"))
        $out | Should -Match 'would restore 3 file\(s\) into 2 folder\(s\)'
    }

    It 'leaves out a folder inside one that the plan unticks' -Skip:$ElevatedAtDiscovery {
        $c = New-Copy
        $null = Invoke-RestoreFiles $c -Plan '{ "SkipSteps": [], "Skip": { "your-files": [ "Documents/Taxes" ] } }'
        Test-Path -LiteralPath (Join-Path $c.Folders.Documents 'letter.txt') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $c.Folders.Documents 'Taxes') | Should -BeFalse
    }
}
