# Antigravity tasks: make the iPhone version feel native (with glass bars)

Claude (the lead) reviews your work at the GATE. Decision already made with the
user: **iPhone behaviour + glass-style chrome; content keeps CruDoc's Calm
Clinical look; Android, Windows, web and macOS stay exactly as they are.**

## ▶ DO NOW

Do I1..I7 in order. Stop at the GATE at the end.

## Rules

- Project: `C:\Soham\Kamachya_Goshti\Svayatta_CruDoc\CruDoc`. Windows only: no
  iOS build. Prove things with `flutter analyze` and the render step in I8.
- Read `.claude/rules/crudoc-ui.md` first and follow it (tokens from
  `context.cru`, `CruSpace`, `CruRadius`, `CruType`; never hard-code colours,
  radii, sizes). Read `design/motion-transitions.md` before touching any route.
- Change only the files a task names, plus the call sites it tells you to
  convert. No reformatting of other code. `dart format` only files you changed.
- Never commit, push, deploy. Never touch `../crudoc_shared` (the theme package).
- Never run the whole `flutter test` suite.
- Every iPhone-only branch uses ONE getter (I1), so a test can switch it on.
- Controls never move between views (shared controls stay put; only content
  changes). Don't move any button, bar or header; only change how it looks or
  behaves on iPhone.
- If code doesn't match a task, skip that part, note it, carry on.

## Facts (found by Claude)

| Thing | Where |
|---|---|
| Theme | `lib/main.dart` ~557 `theme: CruTheme.day()`, `darkTheme: CruTheme.evening()` (from `crudoc_shared`; wrap here, don't edit the package) |
| Routes | `lib/core/router/app_router.dart`: 4 `GoRoute`s with `builder:`; screens are pushed with Navigator routes inside |
| Phone bottom bar | `lib/features/mobile/mobile_nav_bar.dart` `MobileNavBar` (:28), `MobileNavPill` (:69) |
| Blur behind the bar | `lib/features/mobile/mobile_kit.dart` `MobileNavBlur` (:105), uses `Inspire.backdropBlur`, off when `LowEndMode.enabled.value` |
| Phone header | `lib/features/mobile/mobile_kit.dart` `MobileHeader` (:414); home's own `_HomeHeader` in `mobile_home.dart` (:832) |
| Low-end mode | `lib/core/services/low_end_mode.dart`: `LowEndMode.enabled` (`ValueNotifier<bool>`) |
| Dialog helper | `lib/core/ui/pop_from_below.dart` `showDialog` (slides up) |
| Date helper | `pickDentalDate` in `lib/features/dental/presentation/desktop/dental_ui.dart:157` (~20 callers) |
| Raw `showDatePicker` | desktop_schedule_visit_dialog.dart:241; reschedule_visit_dialog.dart:87; schedule_visit_sheet.dart:188; desktop_add_edit_medicine_dialog.dart:243; desktop_add_edit_patient_dialog.dart:516; patient_form.dart:488; certificate_dialog.dart:175,201; medical_report_generation_sheet.dart:367; accounts_dialogs.dart:223; desktop_add_transaction_dialog.dart:194; desktop_create_invoice_dialog.dart:442,459; scan_record_page.dart:158; sessions_screen.dart:120; todo_dialog.dart:97 |
| Raw `showTimePicker` | advisor/away_sheet.dart:115; advisor/hours_editor.dart:120; desktop_schedule_visit_dialog.dart:257; reschedule_visit_dialog.dart:102; schedule_visit_sheet.dart:200; sterilization_screen.dart:620; todo_dialog.dart:113 |

---

## I1. One switch for "iPhone style"

Create `lib/core/ui/ios_style.dart`:

```dart
import 'package:flutter/foundation.dart';
import 'package:doctor_management_app/core/services/low_end_mode.dart';

/// iPhone and iPad get Apple-style pickers, alerts, sheets and swipe-back.
/// Uses defaultTargetPlatform (not dart:io) so tests can switch it on with
/// debugDefaultTargetPlatformOverride.
bool get iosStyle => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

/// Glass (blurred, see-through) bars: iPhone style and not in Low-end mode.
bool get iosGlass => iosStyle && !LowEndMode.enabled.value;
```

(Check the import path of `low_end_mode.dart` matches the package name used
elsewhere in `lib/`.)

## I2. Swipe back on iPhone

1. In `lib/main.dart`, wrap the two themes ONLY on iPhone style:
   `theme: _withIos(CruTheme.day())`, `darkTheme: _withIos(CruTheme.evening())`,
   where `_withIos(t) => iosStyle ? t.copyWith(pageTransitionsTheme: const
   PageTransitionsTheme(builders: {TargetPlatform.iOS:
   CupertinoPageTransitionsBuilder()})) : t;`
2. Search `lib/` for `PageRouteBuilder(` and `extends PageRoute` /
   `extends ModalRoute` / `extends PopupRoute`. For each route used on the
   PHONE to open a full screen:
   - a plain slide/fade route: on `iosStyle` return a `CupertinoPageRoute`
     with the same builder instead (keep the old route elsewhere);
   - a "same box"/morph route (`MorphBox`, anything citing
     `design/motion-transitions.md`): leave it alone, but list it in the report
     (the user decides about swipe-back on those).
   STOP this sub-step if there are more than ~12 route sites; list them instead.

## I3. iOS date and time wheels

1. Create `lib/core/ui/adaptive_pickers.dart` with

```dart
Future<DateTime?> pickDate(BuildContext context, {required DateTime initialDate,
    required DateTime firstDate, required DateTime lastDate, String? helpText});
Future<TimeOfDay?> pickTime(BuildContext context, {required TimeOfDay initialTime,
    String? helpText});
```

   - Not `iosStyle`: call `showDatePicker` / `showTimePicker` with exactly the
     same arguments (and pass through `helpText`), so Android/Windows behave as
     today. If a call site passes extra arguments (`builder`, `initialEntryMode`,
     `selectableDayPredicate`, ...), add matching optional parameters and pass
     them through on the non-iOS path.
   - `iosStyle`: `showCupertinoModalPopup` with a bottom panel (`CruGlass`
     from I5 as its background, top corners `CruRadius.card`) holding a top
     row ("Cancel" quiet text button left, `helpText` centred as
     `CruType.caption`, "Done" accent text button right) and a
     `CupertinoDatePicker` (mode `date` or `time`, `minimumDate`/`maximumDate`
     from first/last, 216 px tall, `use24hFormat` from
     `MediaQuery.alwaysUse24HourFormatOf(context)`). Cancel returns null,
     Done returns the wheel's value. Respect the bottom safe area.
2. Replace every raw call listed in Facts with `pickDate` / `pickTime` (same
   arguments). Make `pickDentalDate` call `pickDate`. Don't change any other
   logic at those sites.

## I4. iOS alerts and action menus

1. Create `lib/core/ui/adaptive_alerts.dart`:
   - `Future<bool> showCruConfirm(BuildContext context, {required String title,
     String? message, required String confirmLabel, String cancelLabel =
     'Cancel', bool destructive = false})`: on `iosStyle` a
     `CupertinoAlertDialog` (via `showCupertinoDialog`) with
     `CupertinoDialogAction`s (`isDestructiveAction: destructive`,
     `isDefaultAction` on the confirm when not destructive); elsewhere the
     app's existing look: the same `AlertDialog` styling the current simple
     confirms use (copy one of them), shown with the `pop_from_below.dart`
     `showDialog`.
   - `Future<void> showCruActions(BuildContext context, {String? title,
     required List<CruAction> actions})` with
     `class CruAction {label, IconData? icon, bool destructive, VoidCallback onTap}`:
     on `iosStyle` a `CupertinoActionSheet` (with a Cancel button) via
     `showCupertinoModalPopup`; elsewhere a bottom sheet copying the look of the
     existing simple action-list sheets (find one in `lib/features/mobile/`).
2. Convert ONLY the simple cases:
   - `AlertDialog(` that is just title + text + up to two buttons where one
     cancels: to `showCruConfirm`. (~37 raw `AlertDialog(`s exist; convert the
     simple ones, leave any with fields, lists or custom content.)
   - `showModalBottomSheet` whose content is only a list of tappable actions
     (no form, no custom content): to `showCruActions`. Only in
     `lib/features/mobile/` and `lib/features/files/`.
   Keep every label, the order of actions, and what each action does.

## I5. Glass bars (iPhone, not Low-end)

1. Create `lib/core/ui/cru_glass.dart`: `CruGlass({required Widget child,
   BorderRadius? radius, bool topHairline = false, bool bottomHairline = false})`.
   - `iosGlass` true: `ClipRRect` + `BackdropFilter(ImageFilter.blur(sigmaX:
     20, sigmaY: 20))` + a fill of `context.cru.surface` at about 72% opacity
     (use `.withValues(alpha:)`), and a 0.5 px hairline in `context.cru.cardBorder`
     on the requested edges. Rebuild when `LowEndMode.enabled` changes
     (`ValueListenableBuilder`).
   - otherwise: return `child` on its current solid background, i.e. exactly
     what the widget it wraps showed before (pass that background in, or
     wrap only on the glass path; the non-iPhone look must be pixel-identical).
2. Use it on iPhone for:
   - `MobileNavPill` background (the bar itself, not its position or size).
     Keep `MobileNavBlur` as is.
   - `MobileHeader` (and `_HomeHeader` if it has its own background): glass
     background so content scrolls visibly under it. Don't change heights or
     positions. If the header has no background today (content not scrolling
     under it), skip and report.
   - The I3 picker panel and the non-iOS-irrelevant `showCruActions` sheet
     background on iOS (CupertinoActionSheet already blurs; only the picker).
3. Do not apply glass to cards, lists, buttons or content.

## I6. Touch targets and haptics (phone only)

1. In `mobile_nav_bar.dart` and `MobileHeader`: every tappable icon must have a
   hit area of at least 44×44 logical px. Enlarge the HIT AREA only (e.g. a
   `SizedBox`/padding around the gesture detector or `minimumSize`), never the
   visible icon or layout. Report each one you changed.
2. On `iosStyle`, call `HapticFeedback.selectionClick()` when the bottom tab
   changes (if no haptic is there already) and when a picker wheel in I3 stops
   on a new value is NOT needed (Cupertino does it).

## I7. Report what you couldn't convert

List: route sites left alone (I2), `AlertDialog`s and sheets not converted
(I4) with one-word reasons, headers skipped (I5).

## I8. Render check (no iPhone needed)

Copy the approach of `test/tool/island_render_test.dart` (a throwaway test that
pumps a widget with provider overrides and saves PNGs with `toImage`). Create
`test/tool/ios_style_render_test.dart` that, with
`debugDefaultTargetPlatformOverride = TargetPlatform.iOS` (reset it in
`tearDown`), renders to `build/ios_renders/`:
- the I3 date picker panel and time picker panel, light theme
- `showCruConfirm` (destructive) and `showCruActions` with 3 actions
- `MobileNavPill` over a busy coloured background (to show the glass), and the
  same with `LowEndMode.enabled.value = true` (solid)
- the same picker panel with the platform NOT overridden (must be the Material
  picker, unchanged)
Run only this test file. Tag it so the normal suite skips it if the island
render test is tagged that way.

`flutter analyze lib test/tool/ios_style_render_test.dart` once at the end; fix
what it reports in files you changed.

**GATE: STOP HERE. Report every file changed or created, the analyze output,
the PNG paths from I8, the I7 lists, and anything you skipped and why.**

## Done

(nothing yet)
