// node --test "src/join.test.js"
import test from 'node:test';
import assert from 'node:assert/strict';
import {
  MIN_POINT_GAP_MM,
  boundsUnitHint,
  pairScaleWarning,
  rigidFit,
  applyTransform,
  isProperRotation,
  det3,
  buildBvh,
  pickMeshRay,
  sliceMeshPlane,
  facing,
  surfaceShare,
  restoreMouthScan,
} from './join.js';
import { indexToWorld, dot, sub } from './core.js';
import { smoothNormals } from './mesh/parse.js';

const near = (a, b, tol = 1e-5) => assert.ok(Math.abs(a - b) <= tol, `${a} vs ${b}`);
const dist = (a, b) => Math.hypot(a[0] - b[0], a[1] - b[1], a[2] - b[2]);

// Rodrigues' rotation matrix for unit axis `u` and angle `theta` (radians).
function rotAxis(u, theta) {
  const l = Math.hypot(...u) || 1;
  const x = u[0] / l, y = u[1] / l, z = u[2] / l;
  const c = Math.cos(theta), s = Math.sin(theta), k = 1 - c;
  return [
    c + x * x * k, x * y * k - z * s, x * z * k + y * s,
    y * x * k + z * s, c + y * y * k, y * z * k - x * s,
    z * x * k - y * s, z * y * k + x * s, c + z * z * k,
  ];
}

// Deterministic PRNG for reproducible noise tests.
function prng(seed = 42) {
  let s = seed >>> 0;
  return () => {
    s = (1664525 * s + 1013904223) >>> 0;
    return s / 4294967296 - 0.5;
  };
}

const ARCH_PTS = [
  [-24, -4, 0],
  [24, -4, 0],
  [-16, -18, 2],
  [16, -18, 2],
  [0, -24, -1],
  [20, 6, 3],
];

test('rigidFit recovers exact 3D rotation and translation across 3 to 6 points', () => {
  const trueTr = { r: rotAxis([1, -2, 1.5], 1.85), t: [14.5, -27.2, 8.1] };
  assert.ok(isProperRotation(trueTr.r));

  for (const n of [3, 4, 5, 6]) {
    const pairs = ARCH_PTS.slice(0, n).map((p) => ({ scan: p, cbct: applyTransform(trueTr, p) }));
    const res = rigidFit(pairs);
    assert.equal(res.ok, true);
    assert.ok(isProperRotation(res.transform.r));
    near(det3(res.transform.r), 1, 1e-9);
    near(res.meanGap, 0, 1e-6);
    near(res.maxGap, 0, 1e-6);
    for (let k = 0; k < 9; k++) near(res.transform.r[k], trueTr.r[k], 1e-6);
    for (let k = 0; k < 3; k++) near(res.transform.t[k], trueTr.t[k], 1e-6);
  }
});

test('rigidFit handles known transforms with noise accurately', () => {
  const rand = prng(7);
  const trueTr = { r: rotAxis([0.3, 0.9, -0.4], 0.72), t: [-11, 18.5, -4.2] };
  const pairs = ARCH_PTS.map((p) => {
    const q = applyTransform(trueTr, p);
    return { scan: p, cbct: [q[0] + rand() * 0.4, q[1] + rand() * 0.4, q[2] + rand() * 0.4] };
  });
  const res = rigidFit(pairs);
  assert.equal(res.ok, true);
  assert.ok(isProperRotation(res.transform.r));
  assert.ok(res.meanGap < 0.35 && res.maxGap < 0.6, `gaps ${res.meanGap} / ${res.maxGap}`);
  for (let i = 0; i < pairs.length; i++) {
    near(dist(applyTransform(res.transform, pairs[i].scan), pairs[i].cbct), res.errors[i], 1e-9);
  }
  const avg = res.errors.reduce((a, b) => a + b, 0) / res.errors.length;
  near(res.meanGap, avg, 1e-9);
  near(res.maxGap, Math.max(...res.errors), 1e-9);
});

test('points that do not match are refused, with the worst one named', () => {
  const tr = { r: rotAxis([0, 0, 1], 0.5), t: [5, -10, 2] };
  const scrambled = [
    { scan: ARCH_PTS[0], cbct: applyTransform(tr, ARCH_PTS[1]) },
    { scan: ARCH_PTS[1], cbct: applyTransform(tr, ARCH_PTS[2]) },
    { scan: ARCH_PTS[2], cbct: applyTransform(tr, ARCH_PTS[3]) },
    { scan: ARCH_PTS[3], cbct: applyTransform(tr, ARCH_PTS[0]) },
  ];
  const res = rigidFit(scrambled);
  assert.equal(res.ok, false);
  assert.equal(res.reason, 'poor');
  assert.equal(res.transform, undefined);

  // One wrong point out of five, with an unfinished pair before it: its own number is said.
  const pairs = ARCH_PTS.slice(0, 5).map((p) => ({ scan: p, cbct: applyTransform(tr, p) }));
  pairs[3].cbct = applyTransform(tr, [16, -8, 14]);
  const one = rigidFit([{ scan: [0, 0, 0], cbct: null }, ...pairs]);
  assert.equal(one.reason, 'poor');
  assert.match(one.message, /point 5 is \d+\.\d mm off/);
});

test('points that only fit as a mirror image are refused', () => {
  // Points with real depth, one side mirrored.
  const deep = [[-24, -4, 0], [24, -4, 0], [0, -24, 0], [14, -16, 12]];
  const res = rigidFit(deep.map((p) => ({ scan: p, cbct: [-p[0], p[1], p[2]] })));
  assert.equal(res.ok, false);
  assert.equal(res.reason, 'mirrored');
});

// Upper teeth as one smooth ridge along the arch: gum side open at the top (z = 6),
// biting edge at z = -4. Points and outward triangles.
function ridgeMesh(inside = false) {
  const nu = 120;
  const nv = 24;
  const positions = new Float32Array(nu * nv * 3);
  for (let i = 0; i < nu; i++) {
    const t = -1.2 + (i / (nu - 1)) * 2.4;
    const c = [25 * Math.sin(t), -20 * Math.cos(t)];
    const d = [25 * Math.cos(t), 20 * Math.sin(t)];
    const l = Math.hypot(...d);
    for (let j = 0; j < nv; j++) {
      const a = (j / (nv - 1)) * Math.PI;
      const side = 4 * Math.cos(a);
      positions.set([c[0] + (d[1] / l) * side, c[1] - (d[0] / l) * side, 6 - 10 * Math.sin(a)], (i * nv + j) * 3);
    }
  }
  const idx = [];
  for (let i = 0; i < nu - 1; i++) for (let j = 0; j < nv - 1; j++) {
    const a = i * nv + j;
    const q = [a, a + nv, a + nv + 1, a, a + nv + 1, a + 1];
    idx.push(...(inside ? q : [q[0], q[2], q[1], q[3], q[5], q[4]]));
  }
  const indices = Uint32Array.from(idx);
  return { positions, indices, triangles: indices.length / 3, normals: smoothNormals(positions, indices) };
}
// The same teeth in the CBCT, roots going on upwards; air around and below.
const teethAt = (p) => {
  let best = Infinity;
  for (let t = -1.2; t <= 1.2; t += 0.02) best = Math.min(best, Math.hypot(p[0] - 25 * Math.sin(t), p[1] + 20 * Math.cos(t)));
  if (p[2] > 18) return 0;
  const half = p[2] >= 6 ? 4 : 4 * Math.sqrt(Math.max(0, 1 - ((6 - p[2]) / 10) ** 2));
  return best < half ? 2000 : 0;
};

test('left and right mixed up on flat points fits with a tiny gap, and the surface shows it is upside down', () => {
  const flat = [[-22, -6, -4], [22, -6, -4], [0, -20, -4], [-14, -16.6, -4]];
  const swap = flat.map((p) => ({ scan: p, cbct: [-p[0], p[1], p[2]] }));
  const res = rigidFit(swap);
  assert.equal(res.ok, true); // the points alone can not tell
  assert.ok(res.maxGap < 0.01);
  const right = rigidFit(flat.map((p) => ({ scan: p, cbct: [p[0] + 0.4, p[1] - 0.4, p[2] + 0.4] })));
  for (const inside of [false, true]) {
    const mesh = ridgeMesh(inside);
    const side = facing(mesh);
    assert.equal(side, inside ? -1 : 1);
    const down = surfaceShare(mesh, side, res.transform, flat, teethAt, 200);
    const up = surfaceShare(mesh, side, right.transform, flat, teethAt, 200);
    assert.ok(up > 0.9, `right way up ${up}`);
    assert.ok(down != null && down < 0.3, `upside down ${down}`);
    assert.equal(surfaceShare(mesh, side, right.transform, flat, () => 0, 200), null); // nothing to see
  }
});

test('refuses fewer than 3 points, collinear points, close points, and NaNs in plain words', () => {
  assert.equal(rigidFit([]).reason, 'too_few');
  assert.equal(rigidFit([{ scan: [0, 0, 0], cbct: [0, 0, 0] }, { scan: [20, 0, 0], cbct: [20, 0, 0] }]).reason, 'too_few');
  assert.equal(rigidFit([
    { scan: [0, 0, 0], cbct: [0, 0, 0] },
    { scan: [20, 0, 0], cbct: [20, 0, 0] },
    { scan: [10, 20, 0], cbct: null },
  ]).reason, 'too_few');
  assert.equal(rigidFit([
    { scan: [0, 0, 0], cbct: [0, 0, 0] },
    { scan: [20, 0, 0], cbct: [20, 0, 0] },
    { scan: [10, NaN, 0], cbct: [10, 20, 0] },
  ]).reason, 'too_few');

  // Collinear in 3D (tilted diagonal line)
  const line = [0, 15, 30].map((s) => ({
    scan: [s, s * 0.5, s * 0.2],
    cbct: [s + 5, s * 0.5 - 3, s * 0.2 + 1],
  }));
  const colRes = rigidFit(line);
  assert.equal(colRes.ok, false);
  assert.equal(colRes.reason, 'collinear');
  assert.match(colRes.message, /line/i);

  // Too close together (< MIN_POINT_GAP_MM)
  const close = [
    { scan: [0, 0, 0], cbct: [0, 0, 0] },
    { scan: [MIN_POINT_GAP_MM - 0.5, 0, 0], cbct: [MIN_POINT_GAP_MM - 0.5, 0, 0] },
    { scan: [20, 20, 0], cbct: [20, 20, 0] },
  ];
  const closeRes = rigidFit(close);
  assert.equal(closeRes.ok, false);
  assert.equal(closeRes.reason, 'too_close');
  assert.match(closeRes.message, /too close/i);
});

test('detects wrong scan units (metres, inches, cm, micrometres) without silent rescaling', () => {
  // Metres (0.001x)
  const metresPairs = ARCH_PTS.slice(0, 4).map((p) => ({ scan: p.map((v) => v * 0.001), cbct: p }));
  const mRes = rigidFit(metresPairs);
  assert.equal(mRes.ok, false);
  assert.equal(mRes.reason, 'units');
  assert.match(mRes.message, /metres/i);
  assert.match(boundsUnitHint([-0.03, 0.03, -0.02, 0.02, -0.01, 0.01]), /metres/i);

  // Inches (1 / 25.4)
  const inchPairs = ARCH_PTS.slice(0, 4).map((p) => ({ scan: p.map((v) => v / 25.4), cbct: p }));
  const iRes = rigidFit(inchPairs);
  assert.equal(iRes.ok, false);
  assert.equal(iRes.reason, 'units');
  assert.match(iRes.message, /inches/i);

  // Centimetres (0.1x)
  const cmPairs = ARCH_PTS.slice(0, 4).map((p) => ({ scan: p.map((v) => v * 0.1), cbct: p }));
  const cRes = rigidFit(cmPairs);
  assert.equal(cRes.ok, false);
  assert.equal(cRes.reason, 'units');
  assert.match(cRes.message, /centimetres/i);

  // Micrometres (bounds > 1000)
  assert.match(boundsUnitHint([-30000, 30000, -20000, 20000, -5000, 5000]), /mm/i);
  assert.equal(boundsUnitHint([-30, 30, -25, 25, -10, 10]), null);
  assert.equal(pairScaleWarning(ARCH_PTS, ARCH_PTS), null);
});

// Builds a closed box or tube mesh for slicing/ray tests.
function makeArchMesh(nu, nv) {
  const positions = new Float32Array(nu * nv * 3);
  const indices = new Uint32Array((nu - 1) * nv * 6);
  for (let i = 0; i < nu; i++) {
    const u = i / (nu - 1);
    const t = -1.2 + u * 2.4;
    const cx = 25 * Math.sin(t);
    const cy = -20 * Math.cos(t);
    const dx = 25 * Math.cos(t);
    const dy = 20 * Math.sin(t);
    const dl = Math.hypot(dx, dy);
    const sx = -dy / dl;
    const sy = dx / dl;
    const r = 4;
    for (let j = 0; j < nv; j++) {
      const a = (j / nv) * Math.PI * 2;
      const radial = Math.cos(a) * r;
      const idx = (i * nv + j) * 3;
      positions[idx] = cx + sx * radial;
      positions[idx + 1] = cy + sy * radial;
      positions[idx + 2] = Math.sin(a) * r;
    }
  }
  let w = 0;
  for (let i = 0; i < nu - 1; i++) {
    for (let j = 0; j < nv; j++) {
      const j2 = (j + 1) % nv;
      const a = i * nv + j;
      const b = i * nv + j2;
      const c = (i + 1) * nv + j2;
      const d = (i + 1) * nv + j;
      indices.set([a, b, c, a, c, d], w);
      w += 6;
    }
  }
  return { positions, indices, triangles: indices.length / 3 };
}

test('tilted and anisotropic non-cubic volumes slice accurately along tilted planes', () => {
  const c = Math.cos(0.35);
  const s = Math.sin(0.35);
  const geo = {
    dims: [120, 90, 60],
    spacing: [0.25, 0.4, 0.7],
    origin: [-15, -18, -21],
    direction: [c, s, 0, -s * c, c * c, s, s * s, -c * s, c],
  };
  const mesh = makeArchMesh(60, 16);
  const bvh = buildBvh(mesh.positions, mesh.indices, mesh.triangles);
  const tr = { r: rotAxis([0.4, -0.7, 0.6], 0.9), t: indexToWorld([60, 45, 30], geo) };

  // Tilted axial slice passing through the transformed mesh origin.
  const sliceOrigin = tr.t;
  const sliceNormal = [geo.direction[6], geo.direction[7], geo.direction[8]];
  const segs = sliceMeshPlane(mesh, bvh, sliceOrigin, sliceNormal, tr);
  assert.ok(segs.length >= 60, `expected contour segments, got ${segs.length / 6}`);
  for (let i = 0; i < segs.length; i += 3) {
    const p = [segs[i], segs[i + 1], segs[i + 2]];
    near(Math.abs(dot(sub(p, sliceOrigin), sliceNormal)), 0, 1e-4);
  }
});

test('500k-triangle scan builds BVH, picks rays, and slices cleanly and quickly', () => {
  // 1001 * 250 * 2 = 500,000 triangles
  const mesh = makeArchMesh(1001, 250);
  assert.equal(mesh.triangles, 500000);

  const tBuild0 = performance.now();
  const bvh = buildBvh(mesh.positions, mesh.indices, mesh.triangles);
  const buildMs = performance.now() - tBuild0;
  assert.equal(bvh.triCount, 500000);
  assert.ok(buildMs < 5000, `BVH build took ${buildMs.toFixed(1)} ms`);

  const tPick0 = performance.now();
  const hit = pickMeshRay(mesh, bvh, [0, -20, 30], [0, 0, -1]);
  const pickMs = performance.now() - tPick0;
  assert.ok(hit !== null);
  near(hit.point[0], 0, 0.2);
  near(hit.point[1], -20, 0.2);
  near(hit.point[2], 4, 0.2);
  assert.ok(pickMs < 50, `ray pick took ${pickMs.toFixed(2)} ms`);

  const tr = { r: [1, 0, 0, 0, 1, 0, 0, 0, 1], t: [0, 0, 0] };
  const tSlice0 = performance.now();
  const segs = sliceMeshPlane(mesh, bvh, [0, 0, 0], [0, 0, 1], tr);
  const sliceMs = performance.now() - tSlice0;
  assert.ok(segs.length > 1000);
  assert.ok(sliceMs < 100, `500k slice took ${sliceMs.toFixed(2)} ms`);
});

test('restoreMouthScan handles old plans, bad fields, non-rigid transforms, and unknown fields', () => {
  assert.equal(restoreMouthScan(undefined), undefined);
  assert.equal(restoreMouthScan(null), undefined);
  assert.equal(restoreMouthScan('bad'), undefined);

  const validTr = { r: rotAxis([0, 0, 1], 0.4), t: [1, 2, 3] };
  const restored = restoreMouthScan({
    fileId: 'f1',
    fileName: 'upper.stl',
    points: [
      { scan: [0, 0, 0], cbct: [1, 2, 3] },
      { scan: [NaN, 0, 0], cbct: [1, 2, 3] },
    ],
    transform: validTr,
    visible: false,
    opacity: 85,
    futureField: 'kept',
  });
  assert.equal(restored.fileId, 'f1');
  assert.equal(restored.visible, false);
  assert.equal(restored.opacity, 85);
  assert.equal(restored.futureField, 'kept');
  assert.deepEqual(restored.points, [
    { scan: [0, 0, 0], cbct: [1, 2, 3] },
    { scan: null, cbct: [1, 2, 3] },
  ]);
  assert.deepEqual(restored.transform, validTr);

  // Non-rigid (mirrored / scaled) transform must be dropped safely.
  const badTr = restoreMouthScan({
    fileId: 'f2',
    transform: { r: [-1, 0, 0, 0, 1, 0, 0, 0, 1], t: [0, 0, 0] },
  });
  assert.equal(badTr.transform, null);
});
