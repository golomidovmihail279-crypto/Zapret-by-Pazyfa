#requires -Version 5.1
<#
.SYNOPSIS
  Audits Windows network settings for gaming and offers an optional RSS change.
.DESCRIPTION
  Default mode is read-only. OptimizeRss only enables Receive Side Scaling
  when the selected physical adapter supports it and it is currently disabled.
  The original state is backed up and can be restored with RestoreRss.
  RSS changes may briefly restart the network adapter and disconnect the user.
#>
[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
param(
    [ValidateSet('Audit', 'OptimizeRss', 'RestoreRss')]
    [string]$Mode = 'Audit',

    [string]$InterfaceAlias,

    [string]$Target,

    [ValidateRange(1, 100)]
    [int]$PingCount = 15
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$backupDirectory = Join-Path $env:LOCALAPPDATA 'Zapret-by-Pazyfa\backups'
$backupPath = Join-Path $backupDirectory 'rss-backup.json'

function Test-IsAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = [Security.Principal.WindowsPrincipal]::new($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-SelectedPhysicalAdapter {
    $adapters = @(Get-NetAdapter -Physical -ErrorAction Stop |
        Where-Object { $_.Status -eq 'Up' })

    if ($adapters.Count -eq 0) {
        Write-Host 'No active physical network adapter was found.' -ForegroundColor Yellow
        return $null
    }

    if (-not [string]::IsNullOrWhiteSpace($InterfaceAlias)) {
        $selected = $adapters |
            Where-Object { $_.Name -eq $InterfaceAlias } |
            Select-Object -First 1

        if ($null -eq $selected) {
            Write-Host "Active adapter '$InterfaceAlias' was not found." -ForegroundColor Red
            $adapters | Format-Table Name, InterfaceDescription, LinkSpeed, Status -AutoSize
            return $null
        }

        return $selected
    }

    if ($adapters.Count -eq 1) {
        return $adapters[0]
    }

    Write-Host 'More than one physical adapter is active. Choose one with -InterfaceAlias:' -ForegroundColor Yellow
    Write-Host ($adapters | Format-Table Name, InterfaceDescription, LinkSpeed, Status -AutoSize | Out-String)
    return $null
}

function Get-PingSummary {
    param(
        [Parameter(Mandatory = $true)]
        [string]$HostName,

        [Parameter(Mandatory = $true)]
        [ValidateRange(1, 100)]
        [int]$Count
    )

    try {
        $addresses = @([System.Net.Dns]::GetHostAddresses($HostName))
    }
    catch {
        return [pscustomobject]@{
            Host = $HostName
            Address = 'DNS failed'
            Received = 0
            Sent = $Count
            LossPercent = 100
            MinMs = $null
            AvgMs = $null
            MaxMs = $null
            JitterEstimateMs = $null
            Note = $_.Exception.Message
        }
    }

    $address = $addresses |
        Where-Object { $_.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork } |
        Select-Object -First 1

    if ($null -eq $address) {
        $address = $addresses | Select-Object -First 1
    }

    $ping = [System.Net.NetworkInformation.Ping]::new()
    $times = [System.Collections.Generic.List[double]]::new()

    try {
        for ($i = 1; $i -le $Count; $i++) {
            try {
                $reply = $ping.Send($address, 1200)
                if ($reply.Status -eq [System.Net.NetworkInformation.IPStatus]::Success) {
                    $null = $times.Add([double]$reply.RoundtripTime)
                }
            }
            catch {
                # A timeout or ICMP error is counted as a missed reply.
            }

            if ($i -lt $Count) {
                Start-Sleep -Milliseconds 200
            }
        }
    }
    finally {
        $ping.Dispose()
    }

    $received = $times.Count
    $loss = [math]::Round((($Count - $received) / [double]$Count) * 100, 1)
    $minimum = $null
    $average = $null
    $maximum = $null
    $jitter = $null

    if ($received -gt 0) {
        $measure = $times | Measure-Object -Average -Minimum -Maximum
        $minimum = [math]::Round($measure.Minimum, 1)
        $average = [math]::Round($measure.Average, 1)
        $maximum = [math]::Round($measure.Maximum, 1)

        if ($received -gt 1) {
            $differences = [System.Collections.Generic.List[double]]::new()
            for ($i = 1; $i -lt $times.Count; $i++) {
                $null = $differences.Add([math]::Abs($times[$i] - $times[$i - 1]))
            }
            $jitter = [math]::Round(($differences | Measure-Object -Average).Average, 1)
        }
    }

    return [pscustomobject]@{
        Host = $HostName
        Address = $address.IPAddressToString
        Received = $received
        Sent = $Count
        LossPercent = $loss
        MinMs = $minimum
        AvgMs = $average
        MaxMs = $maximum
        JitterEstimateMs = $jitter
        Note = 'ICMP may be filtered or deprioritized by a router or server.'
    }
}

function Get-BackupRecords {
    if (-not (Test-Path -LiteralPath $backupPath)) {
        return @()
    }

    $raw = Get-Content -LiteralPath $backupPath -Raw -ErrorAction Stop
    if ([string]::IsNullOrWhiteSpace($raw)) {
        return @()
    }

    $parsed = ConvertFrom-Json -InputObject $raw -ErrorAction Stop
    return @($parsed)
}

function Save-BackupRecords {
    param([object[]]$Records)

    if (-not (Test-Path -LiteralPath $backupDirectory)) {
        $null = New-Item -ItemType Directory -Path $backupDirectory -Force
    }

    $json = ConvertTo-Json -InputObject @($Records) -Depth 5
    [System.IO.File]::WriteAllText(
        $backupPath,
        $json,
        [System.Text.UTF8Encoding]::new($false)
    )
}

if ($Mode -ne 'Audit' -and -not (Test-IsAdministrator)) {
    Write-Host 'Run PowerShell as Administrator for RSS changes. Audit mode does not require elevation.' -ForegroundColor Red
    exit 2
}

Write-Host ''
Write-Host '=== Pazyfa GameNet Optimizer ===' -ForegroundColor Cyan
Write-Host "Mode: $Mode"
Write-Host 'Default behavior is read-only. No DNS, routes, firewall, MTU, or TCP tuning values are changed.'
Write-Host ''

if ($Mode -eq 'RestoreRss') {
    $records = @(Get-BackupRecords)
    $pending = @($records | Where-Object { $_.Restored -ne $true })

    if ($pending.Count -eq 0) {
        Write-Host 'There are no pending RSS backups to restore.' -ForegroundColor Yellow
        exit 0
    }

    if (-not [string]::IsNullOrWhiteSpace($InterfaceAlias)) {
        $pending = @($pending | Where-Object { $_.InterfaceAlias -eq $InterfaceAlias })
    }

    if ($pending.Count -eq 0) {
        Write-Host 'No pending backup was found for that adapter.' -ForegroundColor Yellow
        exit 1
    }

    if ($pending.Count -gt 1) {
        Write-Host 'Several adapters have pending backups. Choose one with -InterfaceAlias:' -ForegroundColor Yellow
        $pending | Select-Object InterfaceAlias, OriginalEnabled, SavedAt | Format-Table -AutoSize
        exit 1
    }

    $record = $pending[0]
    $adapter = Get-NetAdapter -Name $record.InterfaceAlias -ErrorAction SilentlyContinue

    if ($null -eq $adapter) {
        Write-Host "Adapter '$($record.InterfaceAlias)' is not currently present. Reconnect it and try again." -ForegroundColor Red
        exit 1
    }

    $current = Get-NetAdapterRss -Name $record.InterfaceAlias -ErrorAction SilentlyContinue |
        Select-Object -First 1

    if ($null -eq $current) {
        Write-Host "RSS is no longer available on '$($record.InterfaceAlias)'; nothing was changed." -ForegroundColor Yellow
        exit 1
    }

    $desired = [bool]$record.OriginalEnabled
    if ([bool]$current.Enabled -eq $desired) {
        Write-Host 'The adapter already has its original RSS state.' -ForegroundColor Green
    }
    elseif ($PSCmdlet.ShouldProcess($record.InterfaceAlias, "Restore RSS enabled state to $desired (adapter may restart)")) {
        if ($desired) {
            Enable-NetAdapterRss -Name $record.InterfaceAlias -Confirm:$false -ErrorAction Stop
        }
        else {
            Disable-NetAdapterRss -Name $record.InterfaceAlias -Confirm:$false -ErrorAction Stop
        }
        Write-Host 'Original RSS state restored.' -ForegroundColor Green
    }
    else {
        exit 0
    }

    foreach ($item in $records) {
        if ($item.InterfaceAlias -eq $record.InterfaceAlias -and $item.Restored -ne $true) {
            $item.Restored = $true
            $item.RestoredAt = (Get-Date).ToString('o')
        }
    }
    Save-BackupRecords -Records $records
    exit 0
}

$adapter = Get-SelectedPhysicalAdapter
if ($null -eq $adapter) {
    exit 1
}

Write-Host 'Selected adapter:' -ForegroundColor Cyan
$adapter | Select-Object Name, InterfaceDescription, LinkSpeed, MediaType, Status |
    Format-List

$rss = Get-NetAdapterRss -Name $adapter.Name -ErrorAction SilentlyContinue |
    Select-Object -First 1

if ($null -eq $rss) {
    Write-Host 'RSS: not reported as supported by this adapter/driver.' -ForegroundColor Yellow
}
else {
    Write-Host "RSS enabled: $($rss.Enabled)"
    Write-Host "RSS queue count: $($rss.NumberOfReceiveQueues)"
}

$config = Get-NetIPConfiguration -InterfaceIndex $adapter.ifIndex -ErrorAction SilentlyContinue |
    Select-Object -First 1

$gateway = $null
if ($null -ne $config -and $null -ne $config.IPv4DefaultGateway) {
    $gateway = $config.IPv4DefaultGateway |
        Select-Object -ExpandProperty NextHop -First 1
}

if ($null -ne $config) {
    $dns = @(Get-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -ErrorAction SilentlyContinue |
        Where-Object { $null -ne $_.ServerAddresses -and $_.ServerAddresses.Count -gt 0 } |
        ForEach-Object { $_.ServerAddresses }) -join ', '

    Write-Host "IPv4 gateway: $(if ($gateway) { $gateway } else { 'not detected' })"
    Write-Host "Configured DNS: $(if ($dns) { $dns } else { 'not detected' })"
}

if ($Mode -eq 'Audit') {
    if ($gateway) {
        Write-Host ''
        Write-Host "Testing local gateway ($gateway)..." -ForegroundColor Cyan
        Get-PingSummary -HostName $gateway -Count $PingCount |
            Format-List Host, Address, Received, Sent, LossPercent, MinMs, AvgMs, MaxMs, JitterEstimateMs, Note
    }

    if (-not [string]::IsNullOrWhiteSpace($Target)) {
        Write-Host ''
        Write-Host "Testing selected target ($Target)..." -ForegroundColor Cyan
        Get-PingSummary -HostName $Target -Count $PingCount |
            Format-List Host, Address, Received, Sent, LossPercent, MinMs, AvgMs, MaxMs, JitterEstimateMs, Note
    }

    Write-Host ''
    Write-Host 'Interpretation:' -ForegroundColor Cyan
    Write-Host '- Loss or unstable latency to the gateway points to the PC-to-router link, Wi-Fi interference, cable, or router.'
    Write-Host '- A clean gateway test but poor target test points farther upstream, but ICMP filtering can distort results.'
    Write-Host '- Test the actual game server where possible; a public ping target is only a comparison.'
    Write-Host '- If ping rises mainly while downloads/uploads are running, the router or connection may suffer from bufferbloat.'
    Write-Host ''
    Write-Host 'Audit finished. No settings were changed.' -ForegroundColor Green
    exit 0
}

if ($null -eq $rss) {
    Write-Host 'This adapter/driver does not expose RSS. No changes were made.' -ForegroundColor Yellow
    exit 1
}

if ([bool]$rss.Enabled) {
    Write-Host 'RSS is already enabled. No changes are needed.' -ForegroundColor Green
    exit 0
}

$records = @(Get-BackupRecords)
$existing = @($records | Where-Object {
    $_.InterfaceAlias -eq $adapter.Name -and $_.Restored -ne $true
})

if ($existing.Count -gt 0) {
    Write-Host 'An earlier RSS backup already exists for this adapter. Restore it before creating another backup.' -ForegroundColor Yellow
    exit 1
}

$warning = 'Enable RSS on this adapter. Windows may restart the adapter briefly and interrupt the connection.'
if ($PSCmdlet.ShouldProcess($adapter.Name, $warning)) {
    $record = [pscustomobject]@{
        InterfaceAlias = $adapter.Name
        InterfaceDescription = $adapter.InterfaceDescription
        OriginalEnabled = [bool]$rss.Enabled
        SavedAt = (Get-Date).ToString('o')
        Restored = $false
        RestoredAt = $null
    }

    $records += $record
    Save-BackupRecords -Records $records

    try {
        Enable-NetAdapterRss -Name $adapter.Name -Confirm:$false -ErrorAction Stop
        Write-Host 'RSS has been enabled. Check the game connection before and after the change.' -ForegroundColor Green
        Write-Host "Backup saved to: $backupPath"
        Write-Host 'To undo: run this script with -Mode RestoreRss.'
    }
    catch {
        Write-Host "Could not enable RSS: $($_.Exception.Message)" -ForegroundColor Red
        Write-Host 'The original state remains backed up. Run -Mode RestoreRss if required.'
        exit 1
    }
}
