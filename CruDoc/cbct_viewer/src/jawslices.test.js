import test from 'node:test';
import assert from 'node:assert/strict';
import { indexToWorld, add, mul, sub, dot } from './core.js';
import { runSync } from './steps.js';
import { sliceSteps } from './toothslices.js';
import { FRONT, MOLARS, estimated, toothSet, jawPlanes, midlinePoint } from './jawslices.js';

const geo = { dims: [200, 200, 200], spacing: [0.5, 0.5, 0.5], direction: [1, 0, 0, 0, 1, 0, 0, 0, 1], origin: [-50, -50, -50] };

// A horseshoe open to the back, the patient's right (-x) end first, at height 0.
const horseshoe = Array.from({ length: 81 }, (_, i) => {
  const x = -30 + i * 0.75;
  return [x, -30 + (x * x) / 25, 0];
});

// a lower tooth: biting edge up, mesial towards the midline
const tooth = (x, y, towardsMidline) => ({ edge: [x, y, 2], apex: [x, y, -14], m: [x + towardsMidline * 3, y, 0], d: [x - towardsMidline * 3, y, 0] });

test('tooth sets: only marked teeth, the rest named, sides of the patient kept', () => {
  const teeth = { marks: { 31: tooth(3, -30, -1), 41: tooth(-3, -30, 1), 43: tooth(-12, -26, 1), 36: { edge: [24, -8, 2] } }, missing: [46] };
  const front = toothSet(teeth, FRONT);
  assert.deepEqual(front.rows.map((r) => r.map((p) => p.fdi)), [[], [43, 41, 31]]);
  assert.deepEqual(front.rows[1][1].letters, { left: 'Cheek', right: 'Tongue', top: 'Crown', bottom: 'Root' });
  // the picture's right is the tongue: back for a lower front tooth
  assert.ok(front.rows[1][1].u[1] > 0.9);
  assert.ok(front.notes.some((n) => n === 'Not marked: 13, 12, 11, 21, 22, 23, 42, 32, 33.'));
  const molars = toothSet(teeth, MOLARS);
  assert.equal(molars.count, 0); // 36 has no root end
  assert.ok(molars.notes.includes('Marked as not there: 46.'));
  assert.ok(molars.notes.some((n) => n.startsWith('Not marked:') && n.includes('36')));
});

test('tooth sets: swapped marks refuse, estimated sides are starred', () => {
  const swapped = toothSet({ marks: { 31: tooth(3, -30, 1), 41: tooth(-3, -30, -1) } }, FRONT);
  assert.equal(swapped.count, 0);
  assert.ok(swapped.notes.some((n) => /swapped/.test(n)));
  const bare = ({ edge, apex }) => ({ edge, apex });
  const guessed = toothSet({ marks: { 31: bare(tooth(3, -30, -1)), 41: bare(tooth(-3, -30, 1)) } }, FRONT);
  assert.deepEqual(guessed.rows[1].map((p) => p.name), ['41 *', '31 *']);
  assert.ok(guessed.notes.includes(estimated));
});

test('jaw sections: numbered from the patient right when the midline is not marked', () => {
  const { planes, notes } = jawPlanes(horseshoe, geo, 'upper');
  assert.equal(planes.length, 5);
  assert.deepEqual(planes.map((p) => p.name), ['Section 1', 'Section 2', 'Section 3', 'Section 4', 'Section 5']);
  assert.ok(notes.some((n) => /midline not marked/.test(n)));
  assert.ok(planes[0].centre[0] < 0 && planes[4].centre[0] > 0);
  const gaps = planes.slice(1).map((p, i) => p.s - planes[i].s);
  for (const g of gaps) assert.ok(Math.abs(g - gaps[0]) < 1e-6, `uneven: ${gaps}`);
  // cheek on the picture's left: u points into the mouth, on either side and at the front
  for (const p of planes) assert.ok(dot(p.u, sub([0, 0, p.centre[2]], p.centre)) > 0, p.name);
  assert.deepEqual(planes[0].letters, { left: 'Cheek', right: 'Tongue', top: 'Up', bottom: 'Down' });
});

test('jaw sections: mm from the midline with the patient side, from marks or the midline point', () => {
  const marks = { 11: { edge: [-4, -29, 1], apex: [-4, -29, 20] }, 21: { edge: [4, -29, 1], apex: [4, -29, 20] } };
  const names = jawPlanes(horseshoe, geo, 'upper', { marks }).planes.map((p) => p.name);
  assert.equal(names[2], 'At the midline');
  assert.match(names[0], /^\d+ mm right of midline$/);
  assert.match(names[4], /^\d+ mm left of midline$/);
  assert.equal(parseInt(names[0], 10), parseInt(names[4], 10));
  // the lower jaw has no central teeth marked: it is numbered, not borrowed from the upper
  assert.equal(jawPlanes(horseshoe, geo, 'lower', { marks }).planes[0].name, 'Section 1');
  // an off-centre lower midline point makes the two sides unequal
  const low = jawPlanes(horseshoe, geo, 'lower', { bitePoints: { LM: [6, -28.6, 0] } }).planes.map((p) => parseInt(p.name, 10));
  assert.ok(low[0] > low[4] + 8, `${low}`);
  // the same curve handed over from the left end still names the patient's sides rightly
  const back = jawPlanes([...horseshoe].reverse(), geo, 'upper', { marks }).planes;
  assert.deepEqual(back.map((p) => p.name), names);
  assert.ok(back[0].centre[0] < 0);
  // a midline point far from the arch is not used
  assert.equal(jawPlanes(horseshoe, geo, 'upper', { bitePoints: { UM: [0, 20, 0] } }).planes[0].name, 'Section 1');
  assert.equal(midlinePoint('upper', { 11: marks[11] }), null);
});

test('jaw sections: the window follows the bite level of each jaw', () => {
  const marks = { 11: { edge: [-4, -29, 5] }, 41: { edge: [-3, -29, 1] } };
  const up = jawPlanes(horseshoe, geo, 'upper', { marks }).planes[0];
  const low = jawPlanes(horseshoe, geo, 'lower', { marks }).planes[0];
  // 46 mm tall, 6 mm of it past the bite
  assert.ok(Math.abs(up.centre[2] - (5 + 17)) < 1e-6);
  assert.ok(Math.abs(low.centre[2] - (1 - 17)) < 1e-6);
});

test('jaw sections: a nearly straight curve does not claim cheek or tongue', () => {
  const straight = Array.from({ length: 41 }, (_, i) => [-25 + i * 0.5, -20 + i * 0.02, 0]);
  const { planes, notes } = jawPlanes(straight, geo, 'lower');
  assert.ok(['F', 'B'].includes(planes[0].letters.left) && planes[0].letters.left !== planes[0].letters.right);
  assert.ok(notes.some((n) => /cheek and tongue/.test(n)));
  assert.equal(jawPlanes([], geo, 'lower').planes.length, 0);
});

test('jaw sections: cut at true size, with the right things at the right sides', () => {
  // asymmetric: a bright block on the cheek side of the right back of the arch only, above the arch
  const voxels = new Int16Array(200 * 200 * 200).fill(-1000);
  const { planes } = jawPlanes(horseshoe, geo, 'upper');
  const p = planes[0];
  const out = mul(p.u, -1);
  const at = add(add([p.centre[0], p.centre[1], 10], mul(out, 6)), [0, 0, 0]);
  for (let k = 0; k < 200; k++) for (let j = 0; j < 200; j++) for (let i = 0; i < 200; i++) {
    const d = sub(indexToWorld([i, j, k], geo), at);
    if (Math.hypot(...d) <= 2) voxels[i + 200 * (j + 200 * k)] = 3000;
  }
  const [right, left] = runSync(sliceSteps(voxels, geo, [planes[0], planes[4]], { low: -1000, high: 3000 }));
  let n = 0, x = 0, y = 0;
  for (let row = 0; row < right.height; row++) for (let col = 0; col < right.width; col++) {
    if (right.pixels[row * right.width + col] > 200) { n++; x += col; y += row; }
  }
  const fromCentre = [(x / n - (right.width - 1) / 2) * right.mmPerPixel, (y / n - (right.height - 1) / 2) * right.mmPerPixel];
  assert.ok(Math.abs(fromCentre[0] + 6) < 0.6, `cheek side 6 mm: ${fromCentre[0]}`);
  assert.ok(Math.abs(fromCentre[1] - (p.centre[2] - 10)) < 0.6, `height: ${fromCentre[1]}`);
  assert.equal(Math.round(Math.sqrt((4 * n * right.mmPerPixel ** 2) / Math.PI)), 4); // a 4 mm ball
  assert.ok(left.pixels.every((v) => v === 0), 'nothing on the other side');
});
