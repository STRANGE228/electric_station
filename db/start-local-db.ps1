<#
.SYNOPSIS
    Локальный PostgreSQL для проекта: без Docker и без установки в систему.

.DESCRIPTION
    1. Находит бинарники PostgreSQL (портативная сборка во временной папке или
       установленный PostgreSQL в Program Files).
    2. Если базы ещё нет — создаёт кластер в db\pgdata (initdb).
    3. Запускает сервер на 127.0.0.1:5432 и ждёт готовности
       (первый запуск после аварийной остановки может занять до минуты —
       сервер восстанавливает журнал).
    4. Создаёт роль ev_app, базу ev_charging и заливает db\demo_dump.sql,
       если база пустая.

.EXAMPLE
    .\db\start-local-db.ps1
    .\db\start-local-db.ps1 -Port 5433
    .\db\start-local-db.ps1 -PgBin "C:\Program Files\PostgreSQL\16\bin"
#>
[CmdletBinding()]
param(
    [string]$PgBin = "",
    [int]$Port = 5432,
    [string]$DataDir = ""
)

# ВАЖНО: 'Continue', а не 'Stop'. С 'Stop' PowerShell прерывает native-команды
# (initdb пишет прогресс в stderr) и initdb падает с кодом 87.
$ErrorActionPreference = 'Continue'
$env:PGCLIENTENCODING = 'UTF8'
if (-not $DataDir) { $DataDir = Join-Path $PSScriptRoot 'pgdata' }
$demoDump = Join-Path $PSScriptRoot 'demo_dump.sql'
$pgUser = 'postgres'
$appUser = 'ev_app'
$appPassword = 'ev_app_dev_password'
$dbName = 'ev_charging'

function Step($text) { Write-Host ""; Write-Host "== $text" -ForegroundColor Cyan }
function Ok($text)   { Write-Host "   $text" -ForegroundColor Green }
function Warn($text) { Write-Host "   $text" -ForegroundColor Yellow }
function Fail($text) { Write-Host "   $text" -ForegroundColor Red; exit 1 }

function Find-PgBin {
    param([string]$Explicit)
    if ($Explicit) {
        if (Test-Path (Join-Path $Explicit 'initdb.exe')) { return $Explicit }
        Fail "В папке '$Explicit' нет initdb.exe — укажите путь к папке bin PostgreSQL."
    }
    $candidates = @()
    $candidates += (Join-Path $env:TEMP 'pg-verify\pgsql\bin')
    $candidates += (Join-Path $env:LOCALAPPDATA 'Temp\pg-verify\pgsql\bin')
    foreach ($d in Get-ChildItem $env:TEMP -Directory -Filter 'dsh-*' -ErrorAction SilentlyContinue) {
        $candidates += (Join-Path $d.FullName 'pg-verify\pgsql\bin')
    }
    foreach ($v in @('17', '16', '15', '14')) {
        $candidates += "C:\Program Files\PostgreSQL\$v\bin"
        $candidates += "C:\Program Files (x86)\PostgreSQL\$v\bin"
    }
    foreach ($c in $candidates) {
        if ($c -and (Test-Path (Join-Path $c 'initdb.exe'))) { return $c }
    }
    return $null
}

# ---------------------------------------------------------------------------
Step "Поиск PostgreSQL"
$bin = Find-PgBin -Explicit $PgBin
if (-not $bin) {
    Write-Host ""
    Write-Host "PostgreSQL не найден ни в одном из мест:" -ForegroundColor Yellow
    Write-Host "   %TEMP%\pg-verify\pgsql\bin"
    Write-Host "   C:\Program Files\PostgreSQL\<версия>\bin"
    Write-Host ""
    Write-Host "Варианты:" -ForegroundColor Yellow
    Write-Host "   A. Установить PostgreSQL: https://www.postgresql.org/download/windows/"
    Write-Host "      После установки запустить скрипт снова — он найдёт его сам."
    Write-Host "   B. Указать путь вручную: .\db\start-local-db.ps1 -PgBin `"D:\pgsql\bin`""
    Write-Host "   C. Docker Desktop: docker compose -f db\docker-compose.yml up -d"
    Write-Host ""
    exit 1
}
Ok "бинарники: $bin"
$psql       = Join-Path $bin 'psql.exe'
$initdb     = Join-Path $bin 'initdb.exe'
$postgres   = Join-Path $bin 'postgres.exe'
$pgIsReady  = Join-Path $bin 'pg_isready.exe'
$pidFile    = Join-Path $DataDir 'postmaster.pid'
$logErr     = Join-Path $DataDir 'server.err.log'
$logOut     = Join-Path $DataDir 'server.out.log'

function Server-Ready {
    if (-not (Test-Path $pgIsReady)) { return $false }
    & $pgIsReady -h 127.0.0.1 -p $Port -q 2>&1 | Out-Null
    return ($LASTEXITCODE -eq 0)
}

function Get-ServerPid {
    if (-not (Test-Path $pidFile)) { return 0 }
    $first = (Get-Content -LiteralPath $pidFile -TotalCount 1 -ErrorAction SilentlyContinue)
    if ($first -and $first.Trim() -match '^\d+$') { return [int]$first.Trim() }
    return 0
}

function Test-PidAlive {
    param([int]$ServerPid)
    if ($ServerPid -le 0) { return $false }
    return [bool](Get-Process -Id $ServerPid -ErrorAction SilentlyContinue)
}

# ---------------------------------------------------------------------------
Step "Проверка, не запущен ли уже сервер"
$alreadyRunning = $false
if (Server-Ready) {
    Ok "PostgreSQL уже слушает 127.0.0.1:$Port — запускать не нужно"
    $alreadyRunning = $true
} else {
    $runningPid = Get-ServerPid
    if (Test-PidAlive $runningPid) {
        Warn "сервер уже запущен (PID $runningPid), но ещё не принимает подключения"
        $alreadyRunning = $true          # не поднимаем второй экземпляр, просто ждём
    }
}

if (-not $alreadyRunning) {
    if (-not (Test-Path (Join-Path $DataDir 'PG_VERSION'))) {
        Step "Создание кластера в $DataDir (один раз, ~20 секунд)"
        $initdbLog = Join-Path $env:TEMP 'chargeops-initdb.log'
        & $initdb -D $DataDir -U $pgUser --encoding=UTF8 --locale=C --auth=trust *> $initdbLog
        $initExit = $LASTEXITCODE
        if (-not (Test-Path (Join-Path $DataDir 'PG_VERSION'))) {
            Fail "initdb завершился с ошибкой $initExit. Удалите папку db\pgdata и запустите снова."
        }
        if ($initExit -ne 0) { Warn "initdb вернул код $initExit, но кластер создан — продолжаю." }
        Add-Content -Path (Join-Path $DataDir 'postgresql.conf') -Value @(
            "", "port = $Port", "listen_addresses = '127.0.0.1'",
            "timezone = 'UTC'", "log_timezone = 'UTC'"
        )
        Ok "кластер создан"
    } else {
        $conf = Join-Path $DataDir 'postgresql.conf'
        $text = Get-Content -LiteralPath $conf -Raw
        if ($text -notmatch "(?m)^port = $Port") {
            Add-Content -Path $conf -Value "`nport = $Port`nlisten_addresses = '127.0.0.1'"
            Ok "порт $Port прописан в postgresql.conf"
        }
    }

    # pid-файл удаляем только если процесса из него уже нет
    $stalePid = Get-ServerPid
    if ($stalePid -gt 0 -and -not (Test-PidAlive $stalePid)) {
        Remove-Item -LiteralPath $pidFile -Force
        Warn "удалён устаревший postmaster.pid (процесс $stalePid не существует)"
    }

    Step "Запуск сервера на 127.0.0.1:$Port"
    Start-Process -FilePath $postgres -ArgumentList @('-D', "`"$DataDir`"") `
        -WindowStyle Hidden -PassThru `
        -RedirectStandardOutput $logOut -RedirectStandardError $logErr | Out-Null
}

# ---------------------------------------------------------------------------
Step "Ожидание готовности"
$deadline = (Get-Date).AddSeconds(90)
$waited = 0
while (-not (Server-Ready)) {
    if ((Get-Date) -gt $deadline) {
        Write-Host ""
        Write-Host "Сервер не ответил за 90 секунд." -ForegroundColor Red
        Write-Host "  Лог: $logErr" -ForegroundColor Yellow
        Get-Content $logErr -Tail 15 -ErrorAction SilentlyContinue |
            ForEach-Object { Write-Host "    $_" -ForegroundColor DarkGray }
        Write-Host "  Порт занят другим процессом?  Get-NetTCPConnection -LocalPort $Port" -ForegroundColor Yellow
        Write-Host "  Если база повреждена — удалите db\pgdata и запустите снова." -ForegroundColor Yellow
        exit 1
    }
    $serverPid = Get-ServerPid
    if (-not (Test-PidAlive $serverPid)) {
        Warn "процесс сервера завершился — смотрю лог"
        Get-Content $logErr -Tail 15 -ErrorAction SilentlyContinue |
            ForEach-Object { Write-Host "    $_" -ForegroundColor DarkGray }
        exit 1
    }
    Start-Sleep -Milliseconds 800
    $waited += 1
    if ($waited % 12 -eq 0) { Warn "ещё запускается (восстановление журнала), ждём..." }
}
Ok "сервер готов (PID $(Get-ServerPid))"

# ---------------------------------------------------------------------------
Step "Проверка базы и роли"
# -w: никогда не спрашивать пароль интерактивно; если сервер чужой — сразу скажем
& $psql -h 127.0.0.1 -p $Port -U $pgUser -d postgres -w -tAc "SELECT 1" 2>&1 | Out-Null
if ($LASTEXITCODE -ne 0) {
    Write-Host ""
    Write-Host "Сервер на порту $Port отвечает, но подключиться как '$pgUser' не удалось." -ForegroundColor Yellow
    Write-Host "Скорее всего на этом порту уже работает другой PostgreSQL (служба или Docker)." -ForegroundColor Yellow
    Write-Host ""
    Write-Host "Варианты:" -ForegroundColor Yellow
    Write-Host "   1. Задать пароль этого сервера и запустить скрипт снова:"
    Write-Host "        `$env:PGPASSWORD = 'ваш_пароль'; .\db\start-db.cmd"
    Write-Host "   2. Использовать другой порт:  .\db\start-db.cmd -Port 5433"
    Write-Host "      (и приложению задать DATABASE_URL с этим портом)"
    Write-Host "   3. Остановить чужой сервер и запустить этот скрипт заново."
    Write-Host ""
    exit 1
}

$role = & $psql -h 127.0.0.1 -p $Port -U $pgUser -d postgres -tAc "SELECT 1 FROM pg_roles WHERE rolname = '$appUser'"
if (-not $role) {
    & $psql -h 127.0.0.1 -p $Port -U $pgUser -d postgres -q -c "CREATE ROLE $appUser LOGIN PASSWORD '$appPassword' NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT" | Out-Null
    Ok "роль $appUser создана"
} else {
    Ok "роль $appUser уже есть"
}

$db = & $psql -h 127.0.0.1 -p $Port -U $pgUser -d postgres -tAc "SELECT 1 FROM pg_database WHERE datname = '$dbName'"
if (-not $db) {
    & $psql -h 127.0.0.1 -p $Port -U $pgUser -d postgres -q -c "CREATE DATABASE $dbName ENCODING 'UTF8' TEMPLATE template0" | Out-Null
    Ok "база $dbName создана"
} else {
    Ok "база $dbName уже есть"
}

Step "Проверка схемы и демо-данных"
$tables = & $psql -h 127.0.0.1 -p $Port -U $pgUser -d $dbName -tAc "SELECT count(*) FROM information_schema.tables WHERE table_schema = 'public'"
$tables = [int]($tables | Select-Object -First 1)
if ($tables -eq 0) {
    if (-not (Test-Path $demoDump)) { Fail "Не найден $demoDump — нечего загружать." }
    Write-Host "   загружаю db\demo_dump.sql (схема + демо-данные)..." -ForegroundColor DarkGray
    $dumpLog = Join-Path $env:TEMP 'chargeops-dump.log'
    & $psql -h 127.0.0.1 -p $Port -U $pgUser -d $dbName -q -v ON_ERROR_STOP=1 -f $demoDump *> $dumpLog
    if ($LASTEXITCODE -ne 0) { Fail "не удалось загрузить demo_dump.sql" }
    Ok "схема и демо-данные загружены"
} else {
    $sessions = & $psql -h 127.0.0.1 -p $Port -U $pgUser -d $dbName -tAc "SELECT count(*) FROM charging_sessions"
    Ok "в базе уже $tables таблиц, сессий: $($sessions | Select-Object -First 1)"
}

# ---------------------------------------------------------------------------
Write-Host ""
Write-Host "База данных готова." -ForegroundColor Green
Write-Host "   DSN:  postgresql://postgres:postgres@127.0.0.1:$Port/$dbName"
Write-Host "   psql: `"$psql`" -h 127.0.0.1 -p $Port -U postgres -d $dbName"
Write-Host ""
Write-Host "Дальше:"
Write-Host "   python run.py                  # приложение на http://127.0.0.1:8000"
Write-Host "   .\db\stop-local-db.ps1         # остановить базу"
Write-Host ""
if (-not $env:DATABASE_URL) {
    Warn "Если пароль/порт не совпадают с настройками приложения, задайте:"
    Write-Host "      `$env:DATABASE_URL = `"postgresql://postgres:postgres@127.0.0.1:$Port/$dbName`""
}
