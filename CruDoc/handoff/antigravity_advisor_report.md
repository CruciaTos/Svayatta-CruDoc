# Clinic Advisor: Roles, Confidence, Background Notifications & Part 4 Rules — Report

## Summary by Part

### Part 1 — Role Visibility
- **Built**:
  - Defined `AdvisorRole` (`doctor`, `receptionist`, `assistant`, `accountant`, `admin`) and centralized the exhaustive `adviceKindRoles` map (plus `rolesForAdvice` splitting `AdviceKind.congestion` between `receptionist` when movable and `doctor` when unmovable, and `adviceMatchesRoles`) in [advisor_roles.dart](file:///C:/Soham/Kamachya_Goshti/Svayatta_CruDoc/CruDoc/lib/features/advisor/domain/advisor_roles.dart).
  - Added `AdvisorViewer` (owner sees all; non-owner doctors see only doctor kinds scoped to their own day and assigned/seen patients via `AdvisorSnapshot.forDoctor` and `ownPatientIdsForDoctor`; custom roles resolve by permissions: `schedule` -> `receptionist`, `clinicalView`/`clinicalEdit` -> `assistant`, `revenue` -> `accountant`, `settings` -> `admin`, plus `doctor` when `MemberKind.doctor`).
  - Added `assignedDoctorUids` on `AdvisorPatient` in [advisor_models.dart](file:///C:/Soham/Kamachya_Goshti/Svayatta_CruDoc/CruDoc/lib/features/advisor/domain/advisor_models.dart) and `adviseForViewer` in [advisor_engine.dart](file:///C:/Soham/Kamachya_Goshti/Svayatta_CruDoc/CruDoc/lib/features/advisor/domain/advisor_engine.dart).
  - Wired `advisorViewerProvider` in [advisor_providers.dart](file:///C:/Soham/Kamachya_Goshti/Svayatta_CruDoc/CruDoc/lib/features/advisor/data/advisor_providers.dart), and added owner-only "See all" + role filter chips (`All / Doctor / Receptionist / Assistant / Accountant / Admin`) in [suggestions_box.dart](file:///C:/Soham/Kamachya_Goshti/Svayatta_CruDoc/CruDoc/lib/features/advisor/presentation/suggestions_box.dart) and [advice_sheet.dart](file:///C:/Soham/Kamachya_Goshti/Svayatta_CruDoc/CruDoc/lib/features/advisor/presentation/advice_sheet.dart).
  - Added unit tests covering exhaustive kind mapping, built-in roles, custom roles, and non-owner doctor scoping in [advisor_roles_test.dart](file:///C:/Soham/Kamachya_Goshti/Svayatta_CruDoc/CruDoc/test/features/advisor/advisor_roles_test.dart).

### Part 2 — Confidence Scoring & Bands
- **Built**:
  - Added `ConfidenceLevel` (`Sure` >= 0.8, `Likely` 0.5–0.8, `Early guess` < 0.5), `applyDismissPenalty` (`-0.1` per 3 consecutive dismissals, clamped to `0.1..0.95`), `confidence` & `confidenceLevel` on `Advice`, and `dismissStreaks` on `AdvisorSnapshot` in [advisor_models.dart](file:///C:/Soham/Kamachya_Goshti/Svayatta_CruDoc/CruDoc/lib/features/advisor/domain/advisor_models.dart).
  - Added `usesLearned(Visit)` in [learned_durations.dart](file:///C:/Soham/Kamachya_Goshti/Svayatta_CruDoc/CruDoc/lib/features/advisor/domain/learned_durations.dart) and `_forecastConfidence` + sample-count pattern confidence + dismissal penalty application in [advisor_engine.dart](file:///C:/Soham/Kamachya_Goshti/Svayatta_CruDoc/CruDoc/lib/features/advisor/domain/advisor_engine.dart).
  - Added on-device streak persistence (`advisor.kindDismissStreaks` via `SharedPreferences`) and `likelyAdviceProvider` in [advisor_providers.dart](file:///C:/Soham/Kamachya_Goshti/Svayatta_CruDoc/CruDoc/lib/features/advisor/data/advisor_providers.dart).
  - Added `ConfidenceChip` (band label only, no percentages) and wired visibility gating (`Early guess` only in "See all"; `Likely`+ in box and notifications list; `Sure` + `now` for island and bell dot) plus `recordDismiss` / `recordActed` in [advice_sheet.dart](file:///C:/Soham/Kamachya_Goshti/Svayatta_CruDoc/CruDoc/lib/features/advisor/presentation/advice_sheet.dart), [suggestions_box.dart](file:///C:/Soham/Kamachya_Goshti/Svayatta_CruDoc/CruDoc/lib/features/advisor/presentation/suggestions_box.dart), [advice_island_watcher.dart](file:///C:/Soham/Kamachya_Goshti/Svayatta_CruDoc/CruDoc/lib/features/advisor/presentation/advice_island_watcher.dart), [notifications_panel.dart](file:///C:/Soham/Kamachya_Goshti/Svayatta_CruDoc/CruDoc/lib/features/dashboard/presentation/widgets/notifications_panel.dart), [mobile_notifications.dart](file:///C:/Soham/Kamachya_Goshti/Svayatta_CruDoc/CruDoc/lib/features/mobile/mobile_notifications.dart), and [mobile_home.dart](file:///C:/Soham/Kamachya_Goshti/Svayatta_CruDoc/CruDoc/lib/features/mobile/mobile_home.dart).
  - Added tests in [advisor_confidence_test.dart](file:///C:/Soham/Kamachya_Goshti/Svayatta_CruDoc/CruDoc/test/features/advisor/advisor_confidence_test.dart).

### Part 3 — Phone Notifications (Including App Closed)
- **Built**:
  - Added `workmanager: ^0.10.10` in [pubspec.yaml](file:///C:/Soham/Kamachya_Goshti/Svayatta_CruDoc/CruDoc/pubspec.yaml).
  - Implemented pure notification rules (`stableAdvisorNoticeId`, `isWithinClinicHours`, `selectBackgroundNotification`, `planMorningNotifications`) in [advisor_notifications.dart](file:///C:/Soham/Kamachya_Goshti/Svayatta_CruDoc/CruDoc/lib/features/advisor/domain/advisor_notifications.dart) and unit tests in [advisor_notifications_test.dart](file:///C:/Soham/Kamachya_Goshti/Svayatta_CruDoc/CruDoc/test/features/advisor/advisor_notifications_test.dart).
  - Added on-device background runner (`advisorBackgroundCallback`), periodic 15-min Android task registration (`registerAdvisorBackgroundWork` / `cancelAdvisorBackgroundWork`), on-device snapshot assembly (SQLite + `SharedPreferences` only, zero new Firestore listeners), and morning `zonedSchedule` syncing (`AdvisorNotificationScheduler`) in [advisor_background.dart](file:///C:/Soham/Kamachya_Goshti/Svayatta_CruDoc/CruDoc/lib/features/advisor/data/advisor_background.dart).
  - Enforced all notification limits (`Sure` + `now` for background alerts, predictable morning schedule at 08:30 for tomorrow-full / confirm-hours / overdue follow-ups, max 1 notification per card per day, max 1 per 30 minutes, inside clinic hours except the morning schedule, signed-out no-op).
  - Added cold-start notification launch handling & `advisorChannel` in [push_notifications.dart](file:///C:/Soham/Kamachya_Goshti/Svayatta_CruDoc/CruDoc/lib/core/services/push_notifications.dart), `loadCachedOnly` in [clinic_session.dart](file:///C:/Soham/Kamachya_Goshti/Svayatta_CruDoc/CruDoc/lib/core/clinic/clinic_session.dart), `hasPassphraseStored()` in [local_database_service.dart](file:///C:/Soham/Kamachya_Goshti/Svayatta_CruDoc/CruDoc/lib/core/services/local_database_service.dart), cached-hours/local bulk getters (`working_hours_repository.dart`, `patient_local_service.dart`, `visits_local_service.dart`, `revenue_local_service.dart`, `inventory_local_service.dart`), and startup/sign-out/tap-to-open wiring in [main.dart](file:///C:/Soham/Kamachya_Goshti/Svayatta_CruDoc/CruDoc/lib/main.dart), [auth_service.dart](file:///C:/Soham/Kamachya_Goshti/Svayatta_CruDoc/CruDoc/lib/core/services/auth_service.dart), and [advice_island_watcher.dart](file:///C:/Soham/Kamachya_Goshti/Svayatta_CruDoc/CruDoc/lib/features/advisor/presentation/advice_island_watcher.dart).
- **Platform Note (iOS & Android Battery Savers)**:
  - iOS uses scheduled notifications (`zonedSchedule`) only; periodic background refresh is not dependable on iOS and is not registered there.
  - On Android, device battery savers / OEM background restrictions can delay the 15-minute `workmanager` check, and a force-stopped app receives no background wakes until reopened.
  - No Cloud Functions / server push were added or deployed.

### Part 4 — New Suggestion Rules
- **Built (20 of 22 rules)**:
  1. `consultationRunningLong` (`doctor`): active `inConsultation` entry today > 2x usual length while another patient is waiting.
  2. `skippedTokenForgotten` (`receptionist`): today's `skipped` queue token not recalled for 20+ minutes.
  3. `noBreak` (`doctor`): 4+ continuous hours booked back-to-back (< 5 min gap) on a day in the next 7 days.
  4. `noTravelTime` (`receptionist`): a home visit booked immediately adjacent (gap <= 0 min) to another booking for the same doctor.
  5. `oneDoctorOverloaded` (`receptionist`): one doctor >= 85% booked while another active doctor on the same day has >= 60 free minutes and <= 50% load.
  6. `weekdayRunsLate` (`doctor`): same weekday ran 20+ min over in >= 4 of the last 6 weeks (pattern confidence starting at 0.5).
  7. `repeatCanceller` (`receptionist`): 3+ cancellations in the last 90 days and an upcoming booking (pattern confidence starting at 0.5).
  8. `packageExpiring` (`receptionist`): session package expiring within 14 days with sessions left; skips patients already on follow-through cards (`overdue`, `stalled`, `agreed`, `stopped`).
  9. `notSeenIn6Months` (`receptionist`): 3+ completed visits, none for 180+ days, nothing booked, active patient; skips patients already on other follow-through cards (`overdue`, `stalled`, `agreed`, `stopped`, `packageExpiring`, `awaitingReferrals`, `usedUpPackages`).
  10. `notesUnfinished` (`doctor`): completed visit 2–30 days ago with no confirmed record in `consultation_notes` (skipped when note presence is unavailable such as on Web).
  11. `duesOver30` (`accountant`): unpaid `PendingPayment` items older than 30 days (distinct from existing `oldDues` which checks any pending balance for patients arriving today).
  12. `invoicesUnpaid` (`accountant`): unpaid, non-cancelled invoices aged 30+ days with remaining balance.
  13. `collectionLow` (`accountant`): last 7 days income < 60% of 8-week median weekly income (requires >= 4 active baseline weeks; pattern confidence).
  14. `expenseHigh` (`accountant`): expense category in the last 7 days > 1.5x its 8-week median and >= ₹500 above usual (requires >= 3 active baseline weeks; pattern confidence).
  15. `sterilisationNotLogged` (`assistant`): visits/queue today with no non-deleted sterilisation cycle logged today (for dental clinics).
  16. `stockRunningOut` (`assistant`): items with `daysLeft <= InventoryBuilder.runOutWithinDays` (7 days) at current dispense rate.
  17. `staffTasksOverdue` (`admin`): assigned `Todo` items past due (`myTodosProvider`).
  18. `subscriptionExpiring` (`admin`): active, non-cancelled plan expiring within 7 days.
  19. `creditsLow` (`admin`): active `scan_credits/{clinic}` balance below `scanCreditsLow` (`10`). Ignored when no `scan_credits` doc exists so clinics not using credits are not warned for having 0.
  20. `documentsIncomplete` (`admin`): clinic letterhead name or clinic/doctor registration number missing.
- **Skipped (2 of 22 rules — data not recorded by app)**:
  1. **`day not closed`**: [revenue_day_close.dart](file:///C:/Soham/Kamachya_Goshti/Svayatta_CruDoc/CruDoc/lib/features/revenue/data/revenue_day_close.dart#L6) explicitly states *"Today's figures for closing the day. Nothing here is stored."* Neither SQLite nor Firestore persists a daily cash-close record, so yesterday's close status cannot be determined without inventing state.
  2. **`report not opened`**: Checked `RadReport` (`radiology_models.dart`), `PatientFile` (`file_models.dart`), `FileOffer` (`file_offer_model.dart`), `ReferralShare` (`referral_models.dart`), and `LabCase` (`lab_case_models.dart`). None store a patient or clinic-received report `openedAt`/`readAt` timestamp (`radNextUnread` only covers a radiologist's worklist of unread scans, not received reports), so unread received reports cannot be detected reliably.
- **Navigation & Tests**:
  - Extended `AdviceTarget` (`queue`, `revenue`, `sterilization`, `inventory`, `todos`, `subscription`, `documents`) in [advisor_models.dart](file:///C:/Soham/Kamachya_Goshti/Svayatta_CruDoc/CruDoc/lib/features/advisor/domain/advisor_models.dart) and wired desktop/mobile tab routing in [advice_sheet.dart](file:///C:/Soham/Kamachya_Goshti/Svayatta_CruDoc/CruDoc/lib/features/advisor/presentation/advice_sheet.dart).
  - Mapped every new `AdviceKind` in [advisor_roles.dart](file:///C:/Soham/Kamachya_Goshti/Svayatta_CruDoc/CruDoc/lib/features/advisor/domain/advisor_roles.dart).
  - Added 21 focused tests (20 rules + follow-through dedupe + role filtering) in [advisor_part4_rules_test.dart](file:///C:/Soham/Kamachya_Goshti/Svayatta_CruDoc/CruDoc/test/features/advisor/advisor_part4_rules_test.dart).

## Files Changed / Added (Advisor Scope)

- Dependencies: `pubspec.yaml`, `pubspec.lock`, `macos/Flutter/GeneratedPluginRegistrant.swift`
- Domain:
  - `lib/features/advisor/domain/advisor_models.dart`
  - `lib/features/advisor/domain/advisor_roles.dart` (new)
  - `lib/features/advisor/domain/advisor_engine.dart`
  - `lib/features/advisor/domain/advisor_notifications.dart` (new)
  - `lib/features/advisor/domain/learned_durations.dart`
- Data & Platform Integration:
  - `lib/features/advisor/data/advisor_providers.dart`
  - `lib/features/advisor/data/advisor_background.dart` (new)
  - `lib/features/advisor/data/working_hours_repository.dart`
  - `lib/core/clinic/clinic_session.dart`
  - `lib/core/services/local_database_service.dart`
  - `lib/core/services/push_notifications.dart`
  - `lib/core/services/auth_service.dart`
  - `lib/features/patients/data/services/patient_local_service.dart`
  - `lib/features/appointments/data/services/visits_local_service.dart`
  - `lib/features/revenue/data/services/revenue_local_service.dart`
  - `lib/features/inventory/data/services/inventory_local_service.dart`
  - `lib/main.dart`
- Presentation:
  - `lib/features/advisor/presentation/suggestions_box.dart`
  - `lib/features/advisor/presentation/advice_sheet.dart`
  - `lib/features/advisor/presentation/advice_island_watcher.dart`
  - `lib/features/dashboard/presentation/widgets/notifications_panel.dart`
  - `lib/features/mobile/mobile_home.dart`
  - `lib/features/mobile/mobile_notifications.dart`
- Tests & Report:
  - `test/features/advisor/advisor_roles_test.dart` (new)
  - `test/features/advisor/advisor_confidence_test.dart` (new)
  - `test/features/advisor/advisor_notifications_test.dart` (new)
  - `test/features/advisor/advisor_part4_rules_test.dart` (new)
  - `handoff/antigravity_advisor_report.md` (this report)

*(Left untouched: `lib/features/dental/`, `lib/core/services/firestore_sync_service.dart`, `test/core/services/`, `functions/`, secrets.)*

## Verification Results

### `flutter analyze --no-pub`
- **Result**: **0 issues** in all advisor files and all files modified for this task.
- 13 pre-existing infos/warnings remain in unrelated workspace files (`integration_test/account_switch_credentials_test.dart`, `lib/core/ui/pop_from_below.dart`, `lib/features/appointments/presentation/widgets/shell/appts_header.dart`, `lib/features/campaigns/data/services/campaign_audience_helper.dart`, `lib/features/patients/presentation/widgets/details/glance_row.dart`, `lib/features/shell/components/cru_sidebar.dart`, `test/queue/queue_harness.dart`, `test/tool/island_render_test.dart`, `test/tool/tooth_chart_sheet_test.dart`).

### `flutter test --no-pub --concurrency=1 test/features/advisor test/dashboard`
- **`test/features/advisor/`**: **63 passed, 0 failed** (`advisor_booking_leave_test.dart`: 5, `advisor_confidence_test.dart`: 5, `advisor_engine_test.dart`: 20, `advisor_notifications_test.dart`: 5, `advisor_part4_rules_test.dart`: 21, `advisor_roles_test.dart`: 4, `reschedule_planner_test.dart`: 3).
- **`test/dashboard/`**: **190 passed, 2 failed** (253 total passing across both suites, 2 golden failures).
- **Golden Failures Analysis (goldens NOT updated)**:
  - `test/dashboard/dashboard_golden_test.dart: Day, 1440 x 1148` — `Golden "goldens/dashboard_day.png": Pixel test failed, 4.89%, 181972px diff detected.`
  - `test/dashboard/dashboard_golden_test.dart: Evening, 1440 x 988` — `Golden "goldens/dashboard_evening.png": Pixel test failed, 4.01%, 128405px diff detected.`
  - Visually inspected `test/dashboard/failures/dashboard_day_maskedDiff.png` and `dashboard_evening_maskedDiff.png`: every pixel outside the right-hand **Suggestions** column is identical. The diffs are caused solely by the intended Suggestions box changes — adding `See all` for the owner, adding the `Sure` confidence chip on cards, and showing the new `Document details incomplete` card (shifting `Needs attention` and `Wrap up the day` downward).

## Not Verified (Cannot Test on a Phone Here)

- Real-device Android `workmanager` periodic execution when the app is closed, after reboot, and under OEM battery optimization/doze.
- Real-device local notification tray rendering and `zonedSchedule` morning trigger timing on Android and iOS.
- Real-device cold-start notification tap routing (`advisor:<adviceId>` / `'advisor'`) from killed state into `AdviceSheet`.
- Live runtime smoke with signed-in Firestore `scan_credits`, `todos`, `doctorSubscriptionInfo`, and `doc_settings` streams on desktop/mobile builds.
