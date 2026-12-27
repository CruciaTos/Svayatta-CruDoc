import test from 'node:test';
import assert from 'node:assert/strict';
import { fillAirway, cropMask, areaAt, areaColor, defaultLimit, airwayLines } from './airway.js';
import { indexToWorld } from './core.js';

const run = (gen) => {
  let r = gen.next();
  while (!r.done) r = gen.next();
  return r.value;
};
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
const c = Math.cos(0.25);
const s = Math.sin(0.25);
const GEOS = {
  plain: geoAround([80, 80, 120], [0.4, 0.4, 0.3], [1, 0, 0, 0, 1, 0, 0, 0, 1]),
  flipped: geoAround([80, 80, 120], [0.4, 0.4, 0.3], [-1, 0, 0, 0, -1, 0, 0, 0, -1]),
  tilted: geoAround([90, 90, 130], [0.4, 0.4, 0.3], [1, 0, 0, 0, c, s, 0, -s, c]),
  anisotropic: geoAround([120, 60, 51], [0.25, 0.5, 0.8], [1, 0, 0, 0, 1, 0, 0, 0, 1]),
};
// An upright tube: radius 6 mm, narrowing to 3 mm between z = 2 and 5.
const radius = (z) => (z > 2 && z < 5 ? 3 : 6);
const tube = (p) => (Math.hypot(p[0], p[1]) < radius(p[2]) ? -1000 : 40);
const TRUE_MM3 = Math.PI * (36 * 17 + 9 * 3); // levels -10 to 10
const opts = { top: 10, bottom: -10, seed: [0, 0, -5], limit: -500 };
const near = (got, want, share) => assert.ok(Math.abs(got - want) / want < share, `${got} vs ${want}`);

for (const [name, geo] of Object.entries(GEOS)) {
  test(`airway volume and smallest area on a ${name} volume`, () => {
    const r = run(fillAirway(volume(geo, tube), geo, opts));
    assert.equal(r.error, undefined);
    near(r.volumeMm3, TRUE_MM3, 0.03);
    near(r.min.mm2, Math.PI * 9, 0.08);
    assert.ok(r.min.z > 2 && r.min.z < 5, `min at ${r.min.z}`);
    near(areaAt(r, -5), Math.PI * 36, 0.04);
    assert.ok(Math.hypot(r.min.centre[0], r.min.centre[1]) < 0.3);
  });
}

test('a coarser fill on a big volume gives the same answer', () => {
  const geo = GEOS.plain;
  const r = run(fillAirway(volume(geo, tube), geo, { ...opts, maxCells: 120000 }));
  assert.equal(r.geo.spacing[0], 0.8);
  near(r.volumeMm3, TRUE_MM3, 0.08);
});

test('a leak to the edge of the scan gives no number', () => {
  const geo = GEOS.plain;
  const side = volume(geo, (p) => (Math.abs(p[1]) < 1 && p[0] > 0 && Math.abs(p[2]) < 1 ? -1000 : tube(p)));
  assert.deepEqual(run(fillAirway(side, geo, opts)), { error: 'leak' });
  // A level beyond the scan: the airway runs out of it.
  assert.deepEqual(run(fillAirway(volume(geo, tube), geo, { ...opts, top: 40 })), { error: 'leak' });
});

test('an airway closed between the levels gives no number', () => {
  for (const geo of Object.values(GEOS)) {
    const shut = volume(geo, (p) => (p[2] > 2 && p[2] < 4 ? 40 : tube(p)));
    assert.deepEqual(run(fillAirway(shut, geo, opts)), { error: 'closed' });
    assert.deepEqual(run(fillAirway(shut, geo, { ...opts, seed: [0, 0, 7] })), { error: 'closed' });
  }
});

test('padding that does not read as air is an edge of the scan too', () => {
  const geo = GEOS.plain;
  const vox = volume(geo, (p) => (p[0] > 4 ? 0 : tube(p)));
  assert.deepEqual(run(fillAirway(vox, geo, { ...opts, pad: 0 })), { error: 'leak' });
});

test('bad inputs say which', () => {
  const geo = GEOS.plain;
  const vox = volume(geo, tube);
  assert.deepEqual(run(fillAirway(vox, geo, { ...opts, seed: [9, 9, -5] })), { error: 'seed' });
  assert.deepEqual(run(fillAirway(vox, geo, { ...opts, seed: [0, 0, 15] })), { error: 'seed' });
  assert.deepEqual(run(fillAirway(vox, geo, { ...opts, top: -10 })), { error: 'levels' });
});

test('mesh grid, limit, colours and words', () => {
  const geo = GEOS.plain;
  const r = run(fillAirway(volume(geo, tube), geo, opts));
  const m = cropMask(r);
  assert.equal(m.grid.length, m.dims[0] * m.dims[1] * m.dims[2]);
  assert.equal(m.grid[0], 0);
  assert.equal(m.grid.reduce((a, b) => a + b, 0), Math.round(r.volumeMm3 / (0.4 * 0.4 * 0.3)));
  assert.equal(defaultLimit({ air: -1000, soft: 40 }), -480);
  assert.deepEqual(areaColor(0, 0, 1), [214, 255, 246]);
  assert.deepEqual(areaColor(1, 0, 1), [20, 86, 150]);
  assert.match(airwayLines(r)[0], /^Volume 2\.\d cm³$/);
  assert.match(airwayLines(r)[1], /^Smallest area \d+ mm², \d+\.\d mm below the top level$/);
});
