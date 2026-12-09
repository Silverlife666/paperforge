@echo off
setlocal
set "PORT=8140"
set "ROOT=%~dp0"

echo Uruchamiam Emburn Studio na http://127.0.0.1:%PORT%/
start "PaperForge Studio - serwer lokalny" /d "%ROOT%" cmd /k python -m http.server %PORT% --bind 127.0.0.1
timeout /t 2 /nobreak >nul
start "" "http://127.0.0.1:%PORT%/index.html?part=papers&view=3d"
endlocal
