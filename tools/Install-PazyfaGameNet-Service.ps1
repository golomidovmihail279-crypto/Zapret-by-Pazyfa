param(
    [switch]$Remove
)

$ErrorActionPreference = 'Stop'

function Test-Administrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

if (-not (Test-Administrator)) {
    throw 'Запусти PowerShell от имени администратора.'
}

$serviceName = 'PazyfaGameNet'

if ($Remove) {
    $service = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
    if (-not $service) {
        Write-Host 'Служба Pazyfa GameNet не установлена.'
        exit 0
    }

    $answer = Read-Host 'Остановить и удалить только службу PazyfaGameNet? Файлы и телеметрия останутся на диске (Y/N)'
    if ($answer -notin @('Y', 'y', 'Д', 'д')) {
        Write-Host 'Отменено.'
        exit 0
    }

    if ($service.Status -ne 'Stopped') {
        Stop-Service -Name $serviceName -Force
        (Get-Service -Name $serviceName).WaitForStatus('Stopped', [TimeSpan]::FromSeconds(20))
    }

    & sc.exe delete $serviceName
    if ($LASTEXITCODE -ne 0) {
        throw "Не удалось удалить службу. Код sc.exe: $LASTEXITCODE"
    }

    Write-Host 'Служба удалена. Файлы и telemetry.jsonl не удалялись.'
    exit 0
}

$exePath = Join-Path $PSScriptRoot 'PazyfaGameNet.Service.exe'
if (-not (Test-Path -LiteralPath $exePath -PathType Leaf)) {
    throw "Не найден $exePath. Сначала распакуй артефакт PazyfaGameNet-Service-win-x64 в эту папку."
}

$existing = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
if ($existing) {
    throw 'Служба уже существует. Этот скрипт не перезаписывает существующую установку.'
}

$answer = Read-Host 'Установить Pazyfa GameNet как автоматическую Windows-службу? Она будет записывать сетевую телеметрию в ProgramData (Y/N)'
if ($answer -notin @('Y', 'y', 'Д', 'д')) {
    Write-Host 'Отменено.'
    exit 0
}

New-Service -Name $serviceName -BinaryPathName ('"' + $exePath + '"') -DisplayName 'Pazyfa GameNet' -Description 'Local network telemetry for Pazyfa GameNet. Does not capture packet payloads or modify traffic.' -StartupType Automatic | Out-Null

try {
    Start-Service -Name $serviceName
    (Get-Service -Name $serviceName).WaitForStatus('Running', [TimeSpan]::FromSeconds(20))
    Write-Host 'Pazyfa GameNet запущена.'
    Write-Host 'Телеметрия: %ProgramData%\Pazyfa\GameNet\telemetry.jsonl'
}
catch {
    Write-Warning 'Служба установлена, но не запустилась. Проверь журнал Windows Services и конфигурацию.'
    throw
}
