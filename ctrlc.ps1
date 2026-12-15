param([int]$TargetPid)
$sig = @"
using System;
using System.Runtime.InteropServices;
public static class K {
  [DllImport("kernel32.dll", SetLastError=true)] public static extern bool FreeConsole();
  [DllImport("kernel32.dll", SetLastError=true)] public static extern bool AttachConsole(uint pid);
  [DllImport("kernel32.dll", SetLastError=true)] public static extern bool SetConsoleCtrlHandler(IntPtr h, bool add);
  [DllImport("kernel32.dll", SetLastError=true)] public static extern bool GenerateConsoleCtrlEvent(uint evt, uint grp);
}
"@
Add-Type -TypeDefinition $sig
$p = Get-Process -Id $TargetPid -ErrorAction SilentlyContinue
if (-not $p) { "no such process $TargetPid"; exit 0 }
[K]::FreeConsole() | Out-Null
if (-not [K]::AttachConsole([uint32]$TargetPid)) { "AttachConsole failed: " + [Runtime.InteropServices.Marshal]::GetLastWin32Error(); exit 1 }
[K]::SetConsoleCtrlHandler([IntPtr]::Zero, $true) | Out-Null
$ok = [K]::GenerateConsoleCtrlEvent(0, 0)
$t0 = Get-Date
$exited = $p.WaitForExit(120000)
[K]::FreeConsole() | Out-Null
"Ctrl-C sent=$ok exited=$exited after $([int]((Get-Date)-$t0).TotalSeconds)s exitcode=$($p.ExitCode)"
