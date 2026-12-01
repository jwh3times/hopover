<#
.SYNOPSIS
    Checks by hand that lib\Picker.ps1's dialogs open in front of the browser: two clicks, one
    for the folder dialog (Back up's Choose...) and one for the file dialog (Restore's Choose file...).

.DESCRIPTION
    The page's click leaves the browser in the foreground, holding the last real input, and
    Windows' foreground lock then keeps any other process from activating its window. Only a
    person's click sets that up: input a script makes doesn't, so without one the dialog comes
    to the front whether the fix is there or not. Hence a check by hand, not a test.

    tests\fixtures\Stub-Browser.ps1 stands in for the browser, in a process of its own; this
    script, another process as Hopover's server is, starts the picker when Choose... is clicked
    there, then reports whether the dialog took the foreground, and cancels it. It prints a PASS:
    or FAIL: line for each dialog and exits 1 if any failed.

        powershell -NoProfile -File tests\Test-PickerInFront.ps1
#>
[CmdletBinding(PositionalBinding = $false)]
param(
    # The picker to check; another copy, to see the check fail on a broken one.
    [string]$Picker
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
if (-not $Picker) { $Picker = Join-Path $root 'lib\Picker.ps1' }
Add-Type -Path (Join-Path $root 'tests\fixtures\PickerDesktop.cs')
$exe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$kinds = @('folder', 'file')
$dir = Join-Path ([IO.Path]::GetTempPath()) ('hopover-picker-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $dir | Out-Null

Write-Host 'A window titled "Hopover test browser" opens: click Choose... in it once for each round.'
$browser = Start-Process $exe -PassThru -ArgumentList '-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden',
    '-File', "`"$(Join-Path $root 'tests\fixtures\Stub-Browser.ps1')`"", '-Dir', "`"$dir`"", '-Rounds', $kinds.Count
$failed = $false
try {
    for ($i = 1; $i -le $kinds.Count; $i++) {
        $kind = $kinds[$i - 1]
        while (-not (Test-Path -LiteralPath (Join-Path $dir "click-$i"))) {
            if ($browser.HasExited) { throw 'The test browser was closed before the check ended.' }
            Start-Sleep -Milliseconds 50
        }
        $browserWindow = [IntPtr][long](Get-Content -LiteralPath (Join-Path $dir 'window'))

        $info = New-Object System.Diagnostics.ProcessStartInfo -Property @{
            FileName = $exe; UseShellExecute = $false; RedirectStandardOutput = $true; CreateNoWindow = $true
            Arguments = "-NoProfile -STA -ExecutionPolicy Bypass -File `"$Picker`" -Kind $kind"
        }
        $info.EnvironmentVariables['HOPOVER_PICK_START'] = $env:USERPROFILE
        $process = [System.Diagnostics.Process]::Start($info)
        try {
            $dialog = [IntPtr]::Zero
            $deadline = (Get-Date).AddSeconds(30)
            while ($dialog -eq [IntPtr]::Zero) {
                if ((Get-Date) -gt $deadline -or $process.HasExited) { throw "The $kind picker opened no dialog." }
                Start-Sleep -Milliseconds 100
                $dialog = [PickerDesktop]::FindDialog([uint32]$process.Id)
            }
            Start-Sleep -Milliseconds 1500
            $foreground = [PickerDesktop]::GetForegroundWindow()
            $title = [PickerDesktop]::TextOf($dialog)
            if ($foreground -eq $dialog -and [PickerDesktop]::IsAbove($dialog, $browserWindow)) {
                Write-Host "PASS: the $kind dialog, '$title', opened in front of the browser" -ForegroundColor Green
            } else {
                Write-Host "FAIL: the $kind dialog, '$title', opened behind '$([PickerDesktop]::TextOf($foreground))'" -ForegroundColor Red
                $failed = $true
            }
            [void][PickerDesktop]::Cancel($dialog)
            [void]$process.WaitForExit(15000)
        } finally {
            if (-not $process.HasExited) { Stop-Process -Id $process.Id -Force }
        }
        [IO.File]::WriteAllText((Join-Path $dir "next-$i"), '')
    }
} finally {
    Start-Sleep -Milliseconds 500
    if (-not $browser.HasExited) { Stop-Process -Id $browser.Id -Force }
    Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
}
if ($failed) { exit 1 }
