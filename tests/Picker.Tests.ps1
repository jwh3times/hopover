# Pester 6 tests for lib\Picker.ps1, Windows' own dialogs behind Back up's Choose... and Restore's
# Choose file...: each has its title, prints the whole path picked, and prints nothing when cancelled.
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
        $exe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        Add-Type -Path (Join-Path $root 'tests\fixtures\PickerDesktop.cs')

        # Starts the picker, as Invoke-Picker in Hopover.ps1 does, and waits for its dialog.
        function Open-Picker([string]$Kind, [string]$Start) {
            $info = New-Object System.Diagnostics.ProcessStartInfo -Property @{
                FileName = $exe; UseShellExecute = $false; RedirectStandardOutput = $true; CreateNoWindow = $true
                Arguments = "-NoProfile -STA -ExecutionPolicy Bypass -File `"$picker`" -Kind $Kind"
            }
            $info.EnvironmentVariables['HOPOVER_PICK_START'] = $Start
            $process = [System.Diagnostics.Process]::Start($info)
            $script:started += @($process)
            $out = $process.StandardOutput.ReadToEndAsync()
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

        # Cancels the dialog, chooses -Path in it, or with -Ok picks the folder it shows; what the picker printed.
        function Close-Picker($Opened, [string]$Path, [switch]$Ok) {
            if ($Ok) { [void][PickerDesktop]::Ok($Opened.Dialog) }
            elseif ($Path) { [PickerDesktop]::Choose($Opened.Dialog, $Path) | Should -BeTrue -Because 'the dialog has a name box to type the path in' }
            else { [void][PickerDesktop]::Cancel($Opened.Dialog) }
            $Opened.Process.WaitForExit(20000) | Should -BeTrue -Because 'the picker ends when its dialog closes'
            $Opened.Output.Result
        }

        $start = Join-Path $TestDrive 'My Backups'
        New-Item -ItemType Directory -Path $start | Out-Null
        $backup = Join-Path $start 'Old PC 2026-11-30.hopover.7z'
        [IO.File]::WriteAllBytes($backup, [byte[]](1, 2, 3))
    }

    BeforeEach { $script:started = @() }

    AfterEach {
        foreach ($p in $script:started) { if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue } }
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
        Close-Picker $opened -Ok | Should -BeExactly $start
    }

    It 'prints the whole path of the Backup picked' {
        $opened = Open-Picker 'file' $start
        Close-Picker $opened $backup | Should -BeExactly $backup
    }
}
