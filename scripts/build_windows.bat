@echo off
chcp 65001 >nul
setlocal
set ANDROID_HOME=C:\Android\Sdk
set ANDROID_SDK_ROOT=C:\Android\Sdk
set PUB_CACHE=D:\opencode\_pubcache
set GRADLE_USER_HOME=D:\opencode\_gradle
set PATH=C:\flutter\bin;%PATH%

cd /d "%~dp0..\CryptDrop" || exit /b 1
call flutter pub get || exit /b 1
call flutter build windows --release || exit /b 1

set OUT=%~dp0..
set REL=build\windows\x64\runner\Release
if not exist "%REL%\cryptdrop.exe" (
  echo [ERROR] Release exe not found
  exit /b 1
)

7z a -tzip "%OUT%\CryptDrop-Windows-x64.zip" "%REL%\*" >nul

:: 生成 7-Zip 自解压安装包（SFX）
copy /b "C:\Program Files\7-Zip\7z.sfx" + "%~dp0sfx_config.txt" + "%OUT%\CryptDrop-Windows-x64.zip" "%OUT%\CryptDrop-Windows-Setup.exe" >nul
echo [OK] %OUT%\CryptDrop-Windows-Setup.exe
endlocal
