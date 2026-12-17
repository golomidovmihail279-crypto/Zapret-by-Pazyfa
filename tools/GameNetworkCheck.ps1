#requires -Version 5.1
<#
.SYNOPSIS
  Measures basic connection quality to one game server or other host.
.DESCRIPTION
  Performs DNS resolution, ICMP latency/loss measurement, and an optional
  single TCP port connection test. Does not change Windows network settings,
  firewall rules, routes, DNS servers, drivers, or services.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [ValidateNotNullOrEmpty()]
    [string]$Target,

    [ValidateRange(1, 200)]
    [int]$PingCount = 20,

    [ValidateRange(250, 10000)]
    [int]$TimeoutMs = 1500,

    # Set to 0 to skip the TCP test.
    [ValidateRange(0, 65535)]
    [int]$Port = 0,

    [switch]$TraceRoute,

    [string]$OutFile
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Test-TcpPort {
    param(
        [Parameter(Mandatory = $true)]
        [System.Net.IPAddress]$Address,

        [Parameter(Mandatory = $true)]
        [ValidateRange(1, 65535)]
        [int]$Port,

        [Parameter(Mandatory = $true)]
        [ValidateRange(250, 10000)]
        [int]$TimeoutMs
    )

    $client = [System.Net.Sockets.TcpClient]::new($Address.AddressFamily)
    $asyncResult = $null
    $watch = [System.Diagnostics.Stopwatch]::StartNew()

    try {
        $asyncResult = $client.BeginConnect($Address, $Port, $null, $null)
        if (-not $asyncResult.AsyncWaitHandle.WaitOne($TimeoutMs, $false)) {
            $watch.Stop()
            return [pscustomobject]@{
                Success = $false
                ElapsedMs = [math]::Round($watch.Elapsed.TotalMilliseconds, 1)
                Detail = "Timeout after $TimeoutMs ms"
            }
        }

        $client.EndConnect($asyncResult)
        $watch.Stop()

        return [pscustomobject]@{
            Success = $true
            ElapsedMs = [math]::Round($watch.Elapsed.TotalMilliseconds, 1)
            Detail = 'TCP connection established'
        }
    }
    catch {
        $watch.Stop()
        return [pscustomobject]@{
            Success = $false
            ElapsedMs = [math]::Round($watch.Elapsed.TotalMilliseconds, 1)
            Detail = $_.Exception.Message
        }
    }
    finally {
        if ($null -ne $asyncResult) {
            $asyncResult.AsyncWaitHandle.Close()
        }
        $client.Dispose()
    }
}

# Resolve the target and prefer IPv4 when both address families are returned.
$dnsWatch = [System.Diagnostics.Stopwatch]::StartNew()
try {
    $addresses = @([System.Net.Dns]::GetHostAddresses($Target))
}
catch {
    Write-Error "DNS/address resolution failed for '$Target': $($_.Exception.Message)"
    exit 2
}
finally {
    $dnsWatch.Stop()
}

if ($addresses.Count -eq 0) {
    Write-Error "No IP addresses were returned for '$Target'."
    exit 2
}

$address = $addresses |
    Where-Object { $_.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork } |
    Select-Object -First 1

if ($null -eq $address) {
    $address = $addresses[0]
}

$latencies = [System.Collections.Generic.List[double]]::new()
$ping = [System.Net.NetworkInformation.Ping]::new()

try {
    for ($i = 1; $i -le $PingCount; $i++) {
        try {
            $reply = $ping.Send($address, $TimeoutMs)
            if ($reply.Status -eq [System.Net.NetworkInformation.IPStatus]::Success) {
                $null = $latencies.Add([double]$reply.RoundtripTime)
            }
        }
        catch {
            # Count timeouts and transient ICMP errors as missed replies.
        }

        if ($i -lt $PingCount) {
            Start-Sleep -Milliseconds 250
        }
    }
}
finally {
    $ping.Dispose()
}

$received = $latencies.Count
$packetLoss = [math]::Round((($PingCount - $received) / [double]$PingCount) * 100, 1)
$averageMs = $null
$minimumMs = $null
$maximumMs = $null
$jitterMs = $null

if ($received -gt 0) {
    $stats = $latencies | Measure-Object -Average -Minimum -Maximum
    $averageMs = [math]::Round($stats.Average, 1)
    $minimumMs = [math]::Round($stats.Minimum, 1)
    $maximumMs = [math]::Round($stats.Maximum, 1)

    # Approximation: average absolute difference between consecutive replies.
    if ($received -gt 1) {
        $deltas = [System.Collections.Generic.List[double]]::new()
        for ($i = 1; $i -lt $latencies.Count; $i++) {
            $null = $deltas.Add([math]::Abs($latencies[$i] - $latencies[$i - 1]))
        }
        $jitterMs = [math]::Round(($deltas | Measure-Object -Average).Average, 1)
    }
}

$tcpResult = $null
if ($Port -gt 0) {
    $tcpResult = Test-TcpPort -Address $address -Port $Port -TimeoutMs $TimeoutMs
}

$localNetworkLines = [System.Collections.Generic.List[string]]::new()
try {
    $configurations = @(Get-NetIPConfiguration -ErrorAction Stop |
        Where-Object { $_.NetAdapter.Status -eq 'Up' })

    foreach ($configuration in $configurations) {
        $ipv4 = @($configuration.IPv4Address | ForEach-Object { $_.IPAddress }) -join ', '
        $gateways = @($configuration.IPv4DefaultGateway | ForEach-Object { $_.NextHop }) -join ', '
        $null = $localNetworkLines.Add(
            "Adapter: $($configuration.InterfaceAlias); IPv4: $ipv4; Gateway: $gateways"
        )
    }

    $dnsServers = @(Get-DnsClientServerAddress -ErrorAction Stop |
        Where-Object { $null -ne $_.ServerAddresses -and $_.ServerAddresses.Count -gt 0 } |
        ForEach-Object { "$($_.InterfaceAlias): $($_.ServerAddresses -join ', ')" })

    if ($dnsServers.Count -gt 0) {
        $null = $localNetworkLines.Add("Configured DNS: $($dnsServers -join ' | ')")
    }
}
catch {
    $null = $localNetworkLines.Add("Local adapter details unavailable: $($_.Exception.Message)")
}

$addressText = ($addresses | ForEach-Object { $_.IPAddressToString }) -join ', '
$jitterLabel = if ($null -eq $jitterMs) { 'n/a' } else { "$jitterMs ms" }

if ($received -gt 0) {
    $pingRows = @"
Received: $received / $PingCount
Packet loss: $packetLoss %
RTT min/avg/max: $minimumMs / $averageMs / $maximumMs ms
Approx. jitter: $jitterLabel
"@
}
else {
    $pingRows = @"
Received: 0 / $PingCount
Packet loss: 100 %
RTT: unavailable
Approx. jitter: unavailable
"@
}

if ($null -eq $tcpResult) {
    $tcpText = 'Not requested'
}
else {
    $tcpText = "Success: $($tcpResult.Success); Time: $($tcpResult.ElapsedMs) ms; Result: $($tcpResult.Detail)"
}

$report = @"
GAME NETWORK DIAGNOSTICS
Generated: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')
Target: $Target
Resolved addresses: $addressText
Selected address: $($address.IPAddressToString)
Name/address resolution time: $([math]::Round($dnsWatch.Elapsed.TotalMilliseconds, 1)) ms

ICMP TEST
$pingRows

TCP TEST
Port: $(if ($Port -gt 0) { $Port } else { 'not specified' })
$tcpText

LOCAL NETWORK
$($localNetworkLines -join [Environment]::NewLine)

NOTES
- ICMP may be blocked or deprioritized. Packet loss in this test does not alone prove that a game server is unavailable.
- The jitter value is a simple estimate based on consecutive successful ICMP replies.
- A TCP test checks only the one port you supplied. It does not test UDP game traffic.
- This report is diagnostic only. No Windows network settings were changed.
"@

if ($TraceRoute) {
    $tracertPath = Join-Path $env:SystemRoot 'System32\tracert.exe'
    if (Test-Path $tracertPath) {
        $traceOutput = (& $tracertPath -d -h 15 -w 700 $Target 2>&1 | Out-String).Trim()
        $report += [Environment]::NewLine + [Environment]::NewLine + "TRACEROUTE" +
            [Environment]::NewLine + $traceOutput + [Environment]::NewLine
    }
    else {
        $report += [Environment]::NewLine + [Environment]::NewLine + "TRACEROUTE" +
            [Environment]::NewLine + "tracert.exe was not found." + [Environment]::NewLine
    }
}

if ([string]::IsNullOrWhiteSpace($OutFile)) {
    $OutFile = Join-Path (Get-Location) ("network-report_{0}.txt" -f (Get-Date -Format 'yyyyMMdd_HHmmss'))
}

$fullOutPath = [System.IO.Path]::GetFullPath($OutFile)
[System.IO.File]::WriteAllText(
    $fullOutPath,
    $report,
    [System.Text.UTF8Encoding]::new($false)
)

Write-Host ''
Write-Host '=== Game Network Diagnostics ===' -ForegroundColor Cyan
Write-Host "Target: $Target ($($address.IPAddressToString))"
Write-Host "Packet loss: $packetLoss %"
if ($null -ne $averageMs) {
    Write-Host "Average RTT: $averageMs ms | Approx. jitter: $jitterLabel"
}
else {
    Write-Host 'No ICMP replies received.'
}
if ($null -ne $tcpResult) {
    Write-Host ("TCP port {0}: {1} ({2})" -f $Port, $tcpResult.Success, $tcpResult.Detail)
}
Write-Host "Report saved to: $fullOutPath" -ForegroundColor Green
Write-Host ''
