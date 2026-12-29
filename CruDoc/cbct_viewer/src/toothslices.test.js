import test from 'node:test';
import assert from 'node:assert/strict';
import { indexToWorld, add, mul, sub, dot, norm } from './core.js';
import { runSync } from './steps.js';
import { toothPlanes, sliceSteps, wholeTeeth } from './toothslices.js';

const AIR = -1000;
const WINDOW = { low: -1000, high: 3000 };

// A scan of `half` mm around `at`, turned or not, with any voxel shape.
function scan(at, spacing, direction, valueAt, half = [16, 16, 18]) {
  const dims = half.map((h, i) => Math.ceil((2 * h) / spacing[i]));
  const geo = { dims, spacing, direction, origin: [0, 0, 0] };
  geo.origin = sub(at, indexToWorld(dims.map((n) => (n - 1) / 2), geo));
  const voxels = new Int16Array(dims[0] * dims[1] * dims[2]);
  for (let k = 0; k < dims[2]; k++) for (let j = 0; j < dims[1]; j++) for (let i = 0; i < dims[0]; i++) voxels[i + dims[0] * (j + dims[1] * k)] = valueAt(indexToWorld([i, j, k], geo));
  return { geo, voxels };
}

const c = Math.cos(0.3);
const s = Math.sin(0.3);
const GEOS = {
  plain: { spacing: [0.4, 0.4, 0.4], direction: [1, 0, 0, 0, 1, 0, 0, 0, 1] },
  'non-cube voxels': { spacing: [0.3, 0.45, 0.7], direction: [1, 0, 0, 0, 1, 0, 0, 0, 1] },
  'a turned scan': { spacing: [0.4, 0.4, 0.5], direction: [c, s, 0, -s * c, c * c, s, s * s, -c * s, c] },
  'a flipped scan': { spacing: [0.4, 0.4, 0.4], direction: [-1, 0, 0, 0, -1, 0, 0, 0, -1] },
};

// A round tooth 4 mm in radius along edge-apex, hollow for 1 mm round its axis.
const tube = (edge, apex, extra = () => null) => {
  const d = sub(edge, apex);
  const a = norm(d);
  const len = Math.hypot(...d);
  return (p) => {
    const t = dot(sub(p, apex), a);
    const r = Math.hypot(...sub(p, add(apex, mul(a, t))));
    return extra(p) ?? (t >= -1 && t <= len + 1 && r <= 4 && r > 1 ? 2000 : AIR);
  };
};

const slices = (vol, planes, more = {}) => runSync(sliceSteps(vol.voxels, vol.geo, planes, { ...WINDOW, ...more }));
const grey = (slice, col, row) => slice.pixels[row * slice.width + col];
const centreOf = (slice, keep) => {
  let n = 0, x = 0, y = 0;
  for (let row = 0; row < slice.height; row++) for (let col = 0; col < slice.width; col++) if (keep(grey(slice, col, row), col, row)) { n++; x += col; y += row; }
  assert.ok(n > 0, `nothing found on ${slice.name}`);
  return [x / n, y / n];
};

// a tilted lower molar with its side marks
const EDGE = [-22, 4, -14];
const APEX = [-25, 7, -32];
const MOLAR = { 46: { edge: EDGE, apex: APEX, m: [-22.5, -0.5, -18], d: [-22.5, 8.5, -18] } };

for (const [name, g] of Object.entries(GEOS)) {
  test(`the canal is in the middle of every across slice: ${name}`, () => {
    const plan = toothPlanes(MOLAR, 46);
    assert.equal(plan.sides, 'marks');
    const vol = scan(mul(add(EDGE, APEX), 0.5), g.spacing, g.direction, tube(EDGE, APEX));
    const out = slices(vol, plan.planes);
    assert.deepEqual(out.map((x) => [x.width, x.height]), [[200, 200], [200, 200], [200, 200], [200, 300], [200, 300], [200, 300]]);
    for (const x of out) assert.ok(x.name && x.mmPerPixel === 0.1 && x.cutsTooth === true);
    for (const x of out.slice(0, 3)) {
      // dark pixels within 3 mm of the middle: the canal
      const [col, row] = centreOf(x, (v, i, j) => v < 100 && Math.hypot(i - 99.5, j - 99.5) < 30);
      assert.ok(Math.abs(col - 99.5) < 2 && Math.abs(row - 99.5) < 2, `${x.name}: canal at ${col}, ${row}`);
      assert.ok(grey(x, 99, 99) < 100, 'hollow in the middle');
      assert.ok(grey(x, 124, 99) > 150 && grey(x, 99, 74) > 150, 'tooth 2.5 mm from the middle');
      assert.ok(grey(x, 160, 99) < 100, 'air 6 mm out');
    }
  });
}

test('the across slices sit a third down from the edge, in the middle and 2 mm short of the root end', () => {
  const line = sub(EDGE, APEX);
  const along = (p) => dot(sub(p, APEX), norm(line));
  const at = toothPlanes(MOLAR, 46).planes.slice(0, 3).map((p) => along(p.centre));
  const len = Math.hypot(...line);
  [len * (2 / 3), len / 2, 2].forEach((want, i) => assert.ok(Math.abs(at[i] - want) < 1e-9, `${at[i]} != ${want}`));
});

// One front tooth and one molar in each quarter. `cheek` is the way out of the mouth, `mesial` towards the midline
// along the arch, both in the patient's own directions.
const QUARTERS = [
  { fdi: 11, edge: [-4, -30, -5], cheek: [0, -1, 0], mesial: [1, 0, 0], ends: ['R', 'L'] },
  { fdi: 21, edge: [4, -30, -5], cheek: [0, -1, 0], mesial: [-1, 0, 0], ends: ['R', 'L'] },
  { fdi: 31, edge: [3, -28, -7], cheek: [0, -1, 0], mesial: [-1, 0, 0], ends: ['R', 'L'] },
  { fdi: 41, edge: [-3, -28, -7], cheek: [0, -1, 0], mesial: [1, 0, 0], ends: ['R', 'L'] },
  { fdi: 16, edge: [-25, 0, -5], cheek: [-1, 0, 0], mesial: [0, -1, 0], ends: ['B', 'F'] },
  { fdi: 26, edge: [25, 0, -5], cheek: [1, 0, 0], mesial: [0, -1, 0], ends: ['F', 'B'] },
  { fdi: 36, edge: [23, 0, -7], cheek: [1, 0, 0], mesial: [0, -1, 0], ends: ['F', 'B'] },
  { fdi: 46, edge: [-23, 0, -7], cheek: [-1, 0, 0], mesial: [0, -1, 0], ends: ['B', 'F'] },
];

for (const q of QUARTERS) {
  test(`right letters and right sides for ${q.fdi}`, () => {
    const upper = q.fdi < 30;
    const apex = add(q.edge, [0, 0, upper ? 16 : -16]);
    const mid = mul(add(q.edge, apex), 0.5);
    const marks = { [q.fdi]: { edge: q.edge, apex, m: add(mid, mul(q.mesial, 4)), d: add(mid, mul(q.mesial, -4)) } };
    const { planes, sides } = toothPlanes(marks, q.fdi);
    assert.equal(sides, 'marks');
    // beads 6 mm from the axis: towards the cheek at the edge end, and towards the patient's right at mid height
    const cheekBead = add(add(q.edge, mul(sub(apex, q.edge), 0.25)), mul(q.cheek, 6));
    const rightBead = add(mid, [-6, 0, 0]);
    const near = (p, at) => Math.hypot(...sub(p, at)) < 1.2;
    const vol = scan(mid, [0.4, 0.4, 0.4], GEOS.plain.direction, tube(q.edge, apex, (p) => (near(p, cheekBead) || near(p, rightBead) ? 3000 : null)));
    const out = slices(vol, planes);

    for (const x of out.slice(0, 3)) assert.deepEqual(x.letters, { left: 'R', right: 'L', top: 'F', bottom: 'B' });
    // across, middle: the patient's right is on the left of the picture
    const [col] = centreOf(out[1], (v) => v > 240);
    assert.ok(col < 60, `the right bead is at column ${col}`);

    const cheekCut = out[3];
    assert.equal(cheekCut.name, 'Cheek to tongue');
    assert.deepEqual(cheekCut.letters, { left: 'Cheek', right: 'Tongue', top: upper ? 'Root' : 'Crown', bottom: upper ? 'Crown' : 'Root' });
    const [x, y] = centreOf(cheekCut, (v, i, j) => v > 240 && Math.abs(j - 149.5) > 25);
    assert.ok(x < 60, `cheek bead at column ${x}`);
    // the bead is near the biting edge: top half for lower teeth, bottom half for upper ones
    assert.ok(upper ? y > 150 : y < 150, `cheek bead at row ${y}`);

    const other = out[4];
    assert.equal(other.name, q.ends[0] === 'R' ? 'Side to side' : 'Front to back');
    assert.deepEqual([other.letters.left, other.letters.right], q.ends);

    // 2 mm distal is away from mesial
    assert.ok(Math.abs(dot(sub(planes[5].centre, mid), q.mesial) + 2) < 1e-9);
  });
}

// a row of upper teeth on the right side, edges and root ends only
const bare = (edge) => ({ edge, apex: add(edge, [0, 0, 16]) });
const ROW = { 15: bare([-22, -10, -5]), 16: bare([-25, 0, -5]), 17: bare([-26, 10, -5]) };

test('without side marks the neighbours give the cheek side, and it says so', () => {
  for (const marks of [ROW, { 15: ROW[15], 16: ROW[16] }, { 14: bare([-18, -18, -5]), 16: ROW[16], 17: ROW[17] }]) {
    const plan = toothPlanes(marks, 16);
    assert.equal(plan.sides, 'neighbours');
    assert.equal(plan.planes.length, 6);
    // the cheek-to-tongue picture's right (towards the tongue) is the patient's left for this right molar
    assert.ok(plan.planes[3].u[0] > 0.9);
  }
  // only one of m and d is not enough to use
  assert.equal(toothPlanes({ ...ROW, 16: { ...ROW[16], m: [-25, -5, 3] } }, 16).sides, 'neighbours');
  // the teeth either side of the midline are neighbours
  const front = toothPlanes({ 11: bare([-4, -30, -5]), 21: bare([4, -30, -5]) }, 11);
  assert.equal(front.sides, 'neighbours');
  assert.ok(front.planes[3].u[1] > 0.99, 'tongue is behind');
});

test('nothing to judge the sides from: only the three across slices, and which marks are needed', () => {
  for (const marks of [{ 16: ROW[16] }, { 16: ROW[16], 46: ROW[15] }, { 16: ROW[16], 14: ROW[15] }, { 16: ROW[16], 13: ROW[15], 26: ROW[17] }]) {
    const plan = toothPlanes(marks, 16);
    assert.equal(plan.planes.length, 3);
    assert.equal(plan.sides, null);
    assert.match(plan.note, /mesial and distal sides/);
  }
});

test('side marks that contradict themselves are not used', () => {
  const side = (m, d) => toothPlanes({ ...ROW, 16: { ...ROW[16], m, d } }, 16);
  assert.equal(side([-25, -5, 3], [-25, 5, 3]).sides, 'marks');
  for (const [plan, said] of [[side([-25, 5, 3], [-25, -5, 3]), /look swapped/], [side([-25, 0, 1], [-25, 0.2, 6]), /too close/]]) {
    assert.equal(plan.planes.length, 3);
    assert.equal(plan.redo, true);
    assert.match(plan.note, said);
  }
});

test('wrong clicks with nothing marked beside the tooth never swap cheek and tongue, or crown and root', () => {
  for (const q of QUARTERS) {
    const apex = add(q.edge, [0, 0, q.fdi < 30 ? 16 : -16]);
    const mid = mul(add(q.edge, apex), 0.5);
    const [m, d] = [add(mid, mul(q.mesial, 4)), add(mid, mul(q.mesial, -4))];
    const sides = toothPlanes({ [q.fdi]: { edge: q.edge, apex, m: d, d: m } }, q.fdi);
    assert.equal(sides.planes.length, 3);
    assert.equal(sides.redo, true);
    assert.match(sides.note, /mesial and distal marks of \d\d look swapped/);
    const ends = toothPlanes({ [q.fdi]: { edge: apex, apex: q.edge, m, d } }, q.fdi);
    assert.deepEqual(ends.planes, []);
    assert.equal(ends.redo, true);
    assert.match(ends.note, /biting edge and root end of \d\d look swapped/);
  }
});

test('a tooth turned in its socket: its own side marks do not name the cheek', () => {
  const turned = { ...ROW[16], m: [-29, 0, 3], d: [-21, 0, 3] }; // a quarter turn, mesial side to the cheek
  const beside = toothPlanes({ ...ROW, 16: turned }, 16);
  assert.equal(beside.sides, 'neighbours');
  assert.ok(beside.planes[3].u[0] > 0.9, 'tongue is towards the middle of the mouth');
  const alone = toothPlanes({ 16: turned }, 16);
  assert.equal(alone.planes.length, 3);
  assert.match(alone.note, /looks turned/);
});

test('teeth marked under the wrong number', () => {
  // 15 and 17 mixed up
  const order = toothPlanes({ 16: ROW[16], 15: ROW[17] }, 16);
  assert.equal(order.planes.length, 3);
  assert.match(order.note, /do not fit together/);
  // 16 clicked on the left side, further left than 25
  const flip = ([x, y, z]) => [-x, y, z];
  const left = (t) => ({ edge: flip(t.edge), apex: flip(t.apex) });
  const wrongSide = toothPlanes({ 16: { ...left(ROW[16]), m: [25, -5, 3], d: [25, 5, 3] }, 25: left(ROW[15]) }, 16);
  assert.equal(wrongSide.planes.length, 3);
  assert.equal(wrongSide.redo, true);
  assert.match(wrongSide.note, /16 and 25 are on the wrong sides/);
});

test('a missing edge or root end, marks on top of each other, a tooth lying over', () => {
  for (const marks of [{}, { 16: { edge: [0, 0, 0] } }, { 16: { apex: [0, 0, 0], m: [1, 0, 0] } }]) {
    const plan = toothPlanes(marks, 16);
    assert.deepEqual(plan.planes, []);
    assert.match(plan.note, /biting edge and root end of 16/);
  }
  assert.match(toothPlanes({ 16: { edge: [0, 0, 0], apex: [0, 0, 3] } }, 16).note, /too close/);
  const lying = toothPlanes({ 38: { edge: [22, 5, -20], apex: [22, 21, -22], m: [22, 8, -16], d: [22, 8, -26] } }, 38);
  assert.equal(lying.planes.length, 3);
  assert.match(lying.note, /too far over/);
  assert.deepEqual(wholeTeeth({ 46: ROW[15], 11: ROW[16], 12: { edge: [0, 0, 0] } }), [11, 46]);
});

test('a tooth at the edge of the scan is black outside it', () => {
  const plan = toothPlanes(MOLAR, 46);
  // the scan stops 1 mm to the patient's left of the tooth's middle
  const mid = mul(add(EDGE, APEX), 0.5);
  const vol = scan(add(mid, [-7, 0, 0]), [0.4, 0.4, 0.4], GEOS.plain.direction, () => 1400, [8, 16, 18]);
  const [across] = slices(vol, plan.planes.slice(1, 2));
  assert.equal(grey(across, 199, 100), 0);
  assert.equal(grey(across, 30, 100), 153);
  // the window is inverted, outside stays black
  const [inverted] = slices(vol, plan.planes.slice(1, 2), { invert: true });
  assert.equal(grey(inverted, 199, 100), 0);
  assert.equal(grey(inverted, 30, 100), 102);
  // stored values shifted by an offset, and "no data" voxels
  const [shifted] = slices(vol, plan.planes.slice(1, 2), { offset: 1000 });
  assert.equal(grey(shifted, 30, 100), 217);
  const [empty] = slices(vol, plan.planes.slice(1, 2), { pad: 1400 });
  assert.ok(empty.pixels.every((v) => v === 0));
});

test('the work comes in small steps', () => {
  const vol = scan([0, 0, 0], [1, 1, 1], GEOS.plain.direction, () => AIR);
  const gen = sliceSteps(vol.voxels, vol.geo, toothPlanes(MOLAR, 46).planes, WINDOW);
  let steps = 0;
  while (!gen.next().done) steps++;
  assert.equal(steps, 3 * 200 + 3 * 300);
});
