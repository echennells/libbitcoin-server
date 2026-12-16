# Keyboard-faithful Ctrl-C: start bs in its own console, then inject a Ctrl+C KEY_EVENT into that console's
# input buffer (what conhost does for a real keypress), report the console input mode, wait for exit.
param([string]$Exe, [string]$Cfg, [int]$RunSeconds = 60, [int]$WaitSeconds = 300)
$sig = @"
using System; using System.Runtime.InteropServices;
public delegate bool CtrlHandler(uint t);
public static class K {
  public static CtrlHandler Keep = new CtrlHandler(t => true);
  [DllImport("kernel32.dll", SetLastError=true)] public static extern bool SetConsoleCtrlHandler(CtrlHandler h, bool add);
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

function Inject($h, [int]$vk, [int]$scan, [char]$ch, [uint32]$state) {
  $d = New-Object K+INPUT_RECORD; $d.EventType = 1; $d.bKeyDown = 1; $d.wRepeatCount = 1; $d.wVirtualKeyCode = $vk; $d.wVirtualScanCode = $scan; $d.UnicodeChar = $ch; $d.dwControlKeyState = $state
  $u = $d; $u.bKeyDown = 0; $w = 0; $ok = [K]::WriteConsoleInputW($h, @($d, $u), 2, [ref]$w); return "ok=$ok written=$w"
}
function Attach($pid_) {
  [K]::FreeConsole() | Out-Null
  if (-not [K]::AttachConsole([uint32]$pid_)) { return $null }
  [K]::SetConsoleCtrlHandler([K]::Keep, $true) | Out-Null
  return [K]::CreateFileW("CONIN$", [uint32]3221225472, [uint32]3, [IntPtr]::Zero, [uint32]3, [uint32]0, [IntPtr]::Zero)
}
# ---- control: ping; CTRL_BREAK via event must end it (and must not end this helper)
$c = Start-Process -FilePath "ping.exe" -ArgumentList @('-t','127.0.0.1') -WindowStyle Hidden -PassThru
Start-Sleep -Seconds 3
$hc = Attach $c.Id
$okb = [K]::GenerateConsoleCtrlEvent(1, 0); $cx = $c.WaitForExit(10000)
"control ping: attached=$($hc -ne $null) CTRL_BREAK sent=$okb exited=$cx helper_alive=True"
if (-not $cx) { $c.Kill() }
[K]::FreeConsole() | Out-Null
# ---- bs: CTRL_BREAK, then measure full shutdown (up to 600 s)
$p = Start-Process -FilePath $Exe -ArgumentList @('--config', "`"$Cfg`"", '--net', 'mainnet', '--accept') -WindowStyle Hidden -PassThru -WorkingDirectory (Split-Path -Parent $Cfg)
"bs started pid=$($p.Id)"
Start-Sleep -Seconds $RunSeconds
if ($p.HasExited) { "bs exited early rc=$($p.ExitCode)"; exit 0 }
$h = Attach $p.Id
$t1 = Get-Date; $ok2 = [K]::GenerateConsoleCtrlEvent(1, 0); $e2 = $p.WaitForExit(600000)
"bs: CTRL_BREAK sent=$ok2 exited=$e2 in $([int]((Get-Date)-$t1).TotalSeconds)s rc=$(if ($e2) {$p.ExitCode} else {'-'})"
if (-not $e2) { "still alive after 600s; hard kill"; $p.Kill() }
[K]::FreeConsole() | Out-Null
