# Pazyfa GameNet GUI - Windows 10/11, PowerShell 5.1
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()
function Test-Admin { $id=[Security.Principal.WindowsIdentity]::GetCurrent(); (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) }
function Get-ActiveConfig { Get-NetIPConfiguration | Where-Object { $_.NetAdapter.Status -eq 'Up' -and $_.IPv4DefaultGateway } | Select-Object -First 1 }
function Log([string]$s) { $script:out.AppendText(('['+(Get-Date -Format 'HH:mm:ss')+'] '+$s+[Environment]::NewLine)) }
$f=New-Object Windows.Forms.Form; $f.Text='Pazyfa GameNet'; $f.Size=New-Object Drawing.Size(850,690); $f.StartPosition='CenterScreen'; $f.MinimumSize=New-Object Drawing.Size(760,620)
$h=New-Object Windows.Forms.Label; $h.Text='PAZYFA GAMENET'; $h.Font=New-Object Drawing.Font('Segoe UI',18,[Drawing.FontStyle]::Bold); $h.Location='18,12'; $h.Size='400,34'; $f.Controls.Add($h)
$l=New-Object Windows.Forms.Label; $l.Text='IP или адрес игрового сервера (можно оставить пустым)'; $l.Location='20,58'; $l.Size='440,22'; $f.Controls.Add($l)
$target=New-Object Windows.Forms.TextBox; $target.Location='20,82'; $target.Size='490,26'; $f.Controls.Add($target)
$run=New-Object Windows.Forms.Button; $run.Text='Проверить соединение'; $run.Location='525,80'; $run.Size='185,30'; $f.Controls.Add($run)
$dl=New-Object Windows.Forms.Label; $dl.Text='DNS-сервер'; $dl.Location='20,125'; $dl.Size='120,22'; $f.Controls.Add($dl)
$dns=New-Object Windows.Forms.ComboBox; $dns.DropDownStyle='DropDownList'; $dns.Location='20,150'; $dns.Size='220,26'; [void]$dns.Items.Add('Cloudflare — 1.1.1.1'); [void]$dns.Items.Add('Google — 8.8.8.8'); [void]$dns.Items.Add('Quad9 — 9.9.9.9'); $dns.SelectedIndex=0; $f.Controls.Add($dns)
$bench=New-Object Windows.Forms.Button; $bench.Text='Сравнить DNS'; $bench.Location='250,148'; $bench.Size='125,30'; $f.Controls.Add($bench)
$apply=New-Object Windows.Forms.Button; $apply.Text='Применить DNS'; $apply.Location='385,148'; $apply.Size='125,30'; $f.Controls.Add($apply)
$restore=New-Object Windows.Forms.Button; $restore.Text='Вернуть DNS'; $restore.Location='520,148'; $restore.Size='125,30'; $f.Controls.Add($restore)
$flush=New-Object Windows.Forms.Button; $flush.Text='Очистить DNS-кэш'; $flush.Location='655,148'; $flush.Size='145,30'; $f.Controls.Add($flush)
$isp=New-Object Windows.Forms.Button; $isp.Text='Диагностика интернета / провайдера'; $isp.Location='20,185'; $isp.Size='245,30'; $f.Controls.Add($isp)
$case=New-Object Windows.Forms.Button; $case.Text='Сформировать обращение'; $case.Location='275,185'; $case.Size='205,30'; $f.Controls.Add($case)
$qosOn=New-Object Windows.Forms.Button; $qosOn.Text='Включить QoS для DayZ'; $qosOn.Location='20,225'; $qosOn.Size='190,30'; $f.Controls.Add($qosOn)
$qosOff=New-Object Windows.Forms.Button; $qosOff.Text='Отключить QoS DayZ'; $qosOff.Location='220,225'; $qosOff.Size='190,30'; $f.Controls.Add($qosOff)
$bgExeLabel=New-Object Windows.Forms.Label; $bgExeLabel.Text='Фоновое приложение (.exe)'; $bgExeLabel.Location='430,225'; $bgExeLabel.Size='175,22'; $f.Controls.Add($bgExeLabel)
$bgExe=New-Object Windows.Forms.TextBox; $bgExe.Text='OneDrive.exe'; $bgExe.Location='430,248'; $bgExe.Size='145,24'; $f.Controls.Add($bgExe)
$bgRateLabel=New-Object Windows.Forms.Label; $bgRateLabel.Text='Лимит исходящего трафика, Кбит/с'; $bgRateLabel.Location='585,225'; $bgRateLabel.Size='220,22'; $f.Controls.Add($bgRateLabel)
$bgRate=New-Object Windows.Forms.TextBox; $bgRate.Text='512'; $bgRate.Location='585,248'; $bgRate.Size='75,24'; $f.Controls.Add($bgRate)
$bgApply=New-Object Windows.Forms.Button; $bgApply.Text='Ограничить'; $bgApply.Location='670,246'; $bgApply.Size='105,28'; $f.Controls.Add($bgApply)
$bgRemove=New-Object Windows.Forms.Button; $bgRemove.Text='Снять лимит'; $bgRemove.Location='430,280'; $bgRemove.Size='120,28'; $f.Controls.Add($bgRemove)
$out=New-Object Windows.Forms.TextBox; $out.Multiline=$true; $out.ReadOnly=$true; $out.ScrollBars='Vertical'; $out.Font=New-Object Drawing.Font('Consolas',9); $out.Location='20,315'; $out.Size='790,270'; $out.Anchor='Top,Bottom,Left,Right'; $f.Controls.Add($out)
$status=New-Object Windows.Forms.Label; $status.Text='Готово. Настройки сети не меняются без подтверждения.'; $status.Location='20,595'; $status.Size='780,22'; $status.Anchor='Bottom,Left'; $f.Controls.Add($status)
Log 'Диагностика не гарантирует снижение ping. DNS не меняет маршрут игрового трафика.'
$run.Add_Click({ try { $run.Enabled=$false; $status.Text='Идёт проверка...'; $out.Clear(); $cfg=Get-ActiveConfig; $hosts=@(); if($cfg){$gw=$cfg.IPv4DefaultGateway.NextHop; $hosts+=@{Name='Роутер';Host=$gw}; Log ('Адаптер: '+$cfg.InterfaceAlias+'; шлюз: '+$gw); Log ('DNS сейчас: '+($cfg.DnsServer.ServerAddresses -join ', '))} else {Log 'Активный IPv4-шлюз не найден.'}; $hosts+=@{Name='Интернет';Host='1.1.1.1'}; if($target.Text.Trim()){$hosts+=@{Name='Игровой сервер';Host=$target.Text.Trim()}}; foreach($x in $hosts){$v=@();$lost=0; for($i=0;$i -lt 15;$i++){try{$r=Test-Connection -ComputerName $x.Host -Count 1 -ErrorAction Stop | Select-Object -First 1; if($r.StatusCode -eq 0){$v+= [double]$r.ResponseTime}else{$lost++}}catch{$lost++}; [Windows.Forms.Application]::DoEvents()}; if($v.Count){$avg=[math]::Round(($v|Measure-Object -Average).Average,1);$mn=($v|Measure-Object -Minimum).Minimum;$mx=($v|Measure-Object -Maximum).Maximum; Log ($x.Name+': avg '+$avg+' ms; min '+$mn+'; max '+$mx+'; ICMP loss '+([math]::Round($lost/15*100,1))+'%')}else{Log ($x.Name+': ICMP-ответов нет; возможно, ICMP блокируется.')}}; if($target.Text.Trim()){Log 'Маршрут (tracert, до 10 узлов):'; (& tracert.exe -d -h 10 -w 700 $target.Text.Trim()) | ForEach-Object {Log ([string]$_)}}; Log 'Важно: ICMP-тест не измеряет напрямую UDP-трафик DayZ.'; $status.Text='Проверка завершена' } catch {Log ('Ошибка: '+$_.Exception.Message);$status.Text='Ошибка'} finally{$run.Enabled=$true} })
$bench.Add_Click({$bench.Enabled=$false; try {foreach($ip in @('1.1.1.1','8.8.8.8','9.9.9.9')){$t=@();1..4|ForEach-Object{$sw=[Diagnostics.Stopwatch]::StartNew();try{Resolve-DnsName example.com -Type A -Server $ip -DnsOnly -ErrorAction Stop|Out-Null;$sw.Stop();$t+=$sw.Elapsed.TotalMilliseconds}catch{$sw.Stop()}};if($t.Count){Log ($ip+': DNS lookup avg '+[math]::Round(($t|Measure-Object -Average).Average,1)+' ms')}else{Log ($ip+': нет ответа')}};Log 'Быстрый DNS не означает меньший игровой ping.'}finally{$bench.Enabled=$true}})
$apply.Add_Click({try{if(-not(Test-Admin)){throw 'Запусти программу от имени администратора.'};$c=Get-ActiveConfig;if(-not$c){throw 'Не найден активный IPv4-адаптер.'};$sets=@(@('1.1.1.1','1.0.0.1'),@('8.8.8.8','8.8.4.4'),@('9.9.9.9','149.112.112.112'));$s=$sets[$dns.SelectedIndex];$q=[Windows.Forms.MessageBox]::Show(('Установить DNS '+($s -join ', ')+' для '+$c.InterfaceAlias+'? Исходные настройки будут сохранены.'),'Подтверждение',[Windows.Forms.MessageBoxButtons]::YesNo);if($q -ne [Windows.Forms.DialogResult]::Yes){return};$p=Join-Path $env:ProgramData 'PazyfaGameNet';New-Item -ItemType Directory -Path $p -Force|Out-Null;$old=(Get-DnsClientServerAddress -InterfaceIndex $c.InterfaceIndex -AddressFamily IPv4).ServerAddresses;[pscustomobject]@{Index=$c.InterfaceIndex;Name=$c.InterfaceAlias;Servers=@($old)}|ConvertTo-Json|Set-Content (Join-Path $p 'dns-backup.json') -Encoding UTF8;Set-DnsClientServerAddress -InterfaceIndex $c.InterfaceIndex -ServerAddresses $s;Clear-DnsClientCache;Log ('DNS установлен: '+($s -join ', ')+'. Исходные настройки сохранены.')}catch{[void][Windows.Forms.MessageBox]::Show($_.Exception.Message,'Не удалось применить DNS');Log ('Ошибка DNS: '+$_.Exception.Message)}})
$restore.Add_Click({try{if(-not(Test-Admin)){throw 'Запусти программу от имени администратора.'};$p=Join-Path $env:ProgramData 'PazyfaGameNet\dns-backup.json';if(-not(Test-Path $p)){throw 'Резервная копия DNS не найдена.'};$b=Get-Content $p -Raw|ConvertFrom-Json;$a=@($b.Servers);if($a.Count -and $a[0]){Set-DnsClientServerAddress -InterfaceIndex ([int]$b.Index) -ServerAddresses $a}else{Set-DnsClientServerAddress -InterfaceIndex ([int]$b.Index) -ResetServerAddresses};Clear-DnsClientCache;Remove-Item $p -Force;Log ('Исходный DNS восстановлен для '+$b.Name)}catch{[void][Windows.Forms.MessageBox]::Show($_.Exception.Message,'Не удалось восстановить DNS');Log ('Ошибка восстановления: '+$_.Exception.Message)}})
$case.Add_Click({
  try {
    $cfg=Get-ActiveConfig
    $adapter='Не определён'; $ip='Не определён'; $gw='Не определён'; $dnsList='Не определён'
    if($cfg) {
      $adapter=$cfg.InterfaceAlias
      $ip=($cfg.IPv4Address | ForEach-Object {$_.IPAddress}) -join ', '
      $gw=$cfg.IPv4DefaultGateway.NextHop
      $dnsList=$cfg.DnsServer.ServerAddresses -join ', '
    }
    $tcp=$false; try {$tcp=Test-NetConnection -ComputerName '1.1.1.1' -Port 443 -InformationLevel Quiet -WarningAction SilentlyContinue} catch {}
    $dnsOk=$false; try {Resolve-DnsName 'example.com' -Type A -DnsOnly -ErrorAction Stop | Out-Null; $dnsOk=$true} catch {}
    $gatewayPing='Не проверен'
    if($cfg){$gatewayPing=[string](Test-Connection -ComputerName $gw -Count 2 -Quiet -ErrorAction SilentlyContinue)}
    $body=@(
      'ОБРАЩЕНИЕ В ТЕХНИЧЕСКУЮ ПОДДЕРЖКУ ПРОВАЙДЕРА'
      ''
      'Дата и время: '+(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')
      'Адрес подключения / номер договора: [заполнить самостоятельно]'
      'Контактный телефон: [заполнить самостоятельно]'
      ''
      'Описание: отсутствует доступ в интернет. Проверить линию, состояние подключения и оборудование со стороны провайдера.'
      'Затронутые устройства: [указать: например, телефон по Wi-Fi и два компьютера]'
      'Перезапуск роутера выполнялся несколько раз, результата нет.'
      'По словам оператора, массовой неисправности не обнаружено. Прошу зарегистрировать индивидуальную техническую заявку.'
      ''
      'Прошу:'
      '1. Зарегистрировать обращение и сообщить его номер.'
      '2. Проверить физическую линию, WAN-подключение и сессию абонента.'
      '3. Проверить ошибки/обрывы со стороны оборудования провайдера.'
      '4. Сообщить результат проверки и срок устранения.'
      ''
      'ЛОКАЛЬНЫЕ ДАННЫЕ ДИАГНОСТИКИ (с одного компьютера; не доказывают состояние сети провайдера):'
      'Адаптер: '+$adapter
      'Локальный IPv4: '+$ip
      'Шлюз: '+$gw
      'DNS: '+$dnsList
      'Ответ шлюза по ICMP: '+$gatewayPing
      'TCP к 1.1.1.1:443: '+[string]$tcp
      'DNS example.com: '+[string]$dnsOk
      ''
      'Перед отправкой проверь и удали лишние локальные IP/DNS-данные, если не хочешь ими делиться.'
      'Не указывай пароль от Wi-Fi, пароль личного кабинета или коды подтверждения.'
    ) -join [Environment]::NewLine
    $save=New-Object Windows.Forms.SaveFileDialog
    $save.Title='Сохранить обращение провайдеру'
    $save.Filter='Текстовый файл (*.txt)|*.txt'
    $save.FileName='Pazyfa-GameNet-ISP-Report-'+(Get-Date -Format 'yyyyMMdd-HHmm')+'.txt'
    if($save.ShowDialog() -eq [Windows.Forms.DialogResult]::OK) {
      Set-Content -LiteralPath $save.FileName -Value $body -Encoding UTF8
      [Windows.Forms.Clipboard]::SetText($body)
      Log ('Отчёт сохранён: '+$save.FileName)
      Log 'Текст обращения также скопирован в буфер обмена.'
      [void][Windows.Forms.MessageBox]::Show('Отчёт сохранён, текст скопирован. Перед отправкой заполни поля в квадратных скобках и проверь локальные данные.','Готово')
    }
  } catch {Log ('Не удалось сформировать обращение: '+$_.Exception.Message);[void][Windows.Forms.MessageBox]::Show($_.Exception.Message,'Ошибка')}
})
$isp.Add_Click({
  try {
    $isp.Enabled=$false; $out.Clear(); $status.Text='Проверка локальной сети и доступа в интернет...'
    Log '=== ДИАГНОСТИКА ИНТЕРНЕТА ==='
    Log 'Проверяются только доступные с этого ПК признаки. Проверка не меняет настройки.'
    $cfg=Get-ActiveConfig
    if(-not $cfg) {
      Log 'IPv4: активный адаптер со шлюзом не найден.'
      $up=Get-NetAdapter | Where-Object {$_.Status -eq 'Up'}
      if($up){Log ('Активные адаптеры: '+(($up | ForEach-Object {$_.Name+' ('+$_.InterfaceDescription+')'}) -join '; '))}else{Log 'Нет активных сетевых адаптеров.'}
      Log 'Вывод: сначала проверь кабель, Wi-Fi и подключение к роутеру.'
    } else {
      $gw=$cfg.IPv4DefaultGateway.NextHop
      Log ('Адаптер: '+$cfg.InterfaceAlias+'; IPv4: '+$cfg.IPv4Address.IPAddress+'; шлюз: '+$gw)
      Log ('DNS: '+($cfg.DnsServer.ServerAddresses -join ', '))
      $g=Test-Connection -ComputerName $gw -Count 3 -Quiet -ErrorAction SilentlyContinue
      Log ('Ответ роутера по ICMP: '+[string]$g+' (отсутствие ответа само по себе не доказывает неисправность).')
      $ip=Test-Connection -ComputerName '1.1.1.1' -Count 3 -Quiet -ErrorAction SilentlyContinue
      Log ('Ответ внешнего IP 1.1.1.1 по ICMP: '+[string]$ip+' (ICMP может блокироваться).')
      $tcp=$false
      try {$tcp=(Test-NetConnection -ComputerName '1.1.1.1' -Port 443 -InformationLevel Quiet -WarningAction SilentlyContinue)} catch {}
      Log ('TCP-доступ к 1.1.1.1:443: '+[string]$tcp)
      $dnsOk=$false
      try {Resolve-DnsName 'example.com' -Type A -DnsOnly -ErrorAction Stop | Out-Null; $dnsOk=$true} catch {}
      Log ('DNS-разрешение example.com: '+[string]$dnsOk)
      if($tcp -and $dnsOk) {
        Log 'Вывод: с этого ПК есть базовый доступ в интернет. Если отдельные приложения не работают, проблема может быть в приложении, фильтрации или конкретном сервисе.'
      } elseif($tcp -and -not $dnsOk) {
        Log 'Вывод: внешний TCP доступ есть, но DNS не работает. Возможна проблема DNS.'
      } elseif(-not $tcp) {
        Log 'Вывод: внешний TCP-тест не прошёл. Возможны проблемы роутера, линии или провайдера; по одному ПК точную причину определить нельзя.'
      }
    }
    Log 'ВАЖНО: если интернет не работает также на телефоне и втором ПК, это сильный признак проблемы роутера, линии или провайдера, а не Windows.'
    Log 'Следующий шаг: не нажимать Reset и не менять DNS вслепую; обратиться к провайдеру и попросить проверить линию и сессию подключения.'
    $status.Text='Диагностика завершена; смотри вывод ниже.'
  } catch {Log ('Ошибка диагностики: '+$_.Exception.Message);$status.Text='Ошибка диагностики'}
  finally {$isp.Enabled=$true}
})

$qosOn.Add_Click({
  try {
    if(-not (Test-Admin)){throw 'Для изменения QoS запусти программу от имени администратора.'}
    if(-not (Get-Command New-NetQosPolicy -ErrorAction SilentlyContinue)){throw 'Команда New-NetQosPolicy недоступна в этой версии Windows.'}
    $name='PazyfaGameNet-DayZ'
    $existing=Get-NetQosPolicy -PolicyStore PersistentStore -ErrorAction SilentlyContinue | Where-Object {$_.Name -eq $name}
    if($existing){Log 'QoS-профиль Pazyfa для DayZ уже включён.';return}
    $game=Get-Process -Name 'DayZ_x64' -ErrorAction SilentlyContinue | Select-Object -First 1
    if(-not $game -or -not $game.Path){throw 'Сначала запусти DayZ и открой GameNet от имени администратора.'}
    $gamePath=$game.Path
    $answer=[Windows.Forms.MessageBox]::Show(('Создать локальное правило Windows QoS для '+$gamePath+' с DSCP 46 (EF)? Правило только помечает трафик. Маршрут и скорость провайдера оно не меняет.'),'Включение QoS',[Windows.Forms.MessageBoxButtons]::YesNo,[Windows.Forms.MessageBoxIcon]::Warning)
    if($answer -ne [Windows.Forms.DialogResult]::Yes){return}
    New-NetQosPolicy -Name $name -AppPathNameMatchCondition $gamePath -DSCPAction 46 -PolicyStore PersistentStore -ErrorAction Stop | Out-Null
    Log ('QoS включён для '+$gamePath+': DSCP 46 (EF).')
    Log 'Ограничение: реальный приоритет зависит от сетевого адаптера, роутера и поддержки DSCP дальше по маршруту.'
  } catch {
    Log ('Не удалось включить QoS: '+$_.Exception.Message)
    [void][Windows.Forms.MessageBox]::Show($_.Exception.Message,'Ошибка QoS')
  }
})
$qosOff.Add_Click({
  try {
    if(-not (Test-Admin)){throw 'Для изменения QoS запусти программу от имени администратора.'}
    $name='PazyfaGameNet-DayZ'
    $existing=Get-NetQosPolicy -PolicyStore PersistentStore -ErrorAction SilentlyContinue | Where-Object {$_.Name -eq $name}
    if(-not $existing){Log 'Профиль Pazyfa для DayZ не найден — отключать нечего.';return}
    $answer=[Windows.Forms.MessageBox]::Show('Удалить только правило PazyfaGameNet-DayZ? Другие политики QoS не затрагиваются.','Отключение QoS',[Windows.Forms.MessageBoxButtons]::YesNo,[Windows.Forms.MessageBoxIcon]::Question)
    if($answer -ne [Windows.Forms.DialogResult]::Yes){return}
    Remove-NetQosPolicy -Name $name -PolicyStore PersistentStore -Confirm:$false -ErrorAction Stop
    Log 'QoS-профиль Pazyfa для DayZ удалён.'
  } catch {
    Log ('Не удалось отключить QoS: '+$_.Exception.Message)
    [void][Windows.Forms.MessageBox]::Show($_.Exception.Message,'Ошибка QoS')
  }
})


$bgApply.Add_Click({
  try {
    if(-not (Test-Admin)){throw 'Для управления QoS запусти GameNet от имени администратора.'}
    if(-not (Get-Command New-NetQosPolicy -ErrorAction SilentlyContinue)){throw 'Модуль Windows NetQos недоступен.'}
    $exe=$bgExe.Text.Trim()
    if($exe -notmatch '^[A-Za-z0-9_.-]+\.exe$'){throw 'Укажи только имя файла, например OneDrive.exe.'}
    $kbps=0
    if(-not [int]::TryParse($bgRate.Text.Trim(),[ref]$kbps) -or $kbps -lt 64 -or $kbps -gt 100000){throw 'Лимит должен быть от 64 до 100000 Кбит/с.'}
    if($exe -ieq 'DayZ_x64.exe'){throw 'DayZ нельзя ограничивать этим профилем фонового трафика.'}
    $policy='PazyfaGameNet-BG-'+$exe
    $existing=Get-NetQosPolicy -PolicyStore PersistentStore -ErrorAction SilentlyContinue | Where-Object {$_.Name -eq $policy}
    if($existing){throw 'Для этого приложения уже есть профиль Pazyfa. Сначала сними старый лимит.'}
    $bps=[uint64]$kbps*1000
    $answer=[Windows.Forms.MessageBox]::Show(('Ограничить исходящий трафик '+$exe+' до '+$kbps+' Кбит/с? Это может замедлить синхронизацию и отправку файлов. Входящая скорость загрузки напрямую этим правилом не ограничивается.'),'Подтверждение ограничения',[Windows.Forms.MessageBoxButtons]::YesNo,[Windows.Forms.MessageBoxIcon]::Warning)
    if($answer -ne [Windows.Forms.DialogResult]::Yes){return}
    New-NetQosPolicy -Name $policy -AppPathNameMatchCondition $exe -ThrottleRateActionBitsPerSecond $bps -PolicyStore PersistentStore -ErrorAction Stop | Out-Null
    Log ('Создан QoS-лимит исходящего трафика '+$exe+': '+$kbps+' Кбит/с.')
  } catch {
    Log ('Не удалось создать лимит: '+$_.Exception.Message)
    [void][Windows.Forms.MessageBox]::Show($_.Exception.Message,'Ошибка QoS')
  }
})
$bgRemove.Add_Click({
  try {
    if(-not (Test-Admin)){throw 'Для управления QoS запусти GameNet от имени администратора.'}
    $exe=$bgExe.Text.Trim()
    if($exe -notmatch '^[A-Za-z0-9_.-]+\.exe$'){throw 'Укажи имя файла, например OneDrive.exe.'}
    $policy='PazyfaGameNet-BG-'+$exe
    $existing=Get-NetQosPolicy -PolicyStore PersistentStore -ErrorAction SilentlyContinue | Where-Object {$_.Name -eq $policy}
    if(-not $existing){Log 'Лимит Pazyfa для этого приложения не найден.';return}
    $answer=[Windows.Forms.MessageBox]::Show(('Удалить только правило '+$policy+'?'),'Снятие ограничения',[Windows.Forms.MessageBoxButtons]::YesNo,[Windows.Forms.MessageBoxIcon]::Question)
    if($answer -ne [Windows.Forms.DialogResult]::Yes){return}
    Remove-NetQosPolicy -Name $policy -PolicyStore PersistentStore -Confirm:$false -ErrorAction Stop
    Log ('Лимит Pazyfa снят для '+$exe+'.')
  } catch {
    Log ('Не удалось снять лимит: '+$_.Exception.Message)
    [void][Windows.Forms.MessageBox]::Show($_.Exception.Message,'Ошибка QoS')
  }
})

$flush.Add_Click({try{Clear-DnsClientCache;Log 'DNS-кэш очищен.'}catch{Log ('Ошибка очистки: '+$_.Exception.Message)}})
[void]$f.ShowDialog()
