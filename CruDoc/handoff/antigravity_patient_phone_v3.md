# CruDoc: patient profile and chart screens on the phone (v3)

Working directory: the Flutter app `CruDoc/`. Do every task, in order.

## Rules
- PHONE layout only. PC and tablet screens must look and behave as before. Where a widget is shared, branch on the existing phone/desktop switch.
- No git commit, push, checkout, stash or reset. Do not touch `pubspec.lock` or `handoff/` (except nothing: report in your final answer).
- No new packages, no new tests or goldens, no network. Do not read `local/`, `.env` or secret files. Do not delete files.
- Reuse existing widgets, tokens and animations (light blue backdrop, white cards). No explanatory subtext in the UI. Every element must earn its place.
- Dentist and physio logins share the profile screen; use the existing specialty check, do not invent one.

## Where the code is
- Profile: `lib/features/patients/presentation/patient_details_view.dart` ('Open chart' near line 1067) and `widgets/details/` (`poster_hero.dart`, `glance_row.dart`, `medical_history_card.dart`, `visits_card.dart` with `VisitRow`).
- Dental chart screen (tabs Chart / Plan / Records / Wrap-up): `lib/features/dental/presentation/desktop/charting_screen.dart` (`_VisitRow` ~1297, tabs ~1690), `charting_records.dart` (tiles, `ActionTile` ~1203), `charting_exam_dock.dart`.
- Physio: `lib/features/therapy/presentation/physio_screen.dart`, `physio_page.dart`.
Read these before editing.

## Tasks
1. Wrap-up tab, Visits card: rows must look EXACTLY like the Visits sub-screen rows (`VisitRow` in `visits_card.dart`): date tile (month over day), title, "Thu · 10:25 PM", status on the right, "· not recorded" in amber with the "Update" pill, thin dividers, "Upcoming" and month headings. Keep the card's "+". Reuse `VisitRow`; do not copy it.
2. Records tab: below the tiles add a Payments card, same card style and quality as the Visits card on Wrap-up (patient's invoices/payments, using the data and tap actions the profile's Payments screen already uses; short empty state).
3. Plan tab: below its content add a Files card in the same style (same data and open/add actions as the profile's Files screen).
4. Tool tiles on every chart-screen tab (LA dose, Root planing, Consents, Checklist, Sedation, Forms, Scan, Prescription, Bill, Certificate, Report, etc.): replace the small 4-column grid with ONE horizontally swipeable row of large tiles, sized like Google Photos "Pinned" tiles: tile 108 wide x 157 tall, corner radius 20, a circle of diameter 88 about 10 from the top holding the icon, label centred below the circle, gap 6, first tile aligned with the 16 page inset, the next tile peeking at the right edge. Same light colours as now. The row's swipe must not trigger the tab swipe.
5. Profile bottom bar: the body-figure button shows only for physio logins. Dentist logins get "+" and "Open chart" only.
6. Physio login: "Open chart" opens a physio chart screen whose first tab is the body chart, with swipeable tabs and the same bottom pill, header and behaviour as the dental chart screen (Chart / Plan / Records / Wrap-up). Fill the other tabs with the existing physio features, plus the same Visits, Payments and Files cards as tasks 1 to 3. Reuse the dental screen's shell widgets and the existing physio body chart; do not rebuild either.
7. Profile hero: replace the small centred circle and name with a large poster card: nearly full width, portrait (about 4:5, capped so the next section still peeks on screen), radius about 32, the patient photo filling it, a soft dark gradient at the bottom with the name large in white on it and age · sex · phone under it. If there is no photo, the photo area is BLANK (plain neutral fill, no initials, no icon) and the text uses dark ink with no dark gradient. Back and "..." stay where they are; the existing collapse-into-top-bar on scroll still works.
8. Remove the Visits, Payments and Files rows from the phone profile screen. They now live on the chart tabs. Before removing, check nothing else (voice navigation, deep links, "Update" flows) depends only on those rows; keep the sub-screens reachable for those.
9. Last / Next / Due: drop the box and the dividers. Make it clean and minimal but keep all the information (last visit date and type, next visit day, time and type, dues or "Paid up"), with no truncation such as "Clinic...". Three quiet aligned lines (small label left, value right) is a good form.
10. Medical history card: remove the "Edit" button and put "Updated Sun 29 Nov" in its place (top right). Tapping any piece of information on the profile (name, age, sex, phone, any history row) opens editing for that item directly, with that field focused. The "..." menu keeps full edit.
11. Dental history editor (phone): replace the long form with a notes page: one clean free-text area the doctor types into, with a row of template chips (Chief complaint, Past dental treatment, Habits, Oral hygiene, Previous problems, Family history) that insert that sub-heading at the cursor, plus "All" to insert the full outline. Autosave or one Done button. Existing saved data from the old form must not be lost: show it as text under matching sub-headings, and keep any structured values other features read.

## Verify
- `flutter analyze` on every file you changed: no new errors or warnings.
- Check no other caller of changed widgets broke.

## Report (short)
Per task: done / partly / skipped with the reason. List files changed, the analyze result, and anything you were unsure about.
