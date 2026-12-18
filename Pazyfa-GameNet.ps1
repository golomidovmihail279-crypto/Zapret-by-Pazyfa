#requires -Version 5.1
<#
Pazyfa GameNet — lightweight GUI launcher for the read-only network diagnostics.
No administrator rights required. Does not modify Windows networking.
#>
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$scriptPath = Join-Path $PSScriptRoot 'tools\GameNetDiagnostics.ps1'
if (-not (Test-Path -LiteralPath $scriptPath)) {
    [System.Windows.Forms.MessageBox]::Show("Не найден файл tools\GameNetDiagnostics.ps1", "Pazyfa GameNet", 'OK', 'Error') | Out-Null
    exit 1
}

$form = New-Object System.Windows.Forms.Form
$form.Text = 'Pazyfa GameNet'
$form.StartPosition = 'CenterScreen'
$form.Size = New-Object System.Drawing.Size(620, 430)
$form.MinimumSize = New-Object System.Drawing.Size(620, 430)
$form.Font = New-Object System.Drawing.Font('Segoe UI', 10)

$title = New-Object System.Windows.Forms.Label
$title.Text = 'PAZYFA GAMENET'
$title.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 18)
$title.Location = New-Object System.Drawing.Point(22, 18)
$title.AutoSize = $true
$form.Controls.Add($title)

$hint = New-Object System.Windows.Forms.Label
$hint.Text = 'Проверка соединения с сервером DayZ'
$hint.Location = New-Object System.Drawing.Point(25, 60)
$hint.AutoSize = $true
$form.Controls.Add($hint)

$targetLabel = New-Object System.Windows.Forms.Label
$targetLabel.Text = 'IP или адрес игрового сервера:'
$targetLabel.Location = New-Object System.Drawing.Point(25, 102)
$targetLabel.AutoSize = $true
$form.Controls.Add($targetLabel)

$target = New-Object System.Windows.Forms.TextBox
$target.Location = New-Object System.Drawing.Point(25, 130)
$target.Size = New-Object System.Drawing.Size(550, 28)
$target.Anchor = 'Top,Left,Right'
$form.Controls.Add($target)

$load = New-Object System.Windows.Forms.CheckBox
$load.Text = 'Проверить задержку под нагрузкой (60 секунд)'
$load.Location = New-Object System.Drawing.Point(25, 174)
$load.AutoSize = $true
$load.Checked = $true
$form.Controls.Add($load)

$run = New-Object System.Windows.Forms.Button
$run.Text = 'Запустить диагностику'
$run.Location = New-Object System.Drawing.Point(25, 215)
$run.Size = New-Object System.Drawing.Size(210, 38)
$form.Controls.Add($run)

$status = New-Object System.Windows.Forms.Label
$status.Text = 'Готово к проверке. Настройки Windows не изменяются.'
$status.Location = New-Object System.Drawing.Point(25, 270)
$status.Size = New-Object System.Drawing.Size(550, 42)
$status.Anchor = 'Top,Left,Right'
$form.Controls.Add($status)

$openReports = New-Object System.Windows.Forms.Button
$openReports.Text = 'Открыть отчёты'
$openReports.Location = New-Object System.Drawing.Point(25, 325)
$openReports.Size = New-Object System.Drawing.Size(150, 34)
$form.Controls.Add($openReports)

$run.Add_Click({
    $hostName = $target.Text.Trim()
    if ([string]::IsNullOrWhiteSpace($hostName)) {
        [System.Windows.Forms.MessageBox]::Show('Введи IP или адрес сервера DayZ.', 'Pazyfa GameNet', 'OK', 'Warning') | Out-Null
        return
    }

    $argsList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $scriptPath, '-Target', $hostName, '-TraceRoute')
    if ($load.Checked) { $argsList += @('-MonitorSeconds', '60') } else { $argsList += @('-MonitorSeconds', '0') }

    $status.Text = 'Диагностика запущена. Следуй подсказкам в открывшемся окне PowerShell.'
    $run.Enabled = $false
    try {
        $process = Start-Process -FilePath 'powershell.exe' -ArgumentList $argsList -WorkingDirectory $PSScriptRoot -PassThru -Wait
        $status.Text = "Проверка завершена (код $($process.ExitCode)). Отчёты находятся в папке reports."
    }
    catch {
        $status.Text = "Не удалось запустить диагностику: $($_.Exception.Message)"
    }
    finally {
        $run.Enabled = $true
    }
})

$openReports.Add_Click({
    $reports = Join-Path $PSScriptRoot 'reports'
    if (-not (Test-Path -LiteralPath $reports)) { New-Item -ItemType Directory -Path $reports -Force | Out-Null }
    Start-Process explorer.exe -ArgumentList @($reports)
})

[void]$form.ShowDialog()
