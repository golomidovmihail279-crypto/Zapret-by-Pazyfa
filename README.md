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
