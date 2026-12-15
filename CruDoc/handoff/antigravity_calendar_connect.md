# Brief: Connect a calendar (Google, Apple/iCloud, Outlook) — phone and tablet

Branch: `feature/calendar-connect` (already checked out). Do NOT commit, push, switch branch, or touch `../crudoc_shared`.
Follow `.claude/rules/crudoc-ui.md` (Calm Clinical tokens, no hard-coded colours/sizes, Geist, no sample data).

## Goal
A doctor can tap "Connect calendar", pick one of the calendars already on the phone (Google, iCloud, Outlook, Samsung…), and CruDoc keeps their upcoming visits in it: new visits appear, reschedules move, cancellations disappear. Android and iOS only. Windows/web/macOS: the row is hidden (no dead settings).

## Decisions already made
- Package: `device_calendar` (latest on pub.dev; `flutter pub add device_calendar`). If it fails to resolve or analyze with our SDK, stop and report — do not swap to another package without saying so.
- Privacy default: event title is `CruDoc visit`. Setting "Show patient names" (off by default) makes it `Visit · <patient full name>`. Never put diagnosis, notes, phone numbers or any clinical data in the event. Description: `Added by CruDoc`.
- Event id mapping is per device: store `visitId -> eventId` (plus a small hash of title+start+duration) in SharedPreferences as JSON under `calendar_sync.map`. Do NOT use the synced `Visit.calendarEventId` field.
- Sync by reconciling, not by hooking repo methods (so changes synced from other devices are caught):
  - Source: `upcomingVisitsProvider` (`lib/features/appointments/data/providers/visit_providers.dart:21`, gives `VisitWithPatient`). If that is not enough, use `allVisitsProvider` (line 41) filtered to start >= now and <= now + 60 days.
  - Model: `Visit` in `lib/features/appointments/data/model/visits_model.dart` (`scheduledStart`, `durationMinutes`, `status`, `VisitStatus.cancelled`; end getter ~line 230).
  - For each visit in window and not cancelled: create the event if unmapped, update it if the hash changed.
  - For each mapped visit that is now cancelled, deleted, or no longer in the list while still in the future: delete the event and the mapping. Leave past events alone.
  - Debounce 2 s. Run when the list changes and on app start, only while connected.
- If the event was deleted by the user in their calendar app (update fails / not found), re-create it once.
- Settings stored in SharedPreferences: `calendar_sync.enabled`, `calendar_sync.calendarId`, `calendar_sync.calendarName`, `calendar_sync.showNames`.

## Files to create
- `lib/features/calendar_sync/calendar_sync_service.dart` — permission request, list writable calendars, upsert/delete events, the reconcile function, disconnect (removes every event CruDoc added on this device, then clears the map).
- `lib/features/calendar_sync/calendar_sync_providers.dart` — Riverpod: settings state notifier + a provider that, while enabled, listens to the visits provider and runs the debounced reconcile. Start it from the app root (where other always-on listeners start; find it in `lib/main.dart` or the mobile shell) — guarded by `Platform.isAndroid || Platform.isIOS` and `!kIsWeb`.
- `lib/features/calendar_sync/connect_calendar_sheet.dart` — bottom sheet: list of the phone's writable calendars grouped by account (account name as small label, calendar colour dot taken from the calendar itself is fine), tap one to connect. Then a connected view: "Syncing to <calendar> (<account>)", a "Show patient names" switch, and a "Disconnect" capsule button that asks to confirm ("Remove CruDoc visits from this calendar?"). Copy `lib/features/campaigns/presentation/connect_whatsapp_sheet.dart` for sheet structure and styling.
- If permission is denied: one line "Allow calendar access in Settings" with a button that opens app settings (use whatever the app already uses for that, e.g. permission_handler `openAppSettings`).

## Entry points
- Phone settings: find the phone settings list (search for where the WhatsApp connect sheet or Gmail/"Reminders" rows are reached on phone — `features/mobile`, `features/settings`). Add one row "Calendar" with subtitle = connected calendar name or "Not connected", opening the sheet.
- Desktop settings (`lib/features/settings/presentation/desktop_settings_screen.dart`, the Gmail card ~835–866, `_SettingsCard` line 402): tablets use the PC shell, so add the same row there too, but only when `Platform.isAndroid || Platform.isIOS`.

## Native setup
- Android `android/app/src/main/AndroidManifest.xml`: `READ_CALENDAR`, `WRITE_CALENDAR`.
- iOS `ios/Runner/Info.plist`: `NSCalendarsUsageDescription` and `NSCalendarsFullAccessUsageDescription` = "CruDoc adds your clinic visits to the calendar you choose." (Also `NSCalendarsWriteOnlyAccessUsageDescription` same text.)

## Verify
- `flutter analyze --no-pub lib/features/calendar_sync lib/main.dart` plus every file you touched: no errors or warnings.
- Do NOT run the app or a device build. No new tests or goldens.

## Report (short)
Files changed, the package version added, where the phone row went, anything you could not do. Print it at the end.
