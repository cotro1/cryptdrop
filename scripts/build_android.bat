@echo off
chcp 65001 >nul
setlocal
set ANDROID_HOME=C:/Android/Sdk
set ANDROID_SDK_ROOT=C:/Android/Sdk
set PUB_CACHE=D:/opencode/_pubcache
set GRADLE_USER_HOME=D:/opencode/_gradle
set JAVA_HOME=C:/JDK/jdk-17.0.2
set PATH=C:/flutter/bin;%JAVA_HOME%/bin;%PATH%

cd /d "%~dp0..\CryptDrop" || exit /b 1
for /f "tokens=2 delims=:" %%V in ('findstr /b "version:" pubspec.yaml') do set "VER=%%V"
set "VER=%VER: =%"
for /f "tokens=1 delims=+" %%V in ("%VER%") do set "VER=%%V"
set "OUT=%~dp0..\release\CryptDrop-%VER%"
if not exist "%OUT%" mkdir "%OUT%"

call flutter pub get || exit /b 1

rem Universal APK: arm64-v8a + armeabi-v7a + x86_64 (real phones AND x86_64 emulators)
call flutter build apk --release || exit /b 1
copy /Y "build\app\outputs\flutter-apk\app-release.apk" "%OUT%\CryptDrop-Android-universal.apk" >nul
if errorlevel 1 exit /b 1
echo [OK] %OUT%\CryptDrop-Android-universal.apk

rem Split APKs per ABI (smaller downloads)
call flutter build apk --release --split-per-abi || exit /b 1
for %%A in (arm64-v8a armeabi-v7a x86_64) do (
  if exist "build\app\outputs\flutter-apk\app-%%A-release.apk" (
    copy /Y "build\app\outputs\flutter-apk\app-%%A-release.apk" "%OUT%\CryptDrop-Android-%%A.apk" >nul
    echo [OK] %OUT%\CryptDrop-Android-%%A.apk
  )
)

rem Verify release signature
set "APKSIGNER="
for /d %%D in ("%ANDROID_HOME%\build-tools\*") do if exist "%%D\apksigner.bat" set "APKSIGNER=%%D\apksigner.bat"
if defined APKSIGNER (
  call "%APKSIGNER%" verify --print-certs "%OUT%\CryptDrop-Android-universal.apk" 2>&1 | findstr /I "SHA-256"
)
endlocal
