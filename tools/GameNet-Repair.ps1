# Pazyfa GameNet Repair - Windows 10/11
# Conservative repair actions. Run as Administrator.
$ErrorActionPreference = 'Stop'
function Test-Admin {
  $id = [Security.Principal.WindowsIdentity]::GetCurrent()
  (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}
if (-not (Test-Admin)) {
  Write-Host "Run this script as Administrator." -ForegroundColor Yellow
  Read-Host "Press Enter to exit"; exit 1
}
Write-Host ""
Write-Host "PAZYFA GAMENET - REPAIR"
Write-Host "1. Flush DNS cache (safe; does not lower established-game ping)"
Write-Host "2. Reset Winsock (may fix broken Windows network stack; reboot required)"
Write-Host "3. Show adapter and TCP settings (read-only)"
Write-Host "0. Exit"
$choice = Read-Host "Choose"
switch ($choice) {
  '1' {
    Clear-DnsClientCache
    Write-Host "DNS cache flushed." -ForegroundColor Green
  }
  '2' {
    Write-Host "This resets Winsock catalog and can affect VPN/security networking software."
    $confirm = Read-Host "Type RESET to continue"
    if ($confirm -ceq 'RESET') {
      netsh winsock reset
      Write-Host "If reset succeeded, restart Windows." -ForegroundColor Yellow
    } else { Write-Host "Cancelled." }
  }
  '3' {
    Get-NetAdapter | Format-Table Name, Status, LinkSpeed, InterfaceDescription -AutoSize
    netsh int tcp show global
  }
  default { Write-Host "No changes made." }
}
Read-Host "Press Enter to close"
