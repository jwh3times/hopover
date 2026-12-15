# Pester 6 tests for lib\Todo.ps1: the to-do list a Restore leaves, and the unpacked copy it
# names, which only Hopover's own copy, inside its restore folder, is ever deleted from. Each test
# has a LOCALAPPDATA of its own in the test drive.

BeforeAll {
    $root = Split-Path -Parent $PSScriptRoot
    . (Join-Path $root 'lib\Common.ps1')
    . (Join-Path $root 'lib\Backup.ps1')
    . (Join-Path $root 'lib\Todo.ps1')
    $savedAppData = $env:LOCALAPPDATA
    $savedOptions = $env:HOPOVER_OPTIONS
    $env:HOPOVER_OPTIONS = $null

    # A copy as Expand-Backup leaves it: a folder in the restore folder, with Hopover's marker.
    function New-Copy([string]$Name, [switch]$NoMarker, [string]$Under) {
        $parent = if ($Under) { $Under } else { Get-RestoreRoot }
        $dir = Join-Path $parent $Name
        New-Item -ItemType Directory -Path (Join-Path $dir 'data') -Force | Out-Null
        [IO.File]::WriteAllBytes((Join-Path $dir 'data\secrets.txt'), (New-Object byte[] 2048))
        if (-not $NoMarker) { [IO.File]::WriteAllText((Join-Path $dir '.hopover-unpacked.json'), '{ "backup": "x", "complete": true }') }
        $dir
    }
    function New-TodoItem([string]$Code, [string]$Text, $Details = @{}, [string]$Step, [switch]$Finish, [switch]$Elevated) {
        $i = [ordered]@{ code = $Code; details = $Details; text = $Text }
        if ($Step) { $i.step = $Step; $i.finish = [bool]$Finish; $i.elevated = [bool]$Elevated }
        [pscustomobject]$i
    }
}
AfterAll {
    $env:LOCALAPPDATA = $savedAppData
    $env:HOPOVER_OPTIONS = $savedOptions
}

Describe 'The to-do list' {
    BeforeEach { $env:LOCALAPPDATA = Join-Path $TestDrive ([guid]::NewGuid().ToString('N')) }

    It 'names the Backup and its copy with the copy''s size, and lists each thing once' {
        $copy = New-Copy 'Laptop'
        $todo = Save-RestoreTodo 'E:\Laptop.hopover.7z' $copy @((New-TodoItem 'todo-claude' 'Claude'), (New-TodoItem 'todo-claude' 'Claude'), (New-TodoItem 'todo-codex' 'Codex'))
        $state = Get-TodoState
        $state.backup.name | Should -Be 'Laptop'
        $state.copy.path | Should -Be $copy
        $state.copy.bytes | Should -Be (2048 + (Get-Item -LiteralPath (Join-Path $copy '.hopover-unpacked.json')).Length)
        @($state.items | ForEach-Object code) | Should -Be @('todo-claude', 'todo-codex')
        @($todo.items).Count | Should -Be 2
    }

    It 'keeps what was ticked when a later Restore lists it again, and drops what it doesn''t' {
        $copy = New-Copy 'Laptop'
        $first = Save-RestoreTodo 'E:\Laptop.hopover.7z' $copy @((New-TodoItem 'todo-claude' 'Claude'), (New-TodoItem 'todo-codex' 'Codex'))
        Set-TodoItem $first.items[0].id $true | Should -BeTrue
        [void](Save-RestoreTodo 'E:\Laptop.hopover.7z' $copy @((New-TodoItem 'todo-claude' 'Claude'), (New-TodoItem 'todo-drivers' 'Drivers')))
        $state = Get-TodoState
        @($state.items | ForEach-Object { "$($_.code)=$($_.done)" }) | Should -Be @('todo-claude=True', 'todo-drivers=False')
    }

    It 'keeps its items when a Restore records its copy before it has any' {
        $copy = New-Copy 'Laptop'
        [void](Save-RestoreTodo 'E:\Laptop.hopover.7z' $copy @((New-TodoItem 'todo-claude' 'Claude')))
        [void](Save-RestoreTodo 'E:\Laptop.hopover.7z' $copy $null)
        @((Get-TodoState).items | ForEach-Object code) | Should -Be @('todo-claude')
    }

    It 'deletes the copy when the last item is ticked, and then has nothing to show' {
        $copy = New-Copy 'Laptop'
        $todo = Save-RestoreTodo 'E:\Laptop.hopover.7z' $copy @((New-TodoItem 'todo-claude' 'Claude'), (New-TodoItem 'todo-codex' 'Codex'))
        [void](Set-TodoItem $todo.items[0].id $true)
        $copy | Should -Exist
        [void](Set-TodoItem $todo.items[1].id $true)
        $copy | Should -Not -Exist
        Get-TodoState | Should -BeNullOrEmpty
    }

    It 'keeps the copy a running Restore uses, even when the last item is ticked' {
        $copy = New-Copy 'Laptop'
        $todo = Save-RestoreTodo 'E:\Laptop.hopover.7z' $copy @((New-TodoItem 'todo-claude' 'Claude'))
        [void](Set-TodoItem $todo.items[0].id $true -KeepCopy)
        $copy | Should -Exist
        (Get-TodoState).copy.path | Should -Be $copy -Because 'I''m done is still there to delete it'
    }

    It 'keeps no items of the Backup restored before when another Backup records its copy, as an Open does' {
        $old = New-Copy 'Laptop'
        [void](Save-RestoreTodo 'E:\Laptop.hopover.7z' $old @((New-TodoItem 'todo-claude' 'Claude' -Step 'claude' -Finish)))
        $new = New-Copy 'Desktop'
        [void](Save-RestoreTodo 'E:\Desktop.hopover.7z' $new $null)
        $state = Get-TodoState
        $state.backup.name | Should -Be 'Desktop'
        @($state.items).Count | Should -Be 0
    }

    It 'keeps its items when the same Backup records its copy again, however its path is written' {
        $copy = New-Copy 'Laptop'
        [void](Save-RestoreTodo 'E:\Laptop.hopover.7z' $copy @((New-TodoItem 'todo-claude' 'Claude')))
        [void](Save-RestoreTodo 'e:\LAPTOP.hopover.7z' $copy $null)
        @((Get-TodoState).items | ForEach-Object code) | Should -Be @('todo-claude')
    }

    It 'deletes the copy of the Backup restored before, when another Backup is restored' {
        $old = New-Copy 'Laptop'
        [void](Save-RestoreTodo 'E:\Laptop.hopover.7z' $old @((New-TodoItem 'todo-claude' 'Claude')))
        $new = New-Copy 'Desktop'
        [void](Save-RestoreTodo 'E:\Desktop.hopover.7z' $new $null)
        $old | Should -Not -Exist
        $new | Should -Exist
        (Get-TodoState).copy.path | Should -Be $new
    }

    It 'knows an item by its code and details, whatever their order or the words printed for it' {
        $copy = New-Copy 'Laptop'
        $first = Save-RestoreTodo 'E:\Laptop.hopover.7z' $copy @((New-TodoItem 'todo-secrets' 'Set A and B' ([ordered]@{ scope = 'user'; names = @('A', 'B') })))
        [void](Set-TodoItem $first.items[0].id $true -KeepCopy)
        [void](Save-RestoreTodo 'E:\Laptop.hopover.7z' $copy @(
            (New-TodoItem 'todo-secrets' 'Reworded' ([ordered]@{ names = @('A', 'B'); scope = 'user' })),
            (New-TodoItem 'todo-secrets' 'Set A' ([ordered]@{ scope = 'user'; names = @('A') }))))
        @((Get-TodoState).items | ForEach-Object { $_.done }) | Should -Be @($true, $false)
    }

    It 'says when there is no such item' {
        [void](Save-RestoreTodo 'E:\Laptop.hopover.7z' (New-Copy 'Laptop') @((New-TodoItem 'todo-claude' 'Claude')))
        Set-TodoItem 'nothing-like-it' $true | Should -BeFalse
    }
}

Describe 'The to-do list when a step runs again ("I''ve opened it, finish it")' {
    BeforeEach {
        $env:LOCALAPPDATA = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $copy = New-Copy 'Laptop'
        $waiting = New-TodoItem 'todo-app-data-waiting' 'Steam' @{ items = @('app-steam') } -Step 'app-data' -Finish
        $claude = New-TodoItem 'todo-claude' 'Claude' -Step 'claude'
        [void](Save-RestoreTodo 'E:\Laptop.hopover.7z' $copy @($waiting, $claude))
    }

    It 'says which step each item came from, and which ones running that step again finishes' {
        $items = @((Get-TodoState).items)
        @($items | ForEach-Object { "$($_.code)|$($_.step)|$($_.finish)" }) | Should -Be @('todo-app-data-waiting|app-data|True', 'todo-claude|claude|False')
    }

    It 'ticks what the step left before and leaves no more, and keeps the other steps'' items as they were' {
        [void](Save-RestoreTodo 'E:\Laptop.hopover.7z' $copy @() -Step 'app-data')
        @((Get-TodoState).items | ForEach-Object { "$($_.code)=$($_.done)" }) | Should -Be @('todo-app-data-waiting=True', 'todo-claude=False')
    }

    It 'ticks only what the pass it ran again left, with administrator rights or without' {
        $elevated = New-TodoItem 'todo-app-data-waiting' 'Program Files' @{ items = @('app-pf'); elevated = $true } -Step 'app-data' -Finish -Elevated
        [void](Save-RestoreTodo 'E:\Laptop.hopover.7z' $copy @($waiting, $claude, $elevated))
        [void](Save-RestoreTodo 'E:\Laptop.hopover.7z' $copy @() -Step 'app-data')
        @((Get-TodoState).items | ForEach-Object { "$(@($_.details.items) -join ',')=$($_.done)" }) | Should -Be @('app-steam=True', '=False', 'app-pf=False')
        [void](Save-RestoreTodo 'E:\Laptop.hopover.7z' $copy @() -Step 'app-data' -Elevated)
        @((Get-TodoState).items | ForEach-Object { "$(@($_.details.items) -join ',')=$($_.done)" }) | Should -Be @('app-steam=True', '=False', 'app-pf=True')
    }

    It 'keeps unticked what the step still leaves, and adds what it leaves anew' {
        $other = New-TodoItem 'todo-app-data-waiting' 'SimHub' @{ items = @('app-simhub') } -Step 'app-data' -Finish
        [void](Save-RestoreTodo 'E:\Laptop.hopover.7z' $copy @($waiting, $other) -Step 'app-data')
        @((Get-TodoState).items | ForEach-Object { "$(@($_.details.items) -join ',')=$($_.done)" }) | Should -Be @('app-steam=False', '=False', 'app-simhub=False')
    }
}

Describe 'Remove-RestoreCopy' {
    BeforeEach { $env:LOCALAPPDATA = Join-Path $TestDrive ([guid]::NewGuid().ToString('N')) }

    It 'deletes the copy Hopover unpacked, and keeps the items still to do' {
        $copy = New-Copy 'Laptop'
        [void](Save-RestoreTodo 'E:\Laptop.hopover.7z' $copy @((New-TodoItem 'todo-claude' 'Claude')))
        Remove-RestoreCopy | Should -BeNullOrEmpty
        $copy | Should -Not -Exist
        $state = Get-TodoState
        $state.copy | Should -BeNullOrEmpty
        @($state.items).Count | Should -Be 1
    }

    It 'never deletes a folder without Hopover''s marker' {
        $copy = New-Copy 'Laptop' -NoMarker
        [void](Save-RestoreTodo 'E:\Laptop.hopover.7z' $copy @((New-TodoItem 'todo-claude' 'Claude')))
        Remove-RestoreCopy | Should -Match "wasn't unpacked by Hopover"
        Join-Path $copy 'data\secrets.txt' | Should -Exist
    }

    It 'never deletes a folder outside its restore folder, even one with the marker' {
        # A path longer than the restore folder's, so only where it is can tell them apart.
        $copy = New-Copy ('Elsewhere' + ('x' * 80)) -Under (Join-Path $TestDrive 'not-hopover')
        $copy.Length | Should -BeGreaterThan (Get-RestoreRoot).Length
        [void](Save-RestoreTodo 'E:\Laptop.hopover.7z' $copy @((New-TodoItem 'todo-claude' 'Claude')))
        Remove-RestoreCopy | Should -Match "wasn't unpacked by Hopover"
        Join-Path $copy 'data\secrets.txt' | Should -Exist
    }

    It 'never deletes the restore folder itself, however its name is written' {
        $restore = Get-RestoreRoot
        New-Item -ItemType Directory -Path $restore -Force | Out-Null
        [IO.File]::WriteAllText((Join-Path $restore '.hopover-unpacked.json'), '{ "complete": true }')
        Test-UnpackedCopy $restore | Should -BeFalse
        Test-UnpackedCopy ($restore + '\') | Should -BeFalse
        Test-UnpackedCopy (New-Copy 'Laptop') | Should -BeTrue -Because 'a copy inside it is Hopover''s'
    }

    It 'knows its own copy when the per-user folder is written with short 8.3 names' {
        # GitHub's runners have TEMP and LOCALAPPDATA as C:\Users\RUNNER~1\...; GetFullPath writes
        # a short name out in full, so the restore folder has to be compared written out too.
        $long = Join-Path $TestDrive ('long-named-appdata-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $long | Out-Null
        $short = (New-Object -ComObject Scripting.FileSystemObject).GetFolder($long).ShortPath
        if ($short -eq $long) { Set-ItResult -Skipped -Because 'this volume makes no 8.3 names'; return }
        $env:LOCALAPPDATA = $short
        Test-UnpackedCopy (New-Copy 'Laptop') | Should -BeTrue
    }

    It 'keeps the copy when the same Backup''s Restore records it again' {
        $copy = New-Copy 'Laptop'
        [void](Save-RestoreTodo 'E:\Laptop.hopover.7z' $copy @((New-TodoItem 'todo-claude' 'Claude')))
        [void](Save-RestoreTodo 'E:\Laptop.hopover.7z' $copy $null)
        $copy | Should -Exist
    }
}
