<#
.SYNOPSIS
    Остановка локального PostgreSQL, запущенного start-local-db.ps1.
#>
[CmdletBinding()]
param(
    [string]$PgBin = "",
    [string]$DataDir = ""
)

$ErrorActionPreference = 'Continue'
if (-not $DataDir) { $DataDir = Join-Path $PSScriptRoot 'pgdata' }

if (-not (Test-Path (Join-Path $DataDir 'PG_VERSION'))) {
    Write-Host "Кластер не найден: $DataDir" -ForegroundColor Yellow
    exit 0
}

$pgCtl = $null
$paths = @()
if ($PgBin) { $paths += $PgBin }
$paths += (Join-Path $env:TEMP 'pg-verify\pgsql\bin')
$paths += (Join-Path $env:LOCALAPPDATA 'Temp\pg-verify\pgsql\bin')
foreach ($d in Get-ChildItem $env:TEMP -Directory -Filter 'dsh-*' -ErrorAction SilentlyContinue) {
    $paths += (Join-Path $d.FullName 'pg-verify\pgsql\bin')
}
foreach ($v in @('17', '16', '15', '14')) { $paths += "C:\Program Files\PostgreSQL\$v\bin" }
foreach ($p in $paths) {
    if ($p -and (Test-Path (Join-Path $p 'pg_ctl.exe'))) { $pgCtl = Join-Path $p 'pg_ctl.exe'; break }
}

if ($pgCtl) {
    & $pgCtl -D $DataDir stop -m fast
    if ($LASTEXITCODE -eq 0) { Write-Host "Сервер остановлен." -ForegroundColor Green; exit 0 }
}

# резервный путь: убить процесс из postmaster.pid
$pidFile = Join-Path $DataDir 'postmaster.pid'
if (Test-Path $pidFile) {
    $serverPid = (Get-Content $pidFile -TotalCount 1).Trim()
    Stop-Process -Id ([int]$serverPid) -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 1
    Remove-Item -LiteralPath $pidFile -Force -ErrorAction SilentlyContinue
    Write-Host "Процесс $serverPid остановлен принудительно." -ForegroundColor Yellow
} else {
    Write-Host "Сервер не запущен." -ForegroundColor Green
}
