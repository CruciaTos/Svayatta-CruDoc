# Antigravity brief: advisor roles, confidence, notifications, more suggestions

Project: `C:\Soham\Kamachya_Goshti\Svayatta_CruDoc\CruDoc`. Read `handoff/antigravity_clinic_advisor.md` first.

## Rules of work
- **No AI anywhere.** Every suggestion is fixed rules over data the app already has.
- Never invent data or use a misleading stand-in. If the app does not record it, skip the rule and say why.
- Never move an appointment or message a patient without a tap (the urgent walk-in shift is the one exception, already built).
- UI follows `.claude/rules/crudoc-ui.md`.
- No git commit, push, merge or branch change. The working tree has uncommitted work: keep it.
- Never run two `flutter test` commands at once.
- Do all four parts in one run. At each GATE run `flutter analyze` and the advisor tests, fix what fails, note it, then continue. Do not wait for a reply.
- Never read or print secrets: `.env*`, `key.properties`, keystores, service-account or OAuth client JSON. Do not open `functions/`. No deploy, no `firebase` or `gcloud` commands.
- When finished, write `handoff/antigravity_advisor_report.md`: per part, what was built, what was skipped and why, files changed, analyze and test results, what was not verified. You cannot test on a phone; say so.

## What exists
`lib/features/advisor/`
- `domain/advisor_models.dart`: `AdvisorSnapshot` (in), `Advice`, `AdviceKind`, `AdviceUrgency {now, soon, later}`, `AdviceDo` (row button).
- `domain/advisor_engine.dart`: pure rules; `advise(snapshot)`. Uses `snapshot.now`, no I/O.
- `data/advisor_providers.dart`: fills the snapshot; every optional source is fail-safe; `dismissedAdviceProvider`, `adviceProvider`.
- `presentation/`: `suggestions_box.dart`, `advice_sheet.dart`, `advice_island_watcher.dart`.
- Tests in `test/features/advisor/`.

## Part 1: who sees what
Role ids in `core/clinic/role_templates.dart`: `admin`, `doctor`, `receptionist`, `assistant`, `accountant`.
The owner (main doctor) sees **everything**. Everyone else sees **only their own** kinds.

| Viewer | Sees |
|---|---|
| owner | all |
| doctor (not owner) | own day and own patients only: crowded day with nothing to move, finishing late, long treatment, walk-in rush, late start, home route, treatment stopped, pain not improving, referral silent |
| receptionist | moving patients, running late, long wait, freed slot, no-show risk, no phone, full day, quiet day, follow-up overdue, plan not booked, stalled package, new patient not back, request waiting, dues, unbilled, package used up, visits not closed, often-missed slot |
| assistant | lab not back, consent or history missing, sterilisation, stock |
| accountant | money kinds |
| admin | reminders off, not synced, storage full, staff tasks, subscription, credits |

- Put the mapping in one place in the domain (kind -> roles) with a test that every `AdviceKind` is mapped.
- Custom roles map by permission: schedule -> receptionist, clinical -> assistant, revenue -> accountant, settings -> admin. A member can match several.
- Keep the existing permission checks: a role never sees data its permissions hide.
- Owner gets a filter in "See all": All / Doctor / Receptionist / Assistant / Accountant / Admin.

**GATE 1**

## Part 2: confidence (0 to 1, on every Advice)
- Recorded fact (dues, unbilled, no phone, lab not back, reminders off, storage): 0.95.
- Forecast (crowding, running late, finishing late): 0.5, +0.2 hours confirmed, +0.2 visit length learned from 10+ timed visits, +0.1 queue used today.
- Pattern (missed slot, walk-in rush, late start, long treatment, repeat canceller): grows with sample count; the minimum sample gives 0.5.
- The same kind dismissed 3 times running: -0.1. Acting on it gives it back. Clamp 0.1 to 0.95. Keep the counts on this device.

Levels: **Sure** (>= 0.8), **Likely** (0.5 to 0.8), **Early guess** (< 0.5).
- Early guess: only under "See all".
- Likely: Suggestions box and notification list.
- Sure and urgency `now`: island and phone notification too.
Show the level as a small chip on the card. No percentages.

## Part 3: phone notifications, including when the app is closed
The user wants them to appear with the app closed. **Patient names are allowed** in the text.

Already in the app: `flutter_local_notifications`, `timezone`, `firebase_messaging`, `lib/core/services/push_notifications.dart`, `standing_notice.dart`. There is no background worker yet.

1. Android: add `workmanager`, a periodic task every 15 minutes. It starts Flutter in the background, builds the snapshot from on-device data (no new Firestore listeners), runs `advise()`, filters by the signed-in role and posts local notifications. Survives reboot. Does nothing when signed out.
2. Predictable items (tomorrow too full, clinic hours, follow-ups due): also schedule with `zonedSchedule` for a sensible morning time, so they arrive even if the background task is delayed.
3. Limits: only Sure + `now` (plus the scheduled morning ones); once per card per day; at most one per 30 minutes; none outside clinic hours except the morning one.
4. Tapping it opens the suggestion.
5. iOS: scheduled notifications only; background refresh is not dependable. Say this in the report.
6. Do not build server push (Cloud Functions) or deploy anything. If the background task cannot read the data reliably, stop and report.

Android battery savers can delay the task, and a force-stopped app gets nothing. Do not claim otherwise in any UI text.

**GATE 2**

## Part 4: more suggestions
| Kind | When | Role |
|---|---|---|
| consultation running long | current consultation > 2x the usual length and someone waiting | doctor |
| skipped token forgotten | a skipped token not recalled after 20 min | receptionist |
| no break | 4 h or more booked back to back | doctor |
| no travel time | home visit next to another booking with no gap | receptionist |
| one doctor overloaded | one full while another is free that day | receptionist |
| weekday runs late | same weekday runs 20+ min over in 4 of the last 6 weeks | doctor |
| repeat canceller | 3+ cancellations in 90 days with a new booking | receptionist |
| package expiring | expiry within 14 days with sessions left | receptionist |
| not seen in 6 months | had 3+ visits, none for 6 months, nothing booked | receptionist |
| notes unfinished | visit completed 2+ days ago with no note | doctor |
| report not opened | received report unread for 2 days | doctor |
| old dues | pending payments older than 30 days | accountant |
| day not closed | yesterday's cash not closed | accountant |
| invoices unpaid | unpaid 30+ days | accountant |
| collection low | last 7 days well below the 8-week usual | accountant |
| expense high | a category well above its usual | accountant |
| sterilisation not logged | visits today, no cycle logged | assistant |
| stock running out | will run out in 7 days at current use | assistant |
| staff tasks overdue | assigned tasks past due | admin |
| subscription expiring | within 7 days | admin |
| credits low | scan credits below the existing low-credit mark | admin |
| documents incomplete | registration number or letterhead missing | admin |

Follow the existing style: one card per kind, at most 8 rows, id built from the facts, short plain English with numbers. One focused test per rule. Do not repeat a patient who is already on another follow-through card.

**GATE 3**
