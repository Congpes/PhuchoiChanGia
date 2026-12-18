@echo off
setlocal
title AI-ProGait Backend Server
echo Dang khoi dong Python FastAPI Backend...
set "SINGLE_CAMERA_MODE=false"
set "CAMERA_FRONTAL_INDEX="
set "CAMERA_SAGITTAL_INDEX="
if not defined FSR_SERIAL_AUTO set "FSR_SERIAL_AUTO=true"
set "FSR_SERIAL_RETRY_INITIAL_SECONDS=0.5"
set "FSR_SERIAL_RETRY_MAX_SECONDS=5"
echo Camera se duoc chon trong man Scan sau khi backend khoi dong.
echo Neu co 2 webcam ngoai, hay chon 2 anh thu cua webcam ngoai.
cd /d "%~dp0backend"
if not exist ".matplotlib" mkdir ".matplotlib"
set "MPLCONFIGDIR=%CD%\.matplotlib"
if not exist "venv\Scripts\python.exe" (
    echo.
    echo LOI: Chua co moi truong Python tai backend\venv.
    echo Hay chay phan cai dat backend trong Runguide.md truoc.
    pause
    exit /b 1
)
if /i "%~1"=="setup-rtm" goto setup_rtm
.\venv\Scripts\python.exe main.py
pause
exit /b

:setup_rtm
.\venv\Scripts\python.exe setup_rtm.py
exit /b %errorlevel%
