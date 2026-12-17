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
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tools\GameNetworkCheck.ps1 -Target "адрес-игрового-сервера"
```

Проверка конкретного TCP-порта:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tools\GameNetworkCheck.ps1 -Target "server.example.net" -Port 27015
```

Дополнительный маршрут до сервера:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tools\GameNetworkCheck.ps1 -Target "server.example.net" -TraceRoute
```

Можно изменить количество ICMP-запросов и тайм-аут:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tools\GameNetworkCheck.ps1 -Target "server.example.net" -PingCount 40 -TimeoutMs 2000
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