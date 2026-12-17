# Zapret-by-Pazyfa

Персональный Windows-проект. В репозитории добавлен отдельный инструмент диагностики игрового соединения.

## Game Network Diagnostics

Скрипт `tools/GameNetworkCheck.ps1` проверяет качество обычного сетевого соединения до одного указанного сервера:

- разрешение имени в IP-адрес и время ответа DNS;
- ICMP-задержку, потери пакетов и примерный jitter;
- подключение к одному указанному TCP-порту;
- активные сетевые адаптеры, шлюзы и DNS-серверы;
- необязательный маршрут до узла через `tracert`.

Скрипт предназначен для Windows 10/11 и Windows PowerShell 5.1. Он не требует прав администратора и не меняет DNS, маршруты, брандмауэр, драйверы или системные службы.

### Запуск

Открой PowerShell в корне репозитория:

```powershell
powershell.exe -NoProfile -File .\tools\GameNetworkCheck.ps1 -Target "адрес-игрового-сервера"
```

Проверка конкретного TCP-порта:

```powershell
powershell.exe -NoProfile -File .\tools\GameNetworkCheck.ps1 -Target "server.example.net" -Port 27015
```

Дополнительный маршрут до сервера:

```powershell
powershell.exe -NoProfile -File .\tools\GameNetworkCheck.ps1 -Target "server.example.net" -TraceRoute
```

Можно изменить количество ICMP-запросов и тайм-аут:

```powershell
powershell.exe -NoProfile -File .\tools\GameNetworkCheck.ps1 -Target "server.example.net" -PingCount 40 -TimeoutMs 2000
```

Отчёт сохраняется в текущую папку. Для другого пути используй `-OutFile "C:\Temp\network-report.txt"`. Отчёт может содержать локальные IP-адреса, шлюз и DNS-серверы: проверь его перед публикацией. Файлы `network-report_*.txt` исключены из Git через `.gitignore`.

### Как читать отчёт

- **RTT** — время прохождения пакета туда и обратно.
- **Packet loss** — доля запросов, на которые не пришёл ICMP-ответ.
- **Approx. jitter** — средняя разница между соседними успешными ICMP-ответами; это ориентир, а не точное измерение игрового jitter.
- **TCP test** — проверка только указанного TCP-порта. Многие игры используют UDP, поэтому успешная или неуспешная TCP-проверка не доказывает доступность игрового UDP-трафика.
- **Traceroute** — маршрут может отображаться не полностью, если промежуточные узлы не отвечают.

Важно: некоторые серверы и сети ограничивают ICMP. Поэтому 100% потерь в ping-тесте не всегда означает, что игра не подключится.

## Границы проекта

Этот диагностический модуль не реализует обход сетевых ограничений и не подменяет сетевые настройки Windows. Он нужен для измерения качества соединения и сбора отчёта для поиска причин лагов.

## Лицензия

MIT. См. [LICENSE](LICENSE).

## Pazyfa GameNet Optimizer

Скрипт `tools/GameNetOptimizer.ps1` сначала работает в режиме **Audit**: показывает активный физический сетевой адаптер, состояние RSS, шлюз и DNS, а также сравнивает ping до роутера и до указанного игрового сервера. Он помогает отделить проблемы домашнего Wi-Fi/кабеля от проблем за пределами домашней сети.

### Проверка без изменений

Открой PowerShell в папке проекта:

```powershell
powershell.exe -NoProfile -File .\tools\GameNetOptimizer.ps1 -Mode Audit -Target "адрес-игрового-сервера"
```

Если подключено несколько сетевых адаптеров, укажи нужный по имени:

```powershell
powershell.exe -NoProfile -File .\tools\GameNetOptimizer.ps1 -Mode Audit -InterfaceAlias "Ethernet" -Target "адрес-игрового-сервера"
```

### Необязательная настройка RSS

RSS (Receive Side Scaling) распределяет обработку входящего сетевого трафика между процессорами. Это может помочь сетевой производительности на совместимых адаптерах под нагрузкой, но **не гарантирует уменьшение игрового ping**. Wi-Fi-адаптеры часто не поддерживают RSS.

Только если аудит показывает, что совместимый адаптер поддерживает RSS, но функция выключена, можно отдельно запустить PowerShell **от имени администратора**:

```powershell
powershell.exe -NoProfile -File .\tools\GameNetOptimizer.ps1 -Mode OptimizeRss -InterfaceAlias "Ethernet" -Confirm
```

Включение RSS может на короткое время перезапустить сетевой адаптер и оборвать соединение. Исходное состояние сохраняется в `%LOCALAPPDATA%\Zapret-by-Pazyfa\backups\rss-backup.json`.

Чтобы вернуть исходное состояние:

```powershell
powershell.exe -NoProfile -File .\tools\GameNetOptimizer.ps1 -Mode RestoreRss -InterfaceAlias "Ethernet" -Confirm
```

Можно сначала посмотреть план действий без изменений, используя `-WhatIf`.

### Что скрипт намеренно не делает

Он не меняет DNS, MTU, маршруты, брандмауэр, реестр, TCP autotuning, Nagle, приоритеты процессов или скрытые параметры драйверов. Подобные универсальные «gaming tweaks» часто не уменьшают задержку, а иногда ухудшают стабильность. В проекте не обещается обход интернет-ограничений или гарантированное снижение ping.

Для настоящего улучшения соединения сначала сравни ping до шлюза и игрового сервера, проверь соединение по Ethernet вместо Wi-Fi, а также измерь задержку в простое и во время загрузки. Если ping резко растёт при загрузке/выгрузке, узким местом может быть очередь роутера (bufferbloat); это обычно решается настройкой QoS/SQM на совместимом роутере, а не случайными параметрами Windows.

Официальная документация Microsoft:
- [Get-NetAdapterRss](https://learn.microsoft.com/powershell/module/netadapter/get-netadapterrss)
- [Enable-NetAdapterRss](https://learn.microsoft.com/powershell/module/netadapter/enable-netadapterrss)
- [Receive Side Scaling overview](https://learn.microsoft.com/windows-hardware/drivers/network/introduction-to-receive-side-scaling)


## Pazyfa Game Route Optimizer (WireGuard relay)

`tools/GameRouteTunnel.ps1` adds a **game-server-only WireGuard route**. It compares the direct ICMP path with one or more relay profiles, can connect one profile, and can disconnect it again.

This does not change the route inside the ISP network. It encapsulates packets to a relay you control; the ISP still carries the outer connection to that relay. This may help when the provider has a poor route to a game server but a better route to the relay. It can also make latency worse, so measure before using it.

### Requirements

- Windows 10/11 and Windows PowerShell 5.1.
- The official WireGuard for Windows client: https://www.wireguard.com/install/
- One or more WireGuard relay servers that you administer or are authorized to use.
- Each relay must be configured by its operator to forward traffic to the selected game-server IP. Installing the client alone does not create a relay server.

### Important routing limit

The tool accepts only host routes in WireGuard `AllowedIPs`: IPv4 `/32` and IPv6 `/128`. It rejects broad routes such as `0.0.0.0/0`, does not accept a DNS override or custom shell commands, and does not change the Windows default route. Routing is by destination IP, **not by game process**: all applications connecting to that exact IP use the relay while the tunnel is active. Other destination IPs continue over the normal connection.

### Example client profile

Create the config locally, outside this repository. Replace the placeholders with values from your own relay and the exact game-server IP:

```ini
[Interface]
PrivateKey = CLIENT_PRIVATE_KEY
Address = 10.77.0.2/32

[Peer]
PublicKey = RELAY_PUBLIC_KEY
Endpoint = RELAY_PUBLIC_IP:51820
AllowedIPs = GAME_SERVER_IP/32
PersistentKeepalive = 25
```

For an IPv6 game server, use its exact address with `/128`. The client and relay need corresponding WireGuard peer settings. The relay also needs IP forwarding and an appropriate return/NAT route for the game-server network.

**Never commit a real WireGuard config or private key.** The repository ignores `*.conf` files. Keep profiles in a local folder and do not send private keys in chat.

### Validate a profile (no admin rights; no network changes)

```powershell
powershell.exe -NoProfile -File .\tools\GameRouteTunnel.ps1 -Mode Validate -ConfigPath "C:\PazyfaRoutes\relay-de.conf"
```

### Compare direct path with multiple relays

Open PowerShell as Administrator:

```powershell
powershell.exe -NoProfile -File .\tools\GameRouteTunnel.ps1 -Mode Compare -Target "GAME_SERVER_IP" -ConfigPath "C:\PazyfaRoutes\relay-de.conf" "C:\PazyfaRoutes\relay-fi.conf" -Confirm
```

The script measures direct ICMP first, then starts each tunnel one at a time, measures again, and disconnects the test tunnel. Each profile must contain the same target IP as a host route in `AllowedIPs`.

### Connect to the selected relay

```powershell
powershell.exe -NoProfile -File .\tools\GameRouteTunnel.ps1 -Mode Connect -Target "GAME_SERVER_IP" -ConfigPath "C:\PazyfaRoutes\relay-de.conf" -Confirm
```

Disconnect:

```powershell
powershell.exe -NoProfile -File .\tools\GameRouteTunnel.ps1 -Mode Disconnect -TunnelName "relay-de" -Confirm
```

### What the measurements mean

The comparison reports packet loss, average/minimum/maximum ICMP RTT and a simple jitter estimate. ICMP is not the game's UDP/TCP traffic and some servers filter it; therefore, the figures are a screening test, not proof of actual in-game latency. Check the result in the game itself before keeping a route.

The best relay is not necessarily the geographically closest one. Its route from your ISP and its route onward to the game server both matter. A relay adds an extra hop and encryption overhead; if either leg is poor, the direct route wins.

### Technical references

- [WireGuard for Windows: tunnel service commands](https://github.com/WireGuard/wireguard-windows/blob/master/docs/enterprise.md)
- [WireGuard for Windows: AllowedIPs become routes on the WireGuard interface](https://github.com/WireGuard/wireguard-windows/blob/master/docs/netquirk.md)
- [WireGuard protocol overview](https://www.wireguard.com/protocol/)
