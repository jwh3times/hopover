// What tests\Picker.Tests.ps1 and tests\Test-PickerInFront.ps1 read and do on the desktop:
// find lib\Picker.ps1's dialog, read its title and place, and press its buttons.
using System;
using System.Runtime.InteropServices;
using System.Text;

public static class PickerDesktop
{
    delegate bool EnumProc(IntPtr window, IntPtr data);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc proc, IntPtr data);
    [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr parent, EnumProc proc, IntPtr data);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window, out uint processId);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr window);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr window, StringBuilder name, int size);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr window, StringBuilder text, int size);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr SendMessage(IntPtr window, uint message, IntPtr w, string l);
    [DllImport("user32.dll")] static extern bool PostMessage(IntPtr window, uint message, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] static extern IntPtr GetDlgItem(IntPtr dialog, int id);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();

    static string ClassOf(IntPtr w) { var s = new StringBuilder(256); GetClassName(w, s, 256); return s.ToString(); }
    public static string TextOf(IntPtr w) { var s = new StringBuilder(512); GetWindowText(w, s, 512); return s.ToString(); }

    // The process's visible dialog window (class #32770), or zero.
    public static IntPtr FindDialog(uint processId)
    {
        IntPtr found = IntPtr.Zero;
        EnumWindows((w, d) => {
            uint p; GetWindowThreadProcessId(w, out p);
            if (p == processId && IsWindowVisible(w) && ClassOf(w) == "#32770") { found = w; return false; }
            return true;
        }, IntPtr.Zero);
        return found;
    }

    // Whether the window is above the other in the top-level z-order.
    public static bool IsAbove(IntPtr window, IntPtr other)
    {
        int i = 0, a = -1, b = -1;
        EnumWindows((w, d) => { if (w == window) a = i; if (w == other) b = i; i++; return true; }, IntPtr.Zero);
        return a >= 0 && b >= 0 && a < b;
    }

    // Types the path into the dialog's name box and presses its OK button. The name box is the
    // file dialog's combo box (cmb13) or the folder dialog's edit box (edt1).
    public static bool Choose(IntPtr dialog, string path)
    {
        IntPtr combo = GetDlgItem(dialog, 0x47C);
        IntPtr edit = IntPtr.Zero;
        if (combo != IntPtr.Zero)
            EnumChildWindows(combo, (w, d) => { if (ClassOf(w) == "Edit") { edit = w; return false; } return true; }, IntPtr.Zero);
        if (edit == IntPtr.Zero) edit = GetDlgItem(dialog, 0x480);
        if (edit == IntPtr.Zero) return false;
        SendMessage(edit, 0x000C, IntPtr.Zero, path); // WM_SETTEXT
        return Ok(dialog);
    }

    // Whether the dialog shows the folder: its address bar reads "Address: <path>" once it's there.
    public static bool Shows(IntPtr dialog, string path)
    {
        bool found = false;
        EnumChildWindows(dialog, (w, d) => {
            if (TextOf(w).EndsWith(path, StringComparison.OrdinalIgnoreCase)) { found = true; return false; }
            return true;
        }, IntPtr.Zero);
        return found;
    }

    public static bool Ok(IntPtr dialog) { return PostMessage(dialog, 0x0111, (IntPtr)1, IntPtr.Zero); } // WM_COMMAND IDOK
    public static bool Cancel(IntPtr dialog) { return PostMessage(dialog, 0x0111, (IntPtr)2, IntPtr.Zero); } // IDCANCEL
}
