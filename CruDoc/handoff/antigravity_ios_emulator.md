# Using the virtual iPhone (vphone-windows) from Antigravity

A virtual iPhone 16 (iOS 27) runs on this PC. It is **not** an Xcode simulator: `flutter devices`
does not list it, and there is no `flutter run` or hot reload. You drive it with PowerShell commands.

The external disk (D:) must be plugged in. Run all commands in PowerShell.

## Start and stop

```powershell
D:\vphone-windows\app\vphone.cmd -VM D:\vphone-windows\phone
```

The window appears in about a minute; iOS takes longer to be ready. Stop it with:

```powershell
D:\vphone-windows\app\vphone.cmd -Stop
```

## Look and control

Set this once per terminal (the app commands below use it):

```powershell
$ctl = 'D:\vphone-windows\app\vphone-ctl.ps1'
```

The phone locks after a minute, so unlock before launching or taking a screenshot:

```powershell
powershell -ExecutionPolicy Bypass -File $ctl -Unlock
powershell -ExecutionPolicy Bypass -File $ctl -Rpc apps.launch -Params '{\"bundle_id\":\"com.crudoc.app\"}'
powershell -ExecutionPolicy Bypass -File $ctl -Screenshot D:\vphone-crudoc\phone.jpg
powershell -ExecutionPolicy Bypass -File $ctl -Rpc logs.crashes
powershell -ExecutionPolicy Bypass -File $ctl -Rpc logs.crash -Params '{\"path\":\"<path from logs.crashes>\"}'
powershell -ExecutionPolicy Bypass -File $ctl -Rpc logs.syslog -Params '{\"seconds\":30,\"process\":\"Runner\"}'
```

All available methods (phone must be running):

```powershell
python D:\vphone-windows\app\vphoned.py methods
```

Scripted taps have not been tried. To tap or type, the user clicks in the phone window.

## Put a new CruDoc build on it

An iOS build cannot be made on Windows. GitHub builds it (workflow `ios.yml`, manual run).

```powershell
gh workflow run ios.yml --ref <branch>
gh run download <run-id> -n Runner-app-release -D D:\vphone-crudoc\new
python D:\vphone-crudoc\make_ipa.py D:\vphone-crudoc\new D:\vphone-crudoc\CruDoc.ipa
python D:\vphone-windows\app\vphoned.py install D:\vphone-crudoc\CruDoc.ipa
```

Use an empty folder for each download.

## Current state (13 Dec 2026)

- The GitHub build crashes on launch: it ships a placeholder `GoogleService-Info.plist`, and
  Firebase rejects its API key. Fix: the GitHub secret `GOOGLE_SERVICE_INFO_PLIST_BASE64`.
- A local copy with dummy Firebase values (now installed) stays open but shows a white screen.
  The cause is not known.
- The disk is slow (USB), so give each step time.

## Rules

- Do not commit or push without the user's OK.
- Do not put real patient data or real account passwords on this phone.
