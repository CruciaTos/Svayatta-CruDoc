import test from 'node:test';
import assert from 'node:assert/strict';
import { indexToWorld, dot } from './core.js';
import { condyleAxes, sliceCondyle, restoreTmj, sidesSwapped } from './tmj.js';

function makeVolume(geo, valueAt) {
  const [nx, ny, nz] = geo.dims;
  const v = new Int16Array(nx * ny * nz);
  for (let k = 0; k < nz; k++) {
    for (let j = 0; j < ny; j++) {
      for (let i = 0; i < nx; i++) {
        v[i + nx * (j + ny * k)] = valueAt(indexToWorld([i, j, k], geo));
      }
    }
  }
  return v;
}

function geoAround(dims, spacing, direction) {
  const g = { dims, spacing, direction, origin: [0, 0, 0] };
  const mid = indexToWorld(
    dims.map((n) => (n - 1) / 2),
    g,
  );
  return { ...g, origin: mid.map((x) => -x) };
}

const COS = Math.cos(0.2);
const SIN = Math.sin(0.2);

const GEOS = {
  plain: geoAround([48, 48, 48], [0.5, 0.5, 0.5], [1, 0, 0, 0, 1, 0, 0, 0, 1]),
  flipped: geoAround([48, 48, 48], [0.5, 0.5, 0.5], [-1, 0, 0, 0, -1, 0, 0, 0, -1]),
  tilted: geoAround([52, 52, 52], [0.5, 0.5, 0.5], [1, 0, 0, 0, COS, SIN, 0, -SIN, COS]),
  anisotropic: geoAround([60, 40, 32], [0.4, 0.6, 0.75], [1, 0, 0, 0, 1, 0, 0, 0, 1]),
};

function brightPeak(slice) {
  const { width, height, data, valid } = slice;
  let wSum = 0;
  let colSum = 0;
  let rowSum = 0;
  for (let r = 0; r < height; r++) {
    for (let c = 0; c < width; c++) {
      const idx = r * width + c;
      if (!valid[idx] || data[idx] <= 200) continue;
      const w = data[idx];
      wSum += w;
      colSum += c * w;
      rowSum += r * w;
    }
  }
  assert.ok(wSum > 0, 'Expected bright marker on slice');
  return { col: colSum / wSum, row: rowSum / wSum };
}

test('condyleAxes stays orthonormal for any rotation angle', () => {
  for (const a of [-45, -20, 0, 15, 35]) {
    const { along, across, up } = condyleAxes(a);
    assert.ok(Math.abs(dot(along, along) - 1) < 1e-12);
    assert.ok(Math.abs(dot(across, across) - 1) < 1e-12);
    assert.ok(Math.abs(dot(up, up) - 1) < 1e-12);
    assert.ok(Math.abs(dot(along, across)) < 1e-12);
    assert.ok(Math.abs(dot(along, up)) < 1e-12);
    assert.ok(Math.abs(dot(across, up)) < 1e-12);
  }
});

for (const [name, geo] of Object.entries(GEOS)) {
  test(`sliceCondyle cuts orthogonal along & across planes on ${name} volume with exact L/R & A/P`, () => {
    const center = [-4, 2, 1];
    const dist3 = (p, q) => Math.hypot(p[0] - q[0], p[1] - q[1], p[2] - q[2]);

    // Marker M1 shifted +4 mm along +L (+x medial in along slice) and +3 mm +S (top):
    const voxAlong = makeVolume(geo, (p) =>
      dist3(p, [center[0] + 4, center[1], center[2] + 3]) < 1.3 ? 1200 : -200,
    );
    const sAlong = sliceCondyle(voxAlong, geo, center, {
      mode: 'along',
      angleDeg: 0,
      fovMm: 20,
      stepMm: 0.5,
    });
    assert.equal(sAlong.width, 40);
    const peakAlong = brightPeak(sAlong);
    const mid = (sAlong.width - 1) / 2;
    assert.ok(
      Math.abs((peakAlong.col - mid) * sAlong.stepMm - 4) < 0.7,
      `Expected +4 mm along (+L), got ${(peakAlong.col - mid) * sAlong.stepMm}`,
    );
    assert.ok(
      Math.abs((mid - peakAlong.row) * sAlong.stepMm - 3) < 0.7,
      `Expected +3 mm superior, got ${(mid - peakAlong.row) * sAlong.stepMm}`,
    );

    // Marker M2 shifted -4 mm along A-P (Anterior, left side of across slice) and -3 mm Inferior (bottom):
    const voxAcross = makeVolume(geo, (p) =>
      dist3(p, [center[0], center[1] - 4, center[2] - 3]) < 1.3 ? 1200 : -200,
    );
    const sAcross = sliceCondyle(voxAcross, geo, center, {
      mode: 'across',
      angleDeg: 0,
      fovMm: 20,
      stepMm: 0.5,
    });
    const peakAcross = brightPeak(sAcross);
    assert.ok(
      Math.abs((peakAcross.col - mid) * sAcross.stepMm - (-4)) < 0.7,
      `Expected -4 mm anterior, got ${(peakAcross.col - mid) * sAcross.stepMm}`,
    );
    assert.ok(
      Math.abs((peakAcross.row - mid) * sAcross.stepMm - 3) < 0.7,
      `Expected +3 mm inferior row offset, got ${(peakAcross.row - mid) * sAcross.stepMm}`,
    );

    // Verify slice planes are perpendicular
    assert.ok(Math.abs(dot(sAlong.u, sAcross.u)) < 1e-12);
    assert.ok(Math.abs(dot(sAlong.normal, sAcross.normal)) < 1e-12);
  });
}

test('angleDeg rotates the condylar long axis and offsetMm steps along the normal', () => {
  const geo = GEOS.plain;
  const angle = 25;
  const { along, across } = condyleAxes(angle);
  const center = [0, 0, 0];
  const target = [
    center[0] + along[0] * 5 + across[0] * 3,
    center[1] + along[1] * 5 + across[1] * 3,
    center[2] + 2,
  ];
  const dist3 = (p, q) => Math.hypot(p[0] - q[0], p[1] - q[1], p[2] - q[2]);
  const vox = makeVolume(geo, (p) => (dist3(p, target) < 0.9 ? 1200 : -200));

  // At offsetMm = 0, the target lies 3 mm off the plane -> should not hit > 200.
  const s0 = sliceCondyle(vox, geo, center, {
    mode: 'along',
    angleDeg: angle,
    offsetMm: 0,
    fovMm: 20,
    stepMm: 0.4,
  });
  let max0 = -Infinity;
  for (let i = 0; i < s0.data.length; i++) if (s0.valid[i]) max0 = Math.max(max0, s0.data[i]);
  assert.ok(max0 < 0, `Target 3 mm off slice should not appear at offset 0 (max=${max0})`);

  // At offsetMm = 3, the plane passes right through the target at u = +5 mm, +2 mm superior.
  const s3 = sliceCondyle(vox, geo, center, {
    mode: 'along',
    angleDeg: angle,
    offsetMm: 3,
    fovMm: 20,
    stepMm: 0.4,
  });
  const peak = brightPeak(s3);
  const mid = (s3.width - 1) / 2;
  assert.ok(Math.abs((peak.col - mid) * s3.stepMm - 5) < 0.6);
  assert.ok(Math.abs((mid - peak.row) * s3.stepMm - 2) < 0.6);
});

test('padValue and outside volume stay unvalidated with zero value', () => {
  const geo = GEOS.plain;
  const PAD = -2048;
  const vox = makeVolume(geo, (p) => (p[0] > 0 ? PAD : 400));
  const slice = sliceCondyle(vox, geo, [0, 0, 0], {
    mode: 'along',
    fovMm: 30,
    stepMm: 1,
    pad: PAD,
  });
  let seenInvalid = 0;
  for (let i = 0; i < slice.valid.length; i++) {
    if (slice.valid[i] === 0) {
      seenInvalid++;
      assert.equal(slice.data[i], 0);
    }
  }
  assert.ok(seenInvalid > 100);
  assert.equal(sliceCondyle(vox, geo, null), null);
});

test('restoreTmj restores valid points, clamps angles & offsets, and keeps unknown keys', () => {
  assert.deepEqual(restoreTmj(null), {
    right: null,
    left: null,
    rightAngle: 0,
    leftAngle: 0,
    rightOffset: 0,
    leftOffset: 0,
  });
  assert.deepEqual(
    restoreTmj({
      right: [-40, 12, 8],
      left: [40, 'bad'],
      rightAngle: -90,
      leftAngle: 80,
      rightOffset: 25,
      leftOffset: -20,
      extraTag: 42,
    }),
    {
      right: [-40, 12, 8],
      left: null,
      rightAngle: -45,
      leftAngle: 45,
      rightOffset: 15,
      leftOffset: -15,
      extraTag: 42,
    },
  );
});

test('right and left marked the wrong way round are noticed', () => {
  assert.equal(sidesSwapped([-48, 0, 0], [50, 0, 0]), false);
  assert.equal(sidesSwapped([48, 0, 0], [-50, 0, 0]), true);
  assert.equal(sidesSwapped([48, 0, 0], null), false);
});
