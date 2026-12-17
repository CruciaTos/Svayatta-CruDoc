# Antigravity brief: make the CruDoc codebase efficient (2026-12-16)

App: Flutter, `C:\Soham\Kamachya_Goshti\Svayatta_CruDoc\CruDoc` (shared package `..\crudoc_shared`).
Goal: the same app, doing less work: fewer rebuilds, fewer timers and listeners,
lazy lists, no dead code, smaller files. **No visible change, no behaviour change.**

## ▶ DO NOW
**Phase 3b only** (Phases 1, 2 and the first 7 Phase-3 splits are done, reviewed and committed).
Split these two files by job, moving code only, keeping every public name and behaviour. Use `part` / `part of`
files in the same folder (the same way the `voice_controller_*.dart` parts were done) so private members stay private:
- `lib/core/services/firestore_sync_service.dart` (about 2.8k lines): e.g. upload, download/apply, reconcile/listeners, clock/merge rules.
- `lib/core/services/local_database_service.dart` (about 2.2k lines): e.g. open/recovery/passphrase, table + column definitions, migrations, query helpers.
Aim for each file under 1,000 lines. These files were just fixed for data-loss bugs (commit 9216aec8): do NOT change
any logic, constants, error handling or the new `remoteUpdatedAt`/`syncedStock`/`.bak` behaviour. Tests that reach
private members through `@visibleForTesting` names must keep working.
No other files. Commit only your own files, by name (`git add <files>`), one commit. Never push.
**Test sparingly:** no testing between the two files. At the end: `flutter analyze lib test` once, then each test file
in `test/core/services/` one at a time (C: has little free space; if a build hits errno 112, stop and report, do not
delete anything outside the project). Do not run a release build (Claude does that). Stop at **GATE 3b** and report.

## How to work
- Write all tasks of the current phases first; run the Checks once at the end of
  each phase. Run slow commands in the background and keep working.
- A task that turns out risky or unclear: skip it, note it in the report, carry on.
  Only GATE lines stop the run.
- Commit once per phase on `main` locally with a plain message. **Never push**
  (a push to main ships the app to every user; Claude reviews and pushes).

## Rules
- No UI or behaviour change. Same screens, same text, same timings, same data.
- Design rules in `.claude/rules/crudoc-ui.md` still hold (tokens, no hard-coded colours).
- Do not touch: the 2D tooth chart drawings (`features/dental/presentation/desktop/chart/`),
  the 3D viewers (`assets/dental3d`, `assets/cbct_viewer`, `assets/muscle_viewer` and their
  Dart hosts), the voice early-action logic (`features/voice/domain/early_action.dart`),
  icons (`crudoc_shared/lib/widgets/cru/phosphor_icons.dart`).
- Never enable R8/minify or change Gradle/signing. No new packages.
- Data files are fine as they are (tooth_model_shapes, materia_medica_data, exercise_library).
- Patient data never goes to AI; don't add logging of names or record contents.

## Ponytail rules (smallest complete change)
- Deletion beats addition. No new abstraction, wrapper, option or "for later" code.
- Reuse what the codebase already has before writing anything new.
- Before changing a function, grep every caller and update them all in the same change.
- Code you move or merge keeps its error handling and validation.
- Never cut: validation, error handling that prevents data loss, security, accessibility.
- A shortcut with a known limit gets a comment: `shortcut: <the limit>, <when to upgrade>`.

## Checks (end of each phase)
1. `flutter analyze lib test` → 0 errors, 0 warnings (the 15 existing infos may stay or go).
2. Tests **one file at a time** (running several at once crashes on sqlite3.dll):
   `flutter test test/<file>`. Dental tests may hang on main: give each 5 min, note hangs, move on.
3. `flutter build apk --release --split-per-abi --target-platform android-arm64` succeeds
   (never kill it mid-build: it corrupts cached assets).
4. In the report: numbers before → after for every metric the phase lists.

---

## Phase 1: dead weight and broken tests
1. **Unreferenced files.** These are imported by nothing (checked by file name):
   `core/services/places_service_web.dart`, `core/update/platform/ios_update_installer.dart`,
   `features/dental/presentation/dental_inventory_screen.dart`,
   `features/dental/records/dental_records_card.dart`,
   `features/files/lan/transfer_notification_service.dart`,
   `features/files/lan/windows_firewall_helper.dart`,
   `features/files/presentation/widgets/colleague_share_fan.dart`,
   `features/revenue/data/providers/procedure_payments.dart`,
   `features/therapy/data/scales/odi_scale.dart`,
   `features/update/presentation/update_banner.dart`.
   For each: grep for conditional imports (`if (dart.library.` …), `part of`, and string
   references first. Delete only those truly unused; list the rest with the reason.
2. **Unused code inside files.** Remove private members, imports and parameters the
   analyzer or `dart fix --dry-run` flags as unused. Apply only `dart fix` rules that are
   pure cleanup (unused imports, unnecessary casts, prefer_const); review the diff.
3. **`print(`** (8 places in lib): replace with `debugPrint` or remove; never print patient data.
4. **Broken tests:** `test/**/voice_form_fill_test.dart` and `voice_form_ai_test.dart` don't
   compile: their `_FakeGemini.generateJson` lacks the `maskNames` parameter the real
   interface now has. Add it. `patient_voice_fill_test.dart` fails 2 cases (Gemini REST
   transport, mobile form): find out why; fix the test if the app is right, report if the
   app is wrong (don't change app behaviour).
5. Fix the 15 analyzer infos if each fix is trivial.

Metrics: Dart files, total lines in lib, analyzer issues, failing tests.

## Phase 2: do less work at runtime
1. **Whole patient list watched in 36 files** (`ref.watch(patientsStreamProvider)`).
   Every patient edit rebuilds all of them. Where a screen needs one patient, a count, a
   lookup by id or a filtered subset, add small derived providers next to
   `patientsStreamProvider` (e.g. `patientByIdProvider(id)`, `patientCountProvider`,
   a `Map<String, Patient>` index) or use `.select(...)`, so the widget rebuilds only when
   its part changes. Keep the stream itself as is.
2. **27 `Timer.periodic`.** Each must be cancelled in `dispose`/`onDispose`, and must not
   run while the app is in the background (use `AppLifecycleListener` or the existing
   lifecycle provider if there is one). Several per-second clocks (countdowns, "now"
   lines, waiting times) → one shared minute/second ticker provider that only ticks while
   someone listens. List every timer and what you did.
3. **Firestore `.snapshots()` (70) and `StreamProvider`s (190).** Find the same query
   listened to from more than one place and route them through one provider. Providers
   used by one screen should be `autoDispose` so listeners close when the screen closes
   (check nothing relies on them staying alive, e.g. sync services: leave those).
4. **Lists.** `ListView(children: ...)` built from data (`for`/`.map` over a list that can
   grow) → `ListView.builder` / `SliverList`. `shrinkWrap: true` (33) inside another
   scroll view with a growing list → slivers (`CustomScrollView`). Short fixed lists
   (< ~15 items, e.g. settings rows) stay as they are.
5. **`Opacity` (117).** An `Opacity` whose value animates → `FadeTransition` /
   `AnimatedOpacity`. `Opacity(opacity: 0 or 1)` toggles → `Visibility`/conditional.
   Opacity on a single coloured box/text/icon → put the alpha in the colour. Leave the
   rest.
6. **Heavy work on the UI isolate.** `jsonDecode` (91) of large payloads (sync batches,
   imports, AI responses, DICOM metadata) → `compute(...)` when the input can be large.
   Small configs stay.
7. **`MediaQuery.of(context)` (29)** → `MediaQuery.sizeOf` / `paddingOf` / `viewInsetsOf`,
   so widgets don't rebuild on unrelated changes.

Metrics: counts of each pattern before → after.

**GATE 2: stop here. Report phase 1+2 results, the list of skipped items with reasons,
and commit hashes. Do not start Phase 3.**

---

## Phase 3 (after review): split the giant files
Code files over 2,000 lines, split by responsibility into files in the same folder (no
logic changes, move code only, keep public names): `voice/voice_controller.dart` (3.4k),
`radiology/viewer/viewer_screen.dart` (3.3k), `advisor/domain/advisor_engine.dart` (3.3k),
`homeopathy/presentation/homeopathy_case_taking_sheet.dart` (2.9k),
`scan/presentation/scan_review_page.dart` (2.5k),
`dental/presentation/desktop/tooth_detail_view.dart` (2.4k),
`mobile/mobile_schedule.dart` (2.3k), `core/services/firestore_sync_service.dart` (2.2k),
`core/services/local_database_service.dart` (2.2k). Aim for < 1,000 lines each.
**GATE 3: stop and report.**
