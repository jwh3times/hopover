# Pester 6 tests for lib\Picker.ps1, Windows' own dialogs behind Back up's Choose... and Restore's
# Choose file...: each has its title, prints the whole path picked, and prints nothing when cancelled,
# using the server's own background launcher for both dialogs.
#
# They open real dialogs on the desktop, so they run only when HOPOVER_DESKTOP_TESTS is 1:
#
#   $env:HOPOVER_DESKTOP_TESTS = '1'; Invoke-Pester tests\Picker.Tests.ps1
#
# Whether a dialog opens in front of the browser needs a person's click, which a test can't make:
# tests\Test-PickerInFront.ps1 checks that by hand.

BeforeDiscovery {
    $desktop = $env:HOPOVER_DESKTOP_TESTS -eq '1'
}

Describe 'lib\Picker.ps1' -Skip:(-not $desktop) {
    BeforeAll {
        $root = Split-Path -Parent $PSScriptRoot
        $picker = Join-Path $root 'lib\Picker.ps1'
        . (Join-Path $root 'lib\Common.ps1')
        . (Join-Path $root 'lib\Jobs.ps1')
        Add-Type -Path (Join-Path $root 'tests\fixtures\PickerDesktop.cs')

        # Wait for the window while the launcher drains the child's output.
        function Open-Picker([string]$Kind, [string]$Start) {
            $child = Start-PickerProcess $picker $Kind $Start
            $script:started += @($child)
            $process = $child.Process
            $out = $child.Out
            $dialog = [IntPtr]::Zero
            $deadline = (Get-Date).AddSeconds(30)
            while ($dialog -eq [IntPtr]::Zero) {
                if ((Get-Date) -gt $deadline -or $process.HasExited) { throw 'The picker opened no dialog.' }
                Start-Sleep -Milliseconds 200
                $dialog = [PickerDesktop]::FindDialog([uint32]$process.Id)
            }
            Start-Sleep -Milliseconds 500
            [pscustomobject]@{ Process = $process; Output = $out; Dialog = $dialog; Title = [PickerDesktop]::TextOf($dialog) }
        }

        # Presses a dialog's button until its process ends: a press that comes before the dialog
        # is ready to take it is lost, and once the dialog has closed there's nothing to press.
        function Close-Dialog([System.Diagnostics.Process]$Process, [scriptblock]$Press) {
            for ($i = 0; $i -lt 10 -and -not $Process.HasExited; $i++) {
                & $Press
                [void]$Process.WaitForExit(2000)
            }
            $Process.HasExited | Should -BeTrue -Because 'the picker ends when its dialog closes'
        }

        # Cancels the dialog, chooses -Path in it, or with -OkIn picks that folder, the one it opened
        # in, once it shows it; what the picker printed. The picker ends cleanly either way.
        function Close-Picker($Opened, [string]$Path, [string]$OkIn) {
            $dialog = $Opened.Dialog
            if ($OkIn) {
                $deadline = (Get-Date).AddSeconds(20)
                while (-not [PickerDesktop]::Shows($dialog, $OkIn)) {
                    if ((Get-Date) -gt $deadline) { throw "The folder dialog never showed $OkIn." }
                    Start-Sleep -Milliseconds 100
                }
                Close-Dialog $Opened.Process { [void][PickerDesktop]::Ok($dialog) }
            } elseif ($Path) {
                Close-Dialog $Opened.Process { [PickerDesktop]::Choose($dialog, $Path) | Should -BeTrue -Because 'the dialog has a name box to type the path in' }
            } else {
                Close-Dialog $Opened.Process { [void][PickerDesktop]::Cancel($dialog) }
            }
            $Opened.Process.ExitCode | Should -Be 0 -Because 'the picker ends without an error'
            $Opened.Output.Result
        }

        $start = Join-Path $TestDrive 'My Backups'
        New-Item -ItemType Directory -Path $start | Out-Null
        $backup = Join-Path $start 'Old PC 2026-11-30.hopover.7z'
        [IO.File]::WriteAllBytes($backup, [byte[]](1, 2, 3))
    }

    BeforeEach { $script:started = @() }

    AfterEach {
        foreach ($child in $script:started) {
            Close-JobProcess $child
            $child.Process.Dispose()
        }
    }

    It 'titles the <kind> dialog "<title>", and Cancel picks nothing' -ForEach @(
        @{ kind = 'folder'; title = 'Where to save the Backup' }
        @{ kind = 'file'; title = 'Choose the Backup to restore' }
    ) {
        $opened = Open-Picker $kind $start
        $opened.Title | Should -BeExactly $title
        Close-Picker $opened | Should -BeNullOrEmpty
    }

    It 'prints the whole path of the folder picked, the one it opened in' {
        $opened = Open-Picker 'folder' $start
        Close-Picker $opened -OkIn $start | Should -BeExactly $start
    }

    It 'prints the whole path of the Backup picked' {
        $opened = Open-Picker 'file' $start
        Close-Picker $opened $backup | Should -BeExactly $backup
    }
}
