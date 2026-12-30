@echo off
rem Starts CruDoc from the code, reading X-rays with the test server on this PC.
rem Start start_test_server.bat first and leave it open. Not for patients.
cd /d "%~dp0..\CruDoc"
call flutter run -d windows --dart-define=XRAY_AI_URL=http://127.0.0.1:8601
pause
