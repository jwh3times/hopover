# Pester 6 tests for lib\Picker.ps1, Windows' own dialogs behind Back up's Choose... and Restore's
# Choose file...: each has its title, prints the whole path picked, and prints nothing when cancelled,
# and Hopover.ps1's Get-PickedFolder and Get-PickedFile each open the right one.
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

        # Hopover.ps1's own picker functions, which the page's pick-folder and pick-file run.
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'Hopover.ps1'), [ref]$null, [ref]$null)
        $functions = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in 'Invoke-Picker', 'Get-PickedFolder', 'Get-PickedFile' }, $true)
        $hopoverPickers = "`$scriptDir = '$($root -replace "'", "''")'`n" + ((@($functions) | ForEach-Object { $_.Extent.Text }) -join "`n")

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
        Close-Picker $opened -OkIn $start | Should -BeExactly $start
    }

    It 'prints the whole path of the Backup picked' {
        $opened = Open-Picker 'file' $start
        Close-Picker $opened $backup | Should -BeExactly $backup
    }

    It 'opens "<title>" from Hopover.ps1''s <name>, which returns nothing when cancelled' -ForEach @(
        @{ name = 'Get-PickedFolder'; title = 'Where to save the Backup' }
        @{ name = 'Get-PickedFile'; title = 'Choose the Backup to restore' }
    ) {
        $ps = [PowerShell]::Create()
        try {
            [void]$ps.AddScript($hopoverPickers + "`n$name `$args[0]").AddArgument($start)
            $async = $ps.BeginInvoke()
            # Invoke-Picker's Windows PowerShell, a child of this one.
            $dialog = [IntPtr]::Zero
            $deadline = (Get-Date).AddSeconds(30)
            while ($dialog -eq [IntPtr]::Zero) {
                if ((Get-Date) -gt $deadline -or $async.IsCompleted) { throw "$name opened no dialog." }
                Start-Sleep -Milliseconds 200
                foreach ($child in @(Get-CimInstance Win32_Process -Filter "ParentProcessId = $PID")) {
                    $found = [PickerDesktop]::FindDialog([uint32]$child.ProcessId)
                    if ($found -ne [IntPtr]::Zero) { $dialog = $found; $process = Get-Process -Id $child.ProcessId; $script:started += @($process) }
                }
            }
            [PickerDesktop]::TextOf($dialog) | Should -BeExactly $title
            Close-Dialog $process { [void][PickerDesktop]::Cancel($dialog) }
            $async.AsyncWaitHandle.WaitOne(20000) | Should -BeTrue -Because "$name returns once its dialog closes"
            @($ps.EndInvoke($async) | Where-Object { $null -ne $_ }) | Should -BeNullOrEmpty
        } finally {
            $ps.Dispose()
        }
    }
}
