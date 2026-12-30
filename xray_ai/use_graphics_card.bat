@echo off
rem Makes the test server use an NVIDIA graphics card: seconds for an X-ray, not minutes.
rem Run it once, with the server closed. It downloads about 3 GB, then starts the server.
cd /d "%~dp0"
if not exist ".venv\ready.txt" (
  echo Run start_test_server.bat first.
  pause
  exit /b 1
)
".venv\Scripts\python.exe" -m pip install --index-url https://download.pytorch.org/whl/cu132 torch==2.16.0+cu132 torchvision==0.29.2+cu132 || (pause & exit /b 1)
".venv\Scripts\python.exe" -c "import torch, sys; ok = torch.cuda.is_available(); print('Graphics card:', torch.cuda.get_device_name() if ok else 'not usable, update its driver'); sys.exit(not ok)" || (pause & exit /b 1)
call start_test_server.bat
