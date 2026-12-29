import test from 'node:test';
import assert from 'node:assert/strict';
import { traceCanal, siteMeasure, suggestSize, findDense, sinusClearance, fitUnderSinus } from './assist.js';
import { implantReport } from './checks.js';

const lv = { air: -600, soft: 180, bone: 1100 };
// 80 x 60 x 60 voxels of 0.5 mm, identity direction, origin 0.
const geo = { dims: [80, 60, 60], spacing: [0.5, 0.5, 0.5], origin: [0, 0, 0], direction: [1, 0, 0, 0, 1, 0, 0, 0, 1] };
const N = 80 * 60 * 60;
const idx = (i, j, k) => i + 80 * (j + 60 * k);
const world = (i, j, k) => [i * 0.5, j * 0.5, k * 0.5];

// A jaw: a bone block (j 10..50, k 5..45) in soft tissue, with a dark canal
// curving through it: centre j = 30 + 8 sin(i / 25), k = 20, radius 2.5 voxels.
function jaw() {
  const v = new Int16Array(N).fill(180);
  const canal = (i) => [30 + 8 * Math.sin(i / 25), 20];
  for (let k = 0; k < 60; k++) for (let j = 0; j < 60; j++) for (let i = 0; i < 80; i++) {
    if (j >= 10 && j <= 50 && k >= 5 && k <= 45) {
      const [cj, ck] = canal(i);
      v[idx(i, j, k)] = Math.hypot(j - cj, k - ck) <= 2.5 ? 180 : 1400;
    }
  }
  return { v, canal };
}

test('traceCanal follows a curved canal inside the bone', () => {
  const { v, canal } = jaw();
  const a = world(5, canal(5)[0], 20);
  const b = world(75, canal(75)[0], 20);
  const pts = traceCanal(v, geo, a, b, lv, { stepMm: 0.5 });
  assert.ok(pts.length >= 8, `${pts.length} points`);
  for (const p of pts) {
    const i = p[0] / 0.5;
    const [cj, ck] = canal(i);
    const off = Math.hypot(p[1] / 0.5 - cj, p[2] / 0.5 - ck) * 0.5;
    assert.ok(off < 1.0, `point ${p.map((x) => x.toFixed(1))} is ${off.toFixed(2)} mm from the canal`);
  }
});

test('siteMeasure and suggestSize on a block of bone', () => {
  // Bone k 5..45 (top surface at k = 45, z = 22.5 mm); air below k < 5 except the block.
  const v = new Int16Array(N).fill(180);
  for (let k = 5; k <= 45; k++) for (let j = 22; j <= 38; j++) for (let i = 0; i < 80; i++) v[idx(i, j, k)] = 1400;
  for (let k = 0; k < 5; k++) for (let j = 0; j < 60; j++) for (let i = 0; i < 80; i++) v[idx(i, j, k)] = -1000;
  // Implant top 1 mm above the bone, pointing down; bone is 8.5 mm wide (j 22..38 = 17 voxels).
  const im = { top: [20, 15, 23.5], diameter: 4, length: 10, jaw: 'lower', tiltAP: 0, tiltLR: 0 };
  const nerve = [[0, 15, 8], [40, 15, 8]]; // canal centre at z = 8 mm, under the site
  const m = siteMeasure(v, geo, im, lv, [nerve]);
  assert.ok(Math.abs(m.crestOffset - 1) < 0.5, `crest offset ${m.crestOffset}`);
  assert.ok(Math.abs(m.widthCrest - 8.5) < 1, `width ${m.widthCrest}`);
  assert.ok(Math.abs(m.heightToNerve - (22.5 - 8 - 1.2)) < 0.6, `to nerve ${m.heightToNerve}`);
  // Width reads ~8 mm (voxel centres, on the safe side): 8 - 3 = 5.0 mm diameter.
  // Height to the canal roof ~13.5 mm, minus the 2 mm margin: longest standard 11.5 mm.
  const s = suggestSize(m, 'lower');
  assert.equal(s.diameter, 5.0);
  assert.equal(s.length, 11.5);
  assert.deepEqual(s.notes, []);
  assert.ok(suggestSize({ widthCrest: 5, widthMid: 6, heightToNerve: null }, 'lower').notes.length === 2);
});

// An upper jaw, 80 x 60 x 60 voxels of 0.5 mm: mouth air below z = 5, 1 mm of gum, a ridge
// 10 mm wide with a hard shell and soft bone inside, and the sinus above the floor.
//   floor(x)  where the bone ends (mm)      lining  mm of soft tissue on the floor
//   inside    the density of the soft bone  full    a sinus full of fluid
const CREST = 6;
function maxilla({ floor = () => 18, lining = 0, inside = 700, full = false } = {}) {
  const v = new Int16Array(N).fill(180);
  for (let k = 0; k < 60; k++) for (let j = 0; j < 60; j++) for (let i = 0; i < 80; i++) {
    const [x, y, z] = world(i, j, k);
    const top = floor(x);
    let q = 180;
    if (z < CREST - 1) q = -600;
    else if (z >= CREST && z <= top && y >= 10 && y <= 20) {
      const shell = z < CREST + 1 || z > top - 1 || y < 11 || y > 19;
      q = shell ? 1400 : inside;
    } else if (z > top + lining && !full) q = -600;
    v[idx(i, j, k)] = q;
  }
  return v;
}
const upper = (patch = {}) => ({ top: [20, 15, CREST], diameter: 4, length: 10, jaw: 'upper', tiltAP: 0, tiltLR: 0, ...patch });
const near = (a, b, tol, what = '') => assert.ok(a != null && Math.abs(a - b) <= tol, `${what} ${a} is not ${b}`);
const checksOf = (v, im, nerves = []) => implantReport({ implants: [im], nerves, voxels: v, geo, lv }, 0).items;
const sinusOf = (v, im, nerves) => checksOf(v, im, nerves).find((x) => x.key === 'sinus');
const levelOf = (v, im) => sinusOf(v, im).level;

test('sinus: the bone left above an upper implant, and its colour', () => {
  const v = maxilla(); // 12 mm of bone
  near(sinusClearance(v, geo, upper(), lv), 2, 0.5, '10 mm implant');
  near(sinusClearance(v, geo, upper({ length: 14 }), lv), -2, 0.5, '14 mm implant');
  assert.equal(levelOf(v, upper()), 'safe');
  assert.equal(levelOf(v, upper({ length: 11.5 })), 'close');
  assert.equal(levelOf(v, upper({ length: 14 })), 'danger');
  // The same when the top was placed a little above the gum, or below the crest.
  near(sinusClearance(v, geo, upper({ top: [20, 15, 3] }), lv), 5, 0.5);
  near(sinusClearance(v, geo, upper({ top: [20, 15, 8] }), lv), 0, 0.5);
});

test('sinus: a traced lower nerve never makes an upper implant safe', () => {
  const v = maxilla();
  const nerve = [[0, 15, -30], [40, 15, -30]];
  assert.equal(implantReport({ implants: [upper({ length: 14 })], nerves: [nerve], voxels: v, geo, lv }, 0).level, 'danger');
  assert.equal(sinusOf(v, upper({ length: 14 }), [nerve]).word, 'goes into the sinus or nose');
  // Close to the floor without going through it.
  assert.equal(sinusOf(v, upper({ length: 11.8 }), [nerve]).word, 'too close');
  // Nor before the scan has loaded.
  const early = sinusOf(null, upper(), [nerve]);
  assert.deepEqual([early.mm, early.level, early.why], [null, 'unknown', 'the scan is still loading']);
  // The lower jaw is checked as before.
  assert.deepEqual(checksOf(null, upper({ jaw: 'lower', top: [20, 15, -10] }), [nerve]).map((x) => x.key), ['nerve', 'root']);
});

test('sinus: a swollen lining is not room for the implant', () => {
  const v = maxilla({ lining: 6 });
  near(sinusClearance(v, geo, upper(), lv), 2, 0.5);
  near(siteMeasure(v, geo, upper(), lv).heightToFloor, 12, 0.6);
  assert.equal(levelOf(v, upper({ length: 14 })), 'danger');
});

test('sinus: a sloping floor is met by the edge of the implant first', () => {
  // The floor falls 1 mm per mm: 18 at the axis, 16 at the edge of a 4 mm implant.
  const v = maxilla({ floor: (x) => 18 - (x - 20) });
  near(sinusClearance(v, geo, upper(), lv), 0, 0.6);
  assert.equal(levelOf(v, upper()), 'danger');
});

test('sinus: a pocket of the sinus beside the implant counts', () => {
  // Deep bone over the implant, but the floor drops 0.5 mm from its side.
  const v = maxilla({ floor: (x) => (x > 22.4 ? 12 : 27) });
  const mm = sinusClearance(v, geo, upper(), lv);
  assert.ok(mm > 0 && mm < 1, `${mm}`);
  assert.notEqual(levelOf(v, upper()), 'safe');
});

test('sinus: a floor that cannot be found is not checked, never safe', () => {
  const unknown = (v, im = upper()) => {
    assert.equal(sinusClearance(v, geo, im, lv), null);
    assert.equal(levelOf(v, im), 'unknown');
  };
  unknown(maxilla({ full: true })); // full of fluid: no air to tell the sinus by
  unknown(maxilla({ inside: 250 })); // bone too soft to tell from no bone
  unknown(new Int16Array(N).fill(180)); // no bone at all
  unknown(maxilla(), upper({ top: [20, 15, 22] })); // already inside the sinus
  // Fluid with bone and air above it (the eye socket's floor) is not the sinus floor.
  const v = maxilla({ full: true });
  for (let k = 50; k < 60; k++) for (let j = 0; j < 60; j++) for (let i = 0; i < 80; i++) v[idx(i, j, k)] = k < 53 ? 1400 : -600;
  unknown(v);
});

test('sinus: a lower tooth across the bite is not taken for the ridge', () => {
  const v = maxilla();
  for (let k = 0; k < 6; k++) for (let j = 24; j < 36; j++) for (let i = 34; i < 46; i++) v[idx(i, j, k)] = 2500;
  near(sinusClearance(v, geo, upper(), lv), 2, 0.5);
  near(siteMeasure(v, geo, upper(), lv).crestOffset, 0, 0.5);
});

test('sinus: the suggested length keeps its margin over the whole implant', () => {
  const v = maxilla({ floor: (x) => 18 - (x - 20) });
  const im = upper({ length: 11.5 });
  const length = fitUnderSinus(v, geo, im, lv);
  assert.ok(length < 11.5);
  assert.ok(sinusClearance(v, geo, { ...im, length }, lv) >= 1, `${length}`);
  // Nothing to say: the length stays.
  assert.equal(fitUnderSinus(maxilla({ full: true }), geo, im, lv), 11.5);
  const s = suggestSize({ widthCrest: 9, widthMid: 9, heightToFloor: 12 }, 'upper');
  assert.equal(s.length, 10); // 11.5 would leave 0.5 mm
});

test('sinus: a tilted implant is measured along its own axis', () => {
  const v = maxilla();
  const straight = sinusClearance(v, geo, upper({ length: 11 }), lv);
  const tilted = sinusClearance(v, geo, upper({ length: 11, tiltLR: 25 }), lv);
  assert.ok(tilted != null && tilted > straight - 1 && tilted < 3, `${straight} ${tilted}`);
});

test('findDense boxes two metal objects', () => {
  const v = new Int16Array(N).fill(180);
  for (let k = 10; k < 20; k++) for (let j = 10; j < 14; j++) for (let i = 10; i < 14; i++) v[idx(i, j, k)] = 6000;
  for (let k = 40; k < 44; k++) for (let j = 40; j < 50; j++) for (let i = 50; i < 70; i++) v[idx(i, j, k)] = 6000;
  const boxes = findDense(v, geo, 5000, { minMm3: 0.5 });
  assert.equal(boxes.length, 2);
  const big = boxes[0];
  assert.ok(Math.abs(big.sizeMm[0] - 10) < 0.6 && Math.abs(big.sizeMm[1] - 5) < 0.6 && Math.abs(big.sizeMm[2] - 2) < 0.6, JSON.stringify(big.sizeMm));
  assert.equal(findDense(new Int16Array(N), geo, 5000).length, 0);
});
