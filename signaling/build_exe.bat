@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"

rem 必须用装有 websockets 的系统 Python（py -3.14）；WorkBuddy 自带 python 没有 websockets，打出的 exe 会报 No module named 'websockets'
set "PY=py -3.14"
%PY% -c "import websockets" >nul 2>&1
if errorlevel 1 (
    echo [ERROR] py -3.14 缺少 websockets，请先: py -3.14 -m pip install websockets
    exit /b 1
)

echo Building CryptDrop-SignalingServer.exe (console) ...
%PY% -m PyInstaller --onefile --console --name CryptDrop-SignalingServer --noconfirm --workpath build\srv --specpath build\srv --distpath dist signaling_server.py
if errorlevel 1 exit /b 1

echo Building CryptDrop-SignalingDaemon.exe (windowed / silent, auto-started by client) ...
%PY% -m PyInstaller --onefile --windowed --name CryptDrop-SignalingDaemon --noconfirm --workpath build\daemon --specpath build\daemon --distpath dist signaling_server.py
if errorlevel 1 exit /b 1

for /f "tokens=2 delims=:" %%V in ('findstr /b "version:" "..\CryptDrop\pubspec.yaml"') do set "VER=%%V"
set "VER=%VER: =%"
for /f "tokens=1 delims=+" %%V in ("%VER%") do set "VER=%%V"
if "%VER%"=="" set "VER=1.1.3"
set "OUT=%~dp0..\release\CryptDrop-%VER%"
if not exist "%OUT%" mkdir "%OUT%"

copy /Y "dist\CryptDrop-SignalingServer.exe" "%OUT%\CryptDrop-SignalingServer.exe" >nul
if errorlevel 1 exit /b 1
copy /Y "dist\CryptDrop-SignalingDaemon.exe" "%OUT%\CryptDrop-SignalingDaemon.exe" >nul
if errorlevel 1 exit /b 1

echo Building CryptDrop-Server-GUI.exe (graphical control panel)...
%PY% -m PyInstaller --onefile --windowed --name CryptDrop-Server-GUI --noconfirm --workpath build\gui --specpath build\gui --distpath dist server_gui.py
if errorlevel 1 exit /b 1
copy /Y "dist\CryptDrop-Server-GUI.exe" "%OUT%\CryptDrop-Server-GUI.exe" >nul

echo Done:
echo   %OUT%\CryptDrop-SignalingServer.exe
echo   %OUT%\CryptDrop-SignalingDaemon.exe
echo   %OUT%\CryptDrop-Server-GUI.exe
endlocal
