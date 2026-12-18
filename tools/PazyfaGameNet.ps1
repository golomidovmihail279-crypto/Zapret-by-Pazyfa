# Pazyfa GameNet - Windows 10/11 GUI
# Read-only network diagnostics. No DNS, route, firewall, registry or driver changes.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$form = New-Object System.Windows.Forms.Form
$form.Text = 'Pazyfa GameNet'
$form.Size = New-Object System.Drawing.Size(820, 620)
$form.StartPosition = 'CenterScreen'
$form.MinimumSize = New-Object System.Drawing.Size(720, 540)

$title = New-Object System.Windows.Forms.Label
$title.Text = 'PAZYFA GAMENET  |  Stability + Ping'
$title.Font = New-Object System.Drawing.Font('Segoe UI', 16, [System.Drawing.FontStyle]::Bold)
$title.Location = New-Object System.Drawing.Point(18, 14)
$title.Size = New-Object System.Drawing.Size(760, 34)
$form.Controls.Add($title)

$hint = New-Object System.Windows.Forms.Label
$hint.Text = 'Enter the DayZ server IP/hostname. The test does not change Windows settings.'
$hint.Location = New-Object System.Drawing.Point(20, 58)
$hint.Size = New-Object System.Drawing.Size(760, 24)
$form.Controls.Add($hint)

$target = New-Object System.Windows.Forms.TextBox
$target.Location = New-Object System.Drawing.Point(20, 88)
$target.Size = New-Object System.Drawing.Size(520, 28)
$target.Text = '1.1.1.1'
$form.Controls.Add($target)

$run = New-Object System.Windows.Forms.Button
$run.Text = 'Run stability test'
$run.Location = New-Object System.Drawing.Point(555, 86)
$run.Size = New-Object System.Drawing.Size(230, 32)
$form.Controls.Add($run)

$status = New-Object System.Windows.Forms.Label
$status.Text = 'Ready'
$status.Location = New-Object System.Drawing.Point(20, 130)
$status.Size = New-Object System.Drawing.Size(760, 24)
$form.Controls.Add($status)

$output = New-Object System.Windows.Forms.TextBox
$output.Location = New-Object System.Drawing.Point(20, 160)
$output.Size = New-Object System.Drawing.Size(755, 370)
$output.Multiline = $true
$output.ReadOnly = $true
$output.ScrollBars = 'Vertical'
$output.Font = New-Object System.Drawing.Font('Consolas', 9)
$output.Anchor = 'Top,Bottom,Left,Right'
$form.Controls.Add($output)

$save = New-Object System.Windows.Forms.Button
$save.Text = 'Save report'
$save.Location = New-Object System.Drawing.Point(20, 545)
$save.Size = New-Object System.Drawing.Size(130, 30)
$save.Anchor = 'Bottom,Left'
$output.Anchor = 'Top,Bottom,Left,Right'
$form.Controls.Add($output)
$form.Controls.Add($save)

$script:reportText = ''
$run.Add_Click({
    $hostName = $target.Text.Trim()
    if ([string]::IsNullOrWhiteSpace($hostName)) {
        [System.Windows.Forms.MessageBox]::Show('Enter the game server IP or hostname.') | Out-Null
        return
    }
    $run.Enabled = $false
    $status.Text = 'Testing...'
    $output.Clear()
    $form.Refresh()
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add('Pazyfa GameNet report - ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))
    $lines.Add('Game target: ' + $hostName)
    $lines.Add('Control target: 1.1.1.1 (Cloudflare)')
    $lines.Add('')
    try {
        $adapter = Get-NetIPConfiguration | Where-Object { $_.NetAdapter.Status -eq 'Up' -and $_.IPv4DefaultGateway } | Select-Object -First 1
        $gateway = $null
        if ($adapter) {
            $gateway = $adapter.IPv4DefaultGateway.NextHop
            $netAdapter = Get-NetAdapter -InterfaceIndex $adapter.InterfaceIndex -ErrorAction SilentlyContinue
            $lines.Add('Adapter: ' + $adapter.InterfaceAlias)
            if ($netAdapter) {
                $lines.Add('Connection: ' + $netAdapter.Status + ' | media: ' + $netAdapter.MediaType + ' | link speed: ' + $netAdapter.LinkSpeed)
                $lines.Add('Adapter: ' + $netAdapter.InterfaceDescription)
            }
            $lines.Add('IPv4: ' + (($adapter.IPv4Address.IPAddress -join ', ')))
            $lines.Add('Gateway: ' + $gateway)
            $lines.Add('DNS: ' + (($adapter.DnsServer.ServerAddresses -join ', ')))
        } else {
            $lines.Add('Adapter/gateway: not detected')
        }
        $lines.Add('')
        foreach ($item in @(@{Name='Router'; Host=$gateway}, @{Name='Internet control'; Host='1.1.1.1'}, @{Name='Game server'; Host=$hostName})) {
            if (-not $item.Host) { continue }
            $lines.Add('--- ' + $item.Name + ': ' + $item.Host + ' ---')
            $samples = @()
            for ($i=1; $i -le 25; $i++) {
                try {
                    $reply = Test-Connection -ComputerName $item.Host -Count 1 -Quiet:$false -ErrorAction Stop | Select-Object -First 1
                    if ($reply.StatusCode -eq 0) { $samples += [double]$reply.ResponseTime }
                } catch {}
                [System.Windows.Forms.Application]::DoEvents()
            }
            if ($samples.Count -gt 0) {
                $sorted = @($samples | Sort-Object)
                $avg = [math]::Round(($samples | Measure-Object -Average).Average, 1)
                $min = [math]::Round(($samples | Measure-Object -Minimum).Minimum, 1)
                $max = [math]::Round(($samples | Measure-Object -Maximum).Maximum, 1)
                $loss = [math]::Round((25 - $samples.Count) / 25 * 100, 1)
                $p95Index = [math]::Max(0, [math]::Ceiling($sorted.Count * .95) - 1)
                $p95 = $sorted[$p95Index]
                $diffs = @()
                for ($j=1; $j -lt $samples.Count; $j++) { $diffs += [math]::Abs($samples[$j] - $samples[$j-1]) }
                $jitter = if ($diffs.Count) { [math]::Round(($diffs | Measure-Object -Average).Average, 1) } else { 0 }
                $lines.Add("Replies: $($samples.Count)/25 | loss: $loss% | avg: $avg ms | min: $min ms | max: $max ms | p95: $p95 ms | approx jitter: $jitter ms")
            } else {
                $lines.Add('No ICMP replies. This may mean ICMP is blocked; it does not prove the game server is offline.')
            }
            $lines.Add('')
        }
        try {
            $resolved = [System.Net.Dns]::GetHostAddresses($hostName) | ForEach-Object { $_.IPAddressToString }
            $lines.Add('Game host DNS resolution: ' + ($resolved -join ', '))
        } catch {
            $lines.Add('Game host DNS resolution: failed - ' + $_.Exception.Message)
        }
        $lines.Add('')
        $lines.Add('Route trace (up to 12 hops):')
        try {
            $trace = Test-NetConnection -ComputerName $hostName -TraceRoute -Hops 12 -WarningAction SilentlyContinue
            if ($trace.TraceRoute) { $lines.Add(($trace.TraceRoute | ForEach-Object { '  ' + $_ }) -join [Environment]::NewLine) }
            else { $lines.Add('  No route hops returned.') }
        } catch { $lines.Add('  Trace route unavailable: ' + $_.Exception.Message) }
        $lines.Add('')
        $lines.Add('Interpretation:')
        $lines.Add('- Router loss/latency points to the local link or router. Since this PC is wired, check the Ethernet cable, port and router.')
        $lines.Add('- Clean router + poor game target suggests the route beyond the home router, ISP path, or server.')
        $lines.Add('- ICMP tests are indicators, not a direct measurement of DayZ UDP traffic.')
        $lines.Add('- Compare the game target with 1.1.1.1. ICMP may be filtered or rate-limited.')
        $lines.Add('- If ping rises during downloads, router QoS/SQM may help; DNS changes do not lower established-session game ping.')
        $lines.Add('')
        $lines.Add('No network settings were changed.')
    } catch {
        $lines.Add('Diagnostic error: ' + $_.Exception.Message)
    }
    $script:reportText = $lines -join [Environment]::NewLine
    $output.Text = $script:reportText
    $status.Text = 'Test complete'
    $run.Enabled = $true
})
$save.Add_Click({
    if (-not $script:reportText) { return }
    $dialog = New-Object System.Windows.Forms.SaveFileDialog
    $dialog.Filter = 'Text report (*.txt)|*.txt'
    $dialog.FileName = 'Pazyfa-GameNet-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.txt'
    if ($dialog.ShowDialog() -eq 'OK') {
        [System.IO.File]::WriteAllText($dialog.FileName, $script:reportText, [System.Text.Encoding]::UTF8)
        $status.Text = 'Report saved'
    }
})
[void]$form.ShowDialog()
