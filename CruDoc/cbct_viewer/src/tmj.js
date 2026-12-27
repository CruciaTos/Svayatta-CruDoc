// TMJ condyle reslicing: slices along (corrected coronal) and across
// (corrected sagittal) each condyle at a dentist-chosen world point and angle.
// Pure geometry & sampling (no judgement, no DOM / GPU), unit-tested in tmj.test.js.
import { add, mul, sub, worldToIndex } from './core.js';
import { sampleAtIjk } from './ortho.js';

const deg = (d) => (d * Math.PI) / 180;
const clampAngle = (v) => (Number.isFinite(v) ? Math.max(-45, Math.min(45, v)) : 0);
const clampOffset = (v) => (Number.isFinite(v) ? Math.max(-15, Math.min(15, v)) : 0);

// Orthonormal axes in LPS world space for a condyle rotated by `angleDeg` in the axial plane:
// - `along`: mediolateral condylar axis (+x Left at 0 deg)
// - `across`: anteroposterior axis (+y Posterior at 0 deg)
// - `up`: Superior (+z)
export function condyleAxes(angleDeg = 0) {
  const r = deg(angleDeg || 0);
  const c = Math.cos(r);
  const s = Math.sin(r);
  return {
    along: [c, s, 0],
    across: [-s, c, 0],
    up: [0, 0, 1],
  };
}

// Extracts one 2D slice centred on `center` (plus `offsetMm` along the slice normal):
// - mode 'along': corrected coronal (u = along R->L, v = Superior->Inferior, normal = across)
// - mode 'across': corrected sagittal (u = across A->P, v = Superior->Inferior, normal = along)
export function sliceCondyle(
  voxels,
  geo,
  center,
  { mode = 'along', angleDeg = 0, offsetMm = 0, fovMm = 36, stepMm = 0.2, pad = null } = {},
) {
  if (!voxels || !geo || !Array.isArray(center) || center.length < 3) return null;
  const { along, across, up } = condyleAxes(angleDeg);
  const u = mode === 'across' ? across : along;
  const v = mul(up, -1); // image row 0 is top (Superior)
  const normal = mode === 'across' ? along : across;

  const width = Math.max(8, Math.round(fovMm / stepMm));
  const height = width;
  const data = new Float32Array(width * height);
  const valid = new Uint8Array(width * height);

  const sliceCentre = add(center, mul(normal, offsetMm || 0));
  const halfU = ((width - 1) / 2) * stepMm;
  const halfV = ((height - 1) / 2) * stepMm;
  const origin = sub(sub(sliceCentre, mul(u, halfU)), mul(v, halfV));

  // Precompute index increments per pixel step in u and v.
  const oIjk = worldToIndex(origin, geo);
  const uIjk = sub(worldToIndex(add(origin, mul(u, stepMm)), geo), oIjk);
  const vIjk = sub(worldToIndex(add(origin, mul(v, stepMm)), geo), oIjk);
  const dims = geo.dims;

  for (let row = 0; row < height; row++) {
    const rowOff = row * width;
    const ri = oIjk[0] + row * vIjk[0];
    const rj = oIjk[1] + row * vIjk[1];
    const rk = oIjk[2] + row * vIjk[2];
    for (let col = 0; col < width; col++) {
      const val = sampleAtIjk(
        voxels,
        dims,
        ri + col * uIjk[0],
        rj + col * uIjk[1],
        rk + col * uIjk[2],
        pad,
      );
      if (val !== null) {
        data[rowOff + col] = val;
        valid[rowOff + col] = 1;
      }
    }
  }

  return {
    mode,
    width,
    height,
    stepMm,
    fovMm,
    data,
    valid,
    u,
    v,
    normal,
    origin,
    center: [...sliceCentre],
  };
}

// The patient's right is -x: the right joint can not lie to the left of the left one.
export const sidesSwapped = (right, left) => !!right && !!left && right[0] >= left[0];

function validPoint(p) {
  return Array.isArray(p) && p.length >= 3 && p.every(Number.isFinite) ? [p[0], p[1], p[2]] : null;
}

export function restoreTmj(saved) {
  const base = saved && typeof saved === 'object' ? { ...saved } : {};
  return {
    ...base,
    right: validPoint(base.right),
    left: validPoint(base.left),
    rightAngle: clampAngle(base.rightAngle),
    leftAngle: clampAngle(base.leftAngle),
    rightOffset: clampOffset(base.rightOffset),
    leftOffset: clampOffset(base.leftOffset),
  };
}
