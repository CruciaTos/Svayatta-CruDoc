import test from 'node:test';
import assert from 'node:assert/strict';
import { nerveCheck, sinusGap, implantGap, markedRootGap, toothGap, toothCloud, implantReport, levelOf, KEEP } from './checks.js';
import { indexToWorld } from './core.js';

const lv = { air: -1000, soft: 0, bone: 1000, teeth: 2000 };

// A volume made from the world position of each voxel, so tilt and flips do not matter.
function volume(geo, valueAt) {
  const [nx, ny, nz] = geo.dims;
  const v = new Int16Array(nx * ny * nz);
  for (let k = 0; k < nz; k++) for (let j = 0; j < ny; j++) for (let i = 0; i < nx; i++) v[i + nx * (j + ny * k)] = valueAt(indexToWorld([i, j, k], geo));
  return v;
}
function geoAround(dims, spacing, direction) {
  const g = { dims, spacing, direction, origin: [0, 0, 0] };
  const mid = indexToWorld(dims.map((n) => (n - 1) / 2), g);
  return { ...g, origin: mid.map((x) => -x) };
}
const c = Math.cos(0.3);
const s = Math.sin(0.3);
const GEOS = {
  plain: geoAround([81, 81, 121], [0.3, 0.3, 0.25], [1, 0, 0, 0, 1, 0, 0, 0, 1]),
  flipped: geoAround([81, 81, 121], [0.3, 0.3, 0.25], [-1, 0, 0, 0, 1, 0, 0, 0, -1]),
  tilted: geoAround([91, 91, 131], [0.3, 0.3, 0.25], [1, 0, 0, 0, c, s, 0, -s, c]),
  anisotropic: geoAround([91, 65, 55], [0.25, 0.4, 0.7], [1, 0, 0, 0, 1, 0, 0, 0, 1]),
};
const upper = (top, length = 10, diameter = 4) => ({ top, length, diameter, jaw: 'upper', tiltAP: 0, tiltLR: 0 });

for (const [name, geo] of Object.entries(GEOS)) {
  test(`sinus gap on a ${name} volume`, () => {
    // Mouth below z = -6, bone from -6 to 6, sinus above 6.
    const vox = volume(geo, (p) => (p[2] < -6 || p[2] > 6 ? -1000 : 1500));
    const gap = sinusGap(vox, geo, upper([0, 0, -6], 8), lv);
    assert.ok(Math.abs(gap - 4) < 0.5, `gap ${gap}`);
    const through = sinusGap(vox, geo, upper([0, 0, -6], 14), lv);
    assert.ok(Math.abs(through + 2) < 0.5, `through ${through}`);
  });
}

test('sinus gap takes the lowest part of a sloping floor under the rim', () => {
  const geo = GEOS.plain;
  const vox = volume(geo, (p) => (p[2] < -6 || p[2] > 6 + p[0] ? -1000 : 1500));
  const gap = sinusGap(vox, geo, upper([0, 0, -6], 8, 4), lv);
  // 2 mm straight up from the rim (floor at z = 4 under x = -2), 1.4 mm to the slope beside it.
  assert.ok(Math.abs(gap - Math.SQRT2) < 0.3, `gap ${gap}`);
});

test('sinus gap stops at the bony floor, not at the air above a swollen lining', () => {
  const geo = GEOS.plain;
  // Bone to z = 2, 5 mm of soft tissue on the floor, then air.
  const vox = volume(geo, (p) => (p[2] < -6 || p[2] > 7 ? -1000 : p[2] > 2 ? 0 : 1500));
  const through = sinusGap(vox, geo, upper([0, 0, -6], 10), lv);
  assert.ok(Math.abs(through + 2) < 0.5, `through ${through}`);
});

test('a canal on the other side, or one that stops in front, is not a check', () => {
  const im = { top: [-25, 20, 0], length: 10, diameter: 4, jaw: 'lower', tiltAP: 0, tiltLR: 0 };
  const canal = (x, from, to, z = -16) => [[x, from, z], [x, (from + to) / 2, z], [x, to, z]];
  assert.equal(nerveCheck(im, [[], canal(25, 0, 40)]).mm, null);
  assert.equal(nerveCheck(im, [canal(-25, -10, 12), canal(25, 0, 40)]).mm, null); // stops in front
  assert.ok(Math.abs(nerveCheck(im, [canal(-25, 0, 40), canal(25, 0, 40)]).mm - 2.8) < 0.05);
  // Too close is said even beside the end of the trace, and in front of the canal the distance counts.
  assert.ok(nerveCheck(im, [canal(-25, -10, 17, -10), []]).mm < 2);
  assert.ok(nerveCheck({ ...im, top: [-25, -5, 0] }, [canal(-25, 0, 40), []]).mm > 2);
  const far = implantReport({ implants: [im], nerves: [[], canal(25, 0, 40)], roots: [], teeth: [] }, 0);
  assert.deepEqual([far.level, far.items[0].level, far.items[0].mm], ['unknown', 'unknown', null]);
});

test('a broken saved implant reads unknown', () => {
  const r = implantReport({ implants: [{ top: [0, 0, 0], jaw: 'lower' }], nerves: [[[0, -5, -10], [0, 5, -10]], []], roots: [[3, 0, 0]], teeth: [] }, 0);
  assert.ok(r.items.every((i) => i.level === 'unknown' && i.mm === null));
  assert.equal(r.level, 'unknown');
});

test('sinus gap ignores the opposing jaw behind the implant top', () => {
  const geo = GEOS.plain;
  // Lower jaw below z = -9, the open mouth to -6, the upper jaw to 6, sinus above.
  const vox = volume(geo, (p) => (p[2] < -9 ? 1500 : p[2] < -6 || p[2] > 6 ? -1000 : 1500));
  const gap = sinusGap(vox, geo, upper([0, 0, -6], 8), lv);
  assert.ok(Math.abs(gap - 4) < 0.5, `gap ${gap}`);
});

test('sinus gap is unknown with no floor in the scan or no bone', () => {
  const geo = GEOS.plain;
  assert.equal(sinusGap(volume(geo, (p) => (p[2] < -6 ? -1000 : 1500)), geo, upper([0, 0, -6]), lv), null);
  assert.equal(sinusGap(volume(geo, () => -1000), geo, upper([0, 0, -6]), lv), null);
});

test('spacing between implants and to marked roots and tooth parts', () => {
  const a = { top: [0, 0, 0], length: 10, diameter: 4, jaw: 'lower', tiltAP: 0, tiltLR: 0 };
  const b = { ...a, top: [6, 0, 0] };
  assert.ok(Math.abs(implantGap(a, b) - 2) < 1e-9);
  assert.ok(Math.abs(markedRootGap(a, [[3, 0, -5]]) - 1) < 1e-9);
  assert.equal(markedRootGap(a, [[30, 0, -5]]), null); // another site
  assert.equal(markedRootGap(a, []), null);
  const cloud = toothCloud(new Float32Array([3.5, 0, -5, 4, 0, -5]));
  const far = toothCloud(new Float32Array([40, 0, 0]));
  assert.ok(Math.abs(toothGap(a, [far, cloud]) - 1.5) < 1e-6);
  assert.equal(toothGap(a, []), null);
  assert.deepEqual([levelOf(null, 3), levelOf(-0.1, 3), levelOf(2.9, 3), levelOf(3, 3)], ['unknown', 'danger', 'close', 'safe']);
  assert.deepEqual(KEEP, { sinus: 1, implant: 3, root: 1.5 });
});

test('a report never reads safe when the jaw check is missing', () => {
  const a = { top: [0, 0, 0], length: 10, diameter: 4, jaw: 'lower', tiltAP: 0, tiltLR: 0 };
  const base = { implants: [a], nerves: [[], []], roots: [], teeth: [] };
  const r = implantReport(base, 0);
  assert.equal(r.level, 'unknown');
  assert.deepEqual(r.items.map((i) => [i.key, i.level]), [['nerve', 'unknown'], ['root', 'unknown']]);
  const nerves = [[[15, -5, -10], [15, 5, -10]], []];
  assert.equal(implantReport({ ...base, nerves }, 0).level, 'unknown'); // roots not marked
  const all = implantReport({ ...base, nerves, roots: [[6, 0, -5]] }, 0);
  assert.equal(all.level, 'safe');
  assert.ok(all.items.every((i) => !/safe/.test(i.word)));
  assert.equal(implantReport({ ...base, implants: [{ ...a, jaw: 'upper' }] }, 0).level, 'unknown');
  const two = implantReport({ ...base, implants: [a, { ...a, top: [5, 0, 0] }] }, 0);
  assert.equal(two.level, 'close');
  assert.equal(two.items.find((i) => i.key === 'implant').word, 'close: keep 3 mm');
});
