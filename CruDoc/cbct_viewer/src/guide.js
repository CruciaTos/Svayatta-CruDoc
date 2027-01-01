// The surgical guide: a shell that sits on the teeth of the mouth scan, with a
// hole over each planned implant. Pure numbers (no DOM, no vtk objects), run in
// a worker and unit-tested in guide.test.js.
//
// How it is made, all in a frame whose up is the way the guide is lifted off:
// 1. The biting plane gives that frame; the tooth tops give the line of the arch.
// 2. The distance to the mouth scan is worked out on a fine grid, then swept
//    downwards, so that undercuts are filled and the guide can be put on.
// 3. Shell, bar and sleeve holders are joined; the teeth (with their gap), the
//    holes and the windows are cut out; the rest becomes one closed surface.
import { isosurface, blur } from './mesher.js';
import { weld } from './mesh/parse.js';

export const GUIDE_DEFAULTS = Object.freeze({
  right: 25, // mm along the arch, from the last implant on that side
  left: 25,
  depth: 4, // how far down the teeth
  thickness: 2.5,
  gap: 0.1, // to the teeth
  gumGap: 0.5,
  bar: 4, // height of the bar that holds the sleeve
  tiltAP: 0, // degrees, added to the way the guide is put on
  tiltLR: 0,
  tolerance: 0.05, // added all round the hole
  windowSize: 4,
  windows: [],
});
// Typing guards only, not clinical limits.
export const SLEEVE_RANGE = { hole: [1.5, 12], height: [2, 15], distance: [0, 25] };
const RANGE = { right: [0, 60], left: [0, 60], depth: [1, 10], thickness: [1, 6], gap: [0, 1], gumGap: [0, 3], bar: [2, 12], tiltAP: [-30, 30], tiltLR: [-30, 30], tolerance: [0, 0.5], windowSize: [1, 10] };

const STEP = 0.25; // mm between grid points, more when the guide would not fit in memory
const MAX_STEP = 0.4;
const WALL = 4; // mm under the top of a tooth where its steep sides are looked for
const TOOTH_BAND = 3; // mm under the biting plane that is still tooth, never gum

const finite3 = (p) => Array.isArray(p) && p.length === 3 && p.every(Number.isFinite);
const clamp = (x, lo, hi) => Math.max(lo, Math.min(hi, x));
const dot = (a, b) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
const cross = (a, b) => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
const norm = (a) => {
  const l = Math.hypot(...a) || 1;
  return a.map((x) => x / l);
};

export function sleeveReady(s) {
  return !!s && typeof s === 'object' && Object.entries(SLEEVE_RANGE).every(([k, [lo, hi]]) => Number.isFinite(s[k]) && s[k] >= lo && s[k] <= hi);
}

export function restoreGuide(saved) {
  if (!saved || typeof saved !== 'object' || Array.isArray(saved)) return undefined;
  const out = { ...GUIDE_DEFAULTS, ...saved };
  for (const [k, [lo, hi]] of Object.entries(RANGE)) out[k] = Number.isFinite(saved[k]) ? clamp(saved[k], lo, hi) : GUIDE_DEFAULTS[k];
  out.windows = Array.isArray(saved.windows) ? saved.windows.filter(finite3).map((p) => [...p]) : [];
  return out;
}

// ───────────────────────── Heights seen from above ─────────────────────────

// The highest point of the mesh over each grid column (-Infinity: nothing there).
export function heights(p, indices, triangles, x0, y0, step, nx, ny) {
  const out = new Float32Array(nx * ny).fill(-Infinity);
  const eps = 1e-5;
  for (let t = 0; t < triangles; t++) {
    const a = (indices ? indices[t * 3] : t * 3) * 3;
    const b = (indices ? indices[t * 3 + 1] : t * 3 + 1) * 3;
    const c = (indices ? indices[t * 3 + 2] : t * 3 + 2) * 3;
    const ax = (p[a] - x0) / step, ay = (p[a + 1] - y0) / step;
    const bx = (p[b] - x0) / step, by = (p[b + 1] - y0) / step;
    const cx = (p[c] - x0) / step, cy = (p[c + 1] - y0) / step;
    const i0 = Math.max(0, Math.ceil(Math.min(ax, bx, cx) - eps));
    const i1 = Math.min(nx - 1, Math.floor(Math.max(ax, bx, cx) + eps));
    const j0 = Math.max(0, Math.ceil(Math.min(ay, by, cy) - eps));
    const j1 = Math.min(ny - 1, Math.floor(Math.max(ay, by, cy) + eps));
    if (i0 > i1 || j0 > j1) continue;
    const area = (bx - ax) * (cy - ay) - (cx - ax) * (by - ay);
    if (Math.abs(area) < 1e-9) continue;
    for (let j = j0; j <= j1; j++) {
      for (let i = i0; i <= i1; i++) {
        const u = ((i - ax) * (cy - ay) - (cx - ax) * (j - ay)) / area;
        const v = ((bx - ax) * (j - ay) - (i - ax) * (by - ay)) / area;
        if (u < -eps || v < -eps || u + v > 1 + eps) continue;
        const z = p[a + 2] + u * (p[b + 2] - p[a + 2]) + v * (p[c + 2] - p[a + 2]);
        if (z > out[j * nx + i]) out[j * nx + i] = z;
      }
    }
  }
  return out;
}

function boundsOf(p) {
  const b = [Infinity, -Infinity, Infinity, -Infinity, Infinity, -Infinity];
  for (let i = 0; i < p.length; i += 3) {
    for (let k = 0; k < 3; k++) {
      const v = p[i + k];
      if (v < b[k * 2]) b[k * 2] = v;
      if (v > b[k * 2 + 1]) b[k * 2 + 1] = v;
    }
  }
  return b;
}

function heightMap(p, mesh, step) {
  const b = boundsOf(p);
  const nx = Math.ceil((b[1] - b[0]) / step) + 3;
  const ny = Math.ceil((b[3] - b[2]) / step) + 3;
  const x0 = b[0] - step;
  const y0 = b[2] - step;
  return { h: heights(p, mesh.indices, mesh.triangles, x0, y0, step, nx, ny), nx, ny, x0, y0, step };
}

// ───────────────────────── The frame of the guide ─────────────────────────

const toFrame = (f, p) => {
  const d = [p[0] - f.o[0], p[1] - f.o[1], p[2] - f.o[2]];
  return [dot(f.x, d), dot(f.y, d), dot(f.z, d)];
};
const fromFrame = (f, q) => [0, 1, 2].map((k) => f.o[k] + q[0] * f.x[k] + q[1] * f.y[k] + q[2] * f.z[k]);

function frameOf(z, o) {
  const up = norm(z);
  const y = norm(cross(up, [1, 0, 0]));
  return { x: cross(y, up), y, z: up, o };
}

// Every point of the mesh in frame `f`, for a scan placed by `tr`.
function meshIn(f, tr, positions) {
  const out = new Float32Array(positions.length);
  const { r, t } = tr;
  for (let i = 0; i < positions.length; i += 3) {
    const a = positions[i], b = positions[i + 1], c = positions[i + 2];
    const x = r[0] * a + r[1] * b + r[2] * c + t[0] - f.o[0];
    const y = r[3] * a + r[4] * b + r[5] * c + t[1] - f.o[1];
    const z = r[6] * a + r[7] * b + r[8] * c + t[2] - f.o[2];
    out[i] = f.x[0] * x + f.x[1] * y + f.x[2] * z;
    out[i + 1] = f.y[0] * x + f.y[1] * y + f.y[2] * z;
    out[i + 2] = f.z[0] * x + f.z[1] * y + f.z[2] * z;
  }
  return out;
}

// The plane the tooth tops lie in: z = a x + b y + c, or null. Teeth are the
// highest things on the scan, so a plane with much above it is not the one.
function bitingPlane(map) {
  const { h, nx, ny, x0, y0, step } = map;
  const R = Math.max(1, Math.round(1.5 / step));
  const W = Math.round(4 / step);
  const tops = [];
  for (let j = 1; j < ny - 1; j++) {
    for (let i = 1; i < nx - 1; i++) {
      const z = h[j * nx + i];
      if (z === -Infinity) continue;
      let top = true;
      for (let b = Math.max(0, j - R); top && b <= Math.min(ny - 1, j + R); b++) {
        for (let a = Math.max(0, i - R); a <= Math.min(nx - 1, i + R); a++) if (h[b * nx + a] > z) { top = false; break; }
      }
      // A cusp or edge stands out from what is round it; bumps on the gum do not.
      let low = z;
      for (let b = Math.max(0, j - W); top && b <= Math.min(ny - 1, j + W); b++) {
        for (let a = Math.max(0, i - W); a <= Math.min(nx - 1, i + W); a++) { const q = h[b * nx + a]; if (q < low && q > -Infinity) low = q; }
      }
      if (top && z - low > 2) tops.push([x0 + i * step, y0 + j * step, z]);
    }
  }
  if (tops.length < 4) return null;
  let seed = 7;
  const pick = () => tops[(seed = (seed * 1103515245 + 12345) % 2147483648) % tops.length];
  let best = null;
  for (let n = 0; n < 4000; n++) {
    const [p, q, r] = [pick(), pick(), pick()];
    const ux = q[0] - p[0], uy = q[1] - p[1], vx = r[0] - p[0], vy = r[1] - p[1];
    const det = ux * vy - uy * vx;
    if (Math.abs(det) < 8) continue;
    const a = ((q[2] - p[2]) * vy - (r[2] - p[2]) * uy) / det;
    const b = ((r[2] - p[2]) * ux - (q[2] - p[2]) * vx) / det;
    const lean = Math.hypot(a, b);
    if (lean > 0.7) continue; // over 35 degrees: no mouth is held like that
    const c = p[2] - a * p[0] - b * p[1];
    let score = -4 * lean;
    for (const s of tops) {
      const d = s[2] - a * s[0] - b * s[1] - c;
      if (Math.abs(d) < 1.2) score += 1;
      else if (d > 2) score -= 2;
    }
    if (!best || score > best.score) best = { score, a, b, c };
  }
  if (!best) return null;
  // Least squares over the tops that agree. The small extra term keeps a single
  // row of teeth from tipping sideways on the difference between its two cusps.
  const near = tops.filter((s) => Math.abs(s[2] - best.a * s[0] - best.b * s[1] - best.c) < 1.5);
  const m = [0, 1, 2].map((k) => near.reduce((v, s) => v + s[k], 0) / near.length);
  let xx = 9 * near.length, yy = 9 * near.length, xy = 0, xz = 0, yz = 0;
  for (const s of near) {
    const x = s[0] - m[0], y = s[1] - m[1], z = s[2] - m[2];
    xx += x * x; yy += y * y; xy += x * y; xz += x * z; yz += y * z;
  }
  const det = xx * yy - xy * xy;
  const a = (xz * yy - yz * xy) / det;
  const b = (yz * xx - xz * xy) / det;
  return { a, b, at: m, teeth: near.length };
}

// ───────────────────────── The line of the arch ─────────────────────────

// Map cells that are tooth: near the biting plane, in patches of a real size.
function toothCells(map) {
  const { h, nx, ny, step } = map;
  const mask = new Uint8Array(nx * ny);
  for (let n = 0; n < mask.length; n++) mask[n] = h[n] >= -TOOTH_BAND ? 1 : 0;
  const cells = [];
  const stack = [];
  for (let n = 0; n < mask.length; n++) {
    if (mask[n] !== 1) continue;
    const patch = [];
    stack.push(n);
    mask[n] = 2;
    while (stack.length) {
      const c = stack.pop();
      patch.push(c);
      const i = c % nx;
      for (const m of [i > 0 ? c - 1 : -1, i < nx - 1 ? c + 1 : -1, c - nx, c + nx]) if (m >= 0 && m < mask.length && mask[m] === 1) { mask[m] = 2; stack.push(m); }
    }
    if (patch.length * step * step >= 5) for (const c of patch) cells.push([map.x0 + (c % nx) * step, map.y0 + Math.floor(c / nx) * step]);
  }
  return cells;
}

// From `centre` every direction meets the arch once: the middle of the teeth in
// each direction. Returns { width, points } (points in order round the centre).
function archFrom(centre, cells, full) {
  const N = 180;
  const bins = Array.from({ length: N }, () => []);
  for (const [x, y] of cells) {
    const a = Math.atan2(y - centre[1], x - centre[0]);
    bins[Math.min(N - 1, Math.floor(((a + Math.PI) / (2 * Math.PI)) * N))].push(Math.hypot(x - centre[0], y - centre[1]));
  }
  let gapAt = 0, gap = -1;
  for (let i = 0; i < N; i++) {
    if (!bins[i].length) continue;
    let g = 0;
    while (g < N && !bins[(i + 1 + g) % N].length) g++;
    if (g > gap) { gap = g; gapAt = (i + 1 + g) % N; }
  }
  let width = 0, count = 0;
  const seen = [];
  for (let n = 0; n < N; n++) {
    const b = bins[(gapAt + n) % N];
    if (!b.length) continue;
    b.sort((p, q) => p - q);
    const lo = b[Math.floor(b.length * 0.05)];
    const hi = b[Math.floor(b.length * 0.95)];
    width += (hi - lo) * b.length;
    count += b.length;
    seen.push([n, (lo + hi) / 2]);
  }
  // Teeth nearly all the way round mean the centre lies among them.
  width = width / count + (gap < N / 12 ? 50 : 0);
  if (!full) return { width };
  const r = [];
  for (let k = 0; k < seen.length; k++) {
    const [n, v] = seen[k];
    r[n] = v;
    if (k) { const [m, u] = seen[k - 1]; for (let q = m + 1; q < n; q++) r[q] = u + ((v - u) * (q - m)) / (n - m); }
  }
  const from = seen[0][0];
  const at = (n) => r[clamp(n, from, r.length - 1)];
  const points = [];
  for (let n = from; n < r.length; n++) {
    let s = 0;
    for (let q = -4; q <= 4; q++) s += at(n + q) * (5 - Math.abs(q));
    const a = ((gapAt + n + 0.5) / N) * 2 * Math.PI - Math.PI;
    points.push([centre[0] + Math.cos(a) * (s / 25), centre[1] + Math.sin(a) * (s / 25)]);
  }
  return { width, points };
}

const END = 30; // mm

// The arch as points 1 mm apart, from the patient's right to the left.
// `midX`: the middle of the head in the frame, to tell the side of a short scan.
export function archLine(cells, midX, frontSign) {
  if (cells.length < 40) return null;
  const c = [0, 1].map((k) => cells.reduce((s, p) => s + p[k], 0) / cells.length);
  let xx = 0, yy = 0, xy = 0;
  for (const p of cells) {
    xx += (p[0] - c[0]) ** 2; yy += (p[1] - c[1]) ** 2; xy += (p[0] - c[0]) * (p[1] - c[1]);
  }
  const ang = 0.5 * Math.atan2(2 * xy, xx - yy);
  const main = [Math.cos(ang), Math.sin(ang)];
  const side = [-main[1], main[0]];
  const some = cells.filter((_, i) => i % Math.ceil(cells.length / 1500) === 0);
  let best = null;
  for (let a = -60; a <= 60; a += 4) {
    for (let b = -24; b <= 24; b += 4) {
      const at = [c[0] + side[0] * a + main[0] * b, c[1] + side[1] * a + main[1] * b];
      const w = archFrom(at, some, false).width;
      if (!best || w < best.w) best = { w, at };
    }
  }
  let pts = archFrom(best.at, cells, true).points;
  if (pts.length < 3) return null;
  // One point per mm, then straight on at both ends, for an implant behind the last tooth.
  const line = [pts[0]];
  let left = 1;
  for (let i = 1; i < pts.length; i++) {
    let p = pts[i - 1];
    const q = pts[i];
    let d = Math.hypot(q[0] - p[0], q[1] - p[1]);
    while (d >= left) {
      p = [p[0] + ((q[0] - p[0]) * left) / d, p[1] + ((q[1] - p[1]) * left) / d];
      line.push(p);
      d -= left;
      left = 1;
    }
    left -= d;
  }
  if (line.length < 8) return null;
  const extend = (p, q) => {
    const d = Math.hypot(p[0] - q[0], p[1] - q[1]) || 1;
    return Array.from({ length: END }, (_, i) => [p[0] + ((p[0] - q[0]) / d) * (i + 1), p[1] + ((p[1] - q[1]) / d) * (i + 1)]);
  };
  const n = line.length;
  pts = [...extend(line[0], line[5]).reverse(), ...line, ...extend(line[n - 1], line[n - 6])];
  // Right to left: across the mouth, or for one side only by which side it is.
  const [p, q] = [line[0], line[n - 1]];
  const dx = q[0] - p[0];
  const dy = (q[1] - p[1]) * frontSign; // > 0: toward the front
  const flip = Math.abs(dx) > 0.5 * Math.abs(dy) ? dx < 0 : c[0] < midX ? dy < 0 : dy > 0;
  return flip ? pts.reverse() : pts;
}

// Where (x, y) is along the line (`s`, in mm = point index) and beside it (`t`).
function onLine(line, x, y) {
  let best = Infinity, at = 0;
  for (let i = 0; i < line.length; i++) {
    const d = (line[i][0] - x) ** 2 + (line[i][1] - y) ** 2;
    if (d < best) { best = d; at = i; }
  }
  const a = line[Math.max(0, at - 1)];
  const b = line[Math.min(line.length - 1, at + 1)];
  const dx = b[0] - a[0], dy = b[1] - a[1];
  const l = Math.hypot(dx, dy) || 1;
  const ex = x - line[at][0], ey = y - line[at][1];
  return { s: at + (ex * dx + ey * dy) / l, t: (ey * dx - ex * dy) / l };
}

// The height of the tooth tops along the line, carried across missing teeth.
// `rim`: the ends of the scan; `outer`: the sign of `t` on the cheek side.
function levels(line, map, rim, outer) {
  const n = line.length;
  const top = new Float32Array(n).fill(-Infinity);
  for (let j = 0; j < map.ny; j++) {
    for (let i = 0; i < map.nx; i++) {
      const z = map.h[j * map.nx + i];
      if (z < -12) continue;
      const q = onLine(line, map.x0 + i * map.step, map.y0 + j * map.step);
      const s = Math.round(q.s);
      if (Math.abs(q.t) <= 6 && s >= 0 && s < n && z > top[s]) top[s] = z;
    }
  }
  // A crown drops steeply toward the cheek or lip just under its top. A ridge of
  // gum slopes away, also one as high as the teeth. (On the tongue side and the
  // palate short crowns are not steep, so that side says nothing.)
  const { nx, ny, step } = map;
  const edge = new Uint8Array(nx * ny);
  for (const [x, y] of rim) {
    const i = Math.round((x - map.x0) / step), j = Math.round((y - map.y0) / step);
    if (i >= 0 && j >= 0 && i < nx && j < ny) edge[j * nx + i] = 1;
  }
  const toEdge = farFrom(edge, nx, ny);
  const steep = new Uint8Array(n);
  for (let j = 1; j < ny - 1; j++) {
    for (let i = 1; i < nx - 1; i++) {
      const m = j * nx + i;
      const z = map.h[m];
      if (z < -TOOTH_BAND - WALL) continue;
      let fall = 0;
      let over = false; // nothing beside it: a crown leaning over, unless the scan just ends there
      for (const k of [m - 1, m + 1, m - nx, m + nx]) {
        if (map.h[k] > -Infinity) fall = Math.max(fall, z - map.h[k]);
        else if (toEdge[m] * step > 1.5) over = true;
      }
      if (fall < 4 * step && !over) continue; // about 75 degrees
      const q = onLine(line, map.x0 + i * step, map.y0 + j * step);
      const s = Math.round(q.s);
      if (s >= 0 && s < n && q.t * outer > 0 && Math.abs(q.t) <= 9 && z >= top[s] - WALL) steep[s] = Math.max(steep[s], fall >= 4 * step ? 2 : 1);
    }
  }
  // Behind the last tooth a model with a base also ends in nothing: its own side wall.
  if (!rim.length) {
    const from = steep.indexOf(2), to = steep.lastIndexOf(2);
    for (let s = 0; s < n; s++) if (s < from || s > to) steep[s] = 0;
  }
  const tooth = Array.from(top, (z, s) => z >= -TOOTH_BAND && steep[s] > 0);
  // Small breaks between two teeth are closed; under 4 mm of it is not a tooth.
  const runs = (want, longest, ok) => {
    for (let s = 0; s < n;) {
      let e = s;
      while (e < n && tooth[e] === want) e++;
      if (e > s && e - s <= longest && ok(s, e)) for (let k = s; k < e; k++) tooth[k] = !want;
      s = Math.max(e, s + 1);
    }
  };
  runs(false, 4, (s, e) => s > 0 && e < n && top.slice(s, e).every((z) => z >= -TOOTH_BAND));
  runs(true, 3, () => true);
  // The rounded corners at the ends of a row: on while the top stays as high.
  for (const dir of [1, -1]) {
    for (let s = dir > 0 ? 1 : n - 2; s > 0 && s < n - 1; s += dir) {
      if (tooth[s] || !tooth[s - dir]) continue;
      const z = top[s - dir];
      for (let q = 0; q < 4 && s > 0 && s < n - 1 && !tooth[s] && top[s] > z - 1 && top[s] >= -TOOTH_BAND; q++, s += dir) tooth[s] = true;
    }
  }
  const known = [];
  for (let s = 0; s < n; s++) {
    if (!tooth[s]) continue;
    let z = -Infinity;
    for (let q = Math.max(0, s - 3); q <= Math.min(n - 1, s + 3); q++) if (tooth[q]) z = Math.max(z, top[q]);
    known.push([s, Math.min(z, TOOTH_BAND)]);
  }
  if (!known.length) return null;
  const raw = new Float32Array(n);
  let k = 0;
  for (let s = 0; s < n; s++) {
    while (k < known.length - 1 && known[k + 1][0] <= s) k++;
    const [a, u] = known[k];
    const [b, v] = known[Math.min(known.length - 1, k + 1)];
    raw[s] = s <= a || a === b ? u : u + ((v - u) * (s - a)) / (b - a);
  }
  const level = raw.map((_, s) => {
    let sum = 0;
    for (let q = -3; q <= 3; q++) sum += raw[clamp(s + q, 0, n - 1)];
    return sum / 7;
  });
  return { tooth, level };
}

const along = (arr, s) => {
  const x = clamp(s, 0, arr.length - 1);
  const i = Math.min(arr.length - 2, Math.floor(x));
  return arr[i] + (arr[i + 1] - arr[i]) * (x - i);
};

// ───────────────────────── Distance to the scan on the grid ─────────────────────────

// The closest point of triangle abc to p, into `out` (Ericson, Real-Time Collision Detection).
function closest(px, py, pz, ax, ay, az, bx, by, bz, cx, cy, cz, out) {
  const abx = bx - ax, aby = by - ay, abz = bz - az;
  const acx = cx - ax, acy = cy - ay, acz = cz - az;
  const apx = px - ax, apy = py - ay, apz = pz - az;
  const d1 = abx * apx + aby * apy + abz * apz;
  const d2 = acx * apx + acy * apy + acz * apz;
  let u, v;
  if (d1 <= 0 && d2 <= 0) { u = 0; v = 0; } else {
    const bpx = px - bx, bpy = py - by, bpz = pz - bz;
    const d3 = abx * bpx + aby * bpy + abz * bpz;
    const d4 = acx * bpx + acy * bpy + acz * bpz;
    if (d3 >= 0 && d4 <= d3) { u = 1; v = 0; } else {
      const vc = d1 * d4 - d3 * d2;
      if (vc <= 0 && d1 >= 0 && d3 <= 0) { u = d1 / (d1 - d3); v = 0; } else {
        const cpx = px - cx, cpy = py - cy, cpz = pz - cz;
        const d5 = abx * cpx + aby * cpy + abz * cpz;
        const d6 = acx * cpx + acy * cpy + acz * cpz;
        if (d6 >= 0 && d5 <= d6) { u = 0; v = 1; } else {
          const vb = d5 * d2 - d1 * d6;
          if (vb <= 0 && d2 >= 0 && d6 <= 0) { u = 0; v = d2 / (d2 - d6); } else {
            const va = d3 * d6 - d5 * d4;
            if (va <= 0 && d4 - d3 >= 0 && d5 - d6 >= 0) { v = (d4 - d3) / (d4 - d3 + (d5 - d6)); u = 1 - v; } else {
              const den = 1 / (va + vb + vc);
              u = vb * den;
              v = vc * den;
            }
          }
        }
      }
    }
  }
  out[0] = ax + abx * u + acx * v;
  out[1] = ay + aby * u + acy * v;
  out[2] = az + abz * u + acz * v;
}

// For every grid point the nearest point of the scan: exact within `band` mm of
// it, passed on from point to point further out (good to a few hundredths).
function nearest(p, mesh, g, band) {
  const { nx, ny, nz, x0, y0, z0, step } = g;
  const total = nx * ny * nz;
  const d2 = new Float32Array(total).fill(Infinity);
  const cx = new Float32Array(total), cy = new Float32Array(total), cz = new Float32Array(total);
  const { indices, triangles } = mesh;
  const hit = [0, 0, 0];
  const band2 = band * band;
  for (let t = 0; t < triangles; t++) {
    const a = (indices ? indices[t * 3] : t * 3) * 3;
    const b = (indices ? indices[t * 3 + 1] : t * 3 + 1) * 3;
    const c = (indices ? indices[t * 3 + 2] : t * 3 + 2) * 3;
    const ax = p[a], ay = p[a + 1], az = p[a + 2];
    const bx = p[b], by = p[b + 1], bz = p[b + 2];
    const ex = p[c], ey = p[c + 1], ez = p[c + 2];
    const i0 = Math.max(0, Math.ceil((Math.min(ax, bx, ex) - band - x0) / step));
    const i1 = Math.min(nx - 1, Math.floor((Math.max(ax, bx, ex) + band - x0) / step));
    if (i0 > i1) continue;
    const j0 = Math.max(0, Math.ceil((Math.min(ay, by, ey) - band - y0) / step));
    const j1 = Math.min(ny - 1, Math.floor((Math.max(ay, by, ey) + band - y0) / step));
    if (j0 > j1) continue;
    const k0 = Math.max(0, Math.ceil((Math.min(az, bz, ez) - band - z0) / step));
    const k1 = Math.min(nz - 1, Math.floor((Math.max(az, bz, ez) + band - z0) / step));
    if (k0 > k1) continue;
    let mx = (by - ay) * (ez - az) - (bz - az) * (ey - ay);
    let my = (bz - az) * (ex - ax) - (bx - ax) * (ez - az);
    let mz = (bx - ax) * (ey - ay) - (by - ay) * (ex - ax);
    const ml = Math.hypot(mx, my, mz);
    if (ml < 1e-12) continue;
    mx /= ml; my /= ml; mz /= ml;
    for (let k = k0; k <= k1; k++) {
      const z = z0 + k * step;
      for (let j = j0; j <= j1; j++) {
        const y = y0 + j * step;
        const row = (k * ny + j) * nx;
        const part = (y - ay) * my + (z - az) * mz - ax * mx;
        for (let i = i0; i <= i1; i++) {
          const x = x0 + i * step;
          const off = x * mx + part;
          if (off > band || off < -band) continue;
          const n = row + i;
          if (off * off >= d2[n]) continue;
          closest(x, y, z, ax, ay, az, bx, by, bz, ex, ey, ez, hit);
          const q = (x - hit[0]) ** 2 + (y - hit[1]) ** 2 + (z - hit[2]) ** 2;
          if (q < d2[n] && q <= band2) { d2[n] = q; cx[n] = hit[0]; cy[n] = hit[1]; cz[n] = hit[2]; }
        }
      }
    }
  }
  const take = (n, m, x, y, z) => {
    if (d2[m] === Infinity) return;
    const q = (x - cx[m]) ** 2 + (y - cy[m]) ** 2 + (z - cz[m]) ** 2;
    if (q < d2[n]) { d2[n] = q; cx[n] = cx[m]; cy[n] = cy[m]; cz[n] = cz[m]; }
  };
  const slab = nx * ny;
  for (const dir of [1, -1]) {
    for (let kk = 0; kk < nz; kk++) {
      const k = dir > 0 ? kk : nz - 1 - kk;
      const z = z0 + k * step;
      const base = k * slab;
      if (kk) for (let j = 0, n = base; j < ny; j++) for (let i = 0; i < nx; i++, n++) take(n, n - dir * slab, x0 + i * step, y0 + j * step, z);
      for (const jd of [1, -1]) {
        for (let jj = 0; jj < ny; jj++) {
          const j = jd > 0 ? jj : ny - 1 - jj;
          const y = y0 + j * step;
          const row = base + j * nx;
          if (jj) for (let i = 0; i < nx; i++) take(row + i, row + i - jd * nx, x0 + i * step, y, z);
          for (let i = 1; i < nx; i++) take(row + i, row + i - 1, x0 + i * step, y, z);
          for (let i = nx - 2; i >= 0; i--) take(row + i, row + i + 1, x0 + i * step, y, z);
        }
      }
    }
  }
  return { d2, cz };
}

// The ends of the scan: points on an edge that only one triangle has.
function rimPoints(p, mesh) {
  const { indices, triangles } = mesh;
  const open = new Map();
  for (let t = 0; t < triangles; t++) {
    for (let e = 0; e < 3; e++) {
      const a = indices[t * 3 + e];
      const b = indices[t * 3 + ((e + 1) % 3)];
      const key = a < b ? a * 67108864 + b : b * 67108864 + a;
      if (!open.delete(key)) open.set(key, a);
    }
  }
  return [...new Set(open.values())].map((v) => [p[v * 3], p[v * 3 + 1], p[v * 3 + 2]]);
}

// How far each column is from the nearest marked one, in grid steps (chamfer, a few % off).
function farFrom(mark, nx, ny) {
  const d = new Float32Array(mark.length);
  for (let n = 0; n < d.length; n++) d[n] = mark[n] ? 0 : 1e6;
  const pass = (from, to, by) => {
    for (let n = from; n !== to; n += by) {
      const i = n % nx;
      const back = n - by * nx;
      if (by > 0 ? i > 0 : i < nx - 1) d[n] = Math.min(d[n], d[n - by] + 1);
      if (back < 0 || back >= d.length) continue;
      d[n] = Math.min(d[n], d[back] + 1);
      if (i > 0) d[n] = Math.min(d[n], d[back - 1] + Math.SQRT2);
      if (i < nx - 1) d[n] = Math.min(d[n], d[back + 1] + Math.SQRT2);
    }
  };
  pass(0, d.length, 1);
  pass(d.length - 1, -1, -1);
  return d;
}

// Columns where the scan shows nothing and the guide must stay away: real holes
// in the scan (1), and beyond a place where it was cut off across a tooth (2).
// Cracks up to about 1 mm wide are bridged in `h` instead.
function closedColumns(h, grid, cut, rim, reach) {
  const { nx, ny, x0, y0, step } = grid;
  const out = new Uint8Array(nx * ny);
  const outside = new Uint8Array(nx * ny);
  const stack = [];
  const open = (n) => { if (h[n] === -Infinity && !outside[n]) { outside[n] = 1; stack.push(n); } };
  for (let i = 0; i < nx; i++) { open(i); open((ny - 1) * nx + i); }
  for (let j = 0; j < ny; j++) { open(j * nx); open(j * nx + nx - 1); }
  while (stack.length) {
    const n = stack.pop();
    const i = n % nx;
    if (i > 0) open(n - 1);
    if (i < nx - 1) open(n + 1);
    if (n >= nx) open(n - nx);
    if (n < nx * (ny - 1)) open(n + nx);
  }
  for (let ring = 0; ring < Math.round(0.5 / step); ring++) {
    const fill = [];
    for (let n = nx + 1; n < h.length - nx - 1; n++) {
      if (h[n] > -Infinity || outside[n]) continue;
      const near = [h[n - 1], h[n + 1], h[n - nx], h[n + nx]].filter((z) => z > -Infinity);
      if (near.length) fill.push([n, Math.max(...near)]);
    }
    for (const [n, z] of fill) h[n] = z;
  }
  const torn = new Uint8Array(nx * ny);
  for (const [x, y, z] of rim) {
    const i = Math.round((x - x0) / step), j = Math.round((y - y0) / step);
    if (i < 0 || j < 0 || i >= nx || j >= ny) continue;
    if (z > cut[j * nx + i]) torn[j * nx + i] = 1;
  }
  const far = farFrom(torn, nx, ny);
  for (let n = 0; n < h.length; n++) if (h[n] === -Infinity) out[n] = !outside[n] ? 1 : far[n] <= reach ? 2 : 0;
  return out;
}

// ───────────────────────── One closed piece ─────────────────────────

// Takes away what is thinner than about 2r: spikes and blades that would break
// off a print. What lies within r of a place at least r deep stays. `d` is scratch.
function dropThin(g, d, nx, ny, nz, step, r) {
  const slab = nx * ny;
  const back = [];
  for (let k = -1; k <= 0; k++) for (let j = -1; j <= 1; j++) for (let i = -1; i <= 1; i++) {
    const at = k * slab + j * nx + i;
    if (at < 0) back.push([at, step * Math.hypot(i, j, k)]);
  }
  for (let n = 0; n < g.length; n++) d[n] = g[n] <= -r ? 0 : g[n] < step - r ? g[n] + r : 1e6;
  // The outermost layer is always empty, so every neighbour exists.
  for (const dir of [1, -1]) {
    for (let n = dir > 0 ? 0 : g.length - 1; n >= 0 && n < g.length; n += dir) {
      if (g[n] >= 0 || d[n] === 0) continue;
      let v = d[n];
      for (let q = 0; q < 13; q++) { const u = d[n + dir * back[q][0]] + back[q][1]; if (u < v) v = u; }
      d[n] = v;
    }
  }
  for (let n = 0; n < g.length; n++) if (g[n] < 0) g[n] = Math.min(2 * step, Math.max(g[n], d[n] - r - 0.1));
}

// Keeps the largest piece of `g` < 0; the crumbs are taken away. Returns the
// piece number of a grid point (0 = no guide there).
function onePiece(g, nx, ny, nz) {
  const tag = new Int32Array(g.length);
  const slab = nx * ny;
  const sizes = [0];
  let stack = new Int32Array(1 << 16);
  for (let s = 0; s < g.length; s++) {
    if (g[s] >= 0 || tag[s]) continue;
    const id = sizes.length;
    let size = 0;
    let sp = 0;
    stack[sp++] = s;
    tag[s] = id;
    while (sp) {
      const n = stack[--sp];
      size++;
      if (sp + 6 > stack.length) { const more = new Int32Array(stack.length * 2); more.set(stack); stack = more; }
      // The outermost layer is always empty, so every neighbour exists.
      if (g[n - 1] < 0 && !tag[n - 1]) { tag[n - 1] = id; stack[sp++] = n - 1; }
      if (g[n + 1] < 0 && !tag[n + 1]) { tag[n + 1] = id; stack[sp++] = n + 1; }
      if (g[n - nx] < 0 && !tag[n - nx]) { tag[n - nx] = id; stack[sp++] = n - nx; }
      if (g[n + nx] < 0 && !tag[n + nx]) { tag[n + nx] = id; stack[sp++] = n + nx; }
      if (g[n - slab] < 0 && !tag[n - slab]) { tag[n - slab] = id; stack[sp++] = n - slab; }
      if (g[n + slab] < 0 && !tag[n + slab]) { tag[n + slab] = id; stack[sp++] = n + slab; }
    }
    sizes.push(size);
  }
  let big = 0;
  for (let i = 1; i < sizes.length; i++) if (!big || sizes[i] > sizes[big]) big = i;
  return { tag, big, sizes };
}

/** True when every edge of the surface is shared by exactly two triangles, the right way round. */
export function isClosed(polys) {
  const seen = new Map();
  for (let q = 0; q < polys.length; q += 4) {
    for (let e = 0; e < 3; e++) {
      const a = polys[q + 1 + e];
      const b = polys[q + 1 + ((e + 1) % 3)];
      const key = a < b ? a * 67108864 + b : b * 67108864 + a;
      const v = (seen.get(key) || 0) + (a < b ? 1 : 1000);
      seen.set(key, v);
    }
  }
  for (const v of seen.values()) if (v % 1000 !== Math.floor(v / 1000)) return false;
  return seen.size > 0;
}

export function volumeOf({ points: p, polys }) {
  let v = 0;
  for (let q = 0; q < polys.length; q += 4) {
    const [a, b, c] = [polys[q + 1] * 3, polys[q + 2] * 3, polys[q + 3] * 3];
    v += p[a] * (p[b + 1] * p[c + 2] - p[b + 2] * p[c + 1]) - p[a + 1] * (p[b] * p[c + 2] - p[b + 2] * p[c]) + p[a + 2] * (p[b] * p[c + 1] - p[b + 1] * p[c]);
  }
  return v / 6;
}

// ───────────────────────── The guide ─────────────────────────

const refuse = (message) => ({ ok: false, message });

/**
 * input: { mesh: { positions, indices, triangles }, transform (scan -> world mm),
 *   jaw: 'lower' | 'upper', implants: [{ number, top, apex, sleeve: { hole, height, distance } }],
 *   params (GUIDE_DEFAULTS), midX (world x of the middle of the head), maxNodes }
 * Returns { ok: true, mesh (world mm), notes, stats, sides } or { ok: false, message }.
 */
export function buildGuide({ mesh, transform, jaw, implants, params, midX = 0, maxNodes = 12e6 }) {
  const P = restoreGuide(params || {});
  if (!implants || !implants.length) return refuse('Place an implant first.');
  if (!mesh.indices) {
    const w = weld(mesh.positions);
    mesh = { positions: w.positions, indices: w.indices, triangles: mesh.triangles };
  }
  const missing = implants.find((im) => !sleeveReady(im.sleeve));
  if (missing) return refuse(`Implant ${missing.number} needs its sleeve sizes.`);

  // 1. The frame: first straight up out of the jaw, then square to the biting plane.
  const first = frameOf([0, 0, jaw === 'upper' ? -1 : 1], [...implants[0].top]);
  const plane = bitingPlane(heightMap(meshIn(first, transform, mesh.positions), mesh, 1));
  if (!plane) return refuse('No teeth were found on the mouth scan.');
  const tip = (d) => Math.tan((d * Math.PI) / 180);
  const back = first.y[1]; // +1 when the frame's y runs backwards, -1 forwards
  const lean = [plane.a - tip(P.tiltLR), plane.b - tip(P.tiltAP) * Math.sign(back)];
  const f = frameOf([0, 1, 2].map((k) => first.z[k] - lean[0] * first.x[k] - lean[1] * first.y[k]), fromFrame(first, plane.at));
  const pts = meshIn(f, transform, mesh.positions);

  // 2. The arch.
  const map = heightMap(pts, mesh, 0.5);
  const line = archLine(toothCells(map), toFrame(f, [midX, f.o[1], f.o[2]])[0], -Math.sign(back));
  const rim = rimPoints(pts, mesh);
  const lv = line && levels(line, map, rim, -Math.sign(back));
  if (!lv) return refuse('The line of the teeth could not be followed on this mouth scan.');

  const holders = [];
  for (const im of implants) {
    const axis = norm([im.top[0] - im.apex[0], im.top[1] - im.apex[1], im.top[2] - im.apex[2]]);
    const top = toFrame(f, im.top);
    const a = [dot(f.x, axis), dot(f.y, axis), dot(f.z, axis)];
    const { hole, height, distance } = im.sleeve;
    const lo = top.map((x, k) => x + a[k] * distance);
    const mid = top.map((x, k) => x + a[k] * (distance + height / 2));
    const at = onLine(line, mid[0], mid[1]);
    if (a[2] < 0.5 || Math.abs(at.t) > 12 || at.s < 0 || at.s > line.length - 1 || top[2] > along(lv.level, at.s) + 3 || top[2] < -30) {
      return refuse(`Implant ${im.number} is not under this mouth scan. Check that the scan is of the ${jaw} jaw and is joined well.`);
    }
    const bore = hole / 2 + P.tolerance;
    holders.push({ number: im.number, a, lo, mid, height, hole: hole / 2, bore, out: bore + P.thickness, s: at.s, t: at.t });
  }
  const sLo = Math.min(...holders.map((q) => q.s));
  const sHi = Math.max(...holders.map((q) => q.s));
  // Past the last tooth there is only gum to rest on: the guide ends just behind it.
  const teeth = lv.tooth.flatMap((on, s) => (on ? [s] : []));
  const reachOut = Math.max(...holders.map((q) => q.out)) + 1;
  const sA = Math.max(0, sLo - P.right, Math.min(sLo - reachOut, teeth[0] - 1));
  const sB = Math.min(line.length - 1, sHi + P.left, Math.max(sHi + reachOut, teeth[teeth.length - 1] + 1));
  // Which end is the back of the mouth.
  const front = line.reduce((best, p, i) => (p[1] * Math.sign(back) < line[best][1] * Math.sign(back) ? i : best), 0);
  const sides = sHi < front - 4 ? { right: 'Back', left: 'Front' } : sLo > front + 4 ? { right: 'Front', left: 'Back' } : null;

  // Teeth that hold the guide, in mm of arch on each side and between the implants.
  const teethIn = (a, b) => {
    let n = 0;
    for (let s = Math.ceil(Math.max(0, a)); s <= Math.min(line.length - 1, b); s++) if (lv.tooth[s]) n++;
    return n;
  };
  const clear = Math.max(...holders.map((q) => q.out));
  const hold = { right: teethIn(sA, sLo - clear), left: teethIn(sHi + clear, sB), between: teethIn(sLo + clear, sHi - clear) };
  if (hold.right + hold.left + hold.between < 5) return refuse('There are not enough teeth under the guide to hold it. Make it longer. A guide that rests on gum alone is not made here.');

  // The bar: from each holder to the teeth on both sides of it.
  const shellMid = (s) => along(lv.level, s) + (P.gap + P.thickness - P.depth) / 2;
  const bars = holders.map((q) => {
    const reach = (dir, end) => {
      let s = q.s + dir * (q.out - 1);
      while (dir * (end - s) > 0 && !lv.tooth[clamp(Math.round(s), 0, line.length - 1)]) s += dir;
      return dir * (end - s) > 0 ? { s: clamp(s + dir * 3, sA, sB), to: shellMid(s) } : { s: clamp(q.s + dir * (q.out - 1), sA, sB), to: q.mid[2] };
    };
    return { s: q.s, t: q.t, z: q.mid[2], a: reach(-1, sA), b: reach(1, sB), wide: Math.max(3, q.out * 0.85) };
  });

  // 3. The grid.
  const side = 10 + P.thickness;
  let x0 = Infinity, x1 = -Infinity, y0 = Infinity, y1 = -Infinity, z0 = Infinity, z1 = -Infinity;
  const grow = (x, y, r) => { x0 = Math.min(x0, x - r); x1 = Math.max(x1, x + r); y0 = Math.min(y0, y - r); y1 = Math.max(y1, y + r); };
  for (let s = Math.floor(sA); s <= Math.ceil(sB); s++) {
    const q = line[clamp(s, 0, line.length - 1)];
    grow(q[0], q[1], side);
    z0 = Math.min(z0, along(lv.level, s) - P.depth);
  }
  for (const q of holders) {
    for (const k of [0, q.height]) {
      const c = q.lo.map((x, n) => x + q.a[n] * k);
      grow(c[0], c[1], q.out);
      z0 = Math.min(z0, c[2] - q.out);
      z1 = Math.max(z1, c[2] + q.out);
    }
  }
  for (const b of bars) z0 = Math.min(z0, b.z - P.bar / 2, b.a.to - P.bar / 2, b.b.to - P.bar / 2);
  for (let j = 0; j < map.ny; j++) {
    for (let i = 0; i < map.nx; i++) {
      const x = map.x0 + i * map.step, y = map.y0 + j * map.step;
      const h = map.h[j * map.nx + i];
      if (h > -Infinity && x >= x0 && x <= x1 && y >= y0 && y <= y1 && h + P.gap + P.thickness > z1) z1 = h + P.gap + P.thickness;
    }
  }
  const size = [x1 - x0, y1 - y0, z1 - z0];
  let step = STEP;
  const nodes = (h) => size.reduce((n, x) => n * (Math.ceil(x / h) + 7), 1);
  while (nodes(step) > maxNodes && step < MAX_STEP) step += 0.01;
  if (nodes(step) > maxNodes) return refuse('This guide is too large for this device. Make it shorter, or build it on a computer.');
  const [nx, ny, nz] = size.map((x) => Math.ceil(x / step) + 7);
  x0 -= 3 * step; y0 -= 3 * step; z0 -= 3 * step;
  const grid = { nx, ny, nz, x0, y0, z0, step };
  const slab = nx * ny;

  const h = heights(pts, mesh.indices, mesh.triangles, x0, y0, step, nx, ny);
  const S = new Float32Array(slab), T = new Float32Array(slab), cut = new Float32Array(slab);
  for (let j = 0, n = 0; j < ny; j++) {
    for (let i = 0; i < nx; i++, n++) {
      const q = onLine(line, x0 + i * step, y0 + j * step);
      S[n] = q.s;
      T[n] = q.t;
    }
  }
  // The nearest point of the line jumps from one to the next: smoothed over about 1 mm.
  blur(S, [nx, ny, 1], 16);
  blur(T, [nx, ny, 1], 4);
  for (let n = 0; n < slab; n++) cut[n] = along(lv.level, S[n]) - P.depth;
  const closed = closedColumns(h, grid, cut, rim, Math.ceil((P.gap + P.thickness) / step) + 2);
  // The shell stays by the crowns, or it would run out over high gum and the palate.
  const crown = new Uint8Array(slab);
  for (let n = 0; n < slab; n++) crown[n] = h[n] > cut[n] + P.depth - Math.min(P.depth, 2.5) ? 1 : 0;
  const beside = farFrom(crown, nx, ny);
  const brim = P.gap + P.thickness + 0.5;

  // 4. Distance to the scan with its undercuts filled. Gum (what lies under the
  // edge of the guide) gets the wider gap, blended in over 1 mm.
  const { d2, cz } = nearest(pts, mesh, grid, Math.max(P.gap, P.gumGap) + 2 * step);
  const extra = Math.max(0, P.gumGap - P.gap);
  const d = new Float32Array(d2.length);
  for (let m = 0; m < slab; m++) {
    let low = Infinity;
    for (let k = nz - 1; k >= 0; k--) {
      const n = k * slab + m;
      const far = Math.sqrt(d2[n]);
      const inside = z0 + k * step < h[m];
      const gum = clamp(cut[m] - cz[n], 0, 1);
      const v = (inside ? -far : far) - extra * gum * gum * (3 - 2 * gum);
      if (v < low) low = v;
      d[n] = low;
    }
  }

  // 5. Shell, bars and holders, minus teeth, holes and windows.
  const windows = P.windows.map((w) => toFrame(f, w));
  const windowHit = windows.map(() => false);
  const g = new Float32Array(d.length);
  const NONE = 2 * step;
  for (let k = 0, n = 0; k < nz; k++) {
    const z = z0 + k * step;
    for (let j = 0, m = 0; j < ny; j++) {
      const y = y0 + j * step;
      for (let i = 0; i < nx; i++, m++, n++) {
        if (i === 0 || j === 0 || k === 0 || i === nx - 1 || j === ny - 1 || k === nz - 1) { g[n] = NONE; continue; }
        const x = x0 + i * step;
        const s = S[m];
        const ends = Math.max(sA - s, s - sB);
        let v = Math.max(d[n] - P.gap - P.thickness, cut[m] - z, ends, beside[m] * step - brim);
        let bar = Infinity;
        for (const b of bars) {
          const e = s < b.s ? b.a : b.b;
          const far = Math.abs(e.s - b.s) || 1;
          const part = clamp(Math.abs(s - b.s) / far, 0, 1);
          const mid = b.z + (e.to - b.z) * part;
          bar = Math.min(bar, Math.max(Math.abs(T[m] - b.t * (1 - part)) - b.wide, Math.abs(z - mid) - P.bar / 2, b.a.s - s, s - b.b.s));
        }
        for (const q of holders) { // nothing of a bar over a sleeve's rim: a collar or the handpiece goes there
          const rx = x - q.lo[0], ry = y - q.lo[1], rz = z - q.lo[2];
          const up = rx * q.a[0] + ry * q.a[1] + rz * q.a[2];
          if (up > q.height - step) bar = Math.max(bar, Math.min(q.out - Math.sqrt(Math.max(0, rx * rx + ry * ry + rz * rz - up * up)), up - q.height));
        }
        v = Math.min(v, bar);
        for (let w = 0; w < windows.length; w++) {
          const r = P.windowSize / 2 - Math.hypot(x - windows[w][0], y - windows[w][1]);
          if (r > 0 && v < 0 && P.gap - d[n] < 0) windowHit[w] = true;
          v = Math.max(v, r);
        }
        let bore = -Infinity;
        for (const q of holders) {
          const rx = x - q.lo[0], ry = y - q.lo[1], rz = z - q.lo[2];
          const up = rx * q.a[0] + ry * q.a[1] + rz * q.a[2];
          const r = Math.sqrt(Math.max(0, rx * rx + ry * ry + rz * rz - up * up));
          v = Math.min(v, Math.max(r - q.out, -up, up - q.height));
          bore = Math.max(bore, q.bore - r);
        }
        v = Math.max(v, P.gap - d[n], bore);
        g[n] = closed[m] ? Math.max(v, NONE) : v;
      }
    }
  }

  dropThin(g, d, nx, ny, nz, step, Math.min(0.6, P.thickness / 2 - 0.15));

  // 6. One piece, and what there is to say about it.
  const { tag, big, sizes } = onePiece(g, nx, ny, nz);
  if (!big) return refuse('Nothing was left of the guide. Check the implant, the sleeve sizes and the mouth scan.');
  const notes = [];
  const word = (end) => (sides ? `toward the ${sides[end].toLowerCase()}` : `on the patient's ${end}`);
  const near = (x, y, z) => {
    const i = Math.round((x - x0) / step), j = Math.round((y - y0) / step), k = Math.round((z - z0) / step);
    return i < 1 || j < 1 || k < 1 || i > nx - 2 || j > ny - 2 || k > nz - 2 ? -1 : (k * ny + j) * nx + i;
  };
  for (const q of holders) {
    // Two directions square to the hole.
    const u = norm(cross(q.a, Math.abs(q.a[0]) < 0.9 ? [1, 0, 0] : [0, 1, 0]));
    const v = cross(q.a, u);
    const ring = (r, up, t) => [0, 1, 2].map((n) => q.lo[n] + q.a[n] * up + r * (Math.cos(t) * u[n] + Math.sin(t) * v[n]));
    let wall = 0, all = 0, tooth = 0, gum = 0;
    const pieces = new Set();
    for (let up = step; up <= q.height - step; up += step) {
      for (let t = 0; t < 48; t++) {
        const n = near(...ring((q.bore + q.out) / 2, up, (t * Math.PI) / 24));
        all++;
        if (n >= 0 && g[n] < 0) { wall++; pieces.add(tag[n]); }
      }
    }
    for (let up = 0; up <= q.height; up += step) {
      for (let r = 0; r <= q.hole; r += step) {
        for (let t = 0; t < 24; t++) {
          const p = ring(r, up, (t * Math.PI) / 12);
          const n = near(...p);
          if (n < 0 || p[2] >= h[n % slab]) continue;
          const deep = Math.sqrt(d2[n]);
          if (cz[n] > cut[n % slab]) tooth = Math.max(tooth, deep);
          else gum = Math.max(gum, deep);
        }
      }
    }
    if (!pieces.has(big)) return refuse(`The sleeve of implant ${q.number} is not joined to the rest of the guide. Make the guide longer or the bar higher, or check the sleeve's distance.`);
    if (tooth > step) notes.push({ level: 'bad', text: `Sleeve ${q.number} runs ${tooth.toFixed(1)} mm into a tooth. Move the implant or raise the sleeve.` });
    if (gum > step) notes.push({ level: 'warn', text: `Sleeve ${q.number} goes ${gum.toFixed(1)} mm into the gum. It fits only if the gum is opened there.` });
    const open = 1 - wall / (all || 1);
    if (open > 0.02) notes.push({ level: open > 0.3 ? 'bad' : 'warn', text: `The wall round sleeve ${q.number} is open for ${Math.max(1, Math.round(open * 100))}% of it, where a tooth, gum or another sleeve is in the way.` });
  }
  const whole = sizes[big] / sizes.reduce((a, b) => a + b, 0);
  if (whole < 0.9) return refuse('The guide falls apart into pieces. Make it longer or the bar higher, or move the windows.');
  for (const end of ['right', 'left']) if (hold[end] < 5) notes.push({ level: 'warn', text: `No teeth hold the guide ${word(end)}. It can tip when drilling.` });
  if (!windows.length) notes.push({ level: 'info', text: 'No window yet. Add one over a tooth to see that the guide sits fully.' });
  windowHit.forEach((ok, i) => ok || notes.push({ level: 'warn', text: `Window ${i + 1} is not on the guide.` }));
  let covered = 0;
  for (let m = 0; m < slab; m++) if (closed[m] === 1 && S[m] >= sA && S[m] <= sB && Math.abs(T[m]) < 8) covered++;
  if (covered * step * step > 0.5) notes.push({ level: 'warn', text: 'The mouth scan has holes under the guide. The guide is left open there.' });

  const inside = -step * 1e-3;
  for (let n = 0; n < g.length; n++) {
    g[n] = tag[n] === big ? Math.max(1e-4, -g[n]) : Math.min(inside, -Math.abs(g[n])); // now > 0 inside
  }
  const out = isosurface(g, [nx, ny, nz], 0, { spacing: [step, step, step], origin: fromFrame(f, [x0, y0, z0]), direction: [...f.x, ...f.y, ...f.z] });
  const volume = volumeOf(out);
  if (volume < 0) for (let q = 0; q < out.polys.length; q += 4) [out.polys[q + 2], out.polys[q + 3]] = [out.polys[q + 3], out.polys[q + 2]];
  if (!isClosed(out.polys)) return refuse('The guide did not come out as one closed solid. Change a setting slightly and build it again.');
  return {
    ok: true,
    mesh: out,
    notes,
    sides,
    stats: { step, triangles: out.polys.length / 4, volume: Math.abs(volume), hold, nodes: nx * ny * nz, line: lv.tooth.map((on) => (on ? 'T' : '-')).join(''), up: f.z, origin: f.o },
  };
}
