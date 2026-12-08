@echo off
REM ============================================================
REM  QianClouds APK one-click build script
REM  - Runs flutter build apk --release
REM  - Copies the APK to D:\project\QianClouds.apk
REM  Usage: double-click this file, or run build_apk.bat in cmd
REM ============================================================
setlocal
cd /d "D:\project\SpiritedApp"
if errorlevel 1 (
  echo [ERROR] Cannot enter D:\project\SpiritedApp
  exit /b 1
)

echo [1/2] Building release APK ...
call "D:\tools\flutter\bin\flutter.bat" build apk --release
if errorlevel 1 (
  echo [ERROR] Build failed.
  exit /b 1
)

echo [2/2] Copying APK to D:\project\QianClouds.apk ...
copy /y "D:\project\SpiritedApp\build\app\outputs\flutter-apk\app-release.apk" "D:\project\QianClouds.apk"
if errorlevel 1 (
  echo [ERROR] Copy failed.
  exit /b 1
)

echo.
echo [OK] Done: D:\project\QianClouds.apk
endlocal
