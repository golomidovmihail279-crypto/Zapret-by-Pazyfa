# Pazyfa GameNet Repair GUI - Windows 10/11
# Each repair is user-triggered and requires administrator rights.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()
function Test-Admin {
  $id = [Security.Principal.WindowsIdentity]::GetCurrent()
  return (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}
$form = New-Object System.Windows.Forms.Form
$form.Text = 'Pazyfa GameNet - Repair'
$form.Size = New-Object System.Drawing.Size(760, 570)
$form.MinimumSize = New-Object System.Drawing.Size(700, 500)
$form.StartPosition = 'CenterScreen'
$title = New-Object System.Windows.Forms.Label
$title.Text = 'PAZYFA GAMENET - REPAIR'
$title.Font = New-Object System.Drawing.Font('Segoe UI', 17, [System.Drawing.FontStyle]::Bold)
$title.Location = New-Object System.Drawing.Point(18, 15)
$title.Size = New-Object System.Drawing.Size(650, 35)
$form.Controls.Add($title)
$note = New-Object System.Windows.Forms.Label
$note.Text = 'Выбирай ремонт вручную. Сетевые команды могут временно отключить интернет.'
$note.Location = New-Object System.Drawing.Point(20, 58)
$note.Size = New-Object System.Drawing.Size(700, 35)
$form.Controls.Add($note)
$status = New-Object System.Windows.Forms.Label
$status.Text = if (Test-Admin) { 'Права администратора: есть' } else { 'Права администратора: нет — ремонтные действия будут недоступны' }
$status.Location = New-Object System.Drawing.Point(20, 95)
$status.Size = New-Object System.Drawing.Size(700, 24)
$form.Controls.Add($status)
$log = New-Object System.Windows.Forms.TextBox
$log.Multiline = $true; $log.ReadOnly = $true; $log.ScrollBars = 'Vertical'
$log.Font = New-Object System.Drawing.Font('Consolas', 9)
$log.Location = New-Object System.Drawing.Point(20, 255)
$log.Size = New-Object System.Drawing.Size(700, 245)
$log.Anchor = 'Top,Bottom,Left,Right'
$form.Controls.Add($log)
function Add-Log([string]$message) { $log.AppendText(('[' + (Get-Date -Format 'HH:mm:ss') + '] ' + $message + [Environment]::NewLine)) }
function Invoke-Repair([string]$caption, [string]$warning, [scriptblock]$action, [bool]$reboot) {
  if (-not (Test-Admin)) { [void][System.Windows.Forms.MessageBox]::Show('Закрой программу и запусти BAT-файл от имени администратора.'); return }
  $answer = [System.Windows.Forms.MessageBox]::Show($warning, $caption, [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning)
  if ($answer -ne [System.Windows.Forms.DialogResult]::Yes) { Add-Log ($caption + ': отменено'); return }
  try {
    Add-Log ($caption + ': выполняется...')
    & $action 2>&1 | ForEach-Object { Add-Log ([string]$_) }
    Add-Log ($caption + ': команда завершена. Проверь подключение.')
    if ($reboot) { $status.Text = 'Для завершения сброса перезагрузи Windows.' }
  } catch { Add-Log ($caption + ': ОШИБКА: ' + $_.Exception.Message) }
}
$dns = New-Object System.Windows.Forms.Button; $dns.Text = 'Очистить DNS-кэш'; $dns.Location = New-Object System.Drawing.Point(20, 135); $dns.Size = New-Object System.Drawing.Size(205, 34); $form.Controls.Add($dns)
$dhcp = New-Object System.Windows.Forms.Button; $dhcp.Text = 'Обновить IP (DHCP)'; $dhcp.Location = New-Object System.Drawing.Point(245, 135); $dhcp.Size = New-Object System.Drawing.Size(205, 34); $form.Controls.Add($dhcp)
$winsock = New-Object System.Windows.Forms.Button; $winsock.Text = 'Сброс Winsock'; $winsock.Location = New-Object System.Drawing.Point(470, 135); $winsock.Size = New-Object System.Drawing.Size(205, 34); $form.Controls.Add($winsock)
$tcpip = New-Object System.Windows.Forms.Button; $tcpip.Text = 'Сброс TCP/IP'; $tcpip.Location = New-Object System.Drawing.Point(20, 185); $tcpip.Size = New-Object System.Drawing.Size(205, 34); $form.Controls.Add($tcpip)
$adapter = New-Object System.Windows.Forms.Button; $adapter.Text = 'Перезапустить Ethernet'; $adapter.Location = New-Object System.Drawing.Point(245, 185); $adapter.Size = New-Object System.Drawing.Size(205, 34); $form.Controls.Add($adapter)
$dns.Add_Click({ Invoke-Repair 'Очистка DNS-кэша' 'Очистить локальный DNS-кэш? Это безопасно, но не снизит ping в уже запущенной игре.' { Clear-DnsClientCache; ipconfig.exe /flushdns } $false })
$dhcp.Add_Click({ Invoke-Repair 'Обновление DHCP' 'Обновить IP-адрес через DHCP? Интернет может пропасть на несколько секунд. Не запускай во время игры или загрузки.' { ipconfig.exe /renew } $false })
$winsock.Add_Click({ Invoke-Repair 'Сброс Winsock' 'Сбросить каталог Winsock? Это может повлиять на VPN и сетевые программы. После выполнения нужна перезагрузка Windows.' { netsh.exe winsock reset } $true })
$tcpip.Add_Click({ Invoke-Repair 'Сброс TCP/IP' 'Сбросить настройки TCP/IP Windows? Это может затронуть пользовательские сетевые настройки. После выполнения нужна перезагрузка.' { netsh.exe int ip reset } $true })
$adapter.Add_Click({
  if (-not (Test-Admin)) { [void][System.Windows.Forms.MessageBox]::Show('Нужны права администратора.'); return }
  try {
    $up = Get-NetAdapter | Where-Object { $_.Status -eq 'Up' -and ($_.Name -match 'Ethernet' -or $_.InterfaceDescription -match 'Ethernet') } | Select-Object -First 1
    if (-not $up) { throw 'Активный Ethernet-адаптер не найден.' }
    $confirm = [System.Windows.Forms.MessageBox]::Show(('Перезапустить адаптер ' + $up.Name + '? Соединение оборвётся на несколько секунд.'), 'Перезапуск адаптера', [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning)
    if ($confirm -eq [System.Windows.Forms.DialogResult]::Yes) {
      Add-Log ('Перезапуск адаптера: ' + $up.Name)
      Restart-NetAdapter -Name $up.Name -Confirm:$false
      Add-Log 'Команда перезапуска отправлена.'
    }
  } catch { Add-Log ('Ошибка адаптера: ' + $_.Exception.Message) }
})
Add-Log 'Выбери нужное действие. Не выполняй все сбросы подряд без причины.'
Add-Log 'Программа не может восстановить пакеты, потерянные на линии МТС или маршруте игрового сервера.'
[void]$form.ShowDialog()
