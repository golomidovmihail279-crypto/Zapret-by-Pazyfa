# Pazyfa GameNet — architecture

## Goal
Improve connection stability for online games on Windows through transparent monitoring and conservative traffic management. The first target is DayZ over Ethernet.

## Important limits
- Network tuning can affect latency, jitter, packet loss, and disconnects; it does not directly increase rendering FPS.
- DNS only affects name resolution and usually does not change latency after a game connection is established.
- A VPN/WireGuard tunnel needs a remote relay. It can improve a poor route only when the relay has a better path; it can also make latency worse.
- Lost packets cannot be recovered by a local optimizer. The app can measure loss and reduce avoidable local congestion.

## Proposed components
1. **GameNet UI** — shows adapter, game process, connection state, latency, jitter, loss, active profile, and an event log.
2. **Windows background service** — runs with least privilege; starts on demand or at login; exposes a narrow authenticated local control interface.
3. **Traffic observer** — identifies game flows by process and endpoints using supported Windows networking telemetry. Capture metadata first; do not store packet payloads by default.
4. **Policy engine** — applies reversible, documented settings only after measurement: per-game Windows QoS policy where supported, DNS profile selection, and optional adapter/route diagnostics.
5. **Optional WireGuard module** — disabled until the user supplies a trusted relay configuration. Show the direct-versus-tunnel measurements before recommending a route.

## Safe operating rules
- Never silently change routes, DNS, firewall rules, MTU, registry, or adapter settings.
- Before every disruptive change, show the exact change and require confirmation.
- Save the previous configuration and provide one-click rollback.
- Do not inject, rewrite, spoof, or flood packets; do not interfere with ISP infrastructure or other users' traffic.
- Automatically revert a profile if latency, loss, or connectivity gets worse.
- Keep a timestamped local log; avoid collecting payloads, credentials, or unrelated browsing data.

## Measurement and acceptance
Measure a baseline and each profile under comparable conditions. Track median and 95th-percentile RTT, jitter, packet loss, disconnects, and game FPS separately. A profile is accepted only if repeated tests show a meaningful improvement without reducing reliability.

## Development stages
1. Read-only observer and baseline logger.
2. Reversible DNS and QoS profile management with explicit confirmation, including manual per-app outbound caps for background traffic.
3. Background service, UI-to-service communication, startup controls, and rollback.
4. Optional WireGuard relay integration and direct-versus-tunnel comparison.
5. Windows testing on the target PC and the friend's MTS Ethernet connection.

## Current status
The GUI currently has reversible DayZ DSCP marking and manual per-application outbound QoS throttling, plus DNS controls and diagnostics. This is not full packet interception: it does not inspect payloads, optimize arbitrary inbound packets, or change ISP-side scheduling. The background .NET service remains telemetry-only. It now records per-adapter receive/send byte rates between samples and includes UDP endpoint metadata for configured game process names; this is still not packet capture or per-flow bandwidth accounting. Windows build/runtime testing is still required.