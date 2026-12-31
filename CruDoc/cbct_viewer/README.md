# CruDoc CBCT Viewer

Two pages CruDoc shows in a WebView on Windows PCs and tablets, built with Vite and bundled together:

- **`index.html`** — the four-panel CBCT viewer (Axial, 3D, Coronal, Sagittal), built on Cornerstone3D. It operates fully offline with instant poster pictures and progressive volume streaming.
- **`mesh.html`** — the scan viewer: one surface mesh (`.stl`, `.ply`, `.obj`) from an intraoral scanner or a lab, drawn with vtk.js. Drag to rotate, scroll to zoom. Source in `src/mesh/`, contract in `handoff/cbct_protocol.md` §10.

The whole brief and the step-by-step plan live in `handoff/cbct_3d_viewer_build_guide.md`; the look to match is `handoff/cbct_reference.png`.

## Commands

```powershell
cd cbct_viewer
npm ci            # install the exact pinned versions from package-lock.json
npm run phantom   # generate the synthetic jaw phantom in dev/phantom/
npm run phantom-mesh # generate the synthetic arch scan in dev/mesh/ (STL, PLY, OBJ)
npm run dev       # dev server; open http://localhost:5173/?base=/dev/phantom/&debug=1
                  # the scan viewer: http://localhost:5173/mesh.html?file=/dev/mesh/arch.ply&name=arch.ply&debug=1
npm test          # runs node --test over "src/*.test.js" and "src/mesh/*.test.js"
npm run smoke     # run the Playwright smoke test against the built assets
npm run mesh      # browser check of the scan viewer (STL, PLY and OBJ)
npm run plan      # browser check of the implant plan, automatic help and Copy summary
npm run phantom-sinus # generate a sample scan that also has an upper jaw and a sinus
npm run sinus     # browser check of the sinus / nose floor warning for upper implants
npm run panel     # browser check that nothing in the side panel sits under the scrollbar
npm run close     # browser check that the plan is saved before the viewer closes
npm run pano      # browser check of the panoramic view and cross-sections
node tests/look.mjs # benchmark 3D looks render time
npm run shot -- 0 # capture a screenshot of the viewer
npm run responsive # run layout checks across desktop, laptop, and tablet viewports
```

`?debug` in the page URL exposes `window.__cbct` (the engine state and the annotation store) for the test scripts.

Or, from the project root: `powershell -File tool\build_cbct_viewer.ps1` (runs `npm ci` + `npm run build` and lists the output).

**The build output in `assets/cbct_viewer/` is committed**, so the Flutter app builds on a machine without Node. Rebuild it after every change to this folder.

## Module Map (`cbct_viewer/src/`)

- `arch.js`: Dental arch detection and least-squares curve fitting from tooth-band voxel counts (fit on centred, scaled coordinates; `findArch` runs all at once, `findArchAsync` in slices).
- `assist.js`: Automatic measurements without AI: canal auto-follow, bone crest/width/height site measurements, implant sizing, dense object detection. `implantCheck` is the one answer every view uses for an implant's colour: a lower implant against the nerve canal, an upper one against the sinus / nose floor (`sinusClearance`), and "not checked" when the floor cannot be found.
- `chrome.js`: All the HTML: top bar, viewport frames, right panel, status bar, help sheet. Reads and writes the store only; engine and overlays fill the frames.
- `core.js`: Shared engine-side singleton plus the geometry helpers every module needs. Written by engine.js; read by overlays, 3D, session.
- `core.test.js`: Unit tests for geometry helpers, coordinate conversions, bounding box corners, and voxel lookups.
- `engine.js`: Cornerstone3D: rendering engine, the four viewports, the volume on screen, tools, and applying the store's contrast / slab / tool to the images. Also exposes `setFine3d` for the two-copy (moving / still) render pipeline.
- `findings.js`: UI section for automatically detected dense objects (metal implants, crowns, fillings) with bounding boxes on slice views and 3D.
- `fit.js`: The one fit rule, shared with Dart (`lib/features/radiology/cbct/cbct_fit.dart`). A viewport of W x H px showing a plane of u x v mm: the whole plane fits, centred; parallelScale is half the visible height in mm (Cornerstone's unit).
- `fit.test.js`: Unit tests for camera fitting.
- `icons.js`: Stroke icons from Lucide (ISC licence).
- `lod.js`: Level of the ray-cast still picture; unused in surface mode.
- `main.js`: Viewer entry point: mounts chrome, boots Cornerstone3D engine, bridges messages to Flutter, and handles URL query parameters.
- `mesh/boot.js`: The scan viewer page: its chrome (top bar, looks, colour choice, status line), reading the file with progress, and the Flutter bridge.
- `mesh/main.js`: Entry point of `mesh.html`.
- `mesh/parse.js`: Reads STL (binary and ASCII), PLY (ASCII, binary little- and big-endian) and OBJ into flat typed arrays; welds an STL's loose corners and computes smooth normals. Pure functions, no browser.
- `mesh/parse.test.js`: Unit tests for every format, the welding and the normals.
- `mesh/parse.worker.js`: Runs `parse.js` off the main thread and hands the arrays over.
- `mesh/view.js`: The vtk.js scene for one mesh: ivory or the scan's own colours, Front / Top / Side, rotate, zoom and pan.
- `mesher.js` (+ `mesher.worker.js`): Surface mesh extraction via marching cubes on a background web worker.
- `motion.js`: Camera animation helpers — `flyTo()` turns/zooms the camera along the shortest arc (used by gizmo letters and Reset), `smoothZoom()` replaces wheel notch-zoom with a glide that keeps the cursor point in place. Exports `slerp`, `basisOf`, `cameraQuat` for unit tests.
- `orientation.js`: Orientation letters for a view's four edges (guide A3.8). World axes are DICOM LPS: +x Left, +y Posterior, +z Superior.
- `orientation.test.js`: Unit tests for orientation letters.
- `overlays.js`: The numbers and letters around the slice views: orientation letters, slice / window / zoom lines, scale bar, slice scrollbar, and the status-bar readout.
- `pano.js`: The panoramic view in the Coronal slot: builds it after the full scan arrives (in slices, no freeze), shows it with the cross-section beside it, click / drag / arrow keys move the marker and the crosshair, and the marker follows the crosshair; the nerve canal and implants are drawn on both pictures. Its button sits in the slot's top-right corner.
- `panoramic.js`: Trilinear voxel sampling, resampled dental arch path with normals, and panoramic / cross-section reconstruction images (`panoramicAsync` builds in slices).
- `plan.js`: Implant planning geometry: nerve canal spline smoothing, implant axis calculation, clearance distance, safety evaluation, tube/cylinder mesh generation.
- `planning.js`: Implant planning UI panel: nerve tracing, implant placement/adjustment, distance readout, crest alignment.
- `presets3d.js`: Transfer-function "looks" for the 3D viewport, one family per scan kind (`dental`, `ct`, `mr`). Pure data functions — `buildLook`, `presetsFor`, `validPreset`, `presetLabel`, `scanKind` — no GPU needed; tested without a browser.
- `session.js`: How a scan gets on screen without the doctor ever seeing a blank panel: poster pictures first, a small preview volume next, the full volume last, each swap hidden behind a snapshot that fades; also saved view state, loopback server calls, and snapshots.
- `shims/events.js`: Tiny stand-in for the Node module `events`, which vtk.js needs at load.
- `shims/url.js`: Tiny stand-in for the Node module `url`, which vtk.js needs at load.
- `state.js`: One small store. The UI writes what the user sets; the engine applies it and writes back what it learns (window/level drags, hovered position...); `set()` merges one level deep for object values and notifies once, synchronously.
- `state.test.js`: Unit tests for store mutations, subscriptions, window presets, and preset matching.
- `styles/tokens.css`: Design tokens (colors, typography, spacing), shared by both pages.
- `styles/mesh.css`: All page styling for the scan viewer: top bar, the single 3D stage, progress and status line.
- `styles/viewer.css`: All page styling for the viewer layout, chrome, viewports, panels, and overlays.
- `steps.js`: `runSync` / `runAsync` drive a generator that yields now and then: the same code runs all at once (tests) or in ~10 ms slices (page).
- `summary.js`: Plain-text clinical plan summary formatter for patient records (the Copy summary button in `planning.js` uses it).
- `surface.js`: Surface mesh manager for triangle-mesh 3D rendering of bone, teeth, skin, and tissue presets.
- `view3d.js`: The 3D viewport: surface mesh rendering or ray-cast transfer-function presets, cut at crosshair, orientation gizmo, plane outlines, and click-to-place.

## Pack Format

A pack folder contains the pre-processed volume data and preview images for one CBCT study:
- `meta.json`: Scan geometry, volume manifests, display presets, CT landmarks, poster filenames, and device info.
- `full.i16`: Full-resolution raw voxel volume stored as 16-bit signed integers (little-endian).
- `preview.i16`: Factor-2 box-averaged preview volume for rapid first display while full data loads.
- `mid.i16`: Optional intermediate-resolution volume used on tablet devices.
- `poster_axial.png`: Grayscale 8-bit PNG poster of the middle axial slice (Bone window, anterior on top).
- `poster_coronal.png`: Grayscale 8-bit PNG poster of the middle coronal slice (Bone window, superior on top).
- `poster_sagittal.png`: Grayscale 8-bit PNG poster of the middle sagittal slice (Bone window, superior on top).
- `poster_3d.png`: Grayscale poster image for the 3D viewport.
- `state.json`: Saved layout, window/level, slab, 3D parameters, camera matrices, and center.
- `snap_<n>.png`: Saved key-image snapshots.

### `meta.json` Fields Read by the Viewer

- `packVersion`: Format version integer (`2`).
- `seriesKey`: Unique identifier for the series.
- `source`: `{ fingerprint }` ensuring volume cache validity against source DICOM slices.
- `geometry`:
  - `dims`: `[nx, ny, nz]` volume dimensions in voxels.
  - `spacing`: `[sx, sy, sz]` voxel spacing in millimeters.
  - `origin`: `[ox, oy, oz]` 3D origin in world coordinates (DICOM LPS).
  - `direction`: 9-element array representing the 3x3 orientation direction cosine matrix.
- `volumes`:
  - `full`: `{ file, dims, spacing, origin }` path and geometry for full resolution volume.
  - `preview`: `{ file, factor, dims, spacing, origin }` path and geometry for preview volume.
  - `mid`: `{ file, dims, spacing, origin }` (or `null`) intermediate volume for tablets.
- `posters`: `{ axial, coronal, sagittal, threeD }` filenames of the static 2D poster images.
- `values`:
  - `min`, `max`: Minimum and maximum voxel values.
  - `padValue`: Value used for voxels outside the reconstructed cylinder (e.g. `-1000`).
  - `valueOffset`: Value offset applied such that `stored = real - valueOffset`.
- `landmarks`: Anatomical CT reference values (`air`, `soft`, `bone`, `teeth`, `metal`).
- `presets`: Map of named window presets (`bone`, `teeth`, `soft`, `fineBone`, `full`), each defining `{ low, high }` thresholds in real units.
- `device`: `{ manufacturer, model }` device identification.

## Rules

- **Offline.** No CDN, no web fonts, no analytics, no network calls except to the
  app's own loopback server. `index.html` carries a Content-Security-Policy
  (`connect-src 'self'`) that enforces it. Fonts live in `public/fonts/`.
- **No real patient scans** in code, tests, logs, screenshots or git. Tests use
  the synthetic jaw phantom (patient `TEST^PHANTOM`).
- **Exact versions.** Dependencies are pinned without `^`. Cornerstone `core`
  and `tools` share one version, and `@kitware/vtk.js` is the version Cornerstone
  depends on (`npm ls @kitware/vtk.js` must show a single copy).
- **No DICOM parsing here.** The app sends raw voxels, so there is no
  `dicom-image-loader`, `dicom-parser` or codec.
- **Stable output names**, no hashes (`a/main.js`, `a/mesh.js`), because Flutter
  lists asset folders and hashes would leave stale files.
- **Two entries, one bundle.** `index.html` and `mesh.html` are built together
  and share the fonts and tokens. The scan viewer pulls in vtk.js only (about
  0.7 MB), not Cornerstone, so it opens without waiting for the CBCT bundle.
