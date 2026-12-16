BeforeDiscovery {
    . (Join-Path (Split-Path -Parent $PSScriptRoot) 'lib\Common.ps1')
    $elevated = Test-IsAdmin
}

Describe 'Developer files with non-ASCII names' {
    BeforeAll {
        $root = Split-Path -Parent $PSScriptRoot
        . (Join-Path $root 'lib\Common.ps1')
        $dev = Join-Path $TestDrive 'dev'
        $data = Join-Path $TestDrive 'data'
        $extras = Join-Path $TestDrive 'extras'
        foreach ($dir in 'dev\notes', 'dev\repo\.git', 'data\settings\dev') {
            New-Item -ItemType Directory -Path (Join-Path $TestDrive $dir) -Force | Out-Null
        }
        $accent = 'Caf' + [char]0xE9 + '.txt'
        $jp = [string][char]0x65E5 + [char]0x672C
        $paths = @('notes/plain.txt', "notes/$accent", "$jp.txt", "repo/.env.$jp")
        foreach ($path in $paths) { [IO.File]::WriteAllText((Join-Path $dev $path), $path, $Utf8) }
        $config = @{ devRoot = $dev; repoDepth = 1; excludedTypeRoots = @() }
        [IO.File]::WriteAllText((Join-Path $data 'config.json'), ($config | ConvertTo-Json), $Utf8)
        $repos = @(@{ Path = 'repo'; LocalFiles = @(".env.$jp") })
        [IO.File]::WriteAllText((Join-Path $data 'settings\dev\repos.json'), (ConvertTo-Json -InputObject $repos), $Utf8)
        & (Join-Path $root 'Backup-Extras.ps1') -DataDir $data -Destination $extras -Only 'dev-folder-*,dev-root-files,dev-local-files' *>&1 | Out-Null
    }

    It 'archives every selected file without a partial or skipped item' {
        $items = (Read-JsonFile (Join-Path $extras 'manifest.json')).Items
        @($items | Where-Object Status -eq 'ok').Count | Should -Be 3
    }

    It 'names the locked file and counts the readable file in a partial archive' {
        $partial = Join-Path $TestDrive 'partial'
        $locked = [IO.File]::Open((Join-Path $dev "notes\$accent"), 'Open', 'Read', 'None')
        try {
            & (Join-Path $root 'Backup-Extras.ps1') -DataDir $data -Destination $partial -Only 'dev-folder-notes' *>&1 | Out-Null
        } finally { $locked.Dispose() }
        $item = (Read-JsonFile (Join-Path $partial 'manifest.json')).Items[0]
        $item.Status | Should -Be 'PARTIAL'
        $item.Note | Should -Match '1 of 2 files archived'
        $item.Note | Should -Match ([regex]::Escape($accent))
    }

    It 'restores an excluded file type with a Japanese name through app-data' {
        $copy = Join-Path $TestDrive 'excluded'
        $source = Join-Path $copy 'source'
        $target = Join-Path $copy 'target'
        New-Item -ItemType Directory -Path $source, $target -Force | Out-Null
        [IO.File]::WriteAllText((Join-Path $source "$jp.iso"), 'fixture')
        $out = Join-Path $copy 'extras'
        & (Join-Path $root 'Backup-Extras.ps1') -DataDir $data -Destination $out -Only 'excluded-types-*' -ExcludedTypeRoots $source -MaxFileMB 1 *>&1 | Out-Null
        # Restore into an empty scratch folder in the current prompt's pass, including elevated CI.
        $path = Join-Path $out 'manifest.json'
        $manifest = Read-JsonFile $path
        $manifest.Items[0].RestoreTo = $target
        $manifest.Items[0].Admin = Test-IsAdmin
        [IO.File]::WriteAllText($path, ($manifest | ConvertTo-Json -Depth 5), $Utf8)
        $profilePath = $env:USERPROFILE
        try {
            $env:USERPROFILE = $copy
            & (Join-Path $root 'Restore.ps1') -Steps app-data -IgnorePlan -DataDir $data -MigrationRoot $copy -DevRoot $dev *>&1 | Out-Null
        } finally { $env:USERPROFILE = $profilePath }
        [IO.File]::ReadAllText((Join-Path $target "$jp.iso")) | Should -BeExactly 'fixture'
    }

    It 'restores all three archives through the Linux dev-extras step' {
        $into = Join-Path $TestDrive 'linux'
        & uv run --no-project --isolated python (Join-Path $PSScriptRoot 'fixtures\restore_dev_files.py') $extras $into
        $LASTEXITCODE | Should -Be 0
        foreach ($path in $paths) { [IO.File]::ReadAllText((Join-Path $into $path)) | Should -BeExactly $path }
    }

    # The Windows restore defers dev-extras when elevated.
    It 'restores all three archives on Windows and keeps existing files' -Skip:$elevated {
        $into = Join-Path $TestDrive 'windows'
        New-Item -ItemType Directory -Path (Join-Path $into 'notes') -Force | Out-Null
        [IO.File]::WriteAllText((Join-Path $into 'notes/plain.txt'), 'new')
        $profilePath = $env:USERPROFILE
        try {
            $env:USERPROFILE = $TestDrive
            & (Join-Path $root 'Restore.ps1') -Steps dev-extras -IgnorePlan -DataDir $data -MigrationRoot $TestDrive -DevRoot $into *>&1 | Out-Null
        } finally { $env:USERPROFILE = $profilePath }
        [IO.File]::ReadAllText((Join-Path $into 'notes/plain.txt')) | Should -BeExactly 'new'
        foreach ($path in $paths[1..3]) { [IO.File]::ReadAllText((Join-Path $into $path)) | Should -BeExactly $path }
    }
}
