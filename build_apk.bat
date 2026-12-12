@echo off
setlocal
cd /d "%~dp0"

echo Stopping any leftover Gradle daemons...
if exist "android\gradlew.bat" (
  pushd android
  call gradlew.bat --stop
  popd
)

echo Fetching Flutter packages...
call flutter pub get
if errorlevel 1 goto :fail

echo Building release APK with supabase.env.json...
call flutter build apk --release --dart-define-from-file=supabase.env.json
if errorlevel 1 goto :fail

echo Updating app.apk...
copy /y "build\app\outputs\flutter-apk\app-release.apk" "app.apk"
if errorlevel 1 goto :fail

echo.
echo SUCCESS: Updated %~dp0app.apk
pause
exit /b 0

:fail
echo.
echo BUILD FAILED. See the error above.
pause
exit /b 1
