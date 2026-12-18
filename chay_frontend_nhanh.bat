@echo off
setlocal
@rem CODEX_RESTORED_FLUTTER_PATH
set "PATH=D:\flutter\bin;%PATH%"
if exist "%USERPROFILE%\.cache\codex-runtimes\codex-primary-runtime\dependencies\native\git\cmd\git.exe" set "PATH=%USERPROFILE%\.cache\codex-runtimes\codex-primary-runtime\dependencies\native\git\cmd;%PATH%"
title AI-ProGait Flutter Frontend
where flutter >nul 2>nul
if errorlevel 1 (
    echo LOI: Khong tim thay Flutter. Kiem tra D:\flutter\bin hoac PATH.
    pause
    exit /b 1
)
cd /d "%~dp0frontend_app"
rem Restore packages without generating native Windows plugin symlinks.
call dart pub get --offline --enforce-lockfile >nul 2>&1
if errorlevel 1 (
    echo Dependency cache chua day du. Dang chay dart pub get...
    call dart pub get
    if errorlevel 1 (
        echo.
        echo LOI: Khong the khoi phuc dependency Flutter.
        pause
        exit /b 1
    )
)
echo Dang khoi dong Flutter Web ban toi uu (release)...
echo Dia chi web: http://127.0.0.1:53210
call flutter run -d chrome --release --no-pub --no-web-resources-cdn --web-hostname=127.0.0.1 --web-port=53210
set "FRONTEND_EXIT_CODE=%ERRORLEVEL%"
pause
exit /b %FRONTEND_EXIT_CODE%
