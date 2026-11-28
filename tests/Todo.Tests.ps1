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
    function New-TodoItem([string]$Code, [string]$Text, $Details = @{}) { [pscustomobject]@{ code = $Code; details = $Details; text = $Text } }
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

    It 'keeps the copy when the same Backup''s Restore records it again' {
        $copy = New-Copy 'Laptop'
        [void](Save-RestoreTodo 'E:\Laptop.hopover.7z' $copy @((New-TodoItem 'todo-claude' 'Claude')))
        [void](Save-RestoreTodo 'E:\Laptop.hopover.7z' $copy $null)
        $copy | Should -Exist
    }
}
