@echo off
title Stop Backend Services
color 0C

echo.
echo  Stopping Weapon Detection backend services...
echo.

REM Kill the two service windows by their title
taskkill /fi "WINDOWTITLE eq Video Analysis Server*"  /t /f > nul 2>&1
taskkill /fi "WINDOWTITLE eq Live Camera Detection*"  /t /f > nul 2>&1

echo  Done. All backend services stopped.
echo.
timeout /t 2 /nobreak > nul
