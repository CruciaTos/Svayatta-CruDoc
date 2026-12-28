# Dental 3D screen like the physio 3D body

Asked 2026-12-25: "Change this to how physio shows... treatment, chart etc everything... copy everything for dental doctor... similar ui and style and animation and transitions".

State: design settled, **nothing built yet**: no code changed in `dental3d/` or `lib/`.

Reference: `assets/body_viewer/studio.html/.css/.js`, `play.js`, `treat.js`; `lib/features/therapy/presentation/body_studio_screen.dart`.

## What maps to what

| Physio | Dental |
|---|---|
| Chart tab: card "Today, 25 Dec" with Findings, Exercises, Treatments | Card with Findings and Treatments (name, tooth, price), Add |
| Tapped muscle: Issue / Treatment chips, pain, Remove finding | Tapped tooth: What is wrong (Decay, Broken, Missing, Not erupted, Impacted, Bone loss, Infection at root tip) / Treatment chips, surfaces for decay in plain words, Remove finding, Full tooth record, tooth position and shape (existing matchPanel) |
| Exercises tab | **Plan** tab: plays today to final result, visit by visit (existing `timeline.animateToVisit`), hold for before |
| Treatments tab: library, small player, pulled-up player, steps | Same: 16 treatments plus "How gum disease grows", kinds of braces/aligners/materials, tie colours |
| Show patient | Same |
| View menu | Natural / X-ray / Status, gums solid/glass/off, bone, upper, lower, open mouth, spread apart, five views, quality, Fit to patient (Example patients only without `app=1`) |

Left out: sending a dental link to the patient (needs a server), supplies and treatment safety (no dental data).

## Page (`dental3d/src`)

- One UI. `compact=1` becomes `body[data-mini]`: only the looks and the view menu. Delete `toolbar.js`, `inspector.js`, `treatmentPanel.js` and their CSS; keep matchPanel, fitPanel, markers. Copy the studio CSS with its ids; alias the old variables (`--text: var(--ink)` and so on).
- `stage.js`/`camera.js`: replace `covered/free/side` with pads `{l,t,r,b}` (current and goal). They glide 340 ms; flights and fits use the goal, so the teeth stay in the middle of the free space.
- `player.js`: logic only, the studio draws it. Needs its own clock: `startTicker` in `animations.js` uses `performance.now()`. The clock gives pause, speed and seek (backwards = run the step again, then advance; a chained ticker starts at the end of the one before). Step time = animation time + reading time. Plays on by itself, stops at the end.
- Showing a treatment that is not planned: put a temporary treatment (`id:'demo', demo:true`, a visit that never comes) in the store, remove it on close. Leave it out of `getPersist` and lists, and keep it when a new snapshot arrives. On a tooth without the problem use a labelled "Example" problem in `effective.js` (decay, abscess, chip, missing).
- `actions.applyStateSnapshot` with `saved` and `app=1`: drop saved `conditions` and `status`, or a removed finding stays.
- Colour per group (`--hue`): repair, root and crown, replace, gums, straighten, look.
- Pictures `art/<id>.webp`: a script like `tool/body_art.mjs`.
- On phones the teeth keep at least 3/4 of the screen; every overlay can be hidden.

## Messages

Page to app (handler `dental3d`): `BACK`, `SESSIONS`, `OPEN_TOOTH {fdi}`, `CHART_TOOTH {fdi, condition, surfaces}`, `PLAN_ADD {id, type, teeth, arches, material}`, `PLAN_REMOVE {id, fdi}`. Existing ones stay. The page changes at once; the next snapshot is the truth.

App to page: `App3DBridge.setFrame({own, top, bottom, edit, title, choose, lite})`; `setTheme` also gets `accent, accentText, tint, sel, stop`; the snapshot also gets `teeth[fdi].chart`, `treatments[].name`, `.price`.

## Dart side

- `dental3d_screen.dart`: phone = whole screen, no title row; PC = 52 px bar as in physio; visit picker; the loaded visit decides the snapshot.
- `dental3d_records.dart` (new): saves findings like `ToothDetailView._save` (one row per tooth per opening) and plan items like `_PlanItemDialogState._save`; catalogue price only when exactly one item matches, never an invented one; Undo on remove.
- Names for veneer, sealant, bonding, whitening must read back as the same type in the snapshot.
- `ToothChartCard`: the card grows into the full screen and back (500 ms, `Cubic(.32,.72,0,1)`, a ModalRoute).
- Do not ship this without the page: on phones the back button is drawn by the page.

## Then

Pictures side by side with physio at phone, tablet and PC sizes; update tests that use old classes (`verify`, `responsive`, `player`, `ortho`, `gums`); `npm run build` in `dental3d`; analyze; phone test. Commit and push only when asked.
