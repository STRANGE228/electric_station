@echo off
rem Stop local PostgreSQL started by start-db.cmd.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0stop-local-db.ps1" %*
