# Start bs in its OWN new console (not the MSYS pty), wait, then send Ctrl-C and, if needed, Ctrl-Break into that console.
param([string]$Exe, [string]$Cfg, [int]$RunSeconds = 60)
$sig = @"
using System; using System.Runtime.InteropServices;
public static class K {
  [DllImport("kernel32.dll", SetLastError=true)] public static extern bool FreeConsole();
  [DllImport("kernel32.dll", SetLastError=true)] public static extern bool AttachConsole(uint pid);
  [DllImport("kernel32.dll", SetLastError=true)] public static extern bool SetConsoleCtrlHandler(IntPtr h, bool add);
  [DllImport("kernel32.dll", SetLastError=true)] public static extern bool GenerateConsoleCtrlEvent(uint evt, uint grp);
}
"@
Add-Type -TypeDefinition $sig
"exe=$Exe exists=$(Test-Path -LiteralPath $Exe) cfg=$Cfg exists=$(Test-Path -LiteralPath $Cfg) cwd=$PWD"
# Start-Process without -NoNewWindow gives a console app its own new console (conhost), like double-clicking it.
$p = Start-Process -FilePath $Exe -ArgumentList @('--config', "`"$Cfg`"", '--net', 'mainnet', '--accept') -WindowStyle Hidden -PassThru -WorkingDirectory (Split-Path -Parent $Cfg)
"started pid=$($p.Id)"
Start-Sleep -Seconds $RunSeconds
if ($p.HasExited) { "bs exited early rc=$($p.ExitCode)"; exit 0 }
[K]::FreeConsole() | Out-Null
if (-not [K]::AttachConsole([uint32]$p.Id)) { "AttachConsole failed " + [Runtime.InteropServices.Marshal]::GetLastWin32Error(); exit 1 }
[K]::SetConsoleCtrlHandler([IntPtr]::Zero, $true) | Out-Null
$t0 = Get-Date
$ok = [K]::GenerateConsoleCtrlEvent(0, 0)     # CTRL_C_EVENT to all in this console
$exited = $p.WaitForExit(90000)
"ctrl-c sent=$ok exited=$exited after $([int]((Get-Date)-$t0).TotalSeconds)s rc=$(if ($exited) {$p.ExitCode} else {'-'})"
if (-not $exited) {
  $ok2 = [K]::GenerateConsoleCtrlEvent(1, 0)  # CTRL_BREAK_EVENT
  $exited2 = $p.WaitForExit(90000)
  "ctrl-break sent=$ok2 exited=$exited2 after $([int]((Get-Date)-$t0).TotalSeconds)s rc=$(if ($exited2) {$p.ExitCode} else {'-'})"
  if (-not $exited2) { $p.Kill(); "hard killed" }
}
[K]::FreeConsole() | Out-Null
