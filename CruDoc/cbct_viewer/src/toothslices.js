// Six slices of one tooth from the dentist's own marks (teethmarks.js): three across it and three along it.
// Pictures only, no judgement. Pure maths and pixels (no DOM / GPU), unit-tested in toothslices.test.js.
// World is the scan's mm, LPS: +x is the patient's left, +y back, +z up.
import { add, mul, sub, dot, cross, norm, worldToIndex } from './core.js';
import { sampleAtIjk } from './ortho.js';
import { ORDER, archOf } from './teethmarks.js';

export const MM_PER_PIXEL = 0.1;
const WIDE = 20; // mm
const TALL = 30; // mm, the along slices

export const wholeTeeth = (marks) => [...ORDER.upper, ...ORDER.lower].filter((f) => marks[f] && marks[f].edge && marks[f].apex);

const isRight = (fdi) => [1, 4].includes(Math.floor(fdi / 10)); // the patient's right
const size = (v) => Math.hypot(v[0], v[1], v[2]);
const off = (v, a) => sub(v, mul(a, dot(v, a))); // v without its part along the unit vector a

// Which way the arch runs at this tooth (patient's right end to left end), from the marked teeth next to it.
// Teeth on both sides: up to two places away (one may be gone). One side only: the very next tooth.
function fromNeighbours(marks, fdi) {
  const row = ORDER[archOf(fdi)];
  const i = row.indexOf(fdi);
  const at = (d) => marks[row[i + d]]?.edge;
  const before = at(-1) || at(-2);
  const after = at(1) || at(2);
  if (before && after) return sub(after, before);
  if (at(1)) return sub(at(1), marks[fdi].edge);
  if (at(-1)) return sub(marks[fdi].edge, at(-1));
  return null;
}

// Roughly which way the arch runs at this tooth in any mouth: side to side at the front, front to back at the
// molars (degrees turned, by tooth number). Only to catch marks that cannot be right, never to place a slice.
const TURNED = [0, 10, 25, 45, 60, 70, 80, 85, 90];
function usualDirection(fdi) {
  const t = (TURNED[fdi % 10] * Math.PI) / 180;
  return [Math.cos(t), isRight(fdi) ? -Math.sin(t) : Math.sin(t), 0];
}

// A marked tooth of the same jaw that is on the wrong side of this one: a right tooth further left than a left one.
const mixedUp = (marks, fdi) => ORDER[archOf(fdi)].find((f) => {
  if (isRight(f) === isRight(fdi) || !marks[f]?.edge) return false;
  const [r, l] = isRight(fdi) ? [fdi, f] : [f, fdi];
  return marks[r].edge[0] > marks[l].edge[0] + 2; // mm, for crowded front teeth
});

// The arch's direction at the tooth, square to its long axis `a`, pointing from the patient's right end of the
// arch to the left end. From its own m and d marks, else from its neighbours, else unknown. A tooth turned in its
// socket has its m and d marks turned too, and they no longer tell where the patient's cheek is.
function archDirection(marks, fdi, a) {
  const { m, d } = marks[fdi];
  const other = mixedUp(marks, fdi);
  if (other) return { note: `${fdi} and ${other} are on the wrong sides of each other. Check their marks.`, redo: true };
  const usual = norm(off(usualDirection(fdi), a));
  const est = fromNeighbours(marks, fdi);
  const near = est && size(off(est, a)) >= 1 ? norm(off(est, a)) : null;
  const fits = !!near && dot(near, usual) >= 0.5; // within 60 degrees
  const wrong = { note: `The marks of ${fdi} and the teeth next to it do not fit together. Check them.`, redo: true };
  if (m && d) {
    const own = off(isRight(fdi) ? sub(m, d) : sub(d, m), a);
    if (size(own) < 1) return { note: `The side marks of ${fdi} are too close together. Mark them again.`, redo: true };
    const dir = norm(own);
    const agrees = dot(dir, fits ? near : usual);
    if (agrees < -0.5) return { note: `The mesial and distal marks of ${fdi} look swapped. Mark them again.`, redo: true };
    if (agrees >= (fits ? Math.SQRT1_2 : 0.5)) return { dir, sides: 'marks' };
    if (fits) return { dir: near, sides: 'neighbours' };
    return near ? wrong : { note: `${fdi} looks turned. For the slices along it, mark the tooth next to it.` };
  }
  if (fits) return { dir: near, sides: 'neighbours' };
  if (near) return wrong;
  return { note: `For the slices along ${fdi}, mark its mesial and distal sides ("Sides too"), or mark the tooth next to it.` };
}

// The patient side a direction points to most.
const sideOf = (v) => {
  const k = [0, 1, 2].reduce((best, i) => (Math.abs(v[i]) > Math.abs(v[best]) ? i : best), 0);
  return [['R', 'L'], ['F', 'B'], ['Down', 'Up']][k][v[k] > 0 ? 1 : 0];
};

// u is the picture's right, v its down, both unit vectors in the world.
const plane = (name, centre, u, v, tallMm, letters) => ({
  name,
  centre,
  u,
  v,
  width: Math.round(WIDE / MM_PER_PIXEL),
  height: Math.round(tallMm / MM_PER_PIXEL),
  mmPerPixel: MM_PER_PIXEL,
  cutsTooth: true,
  letters,
});

// The planes for one marked tooth. `sides` says where cheek and tongue came from (null: no along slices),
// `note` says which marks are needed, `redo` that the marks there contradict themselves.
export function toothPlanes(marks, fdi) {
  const none = (note, redo) => ({ planes: [], sides: null, note, redo });
  const t = marks && marks[fdi];
  if (!t || !t.edge || !t.apex) return none(`Mark the biting edge and root end of ${fdi}.`);
  const line = sub(t.edge, t.apex);
  // under 4 mm, "2 mm short of the root end" would be above the middle
  if (size(line) < 4) return none(`The edge and root end of ${fdi} are too close together. Mark them again.`, true);

  const a = norm(line); // root end -> biting edge
  // a lower crown is above its root and an upper one below: the other way round is a wrong click
  if ((archOf(fdi) === 'lower' ? a[2] : -a[2]) <= -0.5) return none(`The biting edge and root end of ${fdi} look swapped. Mark them again.`, true);
  const up = a[2] < 0 ? mul(a, -1) : a; // the axis, pointing to the top of the head
  const mid = add(t.apex, mul(line, 0.5));

  // across: seen from below, so the patient's right is on the picture's left and the front is at the top
  let u = off([1, 0, 0], a);
  if (size(u) < 0.5) u = off([0, 1, 0], a);
  u = norm(u);
  const v = cross(up, u);
  const letters = { left: sideOf(mul(u, -1)), right: sideOf(u), top: sideOf(mul(v, -1)), bottom: sideOf(v) };
  const across = (name, centre) => plane(name, centre, u, v, WIDE, letters);
  const planes = [
    across('Across, near the edge', sub(t.edge, mul(line, 1 / 3))),
    across('Across, middle', mid),
    across('Across, near the root end', add(t.apex, mul(a, 2))),
  ];

  // a tooth more than 60 degrees from upright has no trustworthy cheek side from these marks
  if (Math.abs(a[2]) < 0.5) return { planes, sides: null, note: `${fdi} lies too far over to name its cheek and tongue sides.` };
  const { dir, sides = null, note = null, redo } = archDirection(marks, fdi, a);
  if (!dir) return { planes, sides, note, redo };

  const lower = archOf(fdi) === 'lower';
  const down = lower ? mul(a, -1) : a; // crown up for lower teeth, down for upper ones
  const cheek = norm(cross(dir, up));
  const back = isRight(fdi) ? mul(dir, -1) : dir; // towards distal
  const ends = { top: lower ? 'Crown' : 'Root', bottom: lower ? 'Root' : 'Crown' };
  const cheekToTongue = (name, centre) => plane(name, centre, mul(cheek, -1), down, TALL, { left: 'Cheek', right: 'Tongue', ...ends });
  const side = { left: sideOf(mul(dir, -1)), right: sideOf(dir) };
  planes.push(
    cheekToTongue('Cheek to tongue', mid),
    // on a front tooth this cut runs from side to side of the patient
    plane(side.right === 'R' || side.right === 'L' ? 'Side to side' : 'Front to back', mid, dir, down, TALL, { ...side, ...ends }),
    cheekToTongue('Cheek to tongue, 2 mm distal', add(mid, mul(back, 2))),
  );
  return { planes, sides, note };
}

// Reads the planes out of the scan as 8-bit grey with the given window (real values; `offset` is stored-to-real,
// `pad` the stored value that means "no data"). Black outside the scan. One row per step.
export function* sliceSteps(voxels, geo, planes, { low, high, invert = false, offset = 0, pad = null }) {
  const k = 255 / (high - low || 1);
  const out = [];
  for (const p of planes) {
    const { width, height, u, v, mmPerPixel: step } = p;
    const pixels = new Uint8ClampedArray(width * height);
    const first = sub(p.centre, add(mul(u, ((width - 1) / 2) * step), mul(v, ((height - 1) / 2) * step)));
    const o = worldToIndex(first, geo);
    const du = sub(worldToIndex(add(first, mul(u, step)), geo), o);
    const dv = sub(worldToIndex(add(first, mul(v, step)), geo), o);
    for (let row = 0; row < height; row++) {
      for (let col = 0; col < width; col++) {
        const val = sampleAtIjk(voxels, geo.dims, o[0] + col * du[0] + row * dv[0], o[1] + col * du[1] + row * dv[1], o[2] + col * du[2] + row * dv[2], pad);
        if (val === null) continue;
        const g = (val + offset - low) * k;
        pixels[row * width + col] = invert ? 255 - g : g;
      }
      yield;
    }
    out.push({ ...p, pixels });
  }
  return out;
}
