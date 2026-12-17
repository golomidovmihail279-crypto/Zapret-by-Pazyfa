#requires -Version 5.1
<#
.SYNOPSIS
  Compares direct game-server latency with latency through WireGuard relay profiles.
.DESCRIPTION
  Uses the official WireGuard for Windows tunnel service. Each profile must
  contain exactly one peer and host-only AllowedIPs (/32 or /128), so only
  explicitly listed server IPs are routed through the relay.
  The relay operator must configure forwarding/NAT on the remote server.
#>
[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
param(
    [ValidateSet('Validate', 'Compare', 'Connect', 'Disconnect')]
    [string]$Mode = 'Validate',

    [string[]]$ConfigPath,

    [string]$Target,

    [string]$TunnelName,

    [ValidateRange(1, 100)]
    [int]$PingCount = 15,

    [ValidateRange(5, 60)]
    [int]$TunnelWaitSeconds = 15,

    [string]$WireGuardExe
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Test-IsAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = [Security.Principal.WindowsPrincipal]::new($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Assert-Administrator {
    if (-not (Test-IsAdministrator)) {
        throw 'Run PowerShell as Administrator for tunnel connect, disconnect and route comparison.'
    }
}

function Get-WireGuardExecutable {
    if (-not [string]::IsNullOrWhiteSpace($WireGuardExe)) {
        if (-not (Test-Path -LiteralPath $WireGuardExe -PathType Leaf)) {
            throw "WireGuard executable was not found: $WireGuardExe"
        }
        return (Resolve-Path -LiteralPath $WireGuardExe).Path
    }

    $programFilesX86 = [Environment]::GetFolderPath('ProgramFilesX86')
    $candidates = @(
        (Join-Path $env:ProgramFiles 'WireGuard\wireguard.exe'),
        $(if ($programFilesX86) { Join-Path $programFilesX86 'WireGuard\wireguard.exe' })
    )

    foreach ($candidate in $candidates) {
        if ($candidate -and (Test-Path -LiteralPath $candidate -PathType Leaf)) {
            return $candidate
        }
    }

    $command = Get-Command 'wireguard.exe' -ErrorAction SilentlyContinue
    if ($null -ne $command) {
        return $command.Source
    }

    throw 'WireGuard for Windows is not installed. Use the official installer: https://www.wireguard.com/install/.'
}

function Resolve-HostAddresses {
    param([Parameter(Mandatory = $true)][string]$HostName)

    $parsed = $null
    if ([System.Net.IPAddress]::TryParse($HostName, [ref]$parsed)) {
        return @($parsed)
    }

    return @([System.Net.Dns]::GetHostAddresses($HostName))
}

function Read-RestrictedWireGuardConfig {
    param([Parameter(Mandatory = $true)][string]$Path)

    $fullPath = (Resolve-Path -LiteralPath $Path -ErrorAction Stop).Path
    $interface = @{}
    $peer = @{}
    $section = ''
    $seenSections = @{}

    foreach ($originalLine in Get-Content -LiteralPath $fullPath -ErrorAction Stop) {
        $line = ($originalLine -split '#', 2)[0].Trim()
        if ([string]::IsNullOrWhiteSpace($line)) { continue }

        if ($line -match '^\[(?<section>[A-Za-z]+)\]

        if (-not $section) { throw 'Found a setting before [Interface].' }

        $pair = $line -split '=', 2
        if ($pair.Count -ne 2) { throw 'Invalid config line. Expected key = value.' }
        $key = $pair[0].Trim()
        $value = $pair[1].Trim()
        if (-not $value) { throw "The $key setting has an empty value." }

        $interfaceKeys = @('PrivateKey', 'Address', 'ListenPort', 'MTU')
        $peerKeys = @('PublicKey', 'PresharedKey', 'AllowedIPs', 'Endpoint', 'PersistentKeepalive')

        if ($section -eq 'Interface') {
            if ($key -notin $interfaceKeys) {
                throw "Unsupported [Interface] setting '$key'. DNS and custom commands are intentionally disallowed."
            }
            if ($interface.ContainsKey($key)) { throw "Duplicate [Interface] setting: $key" }
            $interface[$key] = $value
        }
        else {
            if ($key -notin $peerKeys) { throw "Unsupported [Peer] setting '$key'." }
            if ($peer.ContainsKey($key)) { throw "Duplicate [Peer] setting: $key" }
            $peer[$key] = $value
        }
    }

    foreach ($key in @('PrivateKey', 'Address')) {
        if (-not $interface.ContainsKey($key)) { throw "Missing [Interface] setting: $key" }
    }
    foreach ($key in @('PublicKey', 'AllowedIPs', 'Endpoint')) {
        if (-not $peer.ContainsKey($key)) { throw "Missing [Peer] setting: $key" }
    }

    $allowedAddresses = [System.Collections.Generic.List[System.Net.IPAddress]]::new()
    foreach ($entry in ($peer.AllowedIPs -split ',')) {
        $parts = $entry.Trim() -split '/', 2
        if ($parts.Count -ne 2) { throw "AllowedIPs must use explicit host routes (/32 or /128): $entry" }

        $ip = $null
        if (-not [System.Net.IPAddress]::TryParse($parts[0].Trim(), [ref]$ip)) {
            throw "Invalid IP in AllowedIPs: $entry"
        }

        $prefix = 0
        if (-not [int]::TryParse($parts[1].Trim(), [ref]$prefix)) {
            throw "Invalid prefix in AllowedIPs: $entry"
        }

        $hostPrefix = if ($ip.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork) { 32 } else { 128 }
        if ($prefix -ne $hostPrefix) {
            throw "Only single-host routes are accepted. Use $($ip.IPAddressToString)/$hostPrefix instead of $entry."
        }
        $null = $allowedAddresses.Add($ip)
    }

    if ($allowedAddresses.Count -eq 0) { throw 'AllowedIPs is empty.' }

    if ($peer.Endpoint -match '^\[(?<host>[^\]]+)\]:(?<port>\d+)$') {
        $endpointHost = $Matches.host
        $endpointPort = [int]$Matches.port
    }
    elseif ($peer.Endpoint -match '^(?<host>[^:]+):(?<port>\d+)$') {
        $endpointHost = $Matches.host
        $endpointPort = [int]$Matches.port
    }
    else {
        throw "Invalid WireGuard Endpoint: $($peer.Endpoint)"
    }

    if ($endpointPort -lt 1 -or $endpointPort -gt 65535) { throw 'Endpoint port must be between 1 and 65535.' }

    $endpointAddresses = @(Resolve-HostAddresses -HostName $endpointHost)
    foreach ($endpointAddress in $endpointAddresses) {
        foreach ($allowedAddress in $allowedAddresses) {
            if ($endpointAddress.Equals($allowedAddress)) {
                throw 'The WireGuard endpoint must not be routed into its own tunnel.'
            }
        }
    }

    $name = [System.IO.Path]::GetFileNameWithoutExtension($fullPath)
    if ($name -notmatch '^[A-Za-z0-9._-]{1,48}$') {
        throw 'Config filename must contain only letters, numbers, dots, underscores or hyphens; max 48 characters.'
    }

    return [pscustomobject]@{
        Path = $fullPath
        Name = $name
        Peer = $peer
        AllowedAddresses = @($allowedAddresses)
        EndpointHost = $endpointHost
        EndpointPort = $endpointPort
    }
}

function Get-NormalizedIp {
    param([Parameter(Mandatory = $true)][string]$Value)

    $parsed = $null
    if (-not [System.Net.IPAddress]::TryParse($Value.Trim(), [ref]$parsed)) {
        throw "Target must be a literal game-server IP address, not a hostname: $Value"
    }
    return $parsed
}

function Test-TargetInProfile {
    param($Profile, [System.Net.IPAddress]$Address)

    foreach ($allowed in $Profile.AllowedAddresses) {
        if ($allowed.Equals($Address)) { return $true }
    }
    return $false
}

function Measure-Icmp {
    param([System.Net.IPAddress]$Address, [int]$Count)

    $ping = [System.Net.NetworkInformation.Ping]::new()
    $times = [System.Collections.Generic.List[double]]::new()
    try {
        for ($i = 1; $i -le $Count; $i++) {
            try {
                $reply = $ping.Send($Address, 1500)
                if ($reply.Status -eq [System.Net.NetworkInformation.IPStatus]::Success) {
                    $null = $times.Add([double]$reply.RoundtripTime)
                }
            }
            catch {
                # Count ICMP timeout/errors as missed replies.
            }
            if ($i -lt $Count) { Start-Sleep -Milliseconds 250 }
        }
    }
    finally {
        $ping.Dispose()
    }

    $received = $times.Count
    $loss = [math]::Round((($Count - $received) / [double]$Count) * 100, 1)
    $min = $null
    $avg = $null
    $max = $null
    $jitter = $null

    if ($received -gt 0) {
        $m = $times | Measure-Object -Average -Minimum -Maximum
        $min = [math]::Round($m.Minimum, 1)
        $avg = [math]::Round($m.Average, 1)
        $max = [math]::Round($m.Maximum, 1)

        if ($received -gt 1) {
            $deltas = [System.Collections.Generic.List[double]]::new()
            for ($i = 1; $i -lt $times.Count; $i++) {
                $null = $deltas.Add([math]::Abs($times[$i] - $times[$i - 1]))
            }
            $jitter = [math]::Round(($deltas | Measure-Object -Average).Average, 1)
        }
    }

    return [pscustomobject]@{
        Received = $received
        Sent = $Count
        LossPercent = $loss
        AvgMs = $avg
        MinMs = $min
        MaxMs = $max
        JitterEstimateMs = $jitter
    }
}

function Invoke-WireGuard {
    param([string]$Executable, [string[]]$Arguments)

    $output = @(& $Executable @Arguments 2>&1)
    if ($LASTEXITCODE -ne 0) {
        throw "WireGuard command failed ($LASTEXITCODE): $(($output | ForEach-Object { "$_" }) -join '; ')"
    }
}

function Get-TunnelServiceName {
    param([string]$Name)
    return ('WireGuardTunnel$' + $Name)
}

function Start-RelayTunnel {
    param($Profile, [string]$Executable, [int]$WaitSeconds)

    $serviceName = Get-TunnelServiceName -Name $Profile.Name
    if (Get-Service -Name $serviceName -ErrorAction SilentlyContinue) {
        throw "Tunnel service '$serviceName' already exists. The script will not take over an existing tunnel."
    }

    Invoke-WireGuard -Executable $Executable -Arguments @('/installtunnelservice', $Profile.Path)

    $deadline = (Get-Date).AddSeconds($WaitSeconds)
    do {
        Start-Sleep -Milliseconds 500
        $service = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
        if ($null -ne $service -and $service.Status -eq 'Running') {
            Start-Sleep -Seconds 2
            return $serviceName
        }
    } while ((Get-Date) -lt $deadline)

    try {
        Invoke-WireGuard -Executable $Executable -Arguments @('/uninstalltunnelservice', $Profile.Name)
    }
    catch {
        Write-Warning "Tunnel cleanup after startup timeout failed. Check service '$serviceName' in services.msc."
    }
    throw "Tunnel service did not reach Running state within $WaitSeconds seconds."
}

function Stop-RelayTunnel {
    param([string]$Name, [string]$Executable)

    $serviceName = Get-TunnelServiceName -Name $Name
    if (-not (Get-Service -Name $serviceName -ErrorAction SilentlyContinue)) {
        Write-Host "Tunnel '$Name' is not installed." -ForegroundColor Yellow
        return
    }

    Invoke-WireGuard -Executable $Executable -Arguments @('/uninstalltunnelservice', $Name)
    Write-Host "Tunnel '$Name' disconnected." -ForegroundColor Green
}

Write-Host ''
Write-Host '=== Pazyfa Game Route Optimizer ===' -ForegroundColor Cyan
Write-Host 'Only exact server IP routes (/32 or /128) are accepted; full-tunnel configs are rejected.'
Write-Host ''

if ($Mode -eq 'Disconnect') {
    Assert-Administrator
    if ([string]::IsNullOrWhiteSpace($TunnelName)) {
        if ($ConfigPath.Count -eq 1) {
            $TunnelName = [System.IO.Path]::GetFileNameWithoutExtension($ConfigPath[0])
        }
        else {
            throw 'Specify -TunnelName, or provide exactly one -ConfigPath to infer the tunnel name.'
        }
    }
    if ($TunnelName -notmatch '^[A-Za-z0-9._-]{1,48}$') { throw 'Invalid tunnel name.' }

    $exe = Get-WireGuardExecutable
    if ($PSCmdlet.ShouldProcess($TunnelName, 'Disconnect and remove the WireGuard tunnel service')) {
        Stop-RelayTunnel -Name $TunnelName -Executable $exe
    }
    exit 0
}

if ($Mode -eq 'Validate') {
    if ($ConfigPath.Count -lt 1) { throw 'Provide local WireGuard config files using -ConfigPath.' }

    foreach ($path in $ConfigPath) {
        $profile = Read-RestrictedWireGuardConfig -Path $path
        Write-Host "VALID: $($profile.Name)" -ForegroundColor Green
        Write-Host "  Relay: $($profile.EndpointHost):$($profile.EndpointPort)"
        Write-Host "  Routed server IPs: $(($profile.AllowedAddresses | ForEach-Object { $_.IPAddressToString }) -join ', ')"
    }

    Write-Host 'Validation only. No tunnel was started and no network settings were changed.'
    exit 0
}

Assert-Administrator
if ([string]::IsNullOrWhiteSpace($Target)) { throw 'Provide the exact game-server IP using -Target.' }
if ($ConfigPath.Count -lt 1) { throw 'Provide at least one WireGuard profile using -ConfigPath.' }

$targetAddress = Get-NormalizedIp -Value $Target
$profiles = @()
foreach ($path in $ConfigPath) {
    $profile = Read-RestrictedWireGuardConfig -Path $path
    if (-not (Test-TargetInProfile -Profile $profile -Address $targetAddress)) {
        throw "Profile '$($profile.Name)' does not route $Target. Add $Target/32 or $Target/128 to its AllowedIPs on the relay profile."
    }
    $profiles += $profile
}

if (@($profiles | Group-Object Name | Where-Object { $_.Count -gt 1 }).Count -gt 0) {
    throw 'Each relay profile must have a unique filename.'
}

$exe = Get-WireGuardExecutable

if ($Mode -eq 'Connect') {
    if ($profiles.Count -ne 1) { throw 'Connect mode accepts exactly one profile. Use Compare to test several relays.' }

    $profile = $profiles[0]
    if ($PSCmdlet.ShouldProcess($profile.Name, "Connect to relay for game server $Target")) {
        $service = Start-RelayTunnel -Profile $profile -Executable $exe -WaitSeconds $TunnelWaitSeconds
        Write-Host "Connected: $($profile.Name)" -ForegroundColor Green
        Write-Host "Tunnel service: $service"
        Write-Host "Only $Target is routed through this tunnel; other destinations keep using the normal route."
        Write-Host ('Disconnect with: .\tools\GameRouteTunnel.ps1 -Mode Disconnect -TunnelName "{0}" -Confirm' -f $profile.Name)
    }
    exit 0
}

Write-Host "Measuring direct path to $Target..." -ForegroundColor Cyan
$direct = Measure-Icmp -Address $targetAddress -Count $PingCount
$results = [System.Collections.Generic.List[object]]::new()
$results.Add([pscustomobject]@{
    Route = 'DIRECT'
    Received = $direct.Received
    Sent = $direct.Sent
    LossPercent = $direct.LossPercent
    AvgMs = $direct.AvgMs
    MinMs = $direct.MinMs
    MaxMs = $direct.MaxMs
    JitterEstimateMs = $direct.JitterEstimateMs
})

foreach ($profile in $profiles) {
    Write-Host ''
    Write-Host "Testing relay: $($profile.Name)" -ForegroundColor Cyan
    if (-not $PSCmdlet.ShouldProcess($profile.Name, "Temporarily start the WireGuard route and ping $Target")) { continue }

    $started = $false
    try {
        $null = Start-RelayTunnel -Profile $profile -Executable $exe -WaitSeconds $TunnelWaitSeconds
        $started = $true
        $measure = Measure-Icmp -Address $targetAddress -Count $PingCount
        $results.Add([pscustomobject]@{
            Route = $profile.Name
            Received = $measure.Received
            Sent = $measure.Sent
            LossPercent = $measure.LossPercent
            AvgMs = $measure.AvgMs
            MinMs = $measure.MinMs
            MaxMs = $measure.MaxMs
            JitterEstimateMs = $measure.JitterEstimateMs
        })
    }
    catch {
        Write-Host "Relay test failed: $($_.Exception.Message)" -ForegroundColor Red
    }
    finally {
        if ($started) {
            try {
                Stop-RelayTunnel -Name $profile.Name -Executable $exe
            }
            catch {
                Write-Host "Could not automatically remove tunnel '$($profile.Name)': $($_.Exception.Message)" -ForegroundColor Red
                Write-Host ('Disconnect manually: .\tools\GameRouteTunnel.ps1 -Mode Disconnect -TunnelName "{0}" -Confirm' -f $profile.Name)
            }
        }
    }
}

Write-Host ''
Write-Host '=== Direct vs relay results ===' -ForegroundColor Cyan
$results | Format-Table Route, Received, Sent, LossPercent, AvgMs, MinMs, MaxMs, JitterEstimateMs -AutoSize
Write-Host 'Compare packet loss and jitter as well as average latency.'
Write-Host 'ICMP may be blocked or deprioritized. Confirm results in the actual game before choosing a relay.'
Write-Host 'All relay tests are sequential; test tunnels are disconnected automatically.'
) {
            $newSection = $Matches.section
            if ($newSection -notin @('Interface', 'Peer')) {
                throw "Unsupported section [$newSection]. Only [Interface] and [Peer] are accepted."
            }
            if ($seenSections.ContainsKey($newSection)) {
                throw "Multiple [$newSection] sections are not supported by this profile."
            }
            $seenSections[$newSection] = $true
            $section = $newSection
            continue
        }

        if (-not $section) { throw 'Found a setting before [Interface].' }

        $pair = $line -split '=', 2
        if ($pair.Count -ne 2) { throw 'Invalid config line. Expected key = value.' }
        $key = $pair[0].Trim()
        $value = $pair[1].Trim()
        if (-not $value) { throw "The $key setting has an empty value." }

        $interfaceKeys = @('PrivateKey', 'Address', 'ListenPort', 'MTU')
        $peerKeys = @('PublicKey', 'PresharedKey', 'AllowedIPs', 'Endpoint', 'PersistentKeepalive')

        if ($section -eq 'Interface') {
            if ($key -notin $interfaceKeys) {
                throw "Unsupported [Interface] setting '$key'. DNS and custom commands are intentionally disallowed."
            }
            if ($interface.ContainsKey($key)) { throw "Duplicate [Interface] setting: $key" }
            $interface[$key] = $value
        }
        else {
            if ($key -notin $peerKeys) { throw "Unsupported [Peer] setting '$key'." }
            if ($peer.ContainsKey($key)) { throw "Duplicate [Peer] setting: $key" }
            $peer[$key] = $value
        }
    }

    foreach ($key in @('PrivateKey', 'Address')) {
        if (-not $interface.ContainsKey($key)) { throw "Missing [Interface] setting: $key" }
    }
    foreach ($key in @('PublicKey', 'AllowedIPs', 'Endpoint')) {
        if (-not $peer.ContainsKey($key)) { throw "Missing [Peer] setting: $key" }
    }

    $allowedAddresses = [System.Collections.Generic.List[System.Net.IPAddress]]::new()
    foreach ($entry in ($peer.AllowedIPs -split ',')) {
        $parts = $entry.Trim() -split '/', 2
        if ($parts.Count -ne 2) { throw "AllowedIPs must use explicit host routes (/32 or /128): $entry" }

        $ip = $null
        if (-not [System.Net.IPAddress]::TryParse($parts[0].Trim(), [ref]$ip)) {
            throw "Invalid IP in AllowedIPs: $entry"
        }

        $prefix = 0
        if (-not [int]::TryParse($parts[1].Trim(), [ref]$prefix)) {
            throw "Invalid prefix in AllowedIPs: $entry"
        }

        $hostPrefix = if ($ip.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork) { 32 } else { 128 }
        if ($prefix -ne $hostPrefix) {
            throw "Only single-host routes are accepted. Use $($ip.IPAddressToString)/$hostPrefix instead of $entry."
        }
        $null = $allowedAddresses.Add($ip)
    }

    if ($allowedAddresses.Count -eq 0) { throw 'AllowedIPs is empty.' }

    if ($peer.Endpoint -match '^\[(?<host>[^\]]+)\]:(?<port>\d+)$') {
        $endpointHost = $Matches.host
        $endpointPort = [int]$Matches.port
    }
    elseif ($peer.Endpoint -match '^(?<host>[^:]+):(?<port>\d+)$') {
        $endpointHost = $Matches.host
        $endpointPort = [int]$Matches.port
    }
    else {
        throw "Invalid WireGuard Endpoint: $($peer.Endpoint)"
    }

    if ($endpointPort -lt 1 -or $endpointPort -gt 65535) { throw 'Endpoint port must be between 1 and 65535.' }

    $endpointAddresses = @(Resolve-HostAddresses -HostName $endpointHost)
    foreach ($endpointAddress in $endpointAddresses) {
        foreach ($allowedAddress in $allowedAddresses) {
            if ($endpointAddress.Equals($allowedAddress)) {
                throw 'The WireGuard endpoint must not be routed into its own tunnel.'
            }
        }
    }

    $name = [System.IO.Path]::GetFileNameWithoutExtension($fullPath)
    if ($name -notmatch '^[A-Za-z0-9._-]{1,48}$') {
        throw 'Config filename must contain only letters, numbers, dots, underscores or hyphens; max 48 characters.'
    }

    return [pscustomobject]@{
        Path = $fullPath
        Name = $name
        Peer = $peer
        AllowedAddresses = @($allowedAddresses)
        EndpointHost = $endpointHost
        EndpointPort = $endpointPort
    }
}

function Get-NormalizedIp {
    param([Parameter(Mandatory = $true)][string]$Value)

    $parsed = $null
    if (-not [System.Net.IPAddress]::TryParse($Value.Trim(), [ref]$parsed)) {
        throw "Target must be a literal game-server IP address, not a hostname: $Value"
    }
    return $parsed
}

function Test-TargetInProfile {
    param($Profile, [System.Net.IPAddress]$Address)

    foreach ($allowed in $Profile.AllowedAddresses) {
        if ($allowed.Equals($Address)) { return $true }
    }
    return $false
}

function Measure-Icmp {
    param([System.Net.IPAddress]$Address, [int]$Count)

    $ping = [System.Net.NetworkInformation.Ping]::new()
    $times = [System.Collections.Generic.List[double]]::new()
    try {
        for ($i = 1; $i -le $Count; $i++) {
            try {
                $reply = $ping.Send($Address, 1500)
                if ($reply.Status -eq [System.Net.NetworkInformation.IPStatus]::Success) {
                    $null = $times.Add([double]$reply.RoundtripTime)
                }
            }
            catch {
                # Count ICMP timeout/errors as missed replies.
            }
            if ($i -lt $Count) { Start-Sleep -Milliseconds 250 }
        }
    }
    finally {
        $ping.Dispose()
    }

    $received = $times.Count
    $loss = [math]::Round((($Count - $received) / [double]$Count) * 100, 1)
    $min = $null
    $avg = $null
    $max = $null
    $jitter = $null

    if ($received -gt 0) {
        $m = $times | Measure-Object -Average -Minimum -Maximum
        $min = [math]::Round($m.Minimum, 1)
        $avg = [math]::Round($m.Average, 1)
        $max = [math]::Round($m.Maximum, 1)

        if ($received -gt 1) {
            $deltas = [System.Collections.Generic.List[double]]::new()
            for ($i = 1; $i -lt $times.Count; $i++) {
                $null = $deltas.Add([math]::Abs($times[$i] - $times[$i - 1]))
            }
            $jitter = [math]::Round(($deltas | Measure-Object -Average).Average, 1)
        }
    }

    return [pscustomobject]@{
        Received = $received
        Sent = $Count
        LossPercent = $loss
        AvgMs = $avg
        MinMs = $min
        MaxMs = $max
        JitterEstimateMs = $jitter
    }
}

function Invoke-WireGuard {
    param([string]$Executable, [string[]]$Arguments)

    $output = @(& $Executable @Arguments 2>&1)
    if ($LASTEXITCODE -ne 0) {
        throw "WireGuard command failed ($LASTEXITCODE): $(($output | ForEach-Object { "$_" }) -join '; ')"
    }
}

function Get-TunnelServiceName {
    param([string]$Name)
    return ('WireGuardTunnel$' + $Name)
}

function Start-RelayTunnel {
    param($Profile, [string]$Executable, [int]$WaitSeconds)

    $serviceName = Get-TunnelServiceName -Name $Profile.Name
    if (Get-Service -Name $serviceName -ErrorAction SilentlyContinue) {
        throw "Tunnel service '$serviceName' already exists. The script will not take over an existing tunnel."
    }

    Invoke-WireGuard -Executable $Executable -Arguments @('/installtunnelservice', $Profile.Path)

    $deadline = (Get-Date).AddSeconds($WaitSeconds)
    do {
        Start-Sleep -Milliseconds 500
        $service = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
        if ($null -ne $service -and $service.Status -eq 'Running') {
            Start-Sleep -Seconds 2
            return $serviceName
        }
    } while ((Get-Date) -lt $deadline)

    throw "Tunnel service did not reach Running state within $WaitSeconds seconds."
}

function Stop-RelayTunnel {
    param([string]$Name, [string]$Executable)

    $serviceName = Get-TunnelServiceName -Name $Name
    if (-not (Get-Service -Name $serviceName -ErrorAction SilentlyContinue)) {
        Write-Host "Tunnel '$Name' is not installed." -ForegroundColor Yellow
        return
    }

    Invoke-WireGuard -Executable $Executable -Arguments @('/uninstalltunnelservice', $Name)
    Write-Host "Tunnel '$Name' disconnected." -ForegroundColor Green
}

Write-Host ''
Write-Host '=== Pazyfa Game Route Optimizer ===' -ForegroundColor Cyan
Write-Host 'Only exact server IP routes (/32 or /128) are accepted; full-tunnel configs are rejected.'
Write-Host ''

if ($Mode -eq 'Disconnect') {
    Assert-Administrator
    if ([string]::IsNullOrWhiteSpace($TunnelName)) {
        if ($ConfigPath.Count -eq 1) {
            $TunnelName = [System.IO.Path]::GetFileNameWithoutExtension($ConfigPath[0])
        }
        else {
            throw 'Specify -TunnelName, or provide exactly one -ConfigPath to infer the tunnel name.'
        }
    }
    if ($TunnelName -notmatch '^[A-Za-z0-9._-]{1,48}$') { throw 'Invalid tunnel name.' }

    $exe = Get-WireGuardExecutable
    if ($PSCmdlet.ShouldProcess($TunnelName, 'Disconnect and remove the WireGuard tunnel service')) {
        Stop-RelayTunnel -Name $TunnelName -Executable $exe
    }
    exit 0
}

if ($Mode -eq 'Validate') {
    if ($ConfigPath.Count -lt 1) { throw 'Provide local WireGuard config files using -ConfigPath.' }

    foreach ($path in $ConfigPath) {
        $profile = Read-RestrictedWireGuardConfig -Path $path
        Write-Host "VALID: $($profile.Name)" -ForegroundColor Green
        Write-Host "  Relay: $($profile.EndpointHost):$($profile.EndpointPort)"
        Write-Host "  Routed server IPs: $(($profile.AllowedAddresses | ForEach-Object { $_.IPAddressToString }) -join ', ')"
    }

    Write-Host 'Validation only. No tunnel was started and no network settings were changed.'
    exit 0
}

Assert-Administrator
if ([string]::IsNullOrWhiteSpace($Target)) { throw 'Provide the exact game-server IP using -Target.' }
if ($ConfigPath.Count -lt 1) { throw 'Provide at least one WireGuard profile using -ConfigPath.' }

$targetAddress = Get-NormalizedIp -Value $Target
$profiles = @()
foreach ($path in $ConfigPath) {
    $profile = Read-RestrictedWireGuardConfig -Path $path
    if (-not (Test-TargetInProfile -Profile $profile -Address $targetAddress)) {
        throw "Profile '$($profile.Name)' does not route $Target. Add $Target/32 or $Target/128 to its AllowedIPs on the relay profile."
    }
    $profiles += $profile
}

if (@($profiles | Group-Object Name | Where-Object { $_.Count -gt 1 }).Count -gt 0) {
    throw 'Each relay profile must have a unique filename.'
}

$exe = Get-WireGuardExecutable

if ($Mode -eq 'Connect') {
    if ($profiles.Count -ne 1) { throw 'Connect mode accepts exactly one profile. Use Compare to test several relays.' }

    $profile = $profiles[0]
    if ($PSCmdlet.ShouldProcess($profile.Name, "Connect to relay for game server $Target")) {
        $service = Start-RelayTunnel -Profile $profile -Executable $exe -WaitSeconds $TunnelWaitSeconds
        Write-Host "Connected: $($profile.Name)" -ForegroundColor Green
        Write-Host "Tunnel service: $service"
        Write-Host "Only $Target is routed through this tunnel; other destinations keep using the normal route."
        Write-Host ('Disconnect with: .\tools\GameRouteTunnel.ps1 -Mode Disconnect -TunnelName "{0}" -Confirm' -f $profile.Name)
    }
    exit 0
}

Write-Host "Measuring direct path to $Target..." -ForegroundColor Cyan
$direct = Measure-Icmp -Address $targetAddress -Count $PingCount
$results = [System.Collections.Generic.List[object]]::new()
$results.Add([pscustomobject]@{
    Route = 'DIRECT'
    Received = $direct.Received
    Sent = $direct.Sent
    LossPercent = $direct.LossPercent
    AvgMs = $direct.AvgMs
    MinMs = $direct.MinMs
    MaxMs = $direct.MaxMs
    JitterEstimateMs = $direct.JitterEstimateMs
})

foreach ($profile in $profiles) {
    Write-Host ''
    Write-Host "Testing relay: $($profile.Name)" -ForegroundColor Cyan
    if (-not $PSCmdlet.ShouldProcess($profile.Name, "Temporarily start the WireGuard route and ping $Target")) { continue }

    $started = $false
    try {
        $null = Start-RelayTunnel -Profile $profile -Executable $exe -WaitSeconds $TunnelWaitSeconds
        $started = $true
        $measure = Measure-Icmp -Address $targetAddress -Count $PingCount
        $results.Add([pscustomobject]@{
            Route = $profile.Name
            Received = $measure.Received
            Sent = $measure.Sent
            LossPercent = $measure.LossPercent
            AvgMs = $measure.AvgMs
            MinMs = $measure.MinMs
            MaxMs = $measure.MaxMs
            JitterEstimateMs = $measure.JitterEstimateMs
        })
    }
    catch {
        Write-Host "Relay test failed: $($_.Exception.Message)" -ForegroundColor Red
    }
    finally {
        if ($started) {
            try {
                Stop-RelayTunnel -Name $profile.Name -Executable $exe
            }
            catch {
                Write-Host "Could not automatically remove tunnel '$($profile.Name)': $($_.Exception.Message)" -ForegroundColor Red
                Write-Host ('Disconnect manually: .\tools\GameRouteTunnel.ps1 -Mode Disconnect -TunnelName "{0}" -Confirm' -f $profile.Name)
            }
        }
    }
}

Write-Host ''
Write-Host '=== Direct vs relay results ===' -ForegroundColor Cyan
$results | Format-Table Route, Received, Sent, LossPercent, AvgMs, MinMs, MaxMs, JitterEstimateMs -AutoSize
Write-Host 'Compare packet loss and jitter as well as average latency.'
Write-Host 'ICMP may be blocked or deprioritized. Confirm results in the actual game before choosing a relay.'
Write-Host 'All relay tests are sequential; test tunnels are disconnected automatically.'
