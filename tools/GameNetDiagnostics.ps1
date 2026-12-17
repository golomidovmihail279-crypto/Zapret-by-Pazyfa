#requires -Version 5.1
<#
.SYNOPSIS
  Measures gaming latency, packet loss, jitter, bufferbloat symptoms and route path.
.DESCRIPTION
  Read-only Windows 10/11 diagnostics. It does not change DNS, routes, MTU,
  firewall, registry, driver settings or services.
  During the optional load phase, start a separate download/upload test when
  prompted. The script measures ping to the local gateway and game server.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string]$Target,

    [string]$InterfaceAlias,

    [ValidateRange(5, 100)]
    [int]$PingCount = 20,

    [ValidateRange(0, 300)]
    [int]$MonitorSeconds = 60,

    [ValidateRange(250, 5000)]
    [int]$TimeoutMs = 1200,

    [string]$ControlTarget = '1.1.1.1',

    [switch]$SkipControlPing,

    [switch]$TraceRoute,

    [string]$OutputDirectory
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Resolve-Target {
    param([Parameter(Mandatory = $true)][string]$Name)

    $parsed = $null
    if ([System.Net.IPAddress]::TryParse($Name.Trim(), [ref]$parsed)) {
        return [pscustomobject]@{
            Address = $parsed
            ResolveMs = 0.0
            Input = $Name
        }
    }

    $watch = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        $addresses = @([System.Net.Dns]::GetHostAddresses($Name))
    }
    finally {
        $watch.Stop()
    }

    if ($addresses.Count -eq 0) {
        throw "DNS returned no addresses for '$Name'."
    }

    $selected = $addresses |
        Where-Object { $_.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork } |
        Select-Object -First 1

    if ($null -eq $selected) {
        $selected = $addresses[0]
    }

    return [pscustomobject]@{
        Address = $selected
        ResolveMs = [math]::Round($watch.Elapsed.TotalMilliseconds, 1)
        Input = $Name
    }
}

function Get-Percentile {
    param(
        [double[]]$Values,
        [double]$Percentile
    )

    if ($null -eq $Values -or $Values.Count -eq 0) {
        return $null
    }

    $sorted = @($Values | Sort-Object)
    $index = [int][math]::Ceiling(($Percentile / 100.0) * $sorted.Count) - 1
    $index = [math]::Max(0, [math]::Min($index, $sorted.Count - 1))
    return [math]::Round($sorted[$index], 1)
}

function Get-LatencySummary {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Label,

        [Parameter(Mandatory = $true)]
        [System.Net.IPAddress]$Address,

        [Parameter(Mandatory = $true)]
        [ValidateRange(1, 100)]
        [int]$Count,

        [Parameter(Mandatory = $true)]
        [ValidateRange(250, 5000)]
        [int]$Timeout
    )

    $ping = [System.Net.NetworkInformation.Ping]::new()
    $values = [System.Collections.Generic.List[double]]::new()
    $failures = 0

    try {
        for ($i = 1; $i -le $Count; $i++) {
            try {
                $reply = $ping.Send($Address, $Timeout)
                if ($reply.Status -eq [System.Net.NetworkInformation.IPStatus]::Success) {
                    $null = $values.Add([double]$reply.RoundtripTime)
                }
                else {
                    $failures++
                }
            }
            catch {
                $failures++
            }

            if ($i -lt $Count) {
                Start-Sleep -Milliseconds 200
            }
        }
    }
    finally {
        $ping.Dispose()
    }

    $received = $values.Count
    $loss = [math]::Round((($Count - $received) / [double]$Count) * 100, 1)
    $minimum = $null
    $average = $null
    $maximum = $null
    $p95 = $null
    $jitter = $null

    if ($received -gt 0) {
        $measure = $values | Measure-Object -Average -Minimum -Maximum
        $minimum = [math]::Round($measure.Minimum, 1)
        $average = [math]::Round($measure.Average, 1)
        $maximum = [math]::Round($measure.Maximum, 1)
        $p95 = Get-Percentile -Values @($values) -Percentile 95

        if ($received -gt 1) {
            $deltas = [System.Collections.Generic.List[double]]::new()
            for ($i = 1; $i -lt $values.Count; $i++) {
                $null = $deltas.Add([math]::Abs($values[$i] - $values[$i - 1]))
            }
            $jitter = [math]::Round(($deltas | Measure-Object -Average).Average, 1)
        }
    }

    return [pscustomobject]@{
        Label = $Label
        Address = $Address.IPAddressToString
        Sent = $Count
        Received = $received
        LossPercent = $loss
        MinMs = $minimum
        AvgMs = $average
        P95Ms = $p95
        MaxMs = $maximum
        JitterEstimateMs = $jitter
    }
}

function Get-ActiveAdapterInfo {
    param([string]$RequestedAlias)

    $defaultRoute = Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue |
        Sort-Object RouteMetric |
        Select-Object -First 1

    if (-not [string]::IsNullOrWhiteSpace($RequestedAlias)) {
        $adapter = Get-NetAdapter -Name $RequestedAlias -ErrorAction Stop
    }
    elseif ($null -ne $defaultRoute) {
        $adapter = Get-NetAdapter -InterfaceIndex $defaultRoute.InterfaceIndex -ErrorAction SilentlyContinue |
            Select-Object -First 1
    }
    else {
        $adapter = $null
    }

    if ($null -eq $adapter) {
        throw 'Could not identify the active network adapter. Specify -InterfaceAlias.'
    }

    $configuration = Get-NetIPConfiguration -InterfaceIndex $adapter.ifIndex -ErrorAction SilentlyContinue |
        Select-Object -First 1

    $gateway = $null
    if ($null -ne $configuration -and $null -ne $configuration.IPv4DefaultGateway) {
        $gateway = $configuration.IPv4DefaultGateway |
            Select-Object -ExpandProperty NextHop -First 1
    }

    $dns = @()
    try {
        $dns = @(Get-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -ErrorAction Stop |
            Where-Object { $null -ne $_.ServerAddresses -and $_.ServerAddresses.Count -gt 0 } |
            ForEach-Object { $_.ServerAddresses } |
            Select-Object -Unique)
    }
    catch {
        # DNS details are optional if the adapter module cannot provide them.
    }

    $rss = $null
    try {
        $rss = Get-NetAdapterRss -Name $adapter.Name -ErrorAction Stop |
            Select-Object -First 1
    }
    catch {
        # RSS is not supported or is not exposed by this adapter/driver.
    }

    $advanced = @()
    try {
        $advanced = @(Get-NetAdapterAdvancedProperty -Name $adapter.Name -ErrorAction Stop |
            Where-Object {
                $_.DisplayName -match 'Interrupt Moderation|Energy Efficient|Green Ethernet|Power Saving|Receive Buffers|Transmit Buffers|Speed.*Duplex'
            } |
            Select-Object DisplayName, DisplayValue)
    }
    catch {
        # Not all adapters expose these properties.
    }

    $ipv4Addresses = @()
    if ($null -ne $configuration) {
        $ipv4Addresses = @($configuration.IPv4Address | ForEach-Object { $_.IPAddress })
    }

    return [pscustomobject]@{
        Name = $adapter.Name
        Description = $adapter.InterfaceDescription
        Status = [string]$adapter.Status
        LinkSpeed = [string]$adapter.LinkSpeed
        MediaType = [string]$adapter.MediaType
        InterfaceIndex = $adapter.ifIndex
        IPv4Addresses = $ipv4Addresses
        Gateway = $gateway
        DnsServers = $dns
        RssEnabled = if ($null -ne $rss) { [bool]$rss.Enabled } else { $null }
        RssQueues = if ($null -ne $rss) { $rss.NumberOfReceiveQueues } else { $null }
        AdvancedProperties = $advanced
    }
}

function Invoke-PingPair {
    param(
        [System.Net.IPAddress]$GatewayAddress,
        [System.Net.IPAddress]$TargetAddress,
        [int]$Timeout
    )

    $gatewayPing = $null
    $targetPing = $null
    $gatewayTask = $null
    $targetTask = $null

    try {
        if ($null -ne $GatewayAddress) {
            try {
                $gatewayPing = [System.Net.NetworkInformation.Ping]::new()
                $gatewayTask = $gatewayPing.SendPingAsync($GatewayAddress, $Timeout)
            }
            catch {
                $gatewayTask = $null
            }
        }

        try {
            $targetPing = [System.Net.NetworkInformation.Ping]::new()
            $targetTask = $targetPing.SendPingAsync($TargetAddress, $Timeout)
        }
        catch {
            $targetTask = $null
        }

        $tasks = @()
        if ($null -ne $gatewayTask) { $tasks += $gatewayTask }
        if ($null -ne $targetTask) { $tasks += $targetTask }

        if ($tasks.Count -gt 0) {
            $taskArray = [System.Threading.Tasks.Task[]]$tasks
            try {
                $null = [System.Threading.Tasks.Task]::WaitAll($taskArray, $Timeout + 500)
            }
            catch {
                # Faulted ICMP tasks are reported as missed samples below.
            }
        }

        $gatewayMs = $null
        $targetMs = $null
        $gatewayOk = $false
        $targetOk = $false

        if ($null -ne $gatewayTask -and
            $gatewayTask.Status -eq [System.Threading.Tasks.TaskStatus]::RanToCompletion -and
            $gatewayTask.Result.Status -eq [System.Net.NetworkInformation.IPStatus]::Success) {
            $gatewayMs = [double]$gatewayTask.Result.RoundtripTime
            $gatewayOk = $true
        }

        if ($null -ne $targetTask -and
            $targetTask.Status -eq [System.Threading.Tasks.TaskStatus]::RanToCompletion -and
            $targetTask.Result.Status -eq [System.Net.NetworkInformation.IPStatus]::Success) {
            $targetMs = [double]$targetTask.Result.RoundtripTime
            $targetOk = $true
        }

        return [pscustomobject]@{
            Timestamp = (Get-Date).ToString('o')
            GatewayMs = $gatewayMs
            GatewayOk = $gatewayOk
            TargetMs = $targetMs
            TargetOk = $targetOk
        }
    }
    finally {
        foreach ($task in @($gatewayTask, $targetTask)) {
            if ($null -ne $task -and -not $task.IsCompleted) {
                try { $null = $task.Wait($Timeout + 500) } catch {}
            }
        }
        if ($null -ne $gatewayPing) { $gatewayPing.Dispose() }
        if ($null -ne $targetPing) { $targetPing.Dispose() }
    }
}

function Get-MonitorSummary {
    param(
        [string]$Label,
        [object[]]$Samples,
        [string]$ValueProperty,
        [string]$SuccessProperty
    )

    $sent = $Samples.Count
    $successful = @($Samples | Where-Object { $_.$SuccessProperty -eq $true })
    $times = @($successful | ForEach-Object { [double]$_.$ValueProperty })
    $loss = if ($sent -gt 0) {
        [math]::Round((($sent - $successful.Count) / [double]$sent) * 100, 1)
    }
    else { 100 }

    $average = $null
    $p95 = $null
    $maximum = $null
    $jitter = $null

    if ($times.Count -gt 0) {
        $stats = $times | Measure-Object -Average -Maximum
        $average = [math]::Round($stats.Average, 1)
        $maximum = [math]::Round($stats.Maximum, 1)
        $p95 = Get-Percentile -Values $times -Percentile 95

        if ($times.Count -gt 1) {
            $deltas = [System.Collections.Generic.List[double]]::new()
            for ($i = 1; $i -lt $times.Count; $i++) {
                $null = $deltas.Add([math]::Abs($times[$i] - $times[$i - 1]))
            }
            $jitter = [math]::Round(($deltas | Measure-Object -Average).Average, 1)
        }
    }

    return [pscustomobject]@{
        Label = $Label
        Samples = $sent
        Received = $successful.Count
        LossPercent = $loss
        AvgMs = $average
        P95Ms = $p95
        MaxMs = $maximum
        JitterEstimateMs = $jitter
    }
}

function Get-Delta {
    param($Loaded, $Baseline)

    if ($null -eq $Loaded -or $null -eq $Baseline -or
        $null -eq $Loaded.AvgMs -or $null -eq $Baseline.AvgMs) {
        return $null
    }

    return [math]::Round(($Loaded.AvgMs - $Baseline.AvgMs), 1)
}

$targetInfo = Resolve-Target -Name $Target
$adapterInfo = Get-ActiveAdapterInfo -RequestedAlias $InterfaceAlias

if ($null -eq $adapterInfo.Gateway) {
    Write-Host 'Warning: IPv4 default gateway was not found on the selected adapter.' -ForegroundColor Yellow
}

$gatewayAddress = $null
if ($adapterInfo.Gateway) {
    $gatewayAddress = [System.Net.IPAddress]::Parse($adapterInfo.Gateway)
}

Write-Host ''
Write-Host '=== Pazyfa GameNet Diagnostics ===' -ForegroundColor Cyan
Write-Host "Game target: $Target -> $($targetInfo.Address.IPAddressToString)"
Write-Host "Adapter: $($adapterInfo.Name) / $($adapterInfo.LinkSpeed)"
Write-Host "Gateway: $(if ($adapterInfo.Gateway) { $adapterInfo.Gateway } else { 'not detected' })"
Write-Host 'This run is read-only. No Windows network settings will be changed.'
Write-Host ''

Write-Host 'Testing the local gateway...' -ForegroundColor Cyan
$gatewayBaseline = $null
if ($null -ne $gatewayAddress) {
    $gatewayBaseline = Get-LatencySummary -Label 'Gateway' -Address $gatewayAddress -Count $PingCount -Timeout $TimeoutMs
    $gatewayBaseline | Format-List
}
else {
    Write-Host 'Gateway test skipped.' -ForegroundColor Yellow
}

Write-Host 'Testing the game server...' -ForegroundColor Cyan
$targetBaseline = Get-LatencySummary -Label 'Game server' -Address $targetInfo.Address -Count $PingCount -Timeout $TimeoutMs
$targetBaseline | Format-List

$controlBaseline = $null
$controlInfo = $null
if (-not $SkipControlPing -and -not [string]::IsNullOrWhiteSpace($ControlTarget)) {
    try {
        $controlInfo = Resolve-Target -Name $ControlTarget
        Write-Host "Testing comparison host $ControlTarget..." -ForegroundColor Cyan
        $controlBaseline = Get-LatencySummary -Label 'Comparison host' -Address $controlInfo.Address -Count $PingCount -Timeout $TimeoutMs
        $controlBaseline | Format-List
    }
    catch {
        Write-Host "Comparison host test skipped: $($_.Exception.Message)" -ForegroundColor Yellow
    }
}

$monitorSamples = @()
$monitorSummaryGateway = $null
$monitorSummaryTarget = $null

if ($MonitorSeconds -gt 0) {
    Write-Host ''
    Write-Host "Loaded-latency test: $MonitorSeconds seconds." -ForegroundColor Cyan
    Write-Host 'When capture starts, run a download/upload speed test in another window. Do not start a speed test before capture.'
    $null = Read-Host 'Press Enter to start the capture'

    $start = Get-Date
    $deadline = $start.AddSeconds($MonitorSeconds)
    Write-Host 'Capture running. Start the speed test now...' -ForegroundColor Green

    while ((Get-Date) -lt $deadline) {
        $sample = Invoke-PingPair -GatewayAddress $gatewayAddress -TargetAddress $targetInfo.Address -Timeout $TimeoutMs
        $monitorSamples += $sample

        $gwText = if ($null -ne $sample.GatewayMs) { "$($sample.GatewayMs) ms" } else { 'timeout' }
        $targetText = if ($null -ne $sample.TargetMs) { "$($sample.TargetMs) ms" } else { 'timeout' }
        Write-Host ("Gateway: {0,-10} Game: {1,-10} {2}" -f $gwText, $targetText, (Get-Date -Format 'HH:mm:ss'))

        Start-Sleep -Milliseconds 350
    }

    if ($null -ne $gatewayAddress) {
        $monitorSummaryGateway = Get-MonitorSummary -Label 'Gateway under load' -Samples $monitorSamples -ValueProperty 'GatewayMs' -SuccessProperty 'GatewayOk'
    }
    $monitorSummaryTarget = Get-MonitorSummary -Label 'Game server under load' -Samples $monitorSamples -ValueProperty 'TargetMs' -SuccessProperty 'TargetOk'

    Write-Host ''
    Write-Host 'Loaded-latency summary:' -ForegroundColor Cyan
    $monitorSummaryGateway | Format-List
    $monitorSummaryTarget | Format-List
}

$traceOutput = $null
if ($TraceRoute) {
    $tracertPath = Join-Path $env:SystemRoot 'System32\tracert.exe'
    if (Test-Path -LiteralPath $tracertPath) {
        Write-Host ''
        Write-Host 'Running route trace. Some routers intentionally do not answer traceroute probes.' -ForegroundColor Cyan
        $traceOutput = (& $tracertPath -d -h 16 -w 700 $targetInfo.Address.IPAddressToString 2>&1 | Out-String).Trim()
        Write-Host $traceOutput
    }
    else {
        $traceOutput = 'tracert.exe was not found.'
    }
}

$recommendations = [System.Collections.Generic.List[string]]::new()

if ($null -ne $gatewayBaseline -and $gatewayBaseline.LossPercent -gt 0) {
    $recommendations.Add('There were missing ICMP replies from the local gateway. Test with Ethernet instead of Wi-Fi, check the cable/port and router, and repeat the test. Some routers deprioritize ICMP, so confirm with a second test.')
}
if ($null -ne $gatewayBaseline -and $null -ne $monitorSummaryGateway -and
    $null -ne $gatewayBaseline.AvgMs -and $null -ne $monitorSummaryGateway.AvgMs) {
    $gatewayDelta = Get-Delta -Loaded $monitorSummaryGateway -Baseline $gatewayBaseline
    if ($gatewayDelta -ge 10) {
        $recommendations.Add("Gateway latency rose by about $gatewayDelta ms during load. This points toward a local queue/router/Wi-Fi bufferbloat issue. Try Ethernet; if the router supports SQM, test CAKE or fq_codel with a measured rate limit.")
    }
}
if ($null -ne $monitorSummaryTarget -and $null -ne $targetBaseline.AvgMs -and
    $null -ne $monitorSummaryTarget.AvgMs) {
    $targetDelta = Get-Delta -Loaded $monitorSummaryTarget -Baseline $targetBaseline
    if ($targetDelta -ge 20 -and
        ($null -eq $monitorSummaryGateway -or $null -eq $monitorSummaryGateway.AvgMs -or
         $null -eq $gatewayBaseline -or $null -eq $gatewayBaseline.AvgMs -or
         (Get-Delta -Loaded $monitorSummaryGateway -Baseline $gatewayBaseline) -lt 10)) {
        $recommendations.Add("Game-server latency rose by about $targetDelta ms while gateway latency stayed more stable. This suggests congestion or queues farther upstream, but compare another target and repeat at a different time before blaming the ISP.")
    }
}
if ($null -ne $gatewayBaseline -and $null -ne $targetBaseline -and
    $gatewayBaseline.LossPercent -eq 0 -and $targetBaseline.LossPercent -gt 0) {
    $recommendations.Add('The gateway replied to every ping but the game server did not. The loss may be beyond the home network, or the game server may filter ICMP. Confirm using the game itself or another diagnostic endpoint.')
}
if ($adapterInfo.Description -match 'Wi-?Fi|Wireless|802\.11') {
    $recommendations.Add('The active adapter appears to be Wi-Fi. For a fair test, connect the PC by Ethernet. If that is impossible, use 5 GHz or 6 GHz near the router and avoid weak-signal/repeater links.')
}
if ($recommendations.Count -eq 0) {
    $recommendations.Add('No obvious local fault was detected by these ICMP checks. Compare at the exact time lag occurs, and inspect the route trace and the game server endpoint.')
}

if ([string]::IsNullOrWhiteSpace($OutputDirectory)) {
    $OutputDirectory = Join-Path $PSScriptRoot '..\reports'
}
if (-not (Test-Path -LiteralPath $OutputDirectory)) {
    $null = New-Item -ItemType Directory -Path $OutputDirectory -Force
}

$stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
$baseName = "Pazyfa_GameNet_$stamp"
$jsonPath = Join-Path $OutputDirectory ($baseName + '.json')
$csvPath = Join-Path $OutputDirectory ($baseName + '_load.csv')
$txtPath = Join-Path $OutputDirectory ($baseName + '.txt')

$report = [pscustomobject]@{
    SchemaVersion = 1
    GeneratedAt = (Get-Date).ToString('o')
    TargetInput = $Target
    TargetAddress = $targetInfo.Address.IPAddressToString
    TargetResolveMs = $targetInfo.ResolveMs
    Adapter = $adapterInfo
    GatewayBaseline = $gatewayBaseline
    GameServerBaseline = $targetBaseline
    ComparisonHost = if ($null -ne $controlInfo) { $controlInfo.Input } else { $null }
    ComparisonAddress = if ($null -ne $controlInfo) { $controlInfo.Address.IPAddressToString } else { $null }
    ComparisonBaseline = $controlBaseline
    LoadedGateway = $monitorSummaryGateway
    LoadedGameServer = $monitorSummaryTarget
    TraceRoute = $traceOutput
    Recommendations = @($recommendations)
    Notes = @(
        'ICMP may be blocked or deprioritized. A failed ping is not proof that the game server is unavailable.',
        'ICMP results are not a direct measurement of in-game UDP/TCP latency.',
        'DNS affects name resolution, not the route latency of an already established game connection.',
        'The script is diagnostic only and does not change Windows network settings.'
    )
}

$json = ConvertTo-Json -InputObject $report -Depth 8
[System.IO.File]::WriteAllText($jsonPath, $json, [System.Text.UTF8Encoding]::new($false))

if ($monitorSamples.Count -gt 0) {
    $monitorSamples | Export-Csv -LiteralPath $csvPath -NoTypeInformation -Encoding UTF8
}

$recommendationText = ($recommendations | ForEach-Object { '- ' + $_ }) -join [Environment]::NewLine
$gatewayAverageText = if ($null -ne $gatewayBaseline) { $gatewayBaseline.AvgMs } else { 'n/a' }
$gatewayLossText = if ($null -ne $gatewayBaseline) { $gatewayBaseline.LossPercent } else { 'n/a' }
$controlAverageText = if ($null -ne $controlBaseline) { $controlBaseline.AvgMs } else { 'n/a' }

$summaryText = @"
PAZYFA GAMENET DIAGNOSTICS
Generated: $($report.GeneratedAt)
Target: $Target
Resolved IP: $($targetInfo.Address.IPAddressToString)
Adapter: $($adapterInfo.Name) / $($adapterInfo.Description)
Link speed: $($adapterInfo.LinkSpeed)
Gateway: $($adapterInfo.Gateway)
DNS: $($adapterInfo.DnsServers -join ', ')
RSS enabled: $($adapterInfo.RssEnabled)

BASELINE
Gateway average: $gatewayAverageText ms, loss $gatewayLossText %
Game server average: $($targetBaseline.AvgMs) ms, loss $($targetBaseline.LossPercent) %
Comparison host average: $controlAverageText ms

LOADED TEST
Gateway average: $(if ($null -ne $monitorSummaryGateway) { $monitorSummaryGateway.AvgMs } else { 'not run' }) ms
Game server average: $(if ($null -ne $monitorSummaryTarget) { $monitorSummaryTarget.AvgMs } else { 'not run' }) ms

RECOMMENDATIONS
$recommendationText

Trace route: $(if ($TraceRoute) { 'included' } else { 'not requested' })

Files:
$jsonPath
$(if ($monitorSamples.Count -gt 0) { $csvPath })
"@
[System.IO.File]::WriteAllText($txtPath, $summaryText, [System.Text.UTF8Encoding]::new($false))

Write-Host ''
Write-Host '=== Finished ===' -ForegroundColor Green
Write-Host "Text report: $txtPath"
Write-Host "JSON report: $jsonPath"
if ($monitorSamples.Count -gt 0) { Write-Host "Load samples: $csvPath" }
Write-Host ''
Write-Host 'Important: this is a diagnostic tool, not a guaranteed ping reducer. Read the recommendations before changing router or adapter settings.'
