# Tongue and the other mouth parts in the dental 3D view

Asked 2026-12-25: "add tongue now and other parts of mouth which a dentist needs to tackle or which comes under his speciality". Same look and feel as the rest of the dental studio. Nothing committed yet; commit or push only when the user asks.

## Done (web, `dental3d/`)
- `src/data/mouth.js`: 14 parts (tongue top/right/left/under, floor, lips, cheeks, hard palate, soft palate, tonsils, two jaw joints), what can be wrong in each (`MOUTH_ISSUES`), and how to look at it (`view`: camera + tongue `pose`).
- `src/engine/mouthShape.js`: the shapes, worked out in code and joined to our gums and hinge. `mouthMaterial.js`: wet tissue + findings drawn as spots (`KIND`). `mouth.js`: puts it together from `store.mouth = { on, part, findings: { partId: [issueId] } }`, and `preview.mouth = { part, pose, tie, cut, findings, spots, lumps }` while a treatment plays.
- `blender/export_joint.py` -> `public/models/joint.glb` (134 KB, fetched only for a joint). From Z-Anatomy, CC BY-SA 4.0: needs `LICENSE-joint.txt` beside it and a credit line in the view menu.
- `cameraRig.look(view)`, `picking` resolves the part under a tap (`mouth_<id>` in `registry.parts`, kind `mouth`).
- Pictures: scratchpad `ms.mjs` (`node ms.mjs 440x440 tongueTop=ulcer+coated ...`).

## How it was meant, all built 2026-12-25 (see Speed and State below)
1. **Switch "Teeth | Mouth"** in the Chart tab (top of the stage on a phone, in the bar on a PC). Mouth: camera overview, tap a part -> card with its findings as chips (more than one can be on), "Remove", what can be done. Session card lists mouth findings with the teeth. Rows for all 14 parts so nothing depends on hitting it. Turning to Plan / Treatments of a tooth hides the mouth.
2. **Treatments** (`scope: 'mouth'`, field `site: partId` instead of teeth): tongueClean, tongueTie (release), lipTie, biopsy, lesionRemoval, ulcerCare, stoneRemoval, nightGuard. Group "Mouth and jaw" in the library, pictures by `tools/art.mjs`. Steps drive `preview.mouth`.
3. **Messages**: `CHART_MOUTH { part, issues: [] }` (the whole list for that part), `PLAN_ADD` / `PLAN_REMOVE` with `site`. Snapshot gets `mouth: { partId: [issueId] }` and treatments with `site`.
4. **Dart**: `RecKind.mouthExam = 'mouthExam'`, one record per visit updated in place: `{visitId, findings: {partId: [issueId]}}`; the snapshot shows the newest record at or before the loaded visit. Plan item name says the place: "Biopsy (left cheek)", so it reads back. Show the findings as one line in the visit's records list as well.
5. Tests: `tests/mouth.mjs` (every part shows, every issue draws, taps resolve, messages, treatments run and leave nothing behind), Dart round trip. Then `npm run build`, look at pictures, memory.

Wording for a lump or patch: never name cancer; "needs a check if it does not heal in two weeks".
Left out on purpose: jaw nerve and sinus. Their true course differs per patient, so a drawn one near the roots could mislead; the CBCT viewer shows the real ones.

## Speed
- Rough and grainy detail is read from one small noise picture (`noiseMap` in `mouthMaterial.js`). Worked out per pixel, the shader took a PC 18 s to compile. Do not put loops of noise back in the shader.
- Lips and soft palate are worked out at 5 openings and mixed in between (`Sheet.opening`). `mouth.warm()` prepares both and the shaders in the background on a PC. Measured on a PC: first look 0.2 s, jaw 3 ms a frame, tongue 6 ms.

## State
- Test: `node tests/mouth.mjs 1` and `... 2` side by side (`ANGLE=d3d11`), 15 + 31 checks.
- `mouthLook()` in `studio.js` puts X-ray, clear gums and hidden jaws aside while the mouth is open and brings them back; every way in and out must go through it.
- The gum rebuild check in `verify.mjs` (15 ms) misses by about 1 ms on this PC; the version before this work measures the same.
- An earlier visit's mouth exam changed later does not carry into a later visit that already has its own (the tooth chart does).
- Not tried on a phone. The wording needs a dentist's review.
