import test from 'node:test';
import assert from 'node:assert/strict';
import { indexToWorld } from './core.js';
import {
  levelBasis,
  sampleAtIjk,
  orthoPlane,
  projectOrtho,
  orthoToGray8,
  inspectCoverage,
  orthoMetaParams,
  restoreOrtho,
} from './ortho.js';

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

const COS = Math.cos(0.22);
const SIN = Math.sin(0.22);

const GEOS = {
  plain: geoAround([40, 40, 40], [1, 1, 1], [1, 0, 0, 0, 1, 0, 0, 0, 1]),
  flipped: geoAround([40, 40, 40], [1, 1, 1], [-1, 0, 0, 0, -1, 0, 0, 0, -1]),
  tilted: geoAround([46, 46, 46], [1, 1, 1], [1, 0, 0, 0, COS, SIN, 0, -SIN, COS]),
  anisotropic: geoAround([50, 34, 28], [0.8, 1.2, 1.5], [1, 0, 0, 0, 1, 0, 0, 0, 1]),
};

function brightPeak(proj, regionFn) {
  const { width, height, data } = proj;
  let wSum = 0;
  let colSum = 0;
  let rowSum = 0;
  for (let r = 0; r < height; r++) {
    for (let c = 0; c < width; c++) {
      if (!regionFn(c, r, width, height)) continue;
      const w = data[r * width + c];
      if (w > 0) {
        wSum += w;
        colSum += c * w;
        rowSum += r * w;
      }
    }
  }
  assert.ok(wSum > 0, 'Expected non-zero signal in region');
  return { col: colSum / wSum, row: rowSum / wSum };
}

for (const [name, geo] of Object.entries(GEOS)) {
  test(`side & front projections preserve distances, parallel rays, and R/L on ${name} volume`, () => {
    // Markers in DICOM LPS mm:
    // A: Anterior-Superior-Right  [-10, -12, +10] (patient right, anterior, top)
    // B: Posterior-Inferior-Left  [+10, +12, -10] (patient left, posterior, bottom)
    // C: Mid-depth on same (y,z) as A [+8, -12, +10] -> must overlap A in side view (parallel!)
    const dist3 = (p, q) => Math.hypot(p[0] - q[0], p[1] - q[1], p[2] - q[2]);
    const vox = makeVolume(geo, (p) => {
      if (dist3(p, [-10, -12, 10]) < 2.2) return 1200;
      if (dist3(p, [10, 12, -10]) < 2.2) return 1200;
      return -1000;
    });

    const side = projectOrtho(vox, geo, { view: 'side', air: -1000 });
    const front = projectOrtho(vox, geo, { view: 'front', air: -1000 });

    // Side: the face looks right. A (-y, +z) must be in top-right quadrant; B (+y, -z) in bottom-left.
    const sA = brightPeak(side, (c, r, w, h) => c >= w / 2 && r < h / 2);
    const sB = brightPeak(side, (c, r, w, h) => c < w / 2 && r >= h / 2);
    const sidePxDist = Math.hypot(sB.col - sA.col, sB.row - sA.row);
    const wantSideMm = Math.hypot(24, 20); // dP = 24 mm, dS = 20 mm
    assert.ok(
      Math.abs(sidePxDist * side.mmPerPx - wantSideMm) < 1.5,
      `Side distance ${sidePxDist * side.mmPerPx} vs ${wantSideMm}`,
    );

    // Front: A (-x Right, +z Top) on image LEFT-top; B (+x Left, -z Bottom) on image RIGHT-bottom.
    const fA = brightPeak(front, (c, r, w, h) => c < w / 2 && r < h / 2);
    const fB = brightPeak(front, (c, r, w, h) => c >= w / 2 && r >= h / 2);
    assert.ok(fA.col < fB.col, 'Patient right (-L) must stay on image left');
    assert.ok(fA.row < fB.row, 'Superior (+S) must stay on image top');
    const frontPxDist = Math.hypot(fB.col - fA.col, fB.row - fA.row);
    const wantFrontMm = Math.hypot(20, 20); // dL = 20 mm, dS = 20 mm
    assert.ok(
      Math.abs(frontPxDist * front.mmPerPx - wantFrontMm) < 1.5,
      `Front distance ${frontPxDist * front.mmPerPx} vs ${wantFrontMm}`,
    );

    // Parallel projection check: marker at [-8, -12, 10] and [+8, -12, 10] at different L depths
    // must project to the exact same (col, row) on side view.
    const vLeft = makeVolume(geo, (p) => (dist3(p, [-8, -12, 10]) < 2.0 ? 1200 : -1000));
    const vRight = makeVolume(geo, (p) => (dist3(p, [8, -12, 10]) < 2.0 ? 1200 : -1000));
    const pLeft = brightPeak(
      projectOrtho(vLeft, geo, { view: 'side', air: -1000 }),
      () => true,
    );
    const pRight = brightPeak(
      projectOrtho(vRight, geo, { view: 'side', air: -1000 }),
      () => true,
    );
    assert.ok(
      Math.hypot(pLeft.col - pRight.col, pLeft.row - pRight.row) < 0.75,
      'Parallel side projection must not magnify points at different L-R depths',
    );
  });
}

test('head leveling angles align tilted landmarks horizontally', () => {
  const geo = GEOS.plain;
  const deg12 = (12 * Math.PI) / 180;
  // Two points tilted +12 deg in roll (left point higher, right point lower)
  const pR = [-10 * Math.cos(deg12), 0, -10 * Math.sin(deg12)];
  const pL = [10 * Math.cos(deg12), 0, 10 * Math.sin(deg12)];
  const dist3 = (p, q) => Math.hypot(p[0] - q[0], p[1] - q[1], p[2] - q[2]);
  const vox = makeVolume(geo, (p) =>
    dist3(p, pR) < 2.2 || dist3(p, pL) < 2.2 ? 1200 : -1000,
  );

  const rawFront = projectOrtho(vox, geo, { view: 'front', roll: 0, air: -1000 });
  const rawR = brightPeak(rawFront, (c, _r, w) => c < w / 2);
  const rawL = brightPeak(rawFront, (c, _r, w) => c >= w / 2);
  assert.ok(Math.abs(rawR.row - rawL.row) > 3, 'Unleveled points should differ vertically');

  // Rotate head basis by roll = +12 to align basis.L along the tilted vector.
  const leveled = projectOrtho(vox, geo, { view: 'front', roll: -12, air: -1000 });
  const levR = brightPeak(leveled, (c, _r, w) => c < w / 2);
  const levL = brightPeak(leveled, (c, _r, w) => c >= w / 2);
  assert.ok(
    Math.abs(levR.row - levL.row) < 0.8,
    `Leveled roll rows should match: ${levR.row} vs ${levL.row}`,
  );
  // Check orthonormal basis vectors
  const b = levelBasis(-12, 5, 8);
  const dotLP = b.L[0] * b.P[0] + b.L[1] * b.P[1] + b.L[2] * b.P[2];
  const dotLS = b.L[0] * b.S[0] + b.L[1] * b.S[1] + b.L[2] * b.S[2];
  assert.ok(Math.abs(dotLP) < 1e-12 && Math.abs(dotLS) < 1e-12);
});

test('padValue is never invented and orthoToGray8 resists single metal outliers', () => {
  const geo = GEOS.plain;
  const PAD = -2048;
  // Left half of S-I (z < 0) padded with PAD; bone in z >= 0, plus one tiny metal dot.
  const vox = makeVolume(geo, (p) => {
    if (p[2] < -4) return PAD;
    if (Math.hypot(p[0], p[1], p[2] - 8) < 1.5) return 8000;
    if (Math.hypot(p[0], p[1], p[2] - 2) < 6) return 600;
    return -1000;
  });

  // Direct sampleAtIjk on padded region returns null.
  assert.equal(sampleAtIjk(vox, geo.dims, 20, 20, 2, PAD), null);

  const proj = projectOrtho(vox, geo, { view: 'side', air: -1000, pad: PAD });
  assert.equal(proj.hasEmpty, true);

  const g8 = orthoToGray8(proj);
  // Every empty ray (validCounts === 0) must stay 0 in 8-bit grayscale.
  for (let i = 0; i < proj.validCounts.length; i++) {
    if (proj.validCounts[i] === 0) assert.equal(g8.pixels[i], 0);
  }
  // Bone near z = 2 mm should still map to clear non-zero brightness even with 8000 HU dot.
  let maxRowZ2 = 0;
  const midRow = Math.floor(g8.height * 0.45);
  for (let c = 0; c < g8.width; c++) {
    maxRowZ2 = Math.max(maxRowZ2, g8.pixels[midRow * g8.width + c]);
  }
  assert.ok(maxRowZ2 > 60, `Expected readable bone gray value, got ${maxRowZ2}`);
});

test('inspectCoverage flags small FOV and boundary clipping without false positives', () => {
  const smallGeo = geoAround([32, 32, 32], [2.5, 2.5, 2.5], [1, 0, 0, 0, 1, 0, 0, 0, 1]);
  // Bone touches top (z max) and front (y min) faces of this 80 mm cube.
  const smallVox = makeVolume(smallGeo, (p) => (p[2] > 32 || p[1] < -32 ? 700 : -1000));
  const covSmall = inspectCoverage(smallVox, smallGeo, { landmarks: { bone: 300 } });
  assert.equal(covSmall.partial, true);
  assert.equal(covSmall.smallFov, true);
  assert.ok(covSmall.clippedEdges.includes('top'));
  assert.ok(covSmall.clippedEdges.includes('front'));
  assert.match(covSmall.message, /Missing parts are left blank/);

  // Large 170 mm volume with bone centered well inside faces: partial must be false.
  const bigGeo = geoAround([36, 36, 36], [5, 5, 5], [1, 0, 0, 0, 1, 0, 0, 0, 1]);
  const bigVox = makeVolume(bigGeo, (p) => (Math.hypot(p[0], p[1], p[2]) < 35 ? 600 : -1000));
  const covBig = inspectCoverage(bigVox, bigGeo, { landmarks: { bone: 300 } });
  assert.equal(covBig.partial, false);
  assert.equal(covBig.smallFov, false);
  assert.deepEqual(covBig.clippedEdges, []);
  assert.equal(covBig.message, '');

  const metaParams = orthoMetaParams({
    values: { valueOffset: 1000, padValue: -1000 },
    landmarks: { air: 0 },
  });
  assert.deepEqual(metaParams, { air: -1000, pad: -2000 });
});

test('restoreOrtho clamps angles, handles invalid input, and preserves unknown fields', () => {
  assert.deepEqual(restoreOrtho(null), { roll: 0, pitch: 0, yaw: 0 });
  assert.deepEqual(
    restoreOrtho({ roll: 99, pitch: -45, yaw: 'bad', customFlag: 'keep' }),
    { roll: 30, pitch: -30, yaw: 0, customFlag: 'keep' },
  );
  // OrthoPlane sanity: check step size and dimensions stay positive
  const plane = orthoPlane(GEOS.plain, 'front', levelBasis(0, 0, 0));
  assert.ok(plane.width > 0 && plane.height > 0 && plane.mmPerPx >= 1);
});
