@echo off
rem Starts the X-ray AI on this PC only, in test mode. Not for patients: every answer is marked unproven.
rem First time: put xray_best.zip next to this file. It also installs what the models need (about 2 GB).
cd /d "%~dp0"
if not exist "weights\xray_best\release_best.json" (
  if not exist "xray_best.zip" (
    echo xray_best.zip is not here. Put it in this folder and start again.
    pause
    exit /b 1
  )
  echo Unpacking the models...
  if not exist weights mkdir weights
  tar -xf xray_best.zip -C weights || (pause & exit /b 1)
)
if not exist ".venv\Scripts\python.exe" (
  echo Setting up Python, once...
  py -3.11 -m venv .venv 2>nul || py -3 -m venv .venv 2>nul || python -m venv .venv || (echo Python was not found. & pause & exit /b 1)
)
if not exist ".venv\ready.txt" (
  echo Installing what the models need, once. This takes a few minutes...
  ".venv\Scripts\python.exe" -m pip install -r requirements-best.txt || (pause & exit /b 1)
  echo ok> ".venv\ready.txt"
)
".venv\Scripts\python.exe" server.py --local --unproven
pause
