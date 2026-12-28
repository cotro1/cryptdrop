@echo off
chcp 65001 >nul
setlocal
set ANDROID_HOME=C:/Android/Sdk
set ANDROID_SDK_ROOT=C:/Android/Sdk
set PUB_CACHE=D:/opencode/_pubcache
set GRADLE_USER_HOME=D:/opencode/_gradle
set PATH=C:/flutter/bin;%PATH%

cd /d "%~dp0..\CryptDrop" || exit /b 1
rem 版本号取自 pubspec.yaml（如 1.1.1+3 -> 1.1.1），所有产物统一进 release\CryptDrop-<版本>\
for /f "tokens=2 delims=:" %%V in ('findstr /b "version:" pubspec.yaml') do set "VER=%%V"
set "VER=%VER: =%"
for /f "tokens=1 delims=+" %%V in ("%VER%") do set "VER=%%V"
set "OUT=%~dp0..\release\CryptDrop-%VER%"
if not exist "%OUT%" mkdir "%OUT%"

call flutter pub get || exit /b 1
call flutter build windows --release || exit /b 1

set REL=build\windows\x64\runner\Release
if not exist "%REL%\cryptdrop.exe" (
  echo [ERROR] Release exe not found
  exit /b 1
)

rem 内置静默信令守护程序：傻瓜模式「发送文件」自动拉起（放在 cryptdrop.exe 同目录）
set "DAEMON=%~dp0..\signaling\dist\CryptDrop-SignalingDaemon.exe"
if not exist "%DAEMON%" (
  echo [ERROR] 缺少 %DAEMON%，请先运行 signaling\build_exe.bat
  exit /b 1
)
copy /Y "%DAEMON%" "%REL%\CryptDrop-SignalingDaemon.exe" >nul
if errorlevel 1 exit /b 1

7z a -tzip "%OUT%\CryptDrop-Windows-x64.zip" "%REL%\*" >nul
if errorlevel 1 exit /b 1
copy /b "C:/Program Files/7-Zip/7z.sfx" + "%~dp0sfx_config.txt" + "%OUT%\CryptDrop-Windows-x64.zip" "%OUT%\CryptDrop-Windows-Setup.exe" >nul

rem 同时输出解包好的便携目录，解压即用
set "PORTABLE=%OUT%\CryptDrop-Windows-x64"
if exist "%PORTABLE%" rmdir /S /Q "%PORTABLE%"
xcopy "%REL%" "%PORTABLE%\" /E /I /Y >nul
if errorlevel 1 exit /b 1

echo [OK] %OUT%\CryptDrop-Windows-Setup.exe
echo [OK] %OUT%\CryptDrop-Windows-x64.zip
echo [OK] %PORTABLE%\cryptdrop.exe
endlocal
