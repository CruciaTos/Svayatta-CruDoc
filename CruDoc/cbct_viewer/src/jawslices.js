// The three slice sets for the report: front teeth, molars and both jaws. Pictures only, no judgement.
// Pure maths (no DOM / GPU), unit-tested in jawslices.test.js. World is the scan's mm, LPS: +x is the
// patient's left, +y back, +z up.
import { add, mul, sub, dot, cross, norm, axes } from './core.js';
import { toothPlanes, MM_PER_PIXEL } from './toothslices.js';
import { archOf } from './teethmarks.js';

export const FRONT = { upper: [13, 12, 11, 21, 22, 23], lower: [43, 42, 41, 31, 32, 33] };
export const MOLARS = { upper: [17, 16, 26, 27], lower: [47, 46, 36, 37] };
export const estimated = '* Cheek and tongue sides are estimated from the teeth next to it.';

// The cheek-to-tongue slice of every marked tooth in the list, one row per jaw, with what was left out and why.
export function toothSet({ marks = {}, missing = [] }, list) {
  const rows = [];
  const unmarked = [];
  const gone = [];
  const why = [];
  let guessed = false;
  for (const jaw of [list.upper, list.lower]) {
    const row = [];
    for (const fdi of jaw) {
      if (!(marks[fdi]?.edge && marks[fdi]?.apex)) {
        (missing.includes(fdi) ? gone : unmarked).push(fdi);
        continue;
      }
      const plan = toothPlanes(marks, fdi);
      const cut = plan.planes.find((p) => p.name === 'Cheek to tongue');
      if (!cut) {
        why.push(plan.note);
        continue;
      }
      const star = plan.sides === 'neighbours';
      guessed ||= star;
      row.push({ ...cut, fdi, name: star ? `${fdi} *` : `${fdi}` });
    }
    rows.push(row);
  }
  const notes = [...why];
  if (guessed) notes.push(estimated);
  if (unmarked.length) notes.push(`Not marked: ${unmarked.join(', ')}.`);
  if (gone.length) notes.push(`Marked as not there: ${gone.join(', ')}.`);
  return { rows, notes, count: rows[0].length + rows[1].length };
}

export const SECTIONS = 5;
const JAW_WIDE = 30; // mm, as the panoramic's cross-section
const JAW_TALL = 46; // mm
const PAST_BITE = 6; // mm of the other jaw kept, so a rough bite level cuts nothing off

// The midline the dentist marked for this jaw: the bite panel's midline point, else between the two central teeth.
export function midlinePoint(jaw, marks = {}, bitePoints = {}) {
  const [own, a, b] = jaw === 'upper' ? ['UM', 11, 21] : ['LM', 41, 31];
  if (bitePoints[own]) return bitePoints[own];
  return marks[a]?.edge && marks[b]?.edge ? mul(add(marks[a].edge, marks[b].edge), 0.5) : null;
}

const flat = (v, up) => sub(v, mul(up, dot(v, up)));
const size = (v) => Math.hypot(...v);

// Where along the arch (mm from its first point) a marked point sits; null when it is not on the arch.
function along(points, lengths, q, up) {
  let best = 0;
  let near = Infinity;
  for (let i = 0; i < points.length; i++) {
    const d = size(flat(sub(q, points[i]), up));
    if (d < near) {
      near = d;
      best = i;
    }
  }
  return near > 15 || best === 0 || best === points.length - 1 ? null : lengths[best];
}

const patientSide = (v) => {
  const k = Math.abs(v[0]) > Math.abs(v[1]) ? 0 : 1;
  return [['R', 'L'], ['F', 'B']][k][v[k] > 0 ? 1 : 0];
};

// Five cross-sections of one jaw at even steps along the arch `points` (world mm, in order), and how they are named.
export function jawPlanes(points, geo, jaw, { marks = {}, bitePoints = {} } = {}) {
  if (!points || points.length < 3) return { planes: [], notes: [] };
  let up = axes(geo).z;
  if (up[2] < 0) up = mul(up, -1);
  const lengths = [0];
  for (let i = 1; i < points.length; i++) lengths.push(lengths[i - 1] + size(sub(points[i], points[i - 1])));
  const total = lengths[lengths.length - 1];
  const at = (s) => {
    let i = 1;
    while (i < points.length - 1 && lengths[i] < s) i++;
    const step = sub(points[i], points[i - 1]);
    const t = (s - lengths[i - 1]) / (lengths[i] - lengths[i - 1] || 1);
    return { p: add(points[i - 1], mul(step, t)), along: norm(flat(step, up)) };
  };

  // "Cheek" only when the curve is clearly a horseshoe open to the back: a short or nearly straight one
  // (a small scan of one side) does not say which side of it the cheek is.
  const middle = at(total / 2).p;
  const chordMid = mul(add(points[0], points[points.length - 1]), 0.5);
  const chord = norm(flat(sub(points[points.length - 1], points[0]), up));
  const bulge = flat(sub(middle, chordMid), up);
  const cheekKnown = size(sub(bulge, mul(chord, dot(bulge, chord)))) >= 8 && bulge[1] < 0;
  const inside = mul(points.reduce((sum, p) => add(sum, p), [0, 0, 0]), 1 / points.length);

  // the bite level: the marked edges of this jaw, else of any tooth, else the height the arch was found at
  const edges = Object.entries(marks).filter(([, t]) => t.edge);
  const own = edges.filter(([f]) => archOf(Number(f)) === jaw);
  const used = own.length ? own : edges;
  const level = used.length ? used.reduce((n, [, t]) => n + dot(t.edge, up), 0) / used.length : dot(middle, up);
  const height = level + (jaw === 'upper' ? 1 : -1) * (JAW_TALL / 2 - PAST_BITE);

  const midline = midlinePoint(jaw, marks, bitePoints);
  const s0 = midline ? along(points, lengths, midline, up) : null;
  const rightFirst = points[0][0] <= points[points.length - 1][0];
  const name = (s, i) => {
    if (s0 == null) return `Section ${i + 1}`;
    const mm = Math.round(Math.abs(s - s0));
    return mm === 0 ? 'At the midline' : `${mm} mm ${(s < s0) === rightFirst ? 'right' : 'left'} of midline`;
  };

  const planes = [];
  for (let i = 0; i < SECTIONS; i++) {
    // numbered from the patient's right
    const s = (total * ((rightFirst ? i : SECTIONS - 1 - i) + 0.5)) / SECTIONS;
    const { p, along: tangent } = at(s);
    let out = norm(cross(tangent, up));
    if (dot(out, flat(sub(p, inside), up)) < 0) out = mul(out, -1);
    const u = cheekKnown ? mul(out, -1) : out; // cheek on the picture's left, as the tooth slices
    planes.push({
      name: name(s, i),
      s,
      centre: add(p, mul(up, height - dot(p, up))),
      u,
      v: mul(up, -1),
      width: Math.round(JAW_WIDE / MM_PER_PIXEL),
      height: Math.round(JAW_TALL / MM_PER_PIXEL),
      mmPerPixel: MM_PER_PIXEL,
      letters: {
        left: cheekKnown ? 'Cheek' : patientSide(mul(u, -1)),
        right: cheekKnown ? 'Tongue' : patientSide(u),
        top: 'Up',
        bottom: 'Down',
      },
    });
  }
  const jawName = jaw === 'upper' ? 'Upper' : 'Lower';
  const notes = [];
  if (s0 == null) notes.push(`${jawName} jaw: midline not marked, so sections are numbered from the patient's right.`);
  if (!cheekKnown) notes.push('The curve is too short or too straight to name cheek and tongue.');
  return { planes, notes };
}
