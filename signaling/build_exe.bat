@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"

echo Building CryptDrop-SignalingServer.exe with PyInstaller...
pyinstaller --onefile --console --name CryptDrop-SignalingServer --clean --noconfirm signaling_server.py
if errorlevel 1 (
    echo PyInstaller build failed.
    exit /b 1
)

set "OUT=%~dp0..\release\CryptDrop-1.1.1"
if not exist "%OUT%" mkdir "%OUT%"
copy /Y "dist\CryptDrop-SignalingServer.exe" "%OUT%\CryptDrop-SignalingServer.exe"
if errorlevel 1 (
    echo Failed to copy executable.
    exit /b 1
)

echo Building CryptDrop-Server-GUI.exe (graphical control panel)...
pyinstaller --onefile --windowed --name CryptDrop-Server-GUI --clean --noconfirm server_gui.py
copy /Y "dist\CryptDrop-Server-GUI.exe" "%OUT%\CryptDrop-Server-GUI.exe" >nul

echo Done:
echo   %OUT%\CryptDrop-SignalingServer.exe
echo   %OUT%\CryptDrop-Server-GUI.exe
endlocal
