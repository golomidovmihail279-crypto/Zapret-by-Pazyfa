#requires -Version 5.1
<#
.SYNOPSIS
  Compares DNS resolver response times without changing Windows settings.
.DESCRIPTION
  Tests several public DNS resolvers against the same domains. This measures
  name-resolution response time only; it does not measure game ping or route
  quality. No DNS settings, routes, firewall rules, services, or registry keys
  are modified.
#>
[CmdletBinding()]
param(
    [string[]]$Domains = @('steampowered.com', 'dayz.com', 'microsoft.com'),
    [ValidateRange(1, 10)]
    [int]$Rounds = 4,
    [string]$OutputDirectory
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if (-not (Get-Command Resolve-DnsName -ErrorAction SilentlyContinue)) {
    throw 'Resolve-DnsName is unavailable. Run this script in Windows PowerShell 5.1 or a supported PowerShell version with the DnsClient module.'
}

$resolvers = @(
    [pscustomobject]@{ Name = 'Cloudflare'; Server = '1.1.1.1' },
    [pscustomobject]@{ Name = 'Google'; Server = '8.8.8.8' },
    [pscustomobject]@{ Name = 'Quad9'; Server = '9.9.9.9' }
)

$results = [System.Collections.Generic.List[object]]::new()
Write-Host ''
Write-Host '=== GameNet DNS benchmark ===' -ForegroundColor Cyan
Write-Host 'Read-only test. Windows DNS settings will NOT be changed.'
Write-Host 'This measures DNS lookup time, not DayZ ping.'
Write-Host ''

foreach ($domain in $Domains) {
    foreach ($resolver in $resolvers) {
        $times = [System.Collections.Generic.List[double]]::new()
        $errors = 0

        for ($round = 1; $round -le $Rounds; $round++) {
            $watch = [System.Diagnostics.Stopwatch]::StartNew()
            try {
                $null = Resolve-DnsName -Name $domain -Server $resolver.Server -Type A -DnsOnly -NoHostsFile -ErrorAction Stop
                $watch.Stop()
                $null = $times.Add($watch.Elapsed.TotalMilliseconds)
            }
            catch {
                $watch.Stop()
                $errors++
            }
        }

        $median = $null
        if ($times.Count -gt 0) {
            $sorted = @($times | Sort-Object)
            $middle = [int][math]::Floor($sorted.Count / 2)
            if (($sorted.Count % 2) -eq 0) {
                $median = [math]::Round(($sorted[$middle - 1] + $sorted[$middle]) / 2, 1)
            }
            else {
                $median = [math]::Round($sorted[$middle], 1)
            }
        }

        $results.Add([pscustomobject]@{
            Domain = $domain
            Resolver = $resolver.Name
            Server = $resolver.Server
            SuccessfulLookups = $times.Count
            FailedLookups = $errors
            MedianMs = $median
            MinMs = if ($times.Count -gt 0) { [math]::Round(($times | Measure-Object -Minimum).Minimum, 1) } else { $null }
        })
    }
}

$results |
    Sort-Object Domain, @{ Expression = { if ($null -eq $_.MedianMs) { [double]::PositiveInfinity } else { $_.MedianMs } } } |
    Format-Table Domain, Resolver, Server, SuccessfulLookups, FailedLookups, MedianMs, MinMs -AutoSize

$available = @($results | Where-Object { $null -ne $_.MedianMs })
if ($available.Count -gt 0) {
    Write-Host ''
    Write-Host 'Fastest measured resolver per domain (DNS lookup only):' -ForegroundColor Cyan
    $available | Group-Object Domain | ForEach-Object {
        $best = $_.Group | Sort-Object MedianMs | Select-Object -First 1
        Write-Host ("{0}: {1} ({2} ms median)" -f $best.Domain, $best.Resolver, $best.MedianMs)
    }
}
else {
    Write-Host 'No resolver returned successful answers. The network or DNS policy may block these tests.' -ForegroundColor Yellow
}

if ([string]::IsNullOrWhiteSpace($OutputDirectory)) {
    $OutputDirectory = Join-Path $PSScriptRoot '..\reports'
}
$OutputDirectory = [System.IO.Path]::GetFullPath($OutputDirectory)
if (-not (Test-Path -LiteralPath $OutputDirectory)) {
    $null = New-Item -ItemType Directory -Path $OutputDirectory -Force
}

$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$jsonPath = Join-Path $OutputDirectory "dns-benchmark-$stamp.json"
$csvPath = Join-Path $OutputDirectory "dns-benchmark-$stamp.csv"
$results | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $jsonPath -Encoding UTF8
$results | Export-Csv -LiteralPath $csvPath -NoTypeInformation -Encoding UTF8

Write-Host ''
Write-Host "Reports saved to: $OutputDirectory"
Write-Host 'Do not select a DNS server solely because it is fastest here. DNS lookup speed does not reduce latency after DayZ has connected to its server.'
