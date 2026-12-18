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

## Pazyfa GameNet GUI

Запуск: двойной щелчок по `Run-PazyfaGameNet-GUI.bat`.

GUI проверяет ICMP-задержку до шлюза, контрольного узла и введённого игрового адреса, показывает примерные потери ICMP и запускает `tracert`. Фоновая служба дополнительно записывает накопительные счётчики и расчётную скорость приёма/отправки по сетевым адаптерам, а также TCP-соединения и локальные/удалённые endpoint-адреса UDP для процессов DayZ/DayZ_x64. Также есть сравнение времени DNS-запросов, очистка DNS-кэша и смена DNS с резервной копией и восстановлением. Для смены и восстановления DNS запусти GUI от имени администратора.

Ограничения: ICMP не равен игровому UDP-трафику; сведения `netstat` по UDP — это только endpoint-метаданные, а не точная скорость или задержка игрового UDP; DNS не уменьшает задержку уже установленного игрового соединения. Программа не восстанавливает пакеты, потерянные на линии провайдера, и пока не включает туннель или VPN-relay. Перед публикацией отчёта удали из него IP-адреса, если не хочешь ими делиться.

В GUI также есть кнопка **«Диагностика интернета / провайдера»**. Она в режиме чтения проверяет активный IPv4-адаптер, адрес и шлюз, ICMP-ответы роутера и внешнего узла, TCP-доступ к порту 443 и DNS-разрешение. Результат помогает отличить вероятную локальную проблему DNS от отсутствия внешнего доступа. Это предварительная диагностика, а не точное подтверждение аварии МТС: ICMP может блокироваться, а тест с одного ПК не доказывает состояние всей линии. Если интернет одновременно отсутствует на телефоне и нескольких компьютерах, обращайся к провайдеру; кнопка не перезапускает роутер и не меняет настройки.

Кнопка **«Сформировать обращение»** создаёт TXT-файл с шаблоном технической заявки и кратким снимком диагностики (адаптер, локальный IP, шлюз, DNS, TCP и DNS-тесты). Текст также копируется в буфер обмена. Перед отправкой нужно заполнить договор/адрес и контактные данные, проверить содержимое и при желании удалить локальные IP/DNS. Программа не отправляет обращение автоматически и не запрашивает пароли или коды.


## Windows network repair GUI

Запуск через `Run-PazyfaGameNet-Repair.bat` (запрашивает права администратора). Доступны отдельные действия: очистка DNS-кэша, обновление DHCP-адреса, сброс Winsock, сброс TCP/IP и перезапуск Ethernet-адаптера. Каждое действие требует отдельного подтверждения. DHCP renew и перезапуск адаптера временно прерывают соединение; сброс Winsock/TCP-IP требует перезагрузки. Не выполняй все сбросы подряд без причины.

Эти действия исправляют только некоторые локальные проблемы Windows. Они не могут восстановить пакеты, потерянные у провайдера, на перегруженном роутере или на маршруте до игрового сервера. Приложение пока не создаёт игровой туннель. Проверка на реальном Windows-ПК ещё необходима.

## Управление трафиком DayZ

В GUI добавлены кнопки включения и отключения локальной Windows QoS-политики для `DayZ_x64.exe`. Правило помечает трафик значением DSCP 46 (EF); отключение удаляет только правило с именем `PazyfaGameNet-DayZ`. Для изменения политики нужны права администратора и подтверждение пользователя.

Это не гарантирует снижение ping: роутер и сеть провайдера могут игнорировать или сбрасывать DSCP. Правило не меняет маршрут, не увеличивает пропускную способность и не повышает приоритет на оборудовании МТС. Проверять результат нужно сравнением одинаковых игровых сессий до и после включения.

## Управление фоновой исходящей нагрузкой

В GUI добавлены ручные правила Windows QoS для выбранного приложения: укажи имя EXE и лимит в Кбит/с, затем подтверди создание. Правило ограничивает исходящий трафик указанного приложения; входящую скорость загрузки оно напрямую не ограничивает. DayZ_x64.exe запрещён для этого фонового лимитера. Снять можно только правило с именем Pazyfa для указанного EXE. Нужны права администратора.

Это помогает уменьшить конкуренцию за исходящий канал на самом ПК, если выбранное приложение действительно создаёт upload-нагрузку. Не включай лимит для системных процессов и не ставь слишком низкое значение: это может нарушить синхронизацию и отправку файлов. QoS не перехватывает содержимое всех пакетов и не управляет сетью МТС.

## Pazyfa GameNet background service

GitHub Actions workflow \`.github/workflows/gamenet-build.yml\` builds the .NET 8 service for Windows x64, validates the GUI PowerShell syntax, and publishes a self-contained service artifact named \`PazyfaGameNet-Service-win-x64\`.

After downloading and extracting that artifact, place \`Install-PazyfaGameNet-Service.ps1\` beside \`PazyfaGameNet.Service.exe\` and run PowerShell as Administrator:

\`\`\`powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Install-PazyfaGameNet-Service.ps1
\`\`\`

The script asks before installation, creates the automatic Windows service \`PazyfaGameNet\`, and starts it. To remove only the service (without deleting the executable or telemetry), run:

\`\`\`powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Install-PazyfaGameNet-Service.ps1 -Remove
\`\`\`

The service writes JSON Lines telemetry to \`%ProgramData%\Pazyfa\GameNet\telemetry.jsonl\`. It records adapter byte counters, estimated receive/send rates and link utilization, ICMP probe summaries, TCP connection metadata, and UDP endpoint metadata for DayZ processes. The first adapter sample has no rate because a previous counter sample is needed. UDP endpoint metadata is not a measurement of game UDP latency or per-process bandwidth. The service does not capture packet payloads, change routes, or tune the ISP connection.
