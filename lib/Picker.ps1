<#
.SYNOPSIS
    Windows' own dialog, in front of the browser, for where to save a Backup (-Kind folder) or the
    Backup to restore (-Kind file). Prints the path chosen, or nothing when it's cancelled.

.DESCRIPTION
    Invoke-Picker in Hopover.ps1 runs it in a Windows PowerShell of its own, since the dialogs
    need a single-threaded apartment, with the folder to start in as HOPOVER_PICK_START.

    The page's click went to the browser, so Windows' foreground lock keeps this process, which
    the user never touched, from activating its window: the dialog would open behind the browser.
    For a moment the picker joins the input of the browser's thread, which lets it take the
    foreground for its owner window. The owner is shown TopMost (one transparent pixel), so the
    dialog stays above the browser even if Windows refuses.

    Windows PowerShell's FolderBrowserDialog is the old folder tree, titled "Browse For Folder"
    whatever it's given, so the folder dialog is the newer one (IFileOpenDialog, picking folders),
    which takes a title.
#>
[CmdletBinding(PositionalBinding = $false)]
param(
    [Parameter(Mandatory = $true)][ValidateSet('folder', 'file')][string]$Kind
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

namespace HopoverPicker
{
    public static class Foreground
    {
        [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window, IntPtr processId);
        [DllImport("user32.dll")] static extern bool AttachThreadInput(uint thread, uint to, bool attach);
        [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr window);
        [DllImport("kernel32.dll")] static extern uint GetCurrentThreadId();

        // Takes the foreground for the window, joining the foreground thread's input while it does.
        public static bool Take(IntPtr window)
        {
            uint current = GetWindowThreadProcessId(GetForegroundWindow(), IntPtr.Zero);
            uint me = GetCurrentThreadId();
            bool attached = current != 0 && current != me && AttachThreadInput(me, current, true);
            try { return SetForegroundWindow(window); }
            finally { if (attached) AttachThreadInput(me, current, false); }
        }
    }

    [ComImport, Guid("43826d1e-e718-42ee-bc55-a1e261c37bfe"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IShellItem
    {
        void BindToHandler(IntPtr bindContext, ref Guid handler, ref Guid iid, out IntPtr result);
        void GetParent(out IShellItem parent);
        void GetDisplayName(uint form, [MarshalAs(UnmanagedType.LPWStr)] out string name);
    }

    // IFileDialog, up to GetResult: the methods called here and those before them in its vtable.
    [ComImport, Guid("42f85136-db7e-439c-85f1-e4075d135fc8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IFileDialog
    {
        [PreserveSig] int Show(IntPtr owner);
        void SetFileTypes(uint count, IntPtr types);
        void SetFileTypeIndex(uint index);
        void GetFileTypeIndex(out uint index);
        void Advise(IntPtr events, out uint cookie);
        void Unadvise(uint cookie);
        void SetOptions(uint options);
        void GetOptions(out uint options);
        void SetDefaultFolder(IShellItem folder);
        void SetFolder(IShellItem folder);
        void GetFolder(out IShellItem folder);
        void GetCurrentSelection(out IShellItem item);
        void SetFileName([MarshalAs(UnmanagedType.LPWStr)] string name);
        void GetFileName([MarshalAs(UnmanagedType.LPWStr)] out string name);
        void SetTitle([MarshalAs(UnmanagedType.LPWStr)] string title);
        void SetOkButtonLabel([MarshalAs(UnmanagedType.LPWStr)] string label);
        void SetFileNameLabel([MarshalAs(UnmanagedType.LPWStr)] string label);
        void GetResult(out IShellItem item);
    }

    [ComImport, Guid("DC1C5A9C-E88A-4dde-A5A1-60F82A20AEF7")]
    class FileOpenDialog { }

    public static class FolderDialog
    {
        [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
        static extern void SHCreateItemFromParsingName(string path, IntPtr bindContext, ref Guid iid, out IShellItem item);

        const uint PickFolders = 0x20, ForceFileSystem = 0x40, NoChangeDir = 0x8, PathMustExist = 0x800;
        const uint FileSysPath = 0x80058000; // SIGDN_FILESYSPATH
        const int Cancelled = unchecked((int)0x800704C7); // HRESULT_FROM_WIN32(ERROR_CANCELLED)

        // The folder picked, or null when the dialog is cancelled.
        public static string Pick(IntPtr owner, string title, string start)
        {
            var dialog = (IFileDialog)new FileOpenDialog();
            try
            {
                uint options;
                dialog.GetOptions(out options);
                dialog.SetOptions(options | PickFolders | ForceFileSystem | NoChangeDir | PathMustExist);
                dialog.SetTitle(title);
                if (!string.IsNullOrEmpty(start))
                {
                    Guid iid = typeof(IShellItem).GUID;
                    IShellItem folder;
                    SHCreateItemFromParsingName(start, IntPtr.Zero, ref iid, out folder);
                    dialog.SetFolder(folder);
                }
                int hr = dialog.Show(owner);
                if (hr == Cancelled) return null;
                Marshal.ThrowExceptionForHR(hr);
                IShellItem item;
                dialog.GetResult(out item);
                string path;
                item.GetDisplayName(FileSysPath, out path);
                return path;
            }
            finally { Marshal.ReleaseComObject(dialog); }
        }
    }
}
'@

$start = $env:HOPOVER_PICK_START
if (-not ($start -and (Test-Path -LiteralPath $start -PathType Container))) { $start = $null }

# The dialog's owner: one transparent pixel, TopMost, in the foreground.
$owner = New-Object System.Windows.Forms.Form -Property @{
    TopMost = $true; ShowInTaskbar = $false; FormBorderStyle = 'None'; Opacity = 0
    StartPosition = 'CenterScreen'; Width = 1; Height = 1
}
$owner.Show()
[void][HopoverPicker.Foreground]::Take($owner.Handle)

try {
    if ($Kind -eq 'folder') {
        $path = [HopoverPicker.FolderDialog]::Pick($owner.Handle, 'Where to save the Backup', $start)
    } else {
        $dialog = New-Object System.Windows.Forms.OpenFileDialog -Property @{
            Title = 'Choose the Backup to restore'; CheckFileExists = $true
            Filter = 'Hopover Backups|*.hopover.7z;*.hopover.7z.001|7-Zip files|*.7z;*.7z.001|All files|*.*'
        }
        if ($start) { $dialog.InitialDirectory = $start }
        $path = if ($dialog.ShowDialog($owner) -eq 'OK') { $dialog.FileName } else { $null }
    }
    if ($path) {
        [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
        [Console]::Out.Write($path)
    }
} finally {
    $owner.Close()
}
