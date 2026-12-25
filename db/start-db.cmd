@echo off
rem Start local PostgreSQL (no Docker, no system install).
rem Usage: db\start-db.cmd   or double-click this file.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0start-local-db.ps1" %*
if errorlevel 1 pause
