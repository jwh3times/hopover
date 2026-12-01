<#
.SYNOPSIS
    A stand-in for the browser in tests\Test-PickerInFront.ps1: a window with a Choose... button
    for a person to click, in a process of its own.

.DESCRIPTION
    A click on Choose... writes click-<n> in -Dir; the check, another process as Hopover's server
    is, then starts the picker, and writes next-<n> when round n is over. After -Rounds rounds
    the window closes. A person's click matters: Windows' foreground lock follows real input, so
    only after one does the picker meet the lock that the page's click sets.
#>
[CmdletBinding(PositionalBinding = $false)]
param(
    [Parameter(Mandatory = $true)][string]$Dir,
    [Parameter(Mandatory = $true)][int]$Rounds
)

Add-Type -AssemblyName System.Windows.Forms
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class StubBrowser
{
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window, IntPtr processId);
    [DllImport("user32.dll")] static extern bool AttachThreadInput(uint thread, uint to, bool attach);
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr window);
    [DllImport("user32.dll")] static extern bool BringWindowToTop(IntPtr window);
    [DllImport("kernel32.dll")] static extern uint GetCurrentThreadId();

    // Comes to the front between rounds, so the next click is easy to find.
    public static void TakeForeground(IntPtr window)
    {
        uint current = GetWindowThreadProcessId(GetForegroundWindow(), IntPtr.Zero);
        uint me = GetCurrentThreadId();
        bool attached = current != 0 && current != me && AttachThreadInput(me, current, true);
        BringWindowToTop(window);
        SetForegroundWindow(window);
        if (attached) AttachThreadInput(me, current, false);
    }
}
'@

$script:round = 1
$font = { param($size) New-Object System.Drawing.Font('Segoe UI', $size) }
$form = New-Object System.Windows.Forms.Form -Property @{ Text = 'Hopover test browser'; Width = 700; Height = 400; StartPosition = 'CenterScreen' }
$label = New-Object System.Windows.Forms.Label -Property @{ Dock = 'Top'; Height = 120; TextAlign = 'MiddleCenter'; Font = (& $font 14) }
$button = New-Object System.Windows.Forms.Button -Property @{ Text = 'Choose...'; Width = 260; Height = 80; Left = 210; Top = 160; Font = (& $font 16) }
$form.Controls.Add($button)
$form.Controls.Add($label)
function Set-Prompt { $label.Text = "Round $script:round of ${Rounds}: click Choose...`n(a dialog opens; leave it, it closes itself)" }
Set-Prompt

$button.add_Click({
        $button.Enabled = $false
        $label.Text = 'Waiting for the dialog...'
        [IO.File]::WriteAllText((Join-Path $Dir "click-$script:round"), '')
    })
$timer = New-Object System.Windows.Forms.Timer -Property @{ Interval = 200 }
$timer.add_Tick({
        if (-not (Test-Path -LiteralPath (Join-Path $Dir "next-$script:round"))) { return }
        $script:round++
        if ($script:round -gt $Rounds) { $form.Close(); return }
        Set-Prompt
        $button.Enabled = $true
        [StubBrowser]::TakeForeground($form.Handle)
    })
$form.add_Shown({
        [IO.File]::WriteAllText((Join-Path $Dir 'window'), [string]$form.Handle)
        [StubBrowser]::TakeForeground($form.Handle)
        $timer.Start()
    })
[System.Windows.Forms.Application]::Run($form)
