@echo off
chcp 65001 >nul
setlocal
set ANDROID_HOME=C:\Android\Sdk
set ANDROID_SDK_ROOT=C:\Android\Sdk
set PUB_CACHE=D:\opencode\_pubcache
set GRADLE_USER_HOME=D:\opencode\_gradle
set JAVA_HOME=C:\JDK\jdk-17.0.2
set PATH=C:\flutter\bin;%JAVA_HOME%\bin;%PATH%

cd /d "%~dp0..\CryptDrop" || exit /b 1
call flutter pub get || exit /b 1
call flutter build apk --release --target-platform android-arm64 || exit /b 1

copy /Y "build\app\outputs\flutter-apk\app-release.apk" "%~dp0..\CryptDrop-Android-arm64.apk" >nul
echo [OK] %~dp0..\CryptDrop-Android-arm64.apk
endlocal
