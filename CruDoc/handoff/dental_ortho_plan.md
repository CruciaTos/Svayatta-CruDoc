# Braces plan: final position, months, bite and mouth opening

Plan only, written 25 December 2026. Nothing here is built yet.

**To start:** open a new session in `C:\Soham\Kamachya_Goshti\Svayatta_CruDoc` and paste:

> Read CruDoc/handoff/dental_ortho_plan.md fully. Use /delegate. Build Phase 1 only, show me pictures, then wait.

---

## 1. What the dentist will be able to do

1. Set where each tooth should end up, and mark teeth to be removed to make space.
2. Set the expected number of months, and show the patient how the teeth should look at any month.
3. Record the bite and show it being corrected: overbite, front teeth sticking out, underbite, open bite, crossbite, midline off to one side.
4. Widen a narrow jaw, close or open gaps between teeth, and record how far the mouth opens.

The dentist decides everything. The app shows the plan; it never suggests a treatment, surgery or a number of months. Every screen the patient sees says "Planned result. The real result can differ."

## 2. What exists today (checked in the code)

| Already there | Missing |
|---|---|
| Each tooth has a position (shift, turn, size) that braces move | The end is always our model's ideal place, not the dentist's |
| Steps, wire, trays and gum follow moving teeth | Months: only "visits" exist |
| Jaw opens from 0 to 26 degrees, about 33 mm between the front teeth (worked out, not measured) | The value is not saved and is not in mm |
| One jaw width and depth shared by upper and lower (`archWidth`, `archDepth`) | Separate widths for upper and lower |
| `arch_lower` is a free node: nothing offsets it | The relation between the jaws is not stored anywhere |
| `RecKind.orthoCase` is declared and unused | A saved, synced braces plan |

**Two traps**
- **Scans can lose the bite.** `placeJaws` in `dental3d/src/fit/solve.js` lines up each jaw on its own when the shared fit is more than 3 mm worse. A real underbite could be erased without a word. Read from the code, not tested. Fix this in Phase 2, before showing any bite from a scan. Photos never give the bite.
- **The 3D view's own changes stay on one device.** They live in SharedPreferences (`dental3d.saved.<patientId>`). The new plan must not go there.

## 3. What we save

One `DentalRecord` of kind `orthoCase` per saved version. It uses the existing `dental_records` table, encryption, sync and rules, so no new table, index or rule should be needed (confirm). Old app versions keep unknown kinds and skip them.

```json
{
  "v": 1,
  "planItemId": "the braces or aligner item",
  "months": 18,
  "start":  { "teeth": {}, "bite": {}, "width": {} },
  "target": { "teeth": { "11": { "shift": {}, "rotate": {} } }, "remove": [14, 24], "bite": {}, "width": { "upper": 1.06, "lower": 1.0 } },
  "tools":  ["elastics2", "expander"],
  "opening": { "mm": 38, "painFreeMm": 34, "side": "left" },
  "note": ""
}
```

- `bite`, all in mm: `overjet` (front teeth ahead, below 0 = underbite), `overbite` (overlap, below 0 = open bite), `midline`, `crossbite` (list of teeth).
- Every save is a new record, so older plans stay. The 3D view takes the newest.
- An empty value means "not recorded" and is never shown as 0.
- Pass it to the viewer as `ortho` in the snapshot. It wins over anything saved on the device.
- Copy the way perio exams are read in `dental3d_screen.dart`.

## 4. Phases

### Phase 1: final position and months
- **Viewer:** `effective.js` moves teeth towards the target instead of zero. Without a target it behaves as now.
- **Editor:** "Set final position" on a braces or aligner item. Starts from our ideal place. Tap a tooth, then move, turn or tip it with the sliders of `matchPanel.js`, widened to the needed range. Buttons: Undo, Reset tooth, Show start.
- **Teeth to remove:** mark them; they leave before the teeth start to move, and the gap closes as far as the dentist set.
- **Months:** a stepper, 1 to 48. The explainer gets a month slider. Teeth do not all finish together: straightening first, then gaps, then the bite, then small corrections.
- **Warnings only:** two teeth overlap, or a tooth moves further than a limit. The dentist can continue. The limits are an open question below.
- **Done:** set on one device, reopened on another, plays from today to month 18, old app versions unaffected.

### Phase 2: the bite
- Store the start bite. Enter it by hand in mm, or measure it from a scan with both jaws in their bite.
- Fix the `placeJaws` trap: keep the measured bite and ask the dentist when the two jaws do not fit together.
- Offset the lower jaw inside its hinge, so it still opens correctly.
- Explainers, each step by step with an example when nothing is recorded:

| Problem | What the patient sees |
|---|---|
| Deep overbite | Upper teeth cover the lower; the bite opens |
| Front teeth sticking out | Front teeth move back; elastics from upper front to lower back |
| Underbite | Lower teeth ahead; elastics the other way |
| Open bite | Front teeth do not meet; they come together |
| Crossbite | Some upper teeth bite inside; they move outside |
| Midline off | The centre lines meet |

- **Jaw surgery:** only if the dentist picks it. A simple picture of the jaw moving, no cutting shown.

### Phase 3: jaw width, gaps and mouth opening
- **Narrow jaw:** separate upper and lower width. Places to change together: `shape.js`, `gums.js`, `solve.js`, `actions.js`, `bridge.js`. If one is missed, gum and teeth drift apart. Show the expander on the palate, turned a little at a time, then the gap between the front teeth closing.
- **Gaps between teeth:** measured from the start position, closed or kept open for an implant. Uses Phase 1.
- **Mouth opening:** record mm, pain-free mm and the side it turns to. The 3D mouth opens exactly that far. A small chart shows it over time. It also belongs with the jaw joint (TMD) form in `clinical_forms.dart`.

### Phase 4: share with the patient
- A one-page PDF: today, half way, planned result, months, price. No dental plan sharing was found in the app; reuse the perio PDF.
- Later: a private link like the physio one.

## 5. Checks for every phase
- Pictures of every step on phone, sideways phone and desktop, looked at by the main session.
- Gum, bone, wire, brackets and trays stay on the teeth at every month, also with a wide jaw.
- Teeth never pass through each other between start and end without a warning.
- Old saved plans and old app versions open without a crash.
- The 2D tooth chart looks exactly the same.

## 6. Needed from you before starting
1. **An orthodontist** to check the limits for tooth movement, the order of movement over the months, and the wording.
2. **One real scan with both jaws in their bite** (STL or PLY), with the patient's permission and no name in it. Matching has never been tried on a real scan.
3. **Two choices:** may a patient see the months slider without the dentist present, and should Phase 4 be a PDF, a link or both?

## 7. Size
Phase 1 is the largest and gives most of the value. Phase 2 depends on Phase 1. Phase 3's mouth opening depends on nothing and can be done first if you want something quick.
