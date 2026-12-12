# Clinic advisor: rule-based suggestions for running the clinic

Status: BUILT 2026-12-12 (lib/features/advisor/), all rules. Not committed, not run on a device.
Date: 2026-12-12.

## ▶ DO NOW
Nothing. Built by Claude and Sonnet agents; only a device test is left.

## What it is
Plain Dart rules over data already on the device. No AI, no server, works offline,
same input gives the same answer. Every suggestion says **what**, **why (with
numbers)** and has **one button**. It never moves a visit or messages a patient
without a tap.

## Where it shows (user's choice, 2026-12-12)
- A new "Suggestions" box right below the Up next card (PC dashboard and phone Home).
- The dynamic island.
- Notifications.
- Dismiss hides that suggestion until its facts change (stable id per suggestion).

## Phase 1: working hours (needed first)
Working hours and slot length are not stored today (see the GAP notes in
`appointments_models.dart`). `ai_tools/tools/appointment_tools.dart` hardcodes them.
- Per doctor: hours for each weekday, with breaks; default visit length.
- Pre-fill from the last 8 weeks of bookings; the doctor only confirms.
- One source for the day grid, free-slot search, AI tool and advisor.

## Phase 2: engine and reschedule planner (Claude writes this)
`lib/features/advisor/domain/`: `AdvisorSnapshot` (visits, queue, hours, now) goes into
rules, each returning `Suggestion`s, ranked by urgency x impact.

**Learned from history, simple medians**
- Real consult length per doctor and treatment type, from queue
  `consultationStartedAt` to `completedAt`. Under 10 samples, use the booked length.
- Missed-visit rate per patient.

**Congestion = predicted waiting, not overlap count**
Walk each doctor's day in order:
`start = max(booked, previous end)`, `end = start + predicted length`,
`wait = start - booked`. Congested when any wait is over 20 minutes.

**Planner**
- Movable: status scheduled, not arrived, clinic visit, not started.
- Targets: free slots inside working hours, same day first, then the next 7 days.
- Cost of a move: minutes shifted, plus a penalty for changing day, plus a penalty
  for a patient already moved once. Latest booked moves first on a tie.
- Greedy: take the move with the most waiting removed per unit cost. Stop when the
  worst wait is 20 minutes or less, or after 3 moves.
- Grouped visits (`groupId`) move together. Never change the attending doctor.
- Output one plan: "Move 2 patients. Longest wait drops from 50 to 10 min."
- Apply: `VisitRepository.rescheduleVisit` per move, then offer
  `WhatsAppTemplateService.buildRescheduleMessage` per patient.

Unit tests for the planner are part of this phase.

## Phase 3: show it
Cards, a sheet listing the moves (each can be unticked), undo.

## Phase 4: more rules, in this order (all in scope, user confirmed 2026-12-12)
| Rule | Suggestion | Reuse |
|---|---|---|
| Running late now | Tell the patients still to come | queue timestamps |
| Visit cancelled or missed | Offer the slot to someone waiting or booked later | planner |
| Patient missed 2+ times | Confirm before the visit | reminders |
| One day overloaded, next light | Offer later dates for new bookings, or move | planner |
| Treatment always overruns | Change its default length | learned lengths |
| Follow-up date passed, nothing booked | Book it | `ConsultationNote.followUpDate` |
| Package stalled | Call the patient | `therapy/domain/package_drop_off.dart` |
| Recall due | Send recall | `dental/records/recalls.dart` |

Stock stays as it is: low and expiring items already show in Needs attention.

## More rules (all ten in scope, user chose 2026-12-12)
| # | Rule | Suggestion | Data |
|---|---|---|---|
| 1 | Lab work not back before the fitting visit | Chase the lab or move the visit | `LabCase` due date, stage (dental) |
| 2 | Treatment plan accepted, nothing booked | Book the first sitting | `TreatmentPlanItemStatus.accepted` |
| 3 | Patient with old dues is visiting today | Collect today | pending payments |
| 4 | Visit done, nothing billed | Add the charge | `revenue_unbilled.dart` |
| 5 | Quiet day ahead | Invite recall and follow-up patients into it | recalls, planner |
| 6 | Walk-ins arrive at the same hours | Keep those slots free | queue check-ins |
| 7 | First patient always waits | Start bookings later | queue start times |
| 8 | Home visits zigzag | Better visit order, less travel | visit latitude, longitude |
| 9 | Consent or medical history missing for today | Fill before the sitting | consent records, patient |
| 10 | Booked patient has no phone number | Take it at check-in | patient |

## Limits
- Web loads only about 60 days of past visits, so learned values use less history there.
- Waits are estimates. Without queue use, booked lengths are used and the card says so.

## Known limits as built
- Web: follow-ups, recalls, packages, lab cases, treatment plans, consents, dues and unbilled are empty.
- Phone booking sheet has no treatment field, so saved visit lengths prefill on PC only.
- Dues count pending payments, not unpaid invoice balances.
- "Medical history missing" means no oral medicine history record (dental only).
- The Android standing notice does not show suggestions.

## Added 2026-12-12 (user's choices)
- Booking warns when it would keep patients waiting, falls outside hours or on leave.
- Away: leaving early, coming late, on leave. New times proposed; leave is stored in `doc_settings/hours` (`away`).
- Urgent walk-in: never takes over a consultation; next in line. Others shift by 15 min; booked
  patients not yet here are moved automatically (with undo), those waiting are only told.
  No message goes without a tap.

## Next
Roles, confidence, notifications and more rules: see `antigravity_advisor_roles_notifications.md`.
