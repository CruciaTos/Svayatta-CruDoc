@echo off
rem Wakes the voice line server (voiceApi on svayatta-crudoc-dev) before a
rem test call. While testing it has no always-on server, so after ~15 quiet
rem minutes it sleeps, and the first call's lookup can miss Sarvam's 8 s
rem wait. Run this ~30 seconds before calling. A 401 reply is normal: it
rem means the server is awake and checking keys.

set URL=https://asia-south1-svayatta-crudoc-dev.cloudfunctions.net/voiceApi/ping

echo Waking the voice server...
for /f %%c in ('curl -s -o NUL -w "%%{http_code}" -X POST -H "Content-Type: application/json" -d "{}" --max-time 60 %URL%') do set CODE=%%c

if "%CODE%"=="401" (
  echo Awake. Make your test call now.
) else if "%CODE%"=="000" (
  echo Could not reach the server. Check the internet connection and try again.
) else (
  echo Server answered %CODE%. Unexpected: tell Claude or Omkar.
)
echo.
pause
