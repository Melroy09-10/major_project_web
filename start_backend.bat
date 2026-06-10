@echo off
title Weapon Detection — Backend Launcher
color 0A

echo.
echo  ============================================================
echo    WEAPON DETECTION SYSTEM  -  AUTO BACKEND LAUNCHER
echo  ============================================================
echo.

REM ── Locate the detection_service folder ──────────────────────────────────────
set SERVICE_DIR=%~dp0detection_service

if not exist "%SERVICE_DIR%" (
    echo  [ERROR] detection_service folder not found at:
    echo          %SERVICE_DIR%
    echo.
    pause
    exit /b 1
)

REM ── Check Python ─────────────────────────────────────────────────────────────
python --version > nul 2>&1
if %errorlevel% neq 0 (
    echo  [ERROR] Python is not installed or not in PATH.
    echo          Install Python 3.10+ from https://python.org
    echo.
    pause
    exit /b 1
)

for /f "tokens=*" %%v in ('python --version 2^>^&1') do set PY_VER=%%v
echo  Python found: %PY_VER%
echo.

REM ── Check required scripts ───────────────────────────────────────────────────
if not exist "%SERVICE_DIR%\video_detector.py" (
    echo  [ERROR] video_detector.py not found in detection_service
    pause
    exit /b 1
)
if not exist "%SERVICE_DIR%\main.py" (
    echo  [ERROR] main.py not found in detection_service
    pause
    exit /b 1
)

REM ── Start Video Detector  (port 8766) ────────────────────────────────────────
echo  [1/2] Starting Video Analysis Server on port 8766...
start "Video Analysis Server  [Port 8766]" cmd /k ^
    "title Video Analysis Server [Port 8766] && ^
     cd /d "%SERVICE_DIR%" && ^
     echo. && ^
     echo  ----------------------------------------- && ^
     echo    VIDEO ANALYSIS SERVER  -  Port 8766 && ^
     echo  ----------------------------------------- && ^
     echo  Upload videos from the Flutter app to analyse them. && ^
     echo  Press Ctrl+C to stop. && ^
     echo. && ^
     python video_detector.py"

REM ── Wait for Video Detector to initialise ────────────────────────────────────
echo     Waiting for Video Analysis Server to initialise...
timeout /t 4 /nobreak > nul

REM ── Start Live Camera Detection  (port 8765) ─────────────────────────────────
echo  [2/2] Starting Live Camera Detection on port 8765...
start "Live Camera Detection  [Port 8765]" cmd /k ^
    "title Live Camera Detection [Port 8765] && ^
     cd /d "%SERVICE_DIR%" && ^
     echo. && ^
     echo  ----------------------------------------- && ^
     echo    LIVE CAMERA DETECTION  -  Port 8765 && ^
     echo  ----------------------------------------- && ^
     echo  Streams live annotated frames to the Flutter app. && ^
     echo  Press Ctrl+C to stop. && ^
     echo. && ^
     python main.py"

REM ── Done ─────────────────────────────────────────────────────────────────────
echo.
echo  ============================================================
echo   Both backend services are running in separate windows.
echo  ============================================================
echo.
echo   Live Camera Feed    :  http://127.0.0.1:8765/
echo   Video Analysis      :  http://127.0.0.1:8766/
echo.
echo   To change which camera main.py uses automatically,
echo   edit AUTO_CAMERA_INDEX in detection_service\config.py
echo.
echo   To stop all services, run:  stop_backend.bat
echo   Or simply close the two service windows.
echo.
pause
