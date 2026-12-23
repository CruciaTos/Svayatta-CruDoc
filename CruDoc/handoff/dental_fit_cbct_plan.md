# Fit the 3D mouth to the patient

Three sources, one engine (`dental3d/src/fit/`). For explaining only, not for diagnosis or planning.

| Source | Where the dentist does it | Clicks per tooth |
|---|---|---|
| STL / PLY | 3D view, "Fit to patient" | 1, then the tooth settles onto the scan |
| Photos | 3D view, "Fit to patient" | 2 |
| CBCT | CBCT viewer, side panel, "3D mouth", "Mark teeth" (T) | 2, or 4 with "Sides too" |

## CBCT, piece by piece
| Piece | File |
|---|---|
| Which tooth and point comes next, undo, not there, saved marks | `cbct_viewer/src/teethmarks.js` (pure, unit-tested) |
| Clicks, drawing in the slices, panel | `cbct_viewer/src/teeth.js` |
| Saved with the scan | `state.json`, key `teeth` |
| Message to the app | `{ type: 'fit-teeth', marks: { 11: { edge, apex, m?, d? } }, missing: [24] }`, positions in the scan's mm |
| App | `cbct_viewer_screen.dart` `_fitParams`, `_fitMouth`; `dental3d_screen.dart` `fitRequest`, `_startPage` |

- Page parameters: `fit=1` (dentist who charts, scan linked to a patient), `fit=link` (no patient yet), `gone=24,36`
  (missing on the chart), `note=` (why the last fit was refused).
- The scan page is closed while the 3D mouth is open and comes back afterwards: a tablet cannot hold both.
- Nothing leaves the device.

## Accuracy on 12 invented mouths with imprecise clicks (average, crown)
STL/PLY 0.2 mm. CBCT two clicks 1.2 mm, four clicks 0.4 mm, root ends 0.8 mm. Photos about 1.3 mm. Real patients will be worse.

## Checks
- `dental3d/`: `node tests/fit.mjs`, `fitwrong.mjs`, `fitpanel.mjs` (dev server on 5174).
- `cbct_viewer/`: `node --test "src/*.test.js"`, `node tests/teeth.mjs` and `--touch` (both viewers built).

## Not done
- Tried on a real dental CBCT, scan, photo or tablet.
- Laying crowns onto the CBCT's own enamel surface, and finding teeth without clicks (needs a server, consent, a licence).
