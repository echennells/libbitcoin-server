# Keyboard-faithful Ctrl-C: start bs in its own console, then inject a Ctrl+C KEY_EVENT into that console's
# input buffer (what conhost does for a real keypress), report the console input mode, wait for exit.
param([string]$Exe, [string]$Cfg, [int]$RunSeconds = 60, [int]$WaitSeconds = 300)
$sig = @"
using System; using System.Runtime.InteropServices;
public static class K {
  [DllImport("kernel32.dll", SetLastError=true)] public static extern bool FreeConsole();
  [DllImport("kernel32.dll", SetLastError=true)] public static extern bool AttachConsole(uint pid);
  [DllImport("kernel32.dll", SetLastError=true)] public static extern bool SetConsoleCtrlHandler(IntPtr h, bool add);
  [DllImport("kernel32.dll", SetLastError=true)] public static extern bool GenerateConsoleCtrlEvent(uint evt, uint grp);
  [DllImport("kernel32.dll", SetLastError=true, CharSet=CharSet.Unicode)] public static extern IntPtr CreateFileW(string name, uint access, uint share, IntPtr sa, uint disp, uint flags, IntPtr tmpl);
  [DllImport("kernel32.dll", SetLastError=true)] public static extern bool GetConsoleMode(IntPtr h, out uint mode);
  [StructLayout(LayoutKind.Explicit, Size=20)] public struct INPUT_RECORD {
    [FieldOffset(0)] public ushort EventType; [FieldOffset(4)] public int bKeyDown; [FieldOffset(8)] public ushort wRepeatCount;
    [FieldOffset(10)] public ushort wVirtualKeyCode; [FieldOffset(12)] public ushort wVirtualScanCode; [FieldOffset(14)] public char UnicodeChar; [FieldOffset(16)] public uint dwControlKeyState; }
  [DllImport("kernel32.dll", SetLastError=true, CharSet=CharSet.Unicode)] public static extern bool WriteConsoleInputW(IntPtr h, INPUT_RECORD[] recs, uint n, out uint written);
}
"@
Add-Type -TypeDefinition $sig
$p = Start-Process -FilePath $Exe -ArgumentList @('--config', "`"$Cfg`"", '--net', 'mainnet', '--accept') -WindowStyle Hidden -PassThru -WorkingDirectory (Split-Path -Parent $Cfg)
"started pid=$($p.Id)"
Start-Sleep -Seconds $RunSeconds
if ($p.HasExited) { "bs exited early rc=$($p.ExitCode)"; exit 0 }
[K]::FreeConsole() | Out-Null
if (-not [K]::AttachConsole([uint32]$p.Id)) { "AttachConsole failed " + [Runtime.InteropServices.Marshal]::GetLastWin32Error(); exit 1 }
[K]::SetConsoleCtrlHandler([IntPtr]::Zero, $true) | Out-Null
$h = [K]::CreateFileW("CONIN$", [uint32]3221225472, [uint32]3, [IntPtr]::Zero, [uint32]3, [uint32]0, [IntPtr]::Zero)
$mode = 0; $gm = [K]::GetConsoleMode($h, [ref]$mode)
"conin handle ok=$($h -ne [IntPtr]-1) mode=0x{0:x} processed_input=$(($mode -band 1) -ne 0) line_input=$(($mode -band 2) -ne 0)" -f $mode
$down = New-Object K+INPUT_RECORD; $down.EventType = 1; $down.bKeyDown = 1; $down.wRepeatCount = 1; $down.wVirtualKeyCode = 0x43; $down.wVirtualScanCode = 0x2e; $down.UnicodeChar = [char]3; $down.dwControlKeyState = 0x8
$up = $down; $up.bKeyDown = 0
$w = 0; $ok = [K]::WriteConsoleInputW($h, @($down, $up), 2, [ref]$w)
$t0 = Get-Date
"keyboard ctrl-c injected ok=$ok written=$w"
$exited = $p.WaitForExit($WaitSeconds * 1000)
"after keyboard ctrl-c: exited=$exited in $([int]((Get-Date)-$t0).TotalSeconds)s rc=$(if ($exited) {$p.ExitCode} else {'-'})"
if (-not $exited) {
  $ok2 = [K]::GenerateConsoleCtrlEvent(0, 0); $t1 = Get-Date
  $exited2 = $p.WaitForExit(120000)
  "after GenerateConsoleCtrlEvent(CTRL_C): sent=$ok2 exited=$exited2 in $([int]((Get-Date)-$t1).TotalSeconds)s rc=$(if ($exited2) {$p.ExitCode} else {'-'})"
  if (-not $exited2) { "still alive; hard kill"; $p.Kill() }
}
[K]::FreeConsole() | Out-Null
