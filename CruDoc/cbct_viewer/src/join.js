// Rigid registration of an intraoral / lab mouth scan (STL, PLY, OBJ) to a
// dental CBCT volume, plus fast BVH ray-picking and slice-plane intersection.
// Pure math and geometry (no browser, no DOM, no vtk.js), so join.test.js can
// test every case directly under Node.

export const MIN_POINTS = 3;
export const MAX_POINTS = 6;
export const MIN_POINT_GAP_MM = 3;
export const MIN_LINE_OFFSET_MM = 2;
// Not a clinical limit: a match further off than the closest two points may lie
// cannot be the same spot on both scans, so the fit is refused.
export const MAX_POINT_GAP_MM = 3;
export const MAX_SCALE_RATIO = 1.8;
export const MIN_SCALE_RATIO = 1 / MAX_SCALE_RATIO;

const finite3 = (p) => Array.isArray(p) && p.length === 3 && p.every(Number.isFinite);
const sub = (a, b) => [a[0] - b[0], a[1] - b[1], a[2] - b[2]];
const dot = (a, b) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
const cross = (a, b) => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
const len = (a) => Math.hypot(a[0], a[1], a[2]);
const dist = (a, b) => Math.hypot(a[0] - b[0], a[1] - b[1], a[2] - b[2]);

// ───────────────────────── Transforms ─────────────────────────

/** Applies a rigid transform { r: [9], t: [3] } to a 3D point. */
export function applyTransform(tr, p) {
  const { r, t } = tr;
  return [
    r[0] * p[0] + r[1] * p[1] + r[2] * p[2] + t[0],
    r[3] * p[0] + r[4] * p[1] + r[5] * p[2] + t[1],
    r[6] * p[0] + r[7] * p[1] + r[8] * p[2] + t[2],
  ];
}

/** Inverse of a rigid transform (R^T * (p - t)). */
export function applyInverseTransform(tr, p) {
  const { r, t } = tr;
  const x = p[0] - t[0];
  const y = p[1] - t[1];
  const z = p[2] - t[2];
  return [
    r[0] * x + r[3] * y + r[6] * z,
    r[1] * x + r[4] * y + r[7] * z,
    r[2] * x + r[5] * y + r[8] * z,
  ];
}

/** Inverse rotation of a direction / normal vector (R^T * n). */
export function applyInverseNormal(tr, n) {
  const { r } = tr;
  return [
    r[0] * n[0] + r[3] * n[1] + r[6] * n[2],
    r[1] * n[0] + r[4] * n[1] + r[7] * n[2],
    r[2] * n[0] + r[5] * n[1] + r[8] * n[2],
  ];
}

/** Column-major 4x4 matrix for vtkActor.setUserMatrix(). */
export function toVtkMatrix(tr) {
  const { r, t } = tr;
  return new Float64Array([
    r[0], r[3], r[6], 0,
    r[1], r[4], r[7], 0,
    r[2], r[5], r[8], 0,
    t[0], t[1], t[2], 1,
  ]);
}

export function det3(r) {
  return (
    r[0] * (r[4] * r[8] - r[5] * r[7]) -
    r[1] * (r[3] * r[8] - r[5] * r[6]) +
    r[2] * (r[3] * r[7] - r[4] * r[6])
  );
}

export function isProperRotation(r, tol = 1e-4) {
  if (!Array.isArray(r) || r.length !== 9 || !r.every(Number.isFinite)) return false;
  if (Math.abs(det3(r) - 1) > tol) return false;
  // R^T * R must equal I (no stretching or shear).
  for (let i = 0; i < 3; i++) {
    for (let j = 0; j < 3; j++) {
      const s = r[i] * r[j] + r[3 + i] * r[3 + j] + r[6 + i] * r[6 + j];
      if (Math.abs(s - (i === j ? 1 : 0)) > tol) return false;
    }
  }
  return true;
}

// ───────────────────────── Unit & point validation ─────────────────────────

/** Plain-word warning when raw mesh bounds do not look like millimetres. */
export function boundsUnitHint(bounds) {
  if (!Array.isArray(bounds) || bounds.length !== 6 || !bounds.every(Number.isFinite)) {
    return 'This mouth scan has no valid size.';
  }
  const span = Math.max(bounds[1] - bounds[0], bounds[3] - bounds[2], bounds[5] - bounds[4]);
  if (!(span > 0)) return 'This mouth scan has no size.';
  if (span < 0.8) {
    return 'This scan looks like it is in metres instead of mm. Export it in mm; CruDoc will not resize it.';
  }
  if (span > 1000) {
    return 'This scan is far larger than a mouth in mm. Export it in mm; CruDoc will not resize it.';
  }
  return null;
}

function rmsSpread(pts) {
  const n = pts.length;
  const c = [0, 0, 0];
  for (const p of pts) {
    c[0] += p[0];
    c[1] += p[1];
    c[2] += p[2];
  }
  c[0] /= n;
  c[1] /= n;
  c[2] /= n;
  let s = 0;
  for (const p of pts) {
    const dx = p[0] - c[0];
    const dy = p[1] - c[1];
    const dz = p[2] - c[2];
    s += dx * dx + dy * dy + dz * dz;
  }
  return Math.sqrt(s / n);
}

/**
 * Checks whether the scale of clicked scan points matches the CBCT points in mm.
 * Returns a plain-word message if units look wrong, or null if consistent.
 */
export function pairScaleWarning(scanPts, cbctPts) {
  if (scanPts.length < 2 || cbctPts.length < 2) return null;
  const sScan = rmsSpread(scanPts);
  const sCbct = rmsSpread(cbctPts);
  if (!(sScan > 1e-9) || !(sCbct > 1e-9)) return null;
  const ratio = sCbct / sScan;
  if (ratio >= 400 && ratio <= 2500) {
    return 'This scan looks like it is in metres instead of mm. Export it in mm; CruDoc will not resize it.';
  }
  if (ratio >= 18 && ratio <= 36) {
    return 'This scan looks like it is in inches instead of mm. Export it in mm; CruDoc will not resize it.';
  }
  if (ratio >= 6 && ratio <= 15) {
    return 'This scan looks like it is in centimetres instead of mm. Export it in mm; CruDoc will not resize it.';
  }
  if (ratio > MAX_SCALE_RATIO || ratio < MIN_SCALE_RATIO) {
    const factor = ratio >= 1 ? ratio.toFixed(1) : (1 / ratio).toFixed(1);
    return `The scan points and CBCT points are ${factor}x apart in size. Check that the scan is in mm and the points match.`;
  }
  return null;
}

function validatePointSet(pts, where) {
  for (let i = 0; i < pts.length; i++) {
    for (let j = i + 1; j < pts.length; j++) {
      if (dist(pts[i], pts[j]) < MIN_POINT_GAP_MM) {
        return {
          ok: false,
          reason: 'too_close',
          message: `Some points on the ${where} are too close together. Spread them across the teeth.`,
        };
      }
    }
  }
  // Farthest pair defines the main line; check how far the rest lie from it.
  let bestLen = -1;
  let a = pts[0];
  let b = pts[1];
  for (let i = 0; i < pts.length; i++) {
    for (let j = i + 1; j < pts.length; j++) {
      const d = dist(pts[i], pts[j]);
      if (d > bestLen) {
        bestLen = d;
        a = pts[i];
        b = pts[j];
      }
    }
  }
  const ab = sub(b, a);
  let maxH = 0;
  for (const p of pts) {
    const h = len(cross(sub(p, a), ab)) / (bestLen || 1);
    if (h > maxH) maxH = h;
  }
  if (maxH < MIN_LINE_OFFSET_MM || (bestLen > 0 && maxH / bestLen < 0.04)) {
    return {
      ok: false,
      reason: 'collinear',
      message: `The points on the ${where} sit nearly in a line. Spread them across both sides of the arch.`,
    };
  }
  return null;
}

// ───────────────────────── Horn's rigid fit ─────────────────────────

// Jacobi eigenvalue solver for a 4x4 real symmetric matrix (returns { values, vectors }).
function jacobi4(a) {
  const m = [a[0].slice(), a[1].slice(), a[2].slice(), a[3].slice()];
  const v = [
    [1, 0, 0, 0],
    [0, 1, 0, 0],
    [0, 0, 1, 0],
    [0, 0, 0, 1],
  ];
  for (let sweep = 0; sweep < 40; sweep++) {
    let maxOff = 0;
    let p = 0;
    let q = 1;
    for (let i = 0; i < 4; i++) {
      for (let j = i + 1; j < 4; j++) {
        const val = Math.abs(m[i][j]);
        if (val > maxOff) {
          maxOff = val;
          p = i;
          q = j;
        }
      }
    }
    if (maxOff < 1e-13) break;
    const apq = m[p][q];
    const tau = (m[q][q] - m[p][p]) / (2 * apq);
    const t = tau >= 0 ? 1 / (tau + Math.sqrt(1 + tau * tau)) : -1 / (-tau + Math.sqrt(1 + tau * tau));
    const c = 1 / Math.sqrt(1 + t * t);
    const s = t * c;
    const app = m[p][p];
    const aqq = m[q][q];
    m[p][p] = app - t * apq;
    m[q][q] = aqq + t * apq;
    m[p][q] = 0;
    m[q][p] = 0;
    for (let k = 0; k < 4; k++) {
      if (k !== p && k !== q) {
        const akp = m[k][p];
        const akq = m[k][q];
        m[k][p] = m[p][k] = c * akp - s * akq;
        m[k][q] = m[q][k] = s * akp + c * akq;
      }
      const vkp = v[k][p];
      const vkq = v[k][q];
      v[k][p] = c * vkp - s * vkq;
      v[k][q] = s * vkp + c * vkq;
    }
  }
  return {
    values: [m[0][0], m[1][1], m[2][2], m[3][3]],
    vectors: v,
  };
}

// The largest gap if the CBCT points were a mirror image, to tell a left-right
// mix-up from points that match nothing.
function mirroredMaxGap(scanPts, cbctPts) {
  const res = fitPoints(scanPts, cbctPts.map((p) => [-p[0], p[1], p[2]]));
  return res ? res.maxGap : Infinity;
}

/**
 * Computes the rigid transform (rotation + translation, det(R) = +1, no scale
 * or mirroring) mapping pair.scan -> pair.cbct via Horn's quaternion method.
 *
 * Returns `{ ok: true, transform: { r, t }, meanGap, maxGap, rmsGap, errors }`
 * or `{ ok: false, reason, message }`. Points that do not agree are refused.
 */
export function rigidFit(pairs) {
  const valid = Array.isArray(pairs)
    ? pairs.map((p, i) => ({ ...p, number: i + 1 })).filter((p) => finite3(p.scan) && finite3(p.cbct))
    : [];
  if (valid.length < MIN_POINTS) {
    return {
      ok: false,
      reason: 'too_few',
      message: `Click at least ${MIN_POINTS} matching points on both scans.`,
    };
  }
  const scanPts = valid.map((p) => p.scan);
  const cbctPts = valid.map((p) => p.cbct);

  const unitProblem = pairScaleWarning(scanPts, cbctPts);
  if (unitProblem) {
    return { ok: false, reason: 'units', message: unitProblem };
  }

  const badCbct = validatePointSet(cbctPts, 'CBCT');
  if (badCbct) return badCbct;
  const badScan = validatePointSet(scanPts, 'mouth scan');
  if (badScan) return badScan;

  const res = fitPoints(scanPts, cbctPts);
  if (!res) return { ok: false, reason: 'degenerate', message: 'These points do not give a rigid fit. Spread them out.' };
  if (res.maxGap > MAX_POINT_GAP_MM) {
    if (mirroredMaxGap(scanPts, cbctPts) <= Math.min(MAX_POINT_GAP_MM, res.maxGap / 2)) {
      return { ok: false, reason: 'mirrored', message: 'These points only fit as a mirror image. Check that left and right are the same on both scans.' };
    }
    const worst = valid[res.errors.indexOf(res.maxGap)].number;
    return { ok: false, reason: 'poor', message: `The points do not match: point ${worst} is ${res.maxGap.toFixed(1)} mm off. Check that each number is the same spot on both scans.` };
  }
  return { ok: true, ...res };
}

// The fit itself: { transform, meanGap, maxGap, rmsGap, errors }, or null.
function fitPoints(scanPts, cbctPts) {
  const n = scanPts.length;
  const pBar = [0, 0, 0];
  const qBar = [0, 0, 0];
  for (let i = 0; i < n; i++) {
    for (let k = 0; k < 3; k++) {
      pBar[k] += scanPts[i][k];
      qBar[k] += cbctPts[i][k];
    }
  }
  for (let k = 0; k < 3; k++) {
    pBar[k] /= n;
    qBar[k] /= n;
  }

  let sxx = 0, sxy = 0, sxz = 0;
  let syx = 0, syy = 0, syz = 0;
  let szx = 0, szy = 0, szz = 0;
  for (let i = 0; i < n; i++) {
    const px = scanPts[i][0] - pBar[0];
    const py = scanPts[i][1] - pBar[1];
    const pz = scanPts[i][2] - pBar[2];
    const qx = cbctPts[i][0] - qBar[0];
    const qy = cbctPts[i][1] - qBar[1];
    const qz = cbctPts[i][2] - qBar[2];
    sxx += px * qx; sxy += px * qy; sxz += px * qz;
    syx += py * qx; syy += py * qy; syz += py * qz;
    szx += pz * qx; szy += pz * qy; szz += pz * qz;
  }

  // Horn's 4x4 symmetric matrix N. The eigenvector of the largest eigenvalue is
  // always a proper unit quaternion (so det(R) = +1, never a reflection).
  const N = [
    [sxx + syy + szz, syz - szy, szx - sxz, sxy - syx],
    [syz - szy, sxx - syy - szz, sxy + syx, szx + sxz],
    [szx - sxz, sxy + syx, -sxx + syy - szz, syz + szy],
    [sxy - syx, szx + sxz, syz + szy, -sxx - syy + szz],
  ];
  const { values, vectors } = jacobi4(N);
  let best = 0;
  for (let k = 1; k < 4; k++) if (values[k] > values[best]) best = k;

  let q0 = vectors[0][best];
  let q1 = vectors[1][best];
  let q2 = vectors[2][best];
  let q3 = vectors[3][best];
  const ql = Math.hypot(q0, q1, q2, q3) || 1;
  q0 /= ql; q1 /= ql; q2 /= ql; q3 /= ql;

  const r = [
    q0 * q0 + q1 * q1 - q2 * q2 - q3 * q3, 2 * (q1 * q2 - q0 * q3), 2 * (q1 * q3 + q0 * q2),
    2 * (q1 * q2 + q0 * q3), q0 * q0 - q1 * q1 + q2 * q2 - q3 * q3, 2 * (q2 * q3 - q0 * q1),
    2 * (q1 * q3 - q0 * q2), 2 * (q2 * q3 + q0 * q1), q0 * q0 - q1 * q1 - q2 * q2 + q3 * q3,
  ];
  if (!isProperRotation(r)) return null;

  const t = [
    qBar[0] - (r[0] * pBar[0] + r[1] * pBar[1] + r[2] * pBar[2]),
    qBar[1] - (r[3] * pBar[0] + r[4] * pBar[1] + r[5] * pBar[2]),
    qBar[2] - (r[6] * pBar[0] + r[7] * pBar[1] + r[8] * pBar[2]),
  ];
  const transform = { r, t };

  const errors = [];
  let sum = 0;
  let sumSq = 0;
  let maxGap = 0;
  for (let i = 0; i < n; i++) {
    const fitted = applyTransform(transform, scanPts[i]);
    const e = dist(fitted, cbctPts[i]);
    errors.push(e);
    sum += e;
    sumSq += e * e;
    if (e > maxGap) maxGap = e;
  }
  return {
    transform,
    meanGap: sum / n,
    maxGap,
    rmsGap: Math.sqrt(sumSq / n),
    errors,
  };
}

// ───────────────────────── Is it the right way up? ─────────────────────────

// Tooth points lie almost in one plane, so left and right mixed up can fit with a
// tiny gap and the scan upside down. The points can not show it; the surface can:
// the CBCT must be denser under the scan's surface than above it.
const LOOK_MM = 1.5; // how far under and above the surface to look
const NEAR_MM = 6; // around the clicked points, where the fit is best
const MIN_SPOTS = 40;

// +1 when the triangles of an open scan face outwards, -1 when the file has them inside out.
export function facing(mesh) {
  const { positions: p, indices, triangles } = mesh;
  const c = [0, 0, 0];
  for (let i = 0; i < p.length; i++) c[i % 3] += p[i];
  for (let k = 0; k < 3; k++) c[k] /= p.length / 3 || 1;
  let s = 0;
  for (let t = 0; t < triangles; t++) {
    const [a, b, d] = [0, 1, 2].map((k) => {
      const i = (indices ? indices[t * 3 + k] : t * 3 + k) * 3;
      return [p[i] - c[0], p[i + 1] - c[1], p[i + 2] - c[2]];
    });
    s += dot(a, cross(b, d));
  }
  return s < 0 ? -1 : 1;
}

/**
 * The share (0..1) of surface spots near `scanPts` with the denser side under the
 * surface, or null when the CBCT shows too little there to say. `sample` reads the
 * CBCT at a world point (null outside); `margin` is the smallest step that counts.
 */
export function surfaceShare(mesh, side, transform, scanPts, sample, margin) {
  const { positions: p, normals } = mesh;
  if (!normals) return null;
  let under = 0;
  let above = 0;
  const step = Math.max(1, Math.floor(p.length / 3 / 60000)) * 3;
  for (let i = 0; i < p.length; i += step) {
    const at = [p[i], p[i + 1], p[i + 2]];
    if (!scanPts.some((q) => dist(at, q) <= NEAR_MM)) continue;
    const off = [0, 1, 2].map((k) => normals[i + k] * side * LOOK_MM);
    const a = sample(applyTransform(transform, sub(at, off)));
    const b = sample(applyTransform(transform, [at[0] + off[0], at[1] + off[1], at[2] + off[2]]));
    if (a == null || b == null || Math.abs(a - b) < margin) continue;
    if (a > b) under++;
    else above++;
  }
  return under + above < MIN_SPOTS ? null : under / (under + above);
}

export const UPSIDE_DOWN = 'The scan does not sit on the teeth: it looks upside down or left and right are mixed up. Check each point on both scans.';

// ───────────────────────── Fast BVH (500k+ triangles) ─────────────────────────

const LEAF_SIZE = 16;
const MAX_DEPTH = 60;

/**
 * Builds a compact flat AABB BVH over mesh triangles so ray-picking and
 * slice-plane contours run in a few milliseconds even on 500k+ triangles.
 */
export function buildBvh(positions, indices, triangles) {
  if (!triangles || !positions || !positions.length) {
    return {
      bounds: new Float32Array(0),
      meta: new Int32Array(0),
      order: new Uint32Array(0),
      triCount: 0,
    };
  }
  const triBounds = new Float32Array(triangles * 6);
  const centroids = new Float32Array(triangles * 3);
  const order = new Uint32Array(triangles);

  for (let t = 0; t < triangles; t++) {
    order[t] = t;
    const i0 = (indices ? indices[t * 3] : t * 3) * 3;
    const i1 = (indices ? indices[t * 3 + 1] : t * 3 + 1) * 3;
    const i2 = (indices ? indices[t * 3 + 2] : t * 3 + 2) * 3;
    const x0 = positions[i0], y0 = positions[i0 + 1], z0 = positions[i0 + 2];
    const x1 = positions[i1], y1 = positions[i1 + 1], z1 = positions[i1 + 2];
    const x2 = positions[i2], y2 = positions[i2 + 1], z2 = positions[i2 + 2];

    const tb = t * 6;
    triBounds[tb] = x0 < x1 ? (x0 < x2 ? x0 : x2) : (x1 < x2 ? x1 : x2);
    triBounds[tb + 1] = y0 < y1 ? (y0 < y2 ? y0 : y2) : (y1 < y2 ? y1 : y2);
    triBounds[tb + 2] = z0 < z1 ? (z0 < z2 ? z0 : z2) : (z1 < z2 ? z1 : z2);
    triBounds[tb + 3] = x0 > x1 ? (x0 > x2 ? x0 : x2) : (x1 > x2 ? x1 : x2);
    triBounds[tb + 4] = y0 > y1 ? (y0 > y2 ? y0 : y2) : (y1 > y2 ? y1 : y2);
    triBounds[tb + 5] = z0 > z1 ? (z0 > z2 ? z0 : z2) : (z1 > z2 ? z1 : z2);

    const cb = t * 3;
    centroids[cb] = (x0 + x1 + x2) / 3;
    centroids[cb + 1] = (y0 + y1 + y2) / 3;
    centroids[cb + 2] = (z0 + z1 + z2) / 3;
  }

  let cap = Math.max(1024, Math.ceil((triangles / LEAF_SIZE) * 2.5) + 64);
  let bounds = new Float32Array(cap * 6);
  let meta = new Int32Array(cap * 2);
  let nodeCount = 0;

  function ensureCap() {
    if (nodeCount < cap) return;
    cap *= 2;
    const nb = new Float32Array(cap * 6);
    nb.set(bounds);
    bounds = nb;
    const nm = new Int32Array(cap * 2);
    nm.set(meta);
    meta = nm;
  }

  function allocNode() {
    ensureCap();
    return nodeCount++;
  }

  function build(node, start, end, depth) {
    let bx0 = Infinity, by0 = Infinity, bz0 = Infinity;
    let bx1 = -Infinity, by1 = -Infinity, bz1 = -Infinity;
    let cx0 = Infinity, cy0 = Infinity, cz0 = Infinity;
    let cx1 = -Infinity, cy1 = -Infinity, cz1 = -Infinity;
    for (let i = start; i < end; i++) {
      const t = order[i];
      const tb = t * 6;
      if (triBounds[tb] < bx0) bx0 = triBounds[tb];
      if (triBounds[tb + 1] < by0) by0 = triBounds[tb + 1];
      if (triBounds[tb + 2] < bz0) bz0 = triBounds[tb + 2];
      if (triBounds[tb + 3] > bx1) bx1 = triBounds[tb + 3];
      if (triBounds[tb + 4] > by1) by1 = triBounds[tb + 4];
      if (triBounds[tb + 5] > bz1) bz1 = triBounds[tb + 5];
      const cb = t * 3;
      const cx = centroids[cb], cy = centroids[cb + 1], cz = centroids[cb + 2];
      if (cx < cx0) cx0 = cx; if (cx > cx1) cx1 = cx;
      if (cy < cy0) cy0 = cy; if (cy > cy1) cy1 = cy;
      if (cz < cz0) cz0 = cz; if (cz > cz1) cz1 = cz;
    }
    const nb = node * 6;
    bounds[nb] = bx0; bounds[nb + 1] = by0; bounds[nb + 2] = bz0;
    bounds[nb + 3] = bx1; bounds[nb + 4] = by1; bounds[nb + 5] = bz1;

    const count = end - start;
    if (count <= LEAF_SIZE || depth >= MAX_DEPTH) {
      meta[node * 2] = start;
      meta[node * 2 + 1] = count;
      return;
    }
    const sx = cx1 - cx0, sy = cy1 - cy0, sz = cz1 - cz0;
    const axis = sx >= sy && sx >= sz ? 0 : sy >= sz ? 1 : 2;
    const split = axis === 0 ? 0.5 * (cx0 + cx1) : axis === 1 ? 0.5 * (cy0 + cy1) : 0.5 * (cz0 + cz1);
    const spread = axis === 0 ? sx : axis === 1 ? sy : sz;
    if (!(spread > 1e-7)) {
      meta[node * 2] = start;
      meta[node * 2 + 1] = count;
      return;
    }

    let i = start;
    let j = end - 1;
    while (i <= j) {
      if (centroids[order[i] * 3 + axis] < split) {
        i++;
      } else {
        const tmp = order[i];
        order[i] = order[j];
        order[j] = tmp;
        j--;
      }
    }
    if (i <= start || i >= end) {
      meta[node * 2] = start;
      meta[node * 2 + 1] = count;
      return;
    }

    const left = allocNode();
    const right = allocNode();
    meta[node * 2] = left;
    meta[node * 2 + 1] = -right; // right >= 1 always, so negative distinguishes internal from leaf count
    build(left, start, i, depth + 1);
    build(right, i, end, depth + 1);
  }

  const root = allocNode();
  build(root, 0, triangles, 0);
  return {
    bounds: bounds.slice(0, nodeCount * 6),
    meta: meta.slice(0, nodeCount * 2),
    order,
    triCount: triangles,
  };
}

/**
 * Finds the closest ray hit on a mesh in its own coordinates using the BVH.
 * Returns `{ point: [x, y, z], dist, tri }` or `null`.
 */
export function pickMeshRay(mesh, bvh, origin, dir) {
  if (!bvh || !bvh.triCount) return null;
  const { positions, indices } = mesh;
  const { bounds, meta, order } = bvh;
  const ox = origin[0], oy = origin[1], oz = origin[2];
  const dx = dir[0], dy = dir[1], dz = dir[2];
  const invX = dx !== 0 ? 1 / dx : 1e30;
  const invY = dy !== 0 ? 1 / dy : 1e30;
  const invZ = dz !== 0 ? 1 / dz : 1e30;

  let bestT = Infinity;
  let bestTri = -1;
  const stack = new Int32Array(64);
  let sp = 0;
  stack[sp++] = 0;

  while (sp > 0) {
    const node = stack[--sp];
    const nb = node * 6;
    const tx0 = (bounds[nb] - ox) * invX;
    const tx1 = (bounds[nb + 3] - ox) * invX;
    const ty0 = (bounds[nb + 1] - oy) * invY;
    const ty1 = (bounds[nb + 4] - oy) * invY;
    const tz0 = (bounds[nb + 2] - oz) * invZ;
    const tz1 = (bounds[nb + 5] - oz) * invZ;
    const tMin = Math.max(Math.min(tx0, tx1), Math.min(ty0, ty1), Math.min(tz0, tz1), 0);
    const tMax = Math.min(Math.max(tx0, tx1), Math.max(ty0, ty1), Math.max(tz0, tz1), bestT);
    if (tMax < tMin) continue;

    const a = meta[node * 2];
    const c = meta[node * 2 + 1];
    if (c > 0) {
      for (let k = a; k < a + c; k++) {
        const tri = order[k];
        const i0 = (indices ? indices[tri * 3] : tri * 3) * 3;
        const i1 = (indices ? indices[tri * 3 + 1] : tri * 3 + 1) * 3;
        const i2 = (indices ? indices[tri * 3 + 2] : tri * 3 + 2) * 3;
        const ax = positions[i0], ay = positions[i0 + 1], az = positions[i0 + 2];
        const e1x = positions[i1] - ax, e1y = positions[i1 + 1] - ay, e1z = positions[i1 + 2] - az;
        const e2x = positions[i2] - ax, e2y = positions[i2 + 1] - ay, e2z = positions[i2 + 2] - az;
        // Möller-Trumbore (two-sided, since scanner meshes are open surfaces).
        const px = dy * e2z - dz * e2y;
        const py = dz * e2x - dx * e2z;
        const pz = dx * e2y - dy * e2x;
        const det = e1x * px + e1y * py + e1z * pz;
        if (Math.abs(det) < 1e-10) continue;
        const invDet = 1 / det;
        const tx = ox - ax, ty = oy - ay, tz = oz - az;
        const u = (tx * px + ty * py + tz * pz) * invDet;
        if (u < 0 || u > 1) continue;
        const qx = ty * e1z - tz * e1y;
        const qy = tz * e1x - tx * e1z;
        const qz = tx * e1y - ty * e1x;
        const v = (dx * qx + dy * qy + dz * qz) * invDet;
        if (v < 0 || u + v > 1) continue;
        const t = (e2x * qx + e2y * qy + e2z * qz) * invDet;
        if (t > 1e-4 && t < bestT) {
          bestT = t;
          bestTri = tri;
        }
      }
    } else {
      stack[sp++] = a;
      stack[sp++] = -c;
    }
  }

  if (bestTri < 0) return null;
  return {
    point: [ox + dx * bestT, oy + dy * bestT, oz + dz * bestT],
    dist: bestT,
    tri: bestTri,
  };
}

/**
 * Intersects a transformed mesh with a CBCT slice plane (world `origin`, `normal`).
 * Returns a flat array `[x1, y1, z1, x2, y2, z2, ...]` of world-mm line segments.
 */
export function sliceMeshPlane(mesh, bvh, origin, normal, transform) {
  if (!bvh || !bvh.triCount || !transform) return [];
  const lo = applyInverseTransform(transform, origin);
  const ln = applyInverseNormal(transform, normal);
  const nLen = len(ln) || 1;
  const nx = ln[0] / nLen, ny = ln[1] / nLen, nz = ln[2] / nLen;
  const dPlane = nx * lo[0] + ny * lo[1] + nz * lo[2];
  const anx = Math.abs(nx), any = Math.abs(ny), anz = Math.abs(nz);

  const { positions, indices } = mesh;
  const { bounds, meta, order } = bvh;
  const { r, t } = transform;
  const out = [];
  const stack = new Int32Array(64);
  let sp = 0;
  stack[sp++] = 0;

  while (sp > 0) {
    const node = stack[--sp];
    const nb = node * 6;
    const cx = 0.5 * (bounds[nb] + bounds[nb + 3]);
    const cy = 0.5 * (bounds[nb + 1] + bounds[nb + 4]);
    const cz = 0.5 * (bounds[nb + 2] + bounds[nb + 5]);
    const hx = 0.5 * (bounds[nb + 3] - bounds[nb]);
    const hy = 0.5 * (bounds[nb + 4] - bounds[nb + 1]);
    const hz = 0.5 * (bounds[nb + 5] - bounds[nb + 2]);
    const distC = nx * cx + ny * cy + nz * cz - dPlane;
    const rad = anx * hx + any * hy + anz * hz;
    if (Math.abs(distC) > rad + 1e-6) continue;

    const a = meta[node * 2];
    const c = meta[node * 2 + 1];
    if (c > 0) {
      for (let k = a; k < a + c; k++) {
        const tri = order[k];
        const i0 = (indices ? indices[tri * 3] : tri * 3) * 3;
        const i1 = (indices ? indices[tri * 3 + 1] : tri * 3 + 1) * 3;
        const i2 = (indices ? indices[tri * 3 + 2] : tri * 3 + 2) * 3;
        const x0 = positions[i0], y0 = positions[i0 + 1], z0 = positions[i0 + 2];
        const x1 = positions[i1], y1 = positions[i1 + 1], z1 = positions[i1 + 2];
        const x2 = positions[i2], y2 = positions[i2 + 1], z2 = positions[i2 + 2];

        const d0 = nx * x0 + ny * y0 + nz * z0 - dPlane;
        const d1 = nx * x1 + ny * y1 + nz * z1 - dPlane;
        const d2 = nx * x2 + ny * y2 + nz * z2 - dPlane;

        const s0 = d0 >= 0;
        const s1 = d1 >= 0;
        const s2 = d2 >= 0;
        if (s0 === s1 && s1 === s2) continue;

        let ax, ay, az, bx, by, bz;
        let count = 0;
        if (s0 !== s1) {
          const f = d0 / (d0 - d1);
          ax = x0 + f * (x1 - x0); ay = y0 + f * (y1 - y0); az = z0 + f * (z1 - z0);
          count = 1;
        }
        if (s1 !== s2) {
          const f = d1 / (d1 - d2);
          const px = x1 + f * (x2 - x1), py = y1 + f * (y2 - y1), pz = z1 + f * (z2 - z1);
          if (count === 0) { ax = px; ay = py; az = pz; count = 1; }
          else { bx = px; by = py; bz = pz; count = 2; }
        }
        if (s2 !== s0 && count < 2) {
          const f = d2 / (d2 - d0);
          bx = x2 + f * (x0 - x2); by = y2 + f * (y0 - y2); bz = z2 + f * (z0 - z2);
          count = 2;
        }
        if (count !== 2) continue;
        if ((ax - bx) * (ax - bx) + (ay - by) * (ay - by) + (az - bz) * (az - bz) < 1e-10) continue;

        out.push(
          r[0] * ax + r[1] * ay + r[2] * az + t[0],
          r[3] * ax + r[4] * ay + r[5] * az + t[1],
          r[6] * ax + r[7] * ay + r[8] * az + t[2],
          r[0] * bx + r[1] * by + r[2] * bz + t[0],
          r[3] * bx + r[4] * by + r[5] * bz + t[1],
          r[6] * bx + r[7] * by + r[8] * bz + t[2],
        );
      }
    } else {
      stack[sp++] = a;
      stack[sp++] = -c;
    }
  }
  return out;
}

// ───────────────────────── Persistence ─────────────────────────

/**
 * Restores a saved `plan.mouthScan` entry safely. Older plans without this field
 * return `undefined`; unknown fields from newer versions are preserved.
 */
export function restoreMouthScan(saved) {
  if (!saved || typeof saved !== 'object' || Array.isArray(saved)) return undefined;
  const fileId = typeof saved.fileId === 'string' ? saved.fileId : '';
  const fileName = typeof saved.fileName === 'string' ? saved.fileName : '';
  const points = [];
  if (Array.isArray(saved.points)) {
    for (const pair of saved.points.slice(0, MAX_POINTS)) {
      if (!pair || typeof pair !== 'object') continue;
      const scan = finite3(pair.scan) ? [...pair.scan] : null;
      const cbct = finite3(pair.cbct) ? [...pair.cbct] : null;
      if (scan || cbct) points.push({ scan, cbct });
    }
  }
  let transform = null;
  const tr = saved.transform;
  if (tr && typeof tr === 'object' && isProperRotation(tr.r, 1e-2) && finite3(tr.t)) {
    transform = { r: [...tr.r], t: [...tr.t] };
  }
  const visible = saved.visible === undefined ? true : !!saved.visible;
  const opacity = Number.isFinite(saved.opacity) ? Math.max(10, Math.min(100, saved.opacity)) : 70;
  return {
    ...saved,
    fileId,
    fileName,
    points,
    transform,
    visible,
    opacity,
  };
}
