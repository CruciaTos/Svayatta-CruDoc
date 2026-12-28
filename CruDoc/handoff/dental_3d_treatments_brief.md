# Dental 3D: teeth, findings and every treatment, shown to the patient

Brief for a new session. Written 23 December 2026, after the physio 3D body was finished and merged (`9d4b3523`).

**To start:** open a new session in `C:\Soham\Kamachya_Goshti\Svayatta_CruDoc` and paste:

> Read CruDoc/handoff/dental_3d_treatments_brief.md fully. Use /delegate. Start with Phase 0 and Phase 1: tell me your plan and show me the two visuals. Don't build further until I choose.

---

## 1. What we want

The physio side now has a 3D body where the physio taps a part to record what is wrong, plays exercises, and shows the patient what a treatment does inside the body. Dentists should get the same with teeth:

1. A clean, realistic, anatomically correct 3D mouth that anyone can turn, zoom and tap.
2. Tap a tooth, a tooth surface, the gum or the bone to see and record the problem there.
3. A demo for **every** dental treatment: the real instrument, where it touches, what the patient sees, and what happens inside the tooth, gum and bone.
4. Words for the patient and words for the dentist, with one switch between them.
5. Home care the dentist can show: brushing, flossing, aligner wear, jaw exercises. This is the dental match for physio exercises.
6. Light and smooth on an ordinary phone, and it looks like the rest of CruDoc.

### How each physio idea carries over

| Physio body | Dental version |
|---|---|
| Muscles, bones, ligaments, nerves | Enamel, dentine, pulp, root canals, cementum, ligament around the root, gum, bone, nerves, sinus |
| Layers: skin, muscle, bone | Layers: gums, bone, teeth, inside of the tooth |
| Nerves on/off | Nerves on/off: lower jaw nerve and its canal, mental nerve, upper jaw branches |
| Issue on a part (strain, restricted) | Finding on a tooth or surface (decay, crack, pocket, infection at the root tip) |
| Pain, and better or worse over time | Before and after, and visit by visit (partly built) |
| 183 exercises with a speed bar | Home care demos with a speed bar |
| 29 treatment demos in four stages | 55 treatment demos, section 5 |
| "What is happening inside" close-up | A cut through the tooth, gum and bone |
| Hands only for massage | Hands only where a hand really does the work, section 6 |

---

## 2. Rules learned with the user on the physio body

These came out of real corrections. Follow them from the start.

- **Show first, build second.** Give a short plan and one or two real visuals. The user picks.
- **Realistic, not decorative.** The user rejected thin legs, muscles moving badly, an ugly hand, and hands sinking into the body.
- **Nothing passes through anything.** An instrument touches the surface. It goes inside only where the real one does, and only as deep.
- **Equipment only.** Leave the hand out unless the treatment needs one.
- **The tissue must react.** Decay is cut away, gum turns pale when numbed, bone fills in. A still tooth with a caption is not a demo.
- **Keep it interactive.** Never swap the model for a video or picture to make it lighter.
- **Fit the app.** All buttons, lists and words are CruDoc's own widgets. The web page draws only the 3D.
- **Few controls.** Each one must earn its place, and it stays in the same position on every view.
- **Plain words.** Short sentences, no jargon for the patient.
- **Low token use.** Plan and review in the main session, give clear hands-on pieces to cheaper workers, one at a time. Always look at the pictures yourself; workers have wrongly reported "looks right" here before.
- **Don't touch the 2D tooth chart.** The user has said this firmly. See the trap in 4.3.

---

## 3. What exists today

**Do not start from zero.** A dental 3D viewer is already in the app.

### 3.1 Files (paths from `CruDoc/`)

| Path | What it is |
|---|---|
| `dental3d/src/` | Viewer source (Vite, three.js, three-mesh-bvh) |
| `dental3d/src/data/treatments.js` | Materials, 10 conditions, 12 treatments with patient words |
| `dental3d/src/treatments/` | `animations.js` (35 named step visuals), `player.js`, `visuals.js`, `effective.js` |
| `dental3d/src/engine/` | Camera, gums, materials, tapping, explode, X-ray, quality |
| `dental3d/src/ui/` | Web-drawn toolbar, side list, treatment panel, timeline |
| `dental3d/src/bridge.js` | `window.App3DBridge`; messages go to the handler `dental3d` |
| `dental3d/src/state/schema.js` | The patient snapshot format |
| `dental3d/scene_manifest.json` | Names, sizes and positions of all parts. The contract with the model |
| `dental3d/blender/` | Scripts that build the model |
| `dental3d/public/models/subject.glb` | The model, 0.84 MB |
| `assets/dental3d/` | Built viewer that ships, 2.6 MB. Made by `npm run build`; never edit by hand |
| `lib/features/dental/explain3d/` | Flutter side: local server, screen, chart-to-snapshot mapper |
| `lib/features/dental/presentation/desktop/tooth_chart_card.dart` | Where the 3D view and `Show patient` open |

### 3.2 The model

- 32 adult teeth, a pulp in each tooth, upper and lower gums, upper and lower jaw bone, and a jaw hinge that opens.
- Extra parts: implant screw, abutment, healing cap, bracket, post.
- 216,000 triangles for the teeth and 16,600 for the pulps. `check_glb.py` passed on 23 December.
- Units are millimetres. Each tooth's origin is the centre of its neck, root down, crown up.

### 3.3 What already works

- Natural, X-ray and Status looks; gums solid, glass or off (inside the app they are always glass); explode; jaw opening.
- Per-patient shaping: shade, wear, chips, recession, tartar, bone loss, tooth position.
- Decay and fillings on the chosen surfaces.
- Findings, finished work and planned work arrive from the patient's chart.
- Before / After and a visit timeline.
- 12 treatments: filling, sealant, bonding, root canal, crown, veneer, extraction, implant, bridge, scaling, whitening, braces.

### 3.4 What is weak

Seen on 23 December in the shipped viewer at 900 x 620, on lower left first molar (36). Pictures: `handoff/refs/dental3d_2026-12-23/` (on this PC only, not in git).

1. **No instruments.** None appeared in any step photographed.
2. **The words cover the tooth.** The step card sits over the lower jaw. The implant, extraction, scaling and braces steps could hardly be seen.
3. **Wrong angle.** "This dark area is decay" is shown from the cheek side, so decay on the biting surface is hidden. Fillings have the same problem.
4. **No view inside.** Enamel and dentine are not separate layers, and there is no cut-open view.
5. **Little reaction** from gum, bone or pulp.
6. **Patient words only.** Nothing for the dentist, and no settings, cautions or evidence.
7. **Web-drawn controls** that don't match CruDoc.
8. **Missing anatomy:** nerves, nerve canal, sinus, root ligament, palate, tongue, cheeks and lips.
9. **No milk teeth.** The mapper drops them, so children's treatments have nothing to show.
10. **Odd edges** on the gum and bone at the top and back, including a loose sliver above the upper molars.

Also: the gums look like smooth plastic, and the roots of some teeth looked unnatural to the user in November. Neither has been checked in the running app on a phone.

---

## 4. Traps to know before touching anything

### 4.1 The crown source files are missing from the project

The crowns come from a tooth library that was unpacked into `dental3d/tmp/library/`. That folder is gone. If you run `build.py` now, it **falls back to the older formula teeth without stopping**, and the good crowns are lost.

- The archive is still at `C:\Users\Soham\Downloads\M.O.D+Round.rar`.
- Before any rebuild, unpack its `teeth/` and `metadata/` into `dental3d/tmp/library/` (`C:\Windows\System32\tar.exe` opens it).
- Confirm the build log says it used the library, then compare with the current model in pictures.
- Keep a copy of today's `subject.glb` first.
- Better still, keep source files in a vault outside the repo, like `C:\Soham\Kamachya_Goshti\Anatomy_Vault`.

### 4.2 The crown licence is not proven

The library is by NCT Design, in the format used by the dental design program exocad. The user said it was free to use. No licence text was found in the project. Read the terms in the archive or on its download page, and record them. If they don't allow use inside an app, the crowns need replacing. This already applies to the shipped viewer.

### 4.3 The 2D chart is made from this model

`dental3d/blender/export_chart2d.py` turns the model into the 2D chart's outlines and pictures. Changing a tooth's shape makes the two disagree. **Leave the outer shape of the teeth alone** unless the user agrees to redo the 2D chart as well. New inner layers are safe.

### 4.4 `*.json` files are ignored by git

The root `.gitignore` ignores every `.json`. The physio body nearly shipped without its data because of this. For each new data file add a `!` line, then compare the file count on disk with `git ls-files`.

### 4.5 Every push to `main` goes to users

Work on a branch, for example `feature/dental-3d-treatments`. Commit, push and merge only when the user asks. Commit subjects become the "what is new" text.

### 4.6 Dental tests

Earlier notes say dental Flutter tests hang on this PC. Run only named test files, one at a time, with a time limit. The viewer has its own tests in `dental3d/tests/` (`verify.mjs`, `responsive.mjs`, `player.mjs`). The last is slow, about 210 seconds in November, so run it in the background.

### 4.7 Don't borrow the physio body's anatomy without asking

The body model has a jaw, chewing muscles, jaw joint discs and jaw nerves, which look handy. It is under CC BY-SA, which asks us to share what we build from it, and that question is still open. **Recommended: draw the dental nerves, canal, sinus and ligament ourselves**, so the dental model stays free of that condition.

---

## 5. Treatments to show

"Have" means steps exist but need instruments, a better angle and an inside view. "New" means nothing exists.

Every treatment needs the same set:

- four or five stages, each with a patient line and a dentist line
- its instrument, and the path it takes
- a cut-open view of what changes
- usual settings or materials, when not to do it, aftercare
- one honest line on how well it works

### 5.1 Check and diagnose

| Treatment | Instrument | What changes inside | State |
|---|---|---|---|
| Examination | Mirror, probe | Decay found in a groove | New |
| X-ray, single tooth | Sensor and tube | Roots and bone appear in grey | New |
| Panoramic X-ray | Machine moving round the head | Both jaws open out into one flat picture | New |
| Digital scan | Scanner wand | Surface builds up where the wand passes | Have (a flash only) |
| Gum measuring | Marked probe | Probe slides into the pocket and depth is read | New |
| Nerve test (cold) | Cold swab | Signal travels from the pulp, or doesn't | New |

### 5.2 Numbing

| Treatment | Instrument | What changes inside | State |
|---|---|---|---|
| Numbing one tooth | Syringe beside the root | Liquid spreads through bone to the root tip, nerve goes quiet | New |
| Numbing the lower jaw | Syringe behind the last molar | Nerve goes quiet from the jaw to the lip on that side | New |

### 5.3 Prevent

| Treatment | Instrument | What changes inside | State |
|---|---|---|---|
| Scaling and polishing | Ultrasonic tip, polishing cup | Tartar breaks off, gum shrinks back to pink | Have |
| Sealant | Brush tip, curing light | Material flows into the groove and sets | Have |
| Fluoride varnish | Small brush | Weak enamel takes up minerals | New |
| Night guard | Clear tray | Grinding force spreads out | New |
| Sports guard | Soft tray | A knock is absorbed | New |

### 5.4 Repair

| Treatment | Instrument | What changes inside | State |
|---|---|---|---|
| Tooth-coloured filling | Handpiece, layering tool, curing light | Decay cut out, layers added and set | Have |
| Silver filling | Handpiece, packer | Cavity shaped to hold it, metal packed in | Have (a material choice) |
| Glass ionomer filling | Handpiece, capsule tip | Bonds to the tooth and gives off fluoride | Have (a material choice) |
| Lining over a deep cavity | Fine applicator | Pulp is protected and a new inner wall forms | New |
| Bonding a chip | Shaping tool, curing light | Corner rebuilt | Have |
| Inlay or onlay | Lab-made piece | Piece drops into its shaped space | New |
| Post and core | Post, core material | Post held in the canal, stump rebuilt | New (post part exists) |
| Desensitising | Brush | Tiny open tubes in the dentine close | New |

### 5.5 Root canal

| Treatment | Instrument | What changes inside | State |
|---|---|---|---|
| Root canal treatment | Handpiece, files, rinse needle, filling cone | Infected pulp out, canals shaped, rinsed, filled | Have |
| Repeat root canal | Files | Old filling out, missed canal found, refilled | New |
| Root tip surgery | Small round bur | Window in bone, tip removed and sealed, bone fills in | New |
| Draining an abscess | Fine blade | Pus out, pressure and pain fall | New |

### 5.6 Caps, bridges, dentures

| Treatment | Instrument | What changes inside | State |
|---|---|---|---|
| Crown | Handpiece, scanner, cap | Tooth trimmed, cap seated, cement squeezes out | Have |
| Veneer | Fine bur, thin shell | Thin front layer off, shell bonded | Have |
| Bridge | Handpiece, bridge | One piece seats on both supports | Have |
| Removable part denture | Denture with clasps | Clasps grip, load goes to gum and teeth | New |
| Full denture | Denture | Suction holds it on the gum | New |
| Denture on implants | Denture, attachments | Clicks on to the implants | New |

### 5.7 Surgery and implants

| Treatment | Instrument | What changes inside | State |
|---|---|---|---|
| Simple removal | Elevator, forceps | Ligament lets go, socket fills with clot, gum closes | Have |
| Wisdom tooth removal | Blade, bur, elevator | Gum opened, tooth split, taken out, stitched. Show distance to the nerve | New |
| Implant | Drills, driver | Screw goes into bone, bone grows on to it, connector and cap | Have |
| Bone graft | Granules, membrane | Granules slowly become bone | New |
| Sinus lift | Fine instrument | Sinus lining lifted, graft placed below it | New |
| Frenum release | Blade or laser | Tight band freed | New |
| Biopsy | Small punch | Sample taken, stitched | New |

### 5.8 Gums

| Treatment | Instrument | What changes inside | State |
|---|---|---|---|
| Deep cleaning | Curette, ultrasonic tip | Deposits below the gum removed, pocket gets shallower | New |
| Gum flap surgery | Blade, curette | Gum lifted, root cleaned, stitched back | New |
| Gum graft | Thin tissue piece | Bare root covered | New |
| Crown lengthening | Blade, bur | Gum and bone moved down to show more tooth | New |
| Gum reshaping | Laser or blade | Extra gum trimmed | New |

### 5.9 Straightening

| Treatment | Instrument | What changes inside | State |
|---|---|---|---|
| Braces | Brackets, wire, ties | Bone dissolves on one side of the root and forms on the other | Have (teeth move; no bone change) |
| Clear aligners | Set of trays | Each tray moves teeth a little | New |
| Anchor screw | Tiny screw | Fixed point to pull against | New |
| Palate expander | Expander | Palate widens in a growing child | New |
| Retainer | Wire or tray | Holds teeth while bone settles | New |

### 5.10 Children (needs milk teeth)

| Treatment | Instrument | What changes inside | State |
|---|---|---|---|
| Milk tooth pulp treatment | Bur, dressing | Upper pulp out, root pulp stays healthy | New |
| Steel crown | Ready-made crown | Snaps over the tooth | New |
| Space maintainer | Band and loop | Gap held until the adult tooth comes | New |
| Habit appliance | Fixed crib | Thumb kept away, front teeth recover | New |

### 5.11 Cosmetic and jaw joint

| Treatment | Instrument | What changes inside | State |
|---|---|---|---|
| Whitening | Gel, tray or light | Stain inside the enamel breaks down | Have |
| Smile design | None | Planned teeth fade over today's | New |
| Jaw joint splint | Splint | Disc and joint unloaded | New |

### 5.12 Home care

Brushing at the right angle, flossing, small brushes between teeth, cleaning under a bridge, brushing with braces, cleaning an implant, denture care, wearing aligners, care after an extraction, and jaw exercises. Same play bar and speed control as physio exercises.

A dentist should read this list and add or remove rows before the big build in Phase 4.

---

## 6. How it should look and behave

### 6.1 The two visuals for Phase 1

Both show the same moment, a root canal on a lower molar, so the user compares the look and not the content.

- **A. Clinical real:** wet, natural gums and enamel, soft studio light, the treated tooth cut open.
- **B. Calm teaching:** cleaner and matte, everything except the treated tooth fades to glass, inner parts in clear colours.

Recommended: A for the outside with B's fading when showing the inside. Let the user choose.

### 6.2 The mouth

- Gums with slight texture, a natural edge around each tooth and points between teeth.
- Enamel slightly see-through at the biting edge, dentine warmer beneath it.
- Fix the loose sliver and cut edges with a clean end to the model.
- Cheeks, lips and tongue off by default. Show them only where they explain something, such as a numb lip.

### 6.3 Inside a tooth

New parts for each tooth, from outside in: enamel, dentine, pulp chamber, canals. Around the root: cementum, ligament, bone. Below: the nerve and vessel entering at the root tip.

**Recommended method:** one cutting plane through the chosen tooth with filled cut faces, so the same cut works for all 32 teeth. Don't model a separate halved tooth for each one.

### 6.4 Instruments

Build them to true size in one file, sharing materials, with the working tip at the origin: mirror, probe, syringe, handpiece and burs, ultrasonic tip, curette, files, rinse needle, filling cone, curing light, scanner, elevators, forceps, blade, stitches, implant drills and driver, polishing cup, brushes, trays.

- An instrument follows a path fixed to the tooth's surface, so it works on any tooth and either side.
- It comes in from where a dentist could really reach.
- It moves truly: burs spin, files turn and go up and down, the ultrasonic tip shivers, water sprays.
- **Hands:** none, except for a patient's hand in home care, and only if a brush or floss alone doesn't explain it.

### 6.5 Reactions to show

Decay cut away in the shape of the bur; tartar cracking off in pieces; gum going from red and swollen to pink; paleness spreading with the numbing; pulp turning from red to grey to empty; filling flowing and setting; clot, then gum, then bone; bone changing round a moving root; the nerve signal running, then stopping.

### 6.6 Camera

- Each stage has its own angle, chosen so the action is visible. Decay on the biting surface is seen from above.
- The working area is the space left after panels are taken away. The words never cover the tooth.
- The user can turn the model at any time. The next stage takes the camera back.

### 6.7 Screens

Reuse the physio layout so both feel like one product:

- **PC:** 3D on the left, words on the right, play bar under the 3D.
- **Phone:** 3D on top, words under it, showing only the current stage.
- Patient / Dentist switch, close-up switch, nerves switch, tooth picker.
- Works in light and dark.

Copy from: `lib/features/therapy/body/body_stage_page.dart`, `body_view.dart`, `lib/features/therapy/presentation/treatment_demo_screen.dart`.

---

## 7. How to build it

**Recommended: extend `dental3d/`, don't replace it.** Its model, chart link, patient shaping and timeline are worth keeping. Bring over the physio body's ideas and its Flutter layout.

| Piece | Do this |
|---|---|
| Engine | Keep the current source and build step |
| Controls | Move them to Flutter. Hide the web ones when opened with `?app=1`, and remove them once nothing uses them |
| Bridge | Keep `App3DBridge` and its messages. Add: open treatment, set stage, play, speed, seek, layer, nerves, cut, audience, theme, padding |
| Words | Keep all treatment text as data, one record per treatment, apart from the animation code |
| Instruments | New `src/instruments/` |
| Reactions | Each is a value from 0 to 1 per stage, as in the physio `treats.js` (`fx`). New treatments then become mostly data |
| State | Replay the whole state after a reload or a layout switch. This was a real bug on the physio side |

Useful to read first: `assets/body_viewer/host.js` (bridge), `treats.js` (treatment data), `treat.js` (stages, aiming, camera), `inside.js` (close-up), `props.js` (equipment).

### 7.1 Where dentists will meet it

| Place | What opens |
|---|---|
| Tooth chart, `Show patient` | The mouth with this patient's findings |
| Tooth detail | Treatments that fit that tooth |
| Treatment plan item | That treatment on that tooth |
| Procedures list | That treatment on an example tooth |
| Root canal and deep cleaning records | Their own demos |

Add one `Show` action to each. Do not add a new menu item.

### 7.2 Linking to the app's records

- The chart knows only seven treatments: filling, extraction, crown, bridge, implant, scaling, rct (`ToothTreatment` in `lib/features/dental/data/models/tooth_chart_entry_model.dart`).
- Plan items are matched by procedure name (`DentalChart.treatmentForProcedure`).
- For the other treatments, add a separate lookup from procedure name or code to demo. **Do not change what is saved on patients** for this.
- If nothing matches, hide `Show`. Never guess a treatment.
- Existing tooth numbers and part names must not change.

### 7.3 Speed

- Budget: the shipped viewer stays under about 6 MB (2.6 MB now) and starts quickly on a phone.
- Two detail levels per tooth. Only the treated tooth and its neighbours need full detail.
- Load inner layers and instruments only when a demo opens.
- Draw only when something moves. While moving, lower the quality first; redraw sharply at rest.
- Aim for 30 frames a second or more on a mid-range Android phone. Measure, don't assume: the physio figures came only from the PC.

---

## 8. Phases

Stop at each **gate** and show the user real pictures.

**Phase 0. Check the ground.** Read this file, the current source and the crown licence. Restore the crown library folder. Save a copy of the model. Run the viewer's tests for a starting score.

**Phase 1. Plan and two visuals.** Section 6.1. **Gate: the user picks a look.**

**Phase 2. Anatomy.** Inner layers, cut view, ligament, nerves and canal, sinus, better gums, clean edges. Write a checklist of right, off, and needs a dentist. **Gate.**

**Phase 3. Three complete treatments.** Filling, root canal, implant, with instruments, reactions, both sets of words, on any suitable tooth. These prove the method. **Gate: do not scale up until the user is happy.**

**Phase 4. The rest of the adult treatments.** In groups, in the order of section 5. Pictures of every stage for each group.

**Phase 5. App screens.** Flutter controls, PC and phone, light and dark, the `Show` actions.

**Phase 6. Milk teeth and children's treatments.** 20 teeth, plus the mapper change.

**Phase 7. Home care and jaw joint.**

**Phase 8. Speed and final check.** Real phone, all treatments, then commit when asked.

If the user wants something in clinics sooner, do Phase 5 straight after Phase 3 and ship those three first.

---

## 9. Checks before calling anything done

- [ ] Every stage of every treatment photographed and looked at
- [ ] Tried on an upper molar, a lower molar and a front tooth, on both sides
- [ ] The instrument touches the tooth and nothing passes through anything
- [ ] The action is visible in every stage, with no words over it
- [ ] A treatment that can't apply isn't offered (no implant where a tooth is present, no root canal on a missing tooth)
- [ ] A patient with no chart, with missing teeth, with milk teeth
- [ ] Opens with no internet, and makes no outside requests
- [ ] No patient name or details sent to the web page beyond what the 3D needs
- [ ] Light and dark, PC, tablet, phone upright and sideways
- [ ] Leaving and returning keeps the state; no drawing while idle
- [ ] `flutter analyze` clean on the changed folders, viewer tests pass
- [ ] All asset files tracked by git
- [ ] Run on a real phone

---

## 10. Medical accuracy

- Write treatment text from general dental teaching and mark it **not reviewed** in the data.
- Don't make up numbers. Where a setting depends on the product or patient, say so.
- Keep "how well it works" honest, including where evidence is weak.
- A dentist must read every line and watch every demo before patients see it. Prepare a simple review sheet: treatment, stage, patient words, dentist words, right or wrong.
- The demos explain treatment in general. They are not this patient's exact anatomy, and one short line on the screen should say so.

---

## 11. Decisions for the user

1. Which look, A or B (Phase 1).
2. Ship three treatments early, or wait for all. Recommended: ship the first three once a dentist has checked them.
3. Which dentist will review the words and demos.
4. If the crown licence doesn't allow app use: replace the crowns or get permission.
5. Later, not now: shape the model from the patient's own mouth scan or CBCT.
