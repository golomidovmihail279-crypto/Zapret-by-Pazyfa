# Pazyfa GameNet Service — telemetry prototype

Windows background worker targeting .NET 8. This first stage is read-only.

## What it does
- Samples active network adapters and cumulative byte/packet counters.
- Sends ICMP probes to configured hosts.
- Associates TCP connection metadata from `netstat -ano` with local process names.
- Writes JSON Lines to `%ProgramData%\Pazyfa\GameNet\telemetry.jsonl`.

## Build
Install the .NET 8 SDK on Windows, then run:

```powershell
dotnet publish .\PazyfaGameNet.Service.csproj -c Release -r win-x64 --self-contained false
```

## Important
This prototype does not capture packet payloads, modify traffic, change DNS, install drivers, or create a tunnel. ICMP probe results are not the same as latency to a DayZ server. TCP metadata will not show UDP game flows. Test on Windows before installing as a service.