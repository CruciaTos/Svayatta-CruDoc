// The air between two levels, filled from a point the dentist clicks: volume and
// the cross-section area level by level. CBCT values are not true Hounsfield
// units, so the air limit comes from the scan itself. No normal / abnormal.
// Levels are world z (mm), the planes the axial view shows. Pure, unit-tested.
import { worldToIndex, indexToWorld, axes } from './core.js';

export const MAX_CELLS = { pc: 16e6, tablet: 8e6, phone: 4e6 };

// Halfway between this scan's own air and soft-tissue levels (real units).
export const defaultLimit = (landmarks) => Math.round((landmarks.air + landmarks.soft) / 2);

// A generator, so the caller can run it in small steps. `limit` and `pad` are
// stored values. Returns { error: 'levels' | 'seed' | 'leak' | 'closed' } or
// { mask, dims, geo (of the mask's grid), volumeMm3, bins: { z0, h, area }, min: { mm2, z, centre } }.
export function* fillAirway(voxels, geo, { top, bottom, seed, limit, pad = null, maxCells = MAX_CELLS.pc }) {
  const zLo = Math.min(top, bottom);
  const zHi = Math.max(top, bottom);
  if (!(zHi - zLo > 0)) return { error: 'levels' };
  const [nx, ny, nz] = geo.dims;
  const s = Math.max(1, Math.ceil(Math.cbrt((nx * ny * nz) / maxCells) - 1e-9));
  const dims = geo.dims.map((n) => Math.max(1, Math.floor(n / s)));
  const [gx, gy, gz] = dims;
  const off = Math.floor(s / 2); // the voxel at the middle of each cell
  const grid = { dims, spacing: geo.spacing.map((x) => x * s), direction: geo.direction, origin: indexToWorld([(s - 1) / 2, (s - 1) / 2, (s - 1) / 2], geo) };
  const a = axes(grid);
  const dz = [a.x[2] * grid.spacing[0], a.y[2] * grid.spacing[1], a.z[2] * grid.spacing[2]];
  const zOf = (i, j, k) => grid.origin[2] + i * dz[0] + j * dz[1] + k * dz[2];
  const inBand = (z) => z >= zLo - 1e-6 && z <= zHi + 1e-6;
  const value = (i, j, k) => voxels[i * s + off + nx * (j * s + off + ny * (k * s + off))];
  const hardPad = pad != null && pad >= limit; // padding that does not read as air is an edge of the scan too

  // The clicked cell, or an air cell right beside it.
  const at = worldToIndex(seed, grid).map(Math.round);
  let start = -1;
  for (let r = 0; r <= 1 && start < 0; r++) {
    for (let dk = -r; dk <= r && start < 0; dk++) for (let dj = -r; dj <= r && start < 0; dj++) for (let di = -r; di <= r && start < 0; di++) {
      const i = at[0] + di;
      const j = at[1] + dj;
      const k = at[2] + dk;
      if (i < 0 || j < 0 || k < 0 || i >= gx || j >= gy || k >= gz) continue;
      if (value(i, j, k) < limit && inBand(zOf(i, j, k))) start = i + gx * (j + gy * k);
    }
  }
  if (start < 0) return { error: 'seed' };

  const mask = new Uint8Array(gx * gy * gz); // 1 = airway, 2 = looked at, not airway
  let stack = new Int32Array(1 << 16);
  let n = 0;
  let count = 0;
  let leak = false;
  const push = (i, j, k) => {
    const u = i + gx * (j + gy * k);
    if (mask[u]) return;
    if (!inBand(zOf(i, j, k))) return;
    const v = value(i, j, k);
    if (hardPad && v === pad) leak = true;
    if (v >= limit) {
      mask[u] = 2;
      return;
    }
    mask[u] = 1;
    if (n === stack.length) {
      const bigger = new Int32Array(n * 2);
      bigger.set(stack);
      stack = bigger;
    }
    stack[n++] = u;
  };
  push(start % gx, ((start / gx) | 0) % gy, (start / (gx * gy)) | 0);

  // Bins of one grid layer, lined up with the voxel layers.
  const h = Math.max(...dz.map(Math.abs));
  const spread = Math.abs(dz[0]) + Math.abs(dz[1]) + Math.abs(dz[2]);
  const tilted = spread - h > h * 0.02;
  const zRef = zOf(start % gx, ((start / gx) | 0) % gy, (start / (gx * gy)) | 0);
  const z0 = zRef - Math.ceil((zRef - zLo) / h) * h;
  const nb = Math.ceil((zHi - z0) / h) + 2;
  const vol = new Float64Array(nb);
  const sum = [new Float64Array(nb), new Float64Array(nb), new Float64Array(nb)];
  const cell = grid.spacing[0] * grid.spacing[1] * grid.spacing[2];
  let low = Infinity; // how far the air reaches
  let high = -Infinity;

  while (n) {
    const u = stack[--n];
    const i = u % gx;
    const j = ((u / gx) | 0) % gy;
    const k = (u / (gx * gy)) | 0;
    // Air reaching a face of the scan has left the airway or the scan.
    if (i === 0 || j === 0 || k === 0 || i === gx - 1 || j === gy - 1 || k === gz - 1) return { error: 'leak' };
    count++;
    const z = zOf(i, j, k);
    if (z < low) low = z;
    if (z > high) high = z;
    const f = (z - z0) / h;
    const b = Math.floor(f + 1e-6);
    const share = Math.max(0, f - b);
    const p = indexToWorld([i, j, k], grid);
    for (const [bin, w] of [[b, 1 - share], [b + 1, share]]) {
      if (bin < 0 || bin >= nb || w < 1e-6) continue;
      vol[bin] += w * cell;
      for (let q = 0; q < 3; q++) sum[q][bin] += w * cell * p[q];
    }
    push(i - 1, j, k);
    push(i + 1, j, k);
    push(i, j - 1, k);
    push(i, j + 1, k);
    push(i, j, k - 1);
    push(i, j, k + 1);
    if (leak) return { error: 'leak' };
    if (count % 20000 === 0) yield count;
  }

  // The air must run from one level to the other: a closed airway has no smallest area.
  if (low > zLo + spread * 1.01 || high < zHi - spread * 1.01) return { error: 'closed' };

  const area = Float64Array.from(vol, (v) => v / h);
  // On a tilted scan the layers next to a level are only partly filled: not a narrow spot.
  const margin = tilted ? spread : 0;
  let min = null;
  for (let b = 0; b < nb; b++) {
    const z = z0 + b * h;
    if (!area[b] || z < zLo + margin - 1e-6 || z > zHi - margin + 1e-6) continue;
    if (!min || area[b] < min.mm2) min = { mm2: area[b], z, centre: [sum[0][b] / vol[b], sum[1][b] / vol[b], sum[2][b] / vol[b]] };
  }
  if (!min) return { error: 'levels' };
  return { mask, dims, geo: grid, volumeMm3: count * cell, bins: { z0, h, area }, min, zLo, zHi };
}

// The area of the level a point is on (0 outside the levels).
export function areaAt(result, z) {
  const b = Math.round((z - result.bins.z0) / result.bins.h);
  return result.bins.area[b] || 0;
}

// Narrow (light) to wide (deep): one hue, so it says size and nothing else.
const RAMP = [[214, 255, 246], [63, 190, 196], [20, 86, 150]];
export function areaColor(mm2, lo, hi) {
  const t = hi > lo ? Math.max(0, Math.min(1, (mm2 - lo) / (hi - lo))) * (RAMP.length - 1) : 0;
  const i = Math.min(RAMP.length - 2, Math.floor(t));
  return RAMP[i].map((c, q) => Math.round(c + (RAMP[i + 1][q] - c) * (t - i)));
}

// The mask cut down to the airway (plus one empty cell around), ready for the mesher.
export function cropMask({ mask, dims, geo }) {
  const [gx, gy, gz] = dims;
  const lo = [gx, gy, gz];
  const hi = [0, 0, 0];
  for (let k = 0, u = 0; k < gz; k++) for (let j = 0; j < gy; j++) for (let i = 0; i < gx; i++, u++) {
    if (mask[u] !== 1) continue;
    if (i < lo[0]) lo[0] = i;
    if (j < lo[1]) lo[1] = j;
    if (k < lo[2]) lo[2] = k;
    if (i > hi[0]) hi[0] = i;
    if (j > hi[1]) hi[1] = j;
    if (k > hi[2]) hi[2] = k;
  }
  const out = [0, 1, 2].map((q) => hi[q] - lo[q] + 3);
  const grid = new Float32Array(out[0] * out[1] * out[2]);
  for (let k = lo[2]; k <= hi[2]; k++) for (let j = lo[1]; j <= hi[1]; j++) for (let i = lo[0]; i <= hi[0]; i++) {
    if (mask[i + gx * (j + gy * k)] === 1) grid[i - lo[0] + 1 + out[0] * (j - lo[1] + 1 + out[1] * (k - lo[2] + 1))] = 1;
  }
  return { grid, dims: out, geo: { ...geo, dims: out, origin: indexToWorld([lo[0] - 1, lo[1] - 1, lo[2] - 1], geo) } };
}

const MESSAGES = {
  levels: 'The two levels are too close together. Set them again.',
  seed: 'That point is not air between the two levels. Click inside the airway.',
  leak: 'The air reaches the edge of the scan or leaks outside, so there is no number. Move a level or lower the air limit.',
  closed: 'The air does not run from the top level to the bottom level: it is closed on the way, or a level is outside the airway. Check the slices, move a level or raise the air limit.',
};
export const airwayProblem = (error) => MESSAGES[error] || '';

export function airwayLines(result) {
  return [
    `Volume ${(result.volumeMm3 / 1000).toFixed(1)} cm³`,
    `Smallest area ${Math.round(result.min.mm2)} mm², ${(result.zHi - result.min.z).toFixed(1)} mm below the top level`,
  ];
}
