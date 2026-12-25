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

copy /Y "dist\CryptDrop-SignalingServer.exe" "D:\opencode\send\CryptDrop-SignalingServer.exe"
if errorlevel 1 (
    echo Failed to copy executable.
    exit /b 1
)

echo Building CryptDrop-Server-GUI.exe (graphical control panel)...
pyinstaller --onefile --windowed --name CryptDrop-Server-GUI --clean --noconfirm server_gui.py
copy /Y "dist\CryptDrop-Server-GUI.exe" "D:\opencode\send\CryptDrop-Server-GUI.exe" >nul

echo Done:
echo   D:\opencode\send\CryptDrop-SignalingServer.exe
echo   D:\opencode\send\CryptDrop-Server-GUI.exe
endlocal
