# Clears Microsoft's first-run screens off the desktop and gives it a normal size.
# Has to run inside the desktop's own session.
$oobe = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\OOBE'
New-Item -Force $oobe | Out-Null
Set-ItemProperty $oobe DisablePrivacyExperience 1
# The image also leaves a WSL installer waiting for a key press.
Get-Process wsl, WindowsTerminal, WWAHost, UserOOBEBroker, WebExperienceHostApp, CloudExperienceHost* -ErrorAction SilentlyContinue | Stop-Process -Force
$edge = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'
New-Item -Force $edge | Out-Null
Set-ItemProperty $edge HideFirstRunExperience 1
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class Screen {
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
  public struct Mode {
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Device;
    public short Spec, Driver, Size, Extra; public int Fields;
    public int X, Y, Orientation, FixedOutput; public short Color, Duplex, YRes, TTOption, Collate;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Form;
    public short LogPixels; public int Bits, Width, Height, Flags, Hz, M1, M2, M3, M4, M5, M6, M7, M8;
  }
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool EnumDisplaySettingsW(string d, int i, ref Mode m);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int ChangeDisplaySettingsW(ref Mode m, int f);
  public static string Set(int w, int h) {
    var m = new Mode(); m.Size = (short)Marshal.SizeOf(typeof(Mode));
    var all = "";
    for (int i = 0; EnumDisplaySettingsW(null, i, ref m); i++) {
      if (m.Width == w && m.Height == h) return w + "x" + h + ": " + ChangeDisplaySettingsW(ref m, 0);
      if (!all.Contains(m.Width + "x" + m.Height)) all += m.Width + "x" + m.Height + " ";
    }
    return "not offered, only " + all;
  }
}
'@
"Screen $([Screen]::Set(1440, 900))"
