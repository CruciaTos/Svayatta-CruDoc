// Orthodontic parallel projections (side & front cephalograms) from the 3D CBCT
// volume after optional head leveling, plus partial-scan coverage checks.
// Pure volume math (no DOM / GPU), unit-tested in ortho.test.js.
import { core, axes, dot, sub, add, mul, centre, worldToIndex, boxCorners } from './core.js';
import { runSync, runAsync } from './steps.js';

const deg = (d) => (d * Math.PI) / 180;
const clamp = (x, lo, hi) => Math.max(lo, Math.min(hi, x));

// Applies R = Rz(yaw) * Rx(pitch) * Ry(roll) to a unit vector.
function rotateVec(v, rollDeg, pitchDeg, yawDeg) {
  const ry = deg(rollDeg || 0);
  const rx = deg(pitchDeg || 0);
  const rz = deg(yawDeg || 0);
  const cy = Math.cos(ry), sy = Math.sin(ry);
  const cx = Math.cos(rx), sx = Math.sin(rx);
  const cz = Math.cos(rz), sz = Math.sin(rz);

  // Ry(roll): tilts S toward L (+x) for positive roll
  const x1 = v[0] * cy + v[2] * sy;
  const y1 = v[1];
  const z1 = -v[0] * sy + v[2] * cy;

  // Rx(pitch): tilts chin up/down
  const x2 = x1;
  const y2 = y1 * cx - z1 * sx;
  const z2 = y1 * sx + z1 * cx;

  // Rz(yaw): turns head left/right
  return [
    x2 * cz - y2 * sz,
    x2 * sz + y2 * cz,
    z2,
  ];
}

// Orthonormal head-leveled basis in DICOM LPS world coordinates:
// L (+x left), P (+y posterior), S (+z superior).
export function levelBasis(rollDeg = 0, pitchDeg = 0, yawDeg = 0) {
  return {
    L: rotateVec([1, 0, 0], rollDeg, pitchDeg, yawDeg),
    P: rotateVec([0, 1, 0], rollDeg, pitchDeg, yawDeg),
    S: rotateVec([0, 0, 1], rollDeg, pitchDeg, yawDeg),
  };
}

// Trilinear sample in stored units at continuous voxel coordinates [u, v, w].
// Returns null outside [-0.5, dims - 0.5] or when the nearest voxel is padValue.
export function sampleAtIjk(voxels, dims, u, v, w, padValue = null) {
  const [nx, ny, nz] = dims;
  if (u < -0.5 || u > nx - 0.5 || v < -0.5 || v > ny - 0.5 || w < -0.5 || w > nz - 0.5) {
    return null;
  }
  const cu = clamp(u, 0, nx - 1);
  const cv = clamp(v, 0, ny - 1);
  const cw = clamp(w, 0, nz - 1);
  const sliceSize = nx * ny;

  if (padValue != null) {
    const ni = Math.round(cu);
    const nj = Math.round(cv);
    const nk = Math.round(cw);
    if (voxels[ni + nj * nx + nk * sliceSize] === padValue) return null;
  }

  const i0 = Math.floor(cu);
  const j0 = Math.floor(cv);
  const k0 = Math.floor(cw);
  const i1 = Math.min(nx - 1, i0 + 1);
  const j1 = Math.min(ny - 1, j0 + 1);
  const k1 = Math.min(nz - 1, k0 + 1);

  const fx = cu - i0;
  const fy = cv - j0;
  const fz = cw - k0;

  const k0Base = k0 * sliceSize;
  const k1Base = k1 * sliceSize;
  const c000 = voxels[i0 + j0 * nx + k0Base];
  const c100 = voxels[i1 + j0 * nx + k0Base];
  const c010 = voxels[i0 + j1 * nx + k0Base];
  const c110 = voxels[i1 + j1 * nx + k0Base];
  const c001 = voxels[i0 + j0 * nx + k1Base];
  const c101 = voxels[i1 + j0 * nx + k1Base];
  const c011 = voxels[i0 + j1 * nx + k1Base];
  const c111 = voxels[i1 + j1 * nx + k1Base];

  if (
    padValue != null &&
    (c000 === padValue || c100 === padValue || c010 === padValue || c110 === padValue ||
      c001 === padValue || c101 === padValue || c011 === padValue || c111 === padValue)
  ) {
    const vals = [c000, c100, c010, c110, c001, c101, c011, c111];
    const wts = [
      (1 - fx) * (1 - fy) * (1 - fz),
      fx * (1 - fy) * (1 - fz),
      (1 - fx) * fy * (1 - fz),
      fx * fy * (1 - fz),
      (1 - fx) * (1 - fy) * fz,
      fx * (1 - fy) * fz,
      (1 - fx) * fy * fz,
      fx * fy * fz,
    ];
    let acc = 0;
    let wSum = 0;
    for (let idx = 0; idx < 8; idx++) {
      if (vals[idx] === padValue) continue;
      acc += vals[idx] * wts[idx];
      wSum += wts[idx];
    }
    return wSum > 0 ? acc / wSum : null;
  }

  const c00 = c000 * (1 - fx) + c100 * fx;
  const c10 = c010 * (1 - fx) + c110 * fx;
  const c01 = c001 * (1 - fx) + c101 * fx;
  const c11 = c011 * (1 - fx) + c111 * fx;
  const c0 = c00 * (1 - fy) + c10 * fy;
  const c1 = c01 * (1 - fy) + c11 * fy;
  return c0 * (1 - fz) + c1 * fz;
}

export function sampleVolume(voxels, geo, worldPt, padValue = null) {
  const [u, v, w] = worldToIndex(worldPt, geo);
  return sampleAtIjk(voxels, geo.dims, u, v, w, padValue);
}

// Parallel projection frame enclosing the entire volume along the chosen view:
// - 'side': the face looks right, as on a ceph film: left=Posterior (+P), right=Anterior (-P), top=Superior (+S), bottom=Inferior (-S), ray=L
// - 'front': left=Patient Right (-L), right=Patient Left (+L), top=Superior (+S), bottom=Inferior (-S), ray=P
export function orthoPlane(geo, view, basis, { maxSide = 1200, stepMm = null } = {}) {
  const C = centre(geo);
  const uAxis = view === 'front' ? basis.L : mul(basis.P, -1);
  const vAxis = mul(basis.S, -1);
  const rayDir = view === 'front' ? basis.P : basis.L;

  let uMin = Infinity, uMax = -Infinity;
  let vMin = Infinity, vMax = -Infinity;
  let tMin = Infinity, tMax = -Infinity;
  for (const c of boxCorners(geo)) {
    const r = sub(c, C);
    const pu = dot(r, uAxis);
    const pv = dot(r, vAxis);
    const pt = dot(r, rayDir);
    if (pu < uMin) uMin = pu;
    if (pu > uMax) uMax = pu;
    if (pv < vMin) vMin = pv;
    if (pv > vMax) vMax = pv;
    if (pt < tMin) tMin = pt;
    if (pt > tMax) tMax = pt;
  }

  const uSpan = Math.max(1e-3, uMax - uMin);
  const vSpan = Math.max(1e-3, vMax - vMin);
  const tSpan = Math.max(1e-3, tMax - tMin);
  const minSpacing = Math.min(...geo.spacing);
  const mmPerPx = Math.max(minSpacing, Math.max(uSpan, vSpan) / maxSide);
  const rayStepMm = stepMm || minSpacing;

  const width = Math.max(1, Math.round(uSpan / mmPerPx));
  const height = Math.max(1, Math.round(vSpan / mmPerPx));
  const u0 = (uMin + uMax) / 2 - ((width - 1) / 2) * mmPerPx;
  const v0 = (vMin + vMax) / 2 - ((height - 1) / 2) * mmPerPx;
  const topLeftWorld = add(C, add(mul(uAxis, u0), mul(vAxis, v0)));

  return {
    view,
    width,
    height,
    mmPerPx,
    rayStepMm,
    uAxis,
    vAxis,
    rayDir,
    u0,
    v0,
    tMin,
    tMax,
    tSpan,
    topLeftWorld,
    centre: C,
  };
}

// Sums attenuation above `air` along parallel rays through the volume.
// One image row per yield so UI rendering stays responsive via projectOrthoAsync.
export function* projectOrthoSteps(
  voxels,
  geo,
  { view = 'side', roll = 0, pitch = 0, yaw = 0, air = -1000, pad = null, maxSide = 1200, stepMm = null } = {},
) {
  const basis = levelBasis(roll, pitch, yaw);
  const plane = orthoPlane(geo, view, basis, { maxSide, stepMm });
  const { width, height, mmPerPx, rayStepMm, uAxis, vAxis, rayDir, u0, v0, tMin, tMax, centre: C } = plane;

  const data = new Float32Array(width * height);
  const validCounts = new Uint16Array(width * height);
  const a = axes(geo);
  const [sx, sy, sz] = geo.spacing;
  const dims = geo.dims;

  const toStepIjk = (vec, scale) => [
    (dot(vec, a.x) * scale) / sx,
    (dot(vec, a.y) * scale) / sy,
    (dot(vec, a.z) * scale) / sz,
  ];

  const du = toStepIjk(uAxis, mmPerPx);
  const dv = toStepIjk(vAxis, mmPerPx);
  const dt = toStepIjk(rayDir, rayStepMm);
  const startWorld = add(C, add(add(mul(uAxis, u0), mul(vAxis, v0)), mul(rayDir, tMin)));
  const startIjk = worldToIndex(startWorld, geo);
  const steps = Math.max(1, Math.ceil((tMax - tMin) / rayStepMm) + 1);

  for (let row = 0; row < height; row++) {
    const rowOff = row * width;
    const ri = startIjk[0] + row * dv[0];
    const rj = startIjk[1] + row * dv[1];
    const rk = startIjk[2] + row * dv[2];

    for (let col = 0; col < width; col++) {
      let ui = ri + col * du[0];
      let uj = rj + col * du[1];
      let uk = rk + col * du[2];
      let sum = 0;
      let count = 0;

      for (let s = 0; s < steps; s++) {
        const val = sampleAtIjk(voxels, dims, ui, uj, uk, pad);
        if (val !== null) {
          if (val > air) sum += (val - air) * rayStepMm;
          count++;
        }
        ui += dt[0];
        uj += dt[1];
        uk += dt[2];
      }

      data[rowOff + col] = sum;
      validCounts[rowOff + col] = Math.min(65535, count);
    }
    yield;
  }

  let hasEmpty = false;
  for (let i = 0; i < validCounts.length; i++) {
    if (validCounts[i] === 0) {
      hasEmpty = true;
      break;
    }
  }

  return {
    ...plane,
    data,
    validCounts,
    hasEmpty,
  };
}

export const projectOrtho = (voxels, geo, opts) => runSync(projectOrthoSteps(voxels, geo, opts));
export const projectOrthoAsync = (voxels, geo, opts, budgetMs = 10, cancelled = null) =>
  runAsync(projectOrthoSteps(voxels, geo, opts), budgetMs, cancelled);

// Converts a float projection into 8-bit radiographic grayscale (0..255).
// Uses the 99.5th percentile of valid non-zero sums so metal crowns/implants do not
// crush soft tissue & bone contrast; pixels with validCounts === 0 stay strictly 0.
export function orthoToGray8(proj) {
  const { data, validCounts, width, height } = proj;
  const n = width * height;
  const pixels = new Uint8Array(n);

  const nonZero = [];
  for (let i = 0; i < n; i++) {
    if (validCounts[i] > 0 && data[i] > 0) nonZero.push(data[i]);
  }
  if (!nonZero.length) return { width, height, pixels };

  nonZero.sort((a, b) => a - b);
  const hi = nonZero[Math.min(nonZero.length - 1, Math.floor(nonZero.length * 0.995))] || nonZero[nonZero.length - 1];
  const invHi = hi > 0 ? 1 / hi : 1;

  for (let i = 0; i < n; i++) {
    if (validCounts[i] === 0 || data[i] <= 0) continue;
    const t = clamp(data[i] * invHi, 0, 1);
    pixels[i] = Math.round(Math.pow(t, 0.75) * 255);
  }
  return { width, height, pixels };
}

// Checks whether the CBCT volume covers the full face/cranium or cuts off at any edge.
// Never invents or fills missing anatomy; reports clipped edges & small FOV plainly.
export function inspectCoverage(voxels, geo, meta, { roll = 0, pitch = 0, yaw = 0 } = {}) {
  const basis = levelBasis(roll, pitch, yaw);
  const off = (meta && meta.values && meta.values.valueOffset) || 0;
  const bone = ((meta && meta.landmarks && meta.landmarks.bone) ?? 300) - off;
  const pad = meta && meta.values && meta.values.padValue != null ? meta.values.padValue - off : null;

  // Physical extents along leveled L, P, S axes.
  const C = centre(geo);
  let lMin = Infinity, lMax = -Infinity;
  let pMin = Infinity, pMax = -Infinity;
  let sMin = Infinity, sMax = -Infinity;
  for (const c of boxCorners(geo)) {
    const r = sub(c, C);
    const dl = dot(r, basis.L);
    const dp = dot(r, basis.P);
    const ds = dot(r, basis.S);
    if (dl < lMin) lMin = dl; if (dl > lMax) lMax = dl;
    if (dp < pMin) pMin = dp; if (dp > pMax) pMax = dp;
    if (ds < sMin) sMin = ds; if (ds > sMax) sMax = ds;
  }
  const fovMm = [lMax - lMin, pMax - pMin, sMax - sMin];
  // Full craniofacial lateral/PA ceph coverage typically spans >= 140 mm S-I and A-P, >= 120 mm L-R.
  const smallFov = fovMm[2] < 140 || fovMm[1] < 140 || fovMm[0] < 120;

  const [nx, ny, nz] = geo.dims;
  const a = axes(geo);
  const axisVecs = [a.x, a.y, a.z];
  const clipped = new Set();

  // For each of the 6 volume faces, find its closest anatomical side and check if
  // bone reaches the boundary slab (outer 2 slices).
  const faces = [
    { axis: 0, idx: 0, sign: -1 },
    { axis: 0, idx: nx - 1, sign: 1 },
    { axis: 1, idx: 0, sign: -1 },
    { axis: 1, idx: ny - 1, sign: 1 },
    { axis: 2, idx: 0, sign: -1 },
    { axis: 2, idx: nz - 1, sign: 1 },
  ];

  const anatLabel = (nVec) => {
    const scores = [
      ['left', dot(nVec, basis.L)],
      ['right', -dot(nVec, basis.L)],
      ['back', dot(nVec, basis.P)],
      ['front', -dot(nVec, basis.P)],
      ['top', dot(nVec, basis.S)],
      ['bottom', -dot(nVec, basis.S)],
    ];
    scores.sort((x, y) => y[1] - x[1]);
    return scores[0][0];
  };

  const stride0 = Math.max(1, Math.floor(nx / 48));
  const stride1 = Math.max(1, Math.floor(ny / 48));
  const stride2 = Math.max(1, Math.floor(nz / 48));
  const sliceSize = nx * ny;

  for (const f of faces) {
    if (geo.dims[f.axis] < 2) continue;
    const outward = mul(axisVecs[f.axis], f.sign);
    const label = anatLabel(outward);
    const slices = [f.idx, clamp(f.idx - f.sign, 0, geo.dims[f.axis] - 1)];
    let hits = 0;
    let total = 0;

    for (const sIdx of slices) {
      if (f.axis === 0) {
        for (let k = 0; k < nz; k += stride2) {
          for (let j = 0; j < ny; j += stride1) {
            const val = voxels[sIdx + j * nx + k * sliceSize];
            if (pad != null && val === pad) continue;
            total++;
            if (val >= bone) hits++;
          }
        }
      } else if (f.axis === 1) {
        for (let k = 0; k < nz; k += stride2) {
          for (let i = 0; i < nx; i += stride0) {
            const val = voxels[i + sIdx * nx + k * sliceSize];
            if (pad != null && val === pad) continue;
            total++;
            if (val >= bone) hits++;
          }
        }
      } else {
        const base = sIdx * sliceSize;
        for (let j = 0; j < ny; j += stride1) {
          for (let i = 0; i < nx; i += stride0) {
            const val = voxels[base + j * nx + i];
            if (pad != null && val === pad) continue;
            total++;
            if (val >= bone) hits++;
          }
        }
      }
    }

    if (hits >= 4 && total > 0 && hits / total >= 0.008) {
      clipped.add(label);
    }
  }

  const order = ['top', 'bottom', 'front', 'back', 'right', 'left'];
  const clippedEdges = order.filter((e) => clipped.has(e));
  const partial = smallFov || clippedEdges.length > 0;
  let message = '';
  if (partial) {
    const dimsText = `${Math.round(fovMm[0])} × ${Math.round(fovMm[1])} × ${Math.round(fovMm[2])} mm`;
    if (clippedEdges.length > 0) {
      message = `Scan (${dimsText}) does not reach the whole face (cut off at ${clippedEdges.join(', ')}). Missing parts are left blank.`;
    } else {
      message = `Scan field (${dimsText}) is smaller than a full head ceph. Missing parts are left blank.`;
    }
  }

  return { partial, smallFov, clippedEdges, fovMm, message };
}

export function orthoMetaParams(meta) {
  const off = (meta && meta.values && meta.values.valueOffset) || 0;
  const L = (meta && meta.landmarks) || {};
  return {
    air: (L.air != null ? L.air : -1000) - off,
    pad: meta && meta.values && meta.values.padValue != null ? meta.values.padValue - off : null,
  };
}

export function restoreOrtho(saved) {
  const base = saved && typeof saved === 'object' ? { ...saved } : {};
  const clampDeg = (v) => (Number.isFinite(v) ? Math.max(-30, Math.min(30, v)) : 0);
  return {
    ...base,
    roll: clampDeg(base.roll),
    pitch: clampDeg(base.pitch),
    yaw: clampDeg(base.yaw),
  };
}

export function isDentalScan() {
  return !!core.meta && (!core.meta.kind || core.meta.kind === 'dental');
}
