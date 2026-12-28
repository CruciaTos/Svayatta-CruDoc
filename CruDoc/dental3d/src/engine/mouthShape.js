// The soft parts of the mouth as shapes: tongue, lips and cheeks, soft palate, throat and the floor under the tongue.
// Millimetres, in the same frame as the teeth (x patient's left, y up, z to the front, biting plane y = 0).
// Everything on the lower jaw is written with the mouth closed and turned with the hinge.
import * as THREE from 'three';

const { sin, cos, abs, sign, min, max, PI, sqrt, exp, pow } = Math;
const hypot = (a, b, c = 0) => Math.sqrt(a * a + b * b + c * c); // Math.hypot is many times slower
export const sm = (a, b, x) => { const k = min(1, max(0, (x - a) / (b - a))); return k * k * (3 - 2 * k); };
export const mix = (a, b, k) => a + (b - a) * k;
const bell = (x, w) => { const q = x / w; return exp(-q * q); };
const spow = (v, p) => sign(v) * pow(abs(v), p);

const HINGE = [32, -62]; // y, z
export const JAW = (26 * PI) / 180;
export function turn(p, a) { // a point of the lower jaw, with the mouth open by `a`
  const y = p[1] - HINGE[0], z = p[2] - HINGE[1], c = cos(a), s = sin(a);
  return [p[0], y * c - z * s + HINGE[0], y * s + z * c + HINGE[1]];
}

// A grid of points that keeps its triangles and only moves. `round`: the first and last columns are the same line.
export class Sheet {
  // `face`: [u, v, axis, sign] a place on it and the way it looks there, so the right side is the one that is drawn
  constructor(nu, nv, round = false, face = null) {
    this.face = face; this.nu = nu; this.nv = nv; this.round = round;
    const n = (nu + 1) * (nv + 1), g = this.geometry = new THREE.BufferGeometry(), idx = [];
    for (const [k, w] of [['position', 3], ['normal', 3], ['uv', 2], ['color', 4], ['feel', 3]]) g.setAttribute(k, new THREE.BufferAttribute(new Float32Array(n * w), w));
    for (let u = 0; u < nu; u++) for (let v = 0; v < nv; v++) { const a = u * (nv + 1) + v, b = a + nv + 1; idx.push(a, b, a + 1, a + 1, b, b + 1); }
    g.setIndex(idx);
  }
  // fn(u 0..1, v 0..1) -> { p, uv (mm on the unrolled surface), c [r, g, b, a], f [bumps, vessels, wet] }
  fill(fn) {
    const { nu, nv, geometry: g } = this, P = g.attributes.position, C = g.attributes.color, U = g.attributes.uv, F = g.attributes.feel, pa = P.array, ca = C.array, ua = U.array, fa = F.array;
    for (let u = 0, i = 0; u <= nu; u++) for (let v = 0; v <= nv; v++, i++) {
      const o = fn(u / nu, v / nv);
      const a = i * 3, b = i * 4, c = i * 2, { p, c: q, uv, f } = o;
      pa[a] = p[0]; pa[a + 1] = p[1]; pa[a + 2] = p[2]; ca[b] = q[0]; ca[b + 1] = q[1]; ca[b + 2] = q[2]; ca[b + 3] = q[3]; ua[c] = uv[0]; ua[c + 1] = uv[1]; fa[a] = f[0]; fa[a + 1] = f[1]; fa[a + 2] = f[2];
    }
    for (const a of [P, C, U, F]) a.needsUpdate = true;
    this.normals();
    if (!this.face) return;
    const [u, v, axis, want] = this.face; this.face = null;
    if (g.attributes.normal.array[(Math.round(u * nu) * (nv + 1) + Math.round(v * nv)) * 3 + axis] * want > 0) return;
    const I = g.index.array; for (let i = 0; i < I.length; i += 3) { const t = I[i + 1]; I[i + 1] = I[i + 2]; I[i + 2] = t; }
    g.index.needsUpdate = true; this.normals();
  }
  // The same shape for every opening of the mouth is worked out at a few openings and mixed in between, which costs next to nothing.
  // `sig`: what else it depends on; `make(open)` fills the sheet.
  opening(a, sig, make) {
    if (this.sig !== sig) { this.sig = sig; this.keys = []; }
    const n = 4, i = Math.min(n - 1, Math.floor(a * n)), t = a * n - i, at = this.geometry.attributes;
    const key = (k) => (this.keys[k] ||= (make(k / n), ['position', 'normal', 'color', 'uv', 'feel'].map((q) => at[q].array.slice())));
    const A = key(i), B = t > 1e-4 ? key(i + 1) : A;
    ['position', 'normal', 'color', 'uv', 'feel'].forEach((q, m) => { const o = at[q].array, x = A[m], y = B[m]; if (x === y) o.set(x); else for (let j = 0; j < o.length; j++) o[j] = x[j] + (y[j] - x[j]) * t; at[q].needsUpdate = true; });
  }
  normals() {
    const { geometry: g, nu, nv } = this; g.computeVertexNormals();
    if (this.round) {
      const N = g.attributes.normal, a = new THREE.Vector3(), b = new THREE.Vector3();
      for (let v = 0; v <= nv; v++) { const j = nu * (nv + 1) + v; a.fromBufferAttribute(N, v); b.fromBufferAttribute(N, j); a.add(b).normalize(); N.setXYZ(v, a.x, a.y, a.z); N.setXYZ(j, a.x, a.y, a.z); }
    }
    g.computeBoundingSphere(); g.computeBoundingBox();
  }
}

// a smooth line through points given at even steps
function along(pts, t) {
  const n = pts.length - 1, x = min(n - 1e-6, max(0, t * n)), i = Math.floor(x), k = x - i;
  const a = pts[max(0, i - 1)], b = pts[i], c = pts[i + 1], d = pts[min(n, i + 2)];
  return b.map((_, j) => 0.5 * (2 * b[j] + (c[j] - a[j]) * k + (2 * a[j] - 5 * b[j] + 4 * c[j] - d[j]) * k * k + (3 * b[j] - a[j] - 3 * c[j] + d[j]) * k ** 3));
}

const lin = (hex) => { const c = new THREE.Color(hex); return [c.r, c.g, c.b]; };
const blend = (a, b, k) => [a[0] + (b[0] - a[0]) * k, a[1] + (b[1] - a[1]) * k, a[2] + (b[2] - a[2]) * k];
const PINK = lin('#C9716E'), DEEP = lin('#A84F52'), DARK = lin('#4E1C20'), TOP = lin('#C98582'), UNDER = lin('#B9565B'), LIP = lin('#B4605C'), SKIN = lin('#B98A74'), PALE = lin('#DDA19A');

/* ---------- tongue ---------- */
// [x, y, z] of the middle line from the root to the tip, for each way of holding it (lower jaw frame)
const POSE = {
  rest: [[0, -36, -46], [0, -20, -41], [0, -8.5, -29], [0, -4.4, -12], [0, -5.4, 4], [0, -8.2, 16.5]],
  up: [[0, -36, -46], [0, -21, -40], [0, -9.5, -28], [0, -6, -13], [0, 7, -6.5], [0, 25, -12]],
  out: [[0, -36, -46], [0, -19, -40], [0, -6, -25], [0, 2.5, -2], [0, 7.2, 22], [0, 0, 43]],
};
const WIDE = [[12.5], [15], [17], [16.6], [14.2], [11.5]], TALL = [[11], [10.5], [9.5], [7.4], [5.2], [3.4]];

// How the tongue is held: weights of `up` and `out`, `side` (-1 to the patient's right, 1 to the left), `tie` 0..1 (a short band holds it).
export function tongueLine(pose, t) {
  const { up = 0, out = 0, side = 0, tie = 0 } = pose, a = along(POSE.rest, t), b = along(POSE.up, t), c = along(POSE.out, t);
  const u = up * (1 - 0.62 * tie), o = out * (1 - 0.5 * tie);
  const p = a.map((v, i) => v + (b[i] - v) * u + (c[i] - v) * o);
  p[0] += side * 21 * sm(0.25, 1, t) * (0.4 + 0.6 * t);
  p[2] -= abs(side) * 6 * t;
  return p;
}
export const T_U = 88, T_V = 72;
export function tongue(sheet, pose, shape, lumps = []) {
  const { wide = 1, deep = 1 } = shape, tie = pose.tie || 0, out = pose.out || 0, size = shape.tongue || 1;
  const frames = [];
  for (let i = 0; i <= T_U; i++) {
    const t = min(1, i / T_U), q = tongueLine(pose, t), a = tongueLine(pose, max(0, t - 0.01)), b = tongueLine(pose, min(1, t + 0.01));
    const d = new THREE.Vector3(b[0] - a[0], b[1] - a[1], b[2] - a[2]).normalize(), x = new THREE.Vector3(1, 0, 0);
    const roll = (pose.side || 0) * 0.55 * t; x.applyAxisAngle(d, roll);
    const n = new THREE.Vector3().crossVectors(d, x).normalize(); x.crossVectors(n, d);
    // the tip closes like the end of an egg
    const end = sqrt(max(0, 1 - ((max(0, t - 0.8)) / 0.2) ** 2.3));
    frames.push({ q, n, x, d, w: along(WIDE, t)[0] * (0.1 + 0.9 * end) * (t > 0.995 ? 0.35 : 1) * (1 - 0.1 * out * t) * size, h: along(TALL, t)[0] * (0.12 + 0.88 * end), t });
  }
  sheet.fill((uu, vv) => {
    const f = frames[Math.round(uu * T_U)], a = vv * 2 * PI - PI / 2, ca = cos(a), sa = sin(a), t = f.t;
    const topSide = sa > 0, e = topSide ? 0.62 : 0.86;
    const px = f.w * spow(ca, 0.82), s = px / max(1, f.w);
    let py = topSide ? f.h * 0.62 * pow(sa, e) : -f.h * pow(-sa, e) * (1 - 0.18 * bell(s, 0.35));
    const mm = t * 78, on = topSide ? sm(0, 0.35, sa) : 0, under = topSide ? 0 : sm(0, 0.4, -sa);
    // the middle groove, soft unevenness, and the row of round bumps far back
    py -= on * 1.25 * bell(px, 1.7 + 1.2 * t) * sm(0.1, 0.3, t) * (1 - sm(0.86, 0.99, t));
    py += on * 0.28 * sin(mm * 0.42 + s * 3.1) * cos(s * 5 + mm * 0.13);
    for (let k = -3; k <= 3; k++) py += on * 0.95 * bell(hypot(px - k * 3.9, mm - 19 - abs(k) * 2.6), 1.25);
    // under it: a vein on each side and a fringed fold
    const vein = under * bell(abs(px) - 0.32 * f.w - 1, 1.15) * sm(0.42, 0.56, t) * (1 - sm(0.86, 0.95, t));
    py -= vein * 0.55;
    // the short band pulls the middle of the tip in
    const notch = tie * bell(px, 3.6) * sm(0.86, 1, t) * 5;
    for (const l of lumps) { const r = hypot((topSide ? px : 1e3) - l.x, mm - l.y); py += l.h * sm(l.r, l.r * 0.25, r); const e2 = hypot(topSide ? 1e3 : px - l.x, mm - l.y); if (l.under) py -= l.h * sm(l.r, l.r * 0.25, e2); }
    const p = [f.q[0] + f.x.x * px + f.n.x * py - f.d.x * notch, f.q[1] + f.x.y * px + f.n.y * py - f.d.y * notch, f.q[2] + f.x.z * px + f.n.z * py - f.d.z * notch];
    p[0] *= wide; p[2] = p[2] > 0 ? p[2] * mix(deep, 1, out) : p[2];
    let c = blend(UNDER, TOP, topSide ? sm(0, 0.5, sa) : 0);
    c = blend(c, PALE, on * 0.26 * sm(0.25, 0.6, t) * (1 - abs(s) ** 3));
    c = blend(c, lin2.vein, vein * 0.62);
    c = blend(c, DARK, 0.75 * (1 - sm(0.02, 0.3, t)));
    return { p, uv: [topSide ? px : (ca >= 0 ? 1 : -1) * (2 * f.w - abs(px)), mm], c: [...c, 1], f: [on * (1 - 0.4 * sm(0.94, 1, t)), 0.25 + 0.75 * under, 0.7 + 0.3 * under] };
  });
}
const lin2 = { vein: lin('#6C3F63'), duct: lin('#E0A29A') };

// The band under the tongue, a fold with its edge to the front. `tie`: it is short and thick and reaches the tip; `cut` 0..1: it is released.
export function frenum(sheet, pose, shape, cut = 0) {
  const tie = pose.tie || 0, t = mix(0.7, 0.93, tie) - 0.24 * cut, q = tongueLine(pose, t), h = along(TALL, t)[0];
  const a = tongueLine(pose, t - 0.01), b = tongueLine(pose, min(1, t + 0.01)), l = hypot(b[1] - a[1], b[2] - a[2]) || 1;
  const top = [q[0], q[1] - ((b[2] - a[2]) / l) * h * 0.8, q[2] + ((b[1] - a[1]) / l) * h * 0.8], low = [0, -18.6, mix(6.5, 11, tie) - 3 * cut];
  sheet.fill((u, v) => {
    const s = v * 2 - 1, k = u, ends = 1 - sin(PI * k), sag = sin(PI * k) * mix(3.4, 0.8, tie) * (1 + 1.4 * cut);
    const w = mix(1.5, 2.4, tie) + 4.5 * ends ** 2.2;
    const p = [mix(low[0], top[0], k) + s * w, mix(low[1], top[1], k), mix(low[2], top[2], k) - sag - 7 * abs(s) ** 1.6 - ends * 1.2 * abs(s)];
    p[0] *= shape.wide || 1;
    return { p, uv: [s * 6 + 60, k * 24 + 300], c: [...blend(PINK, PALE, (1 - abs(s)) * mix(0.55, 0.95, tie) * sin(PI * min(1, k + 0.1))), 1], f: [0, 0.9, 1] };
  });
}

/* ---------- floor of the mouth ---------- */
export function floor(sheet, shape, lumps = []) {
  sheet.fill((u, v) => {
    const s = u * 2 - 1, z = mix(18.5, -40, v), half = 5 + 13.6 * sqrt(max(0, 1 - ((max(-14, z) + 14) / 33.5) ** 2)) + 1.6 * sm(-14, -40, z);
    const x = s * half, r = abs(s);
    let y = -18.5 + 6.5 * r ** 3 - 4 * sm(-10, -36, z);
    const fold = bell(abs(x) - 3.2 - (12 - z) * 0.3, 1.9) * sm(14, 8, z) * sm(-26, -12, z); // the ridge over the salivary gland
    const duct = bell(hypot(abs(x) - 2.3, z - 11.4), 1.15);
    y += 1.7 * fold + 1.5 * duct + 0.25 * sin(z * 0.8 + x) * 0.5;
    for (const l of lumps) y += l.h * sm(l.r, l.r * 0.2, hypot(x - l.x, z - l.y));
    let c = blend(PINK, DEEP, 0.55 - 0.2 * fold);
    c = blend(c, lin2.duct, 0.6 * duct);
    c = blend(c, DARK, 0.55 * sm(-14, -36, z));
    return { p: [x * (shape.wide || 1), y, z * (z > 0 ? shape.deep || 1 : 1)], uv: [x, z], c: [...c, 1], f: [0, 1, 1] };
  });
}

/* ---------- lips and cheeks: one sleeve from the fold beside the gum, over the lip, out to the skin ---------- */
const ARCH = { upper: { a: 25.4, b: 53, p: 2.3, z: 28 }, lower: { a: 23.4, b: 51, p: 2.25, z: 24.6 } };
const lines = {};
function archLine(jaw) { // points along one side of the arch, front to back, with the way out
  if (lines[jaw]) return lines[jaw];
  const { a, b, p, z } = ARCH[jaw], q = [];
  for (let i = 0; i <= 60; i++) { const u = (i / 60) * PI * 0.5; q.push([a * pow(sin(u), 2 / p), z - b * (1 - pow(cos(u), 2 / p))]); }
  const last = q[q.length - 1]; for (let i = 1; i <= 12; i++) q.push([last[0], last[1] - i * 2.5]);
  const out = q.map((c, i) => { const d = q[min(q.length - 1, i + 1)], e = q[max(0, i - 1)], l = hypot(d[0] - e[0], d[1] - e[1]); return [c[0], c[1], -(d[1] - e[1]) / l, (d[0] - e[0]) / l]; });
  const run = [0]; for (let i = 1; i < q.length; i++) run.push(run[i - 1] + hypot(q[i][0] - q[i - 1][0], q[i][1] - q[i - 1][1]));
  return (lines[jaw] = { out, run });
}
function onArch(jaw, mm, off) { // `mm` from the midline along the arch, `off` outwards
  const { out, run } = archLine(jaw); let i = 1; while (i < run.length - 1 && run[i] < mm) i++;
  const k = min(1, (mm - run[i - 1]) / (run[i] - run[i - 1])), a = out[i - 1], b = out[i];
  return [mix(a[0], b[0], k) + mix(a[2], b[2], k) * off, mix(a[1], b[1], k) + mix(a[3], b[3], k) * off];
}
// Not nearer to the arch than `off`.
function clear(jaw, x, z, off) {
  const { out } = archLine(jaw), ax = abs(x); let best = 1e9, n = 0;
  for (let i = 0; i < out.length; i++) { const p = ax - out[i][0], q = z - out[i][1], d = p * p + q * q; if (d < best) { best = d; n = i; } }
  const c = out[n], s = (ax - c[0]) * c[2] + (z - c[1]) * c[3];
  const need = off - s; if (need <= -2.5) return [x, z];
  const push = need > 2.5 ? need : (need + 2.5) ** 2 / 10; // rounded, so no edge shows where it starts
  return [sign(x || 1) * max(0, ax + c[2] * push), z + c[3] * push];
}
const IN = 0.44; // share of the sleeve inside the mouth
export const MOUTH_W = 28;
let ROUND = null; // the way round the inside of the lips and cheeks in real length: 0 and 200 left corner, 50 middle above, 100 right corner, 150 middle below
export function lips(sheet, open, shape, lumps = [], raise = 0) {
  if (!ROUND) {
    ROUND = Array.from({ length: sheet.nu + 1 }, (_, i) => (i / sheet.nu) * 200);
    lips(sheet, 1, {});
    const P = sheet.geometry.attributes.position, n = sheet.nu, row = Math.round(IN * sheet.nv * 0.55), at = (i) => i * (sheet.nv + 1) + row, L = [0], q = n / 4;
    for (let i = 1; i <= n; i++) L.push(L[i - 1] + hypot(P.getX(at(i)) - P.getX(at(i - 1)), P.getY(at(i)) - P.getY(at(i - 1)), P.getZ(at(i)) - P.getZ(at(i - 1))));
    ROUND = L.map((l, i) => { const a = Math.min(3, Math.floor(i / q)), A = L[a * q], B = L[(a + 1) * q]; return 50 * (a + (l - A) / (B - A)); });
  }
  const a = open * JAW, { wide = 1, deep = 1 } = shape;
  const cornerY = mix(0, -14.5, open), cornerZ = mix(8, 3.5, open);
  const lowerEdge = (x) => turn([x, -8.6 + 1.6 * (x / MOUTH_W) ** 2, onLip('lower', x)], a);
  const upperEdge = (x) => [x, 9.2 - 0.7 * bell(x, 3) - 2.2 * (x / MOUTH_W) ** 2, onLip('upper', x)];
  let col = -1, X, f, cf, sf, up, r, x, k, e0, side, E, mm, jaw, fx, fz, fy, F0, mid, M, F; // the same all along one column
  sheet.fill((uu, v) => {
    if (uu !== col) {
      col = uu;
      X = ROUND[Math.round(uu * sheet.nu)]; f = uu * 2 * PI; cf = cos(f); sf = sin(f); up = sf >= -1e-9; r = abs(sf);
      x = MOUTH_W * spow(cf, up ? 0.8 : 0.66); k = pow(r, 0.72); // k: 0 at the corner, 1 at the middle of the lip
      e0 = up ? upperEdge(x) : lowerEdge(x); side = sign(cf || 1);
      E = [x, mix(cornerY, e0[1], k), mix(cornerZ, e0[2], sm(0, 0.8, k))];
      if (up && raise) { const w = raise * bell(x, 15); E[1] += 6 * w; E[2] += 3 * w; } // the lip is held up
      // where the sleeve starts: the fold above/below the gum in front, the back of the cheek at the corner
      mm = mix(74, 0, pow(k, 1.15)); jaw = up ? 'upper' : 'lower'; [fx, fz] = onArch(jaw, mm, 8.2);
      fy = up ? mix(16, 23, k) : mix(-15, -21, k); F0 = up ? [side * fx, fy, fz] : turn([side * fx, fy, fz], a);
      mid = turn([side * onArch('lower', 74, 9)[0], -4, onArch('lower', 74, 9)[1]], a); M = [side * 33.5, (4 + mid[1]) / 2, -46];
      F = F0.map((q, i) => mix(M[i], q, sm(0, 0.42, k)));
    }
    let p, c, bump = 0, al = 1, wet = 1, ves = 1, run;
    if (v < IN) {
      const t = v / IN, s = t * t * (3 - 2 * t) * 0.35 + t * 0.65;
      p = F.map((q, i) => mix(q, E[i], s));
      p[0] += side * 7 * sin(PI * t) * (1 - k) ** 0.7; // the cheek is held out a little
      const keep = 7.6 * sin(PI * min(1, t * 1.02)) ** 0.35;
      if (up) { const [cx, cz] = clear('upper', p[0], p[2], keep); const w = sm(0, 0.25, k); p[0] = mix(p[0], cx, w); p[2] = mix(p[2], cz, w); }
      else { const q = turn(p, 0), y = q[1] - HINGE[0], z = q[2] - HINGE[1], b = [p[0], y * cos(-a) - z * sin(-a) + HINGE[0], y * sin(-a) + z * cos(-a) + HINGE[1]]; const [cx, cz] = clear('lower', b[0], b[2], keep), w = sm(0, 0.25, k), g = turn([mix(b[0], cx, w), b[1], mix(b[2], cz, w)], a); p = g; }
      run = -hypot(F[0] - E[0], F[1] - E[1], F[2] - E[2]) * (1 - s);
      for (const l of lumps) if (l.v < 0) { const n = sm(l.r, l.r * 0.2, hypot(nearest(X - l.x, 200), run - l.v)); p[0] -= side * l.h * n * (1 - k); p[1] += (up ? -1 : 1) * l.h * n * k * 0.4; p[2] -= l.h * n * k * 0.6; }
      c = blend(DEEP, PINK, sm(0.05, 0.75, t)); c = blend(c, DARK, 0.6 * sm(-14, -44, p[2]));
      const line = bell(p[1] - mix(cornerY, 0, 0), 0.9) * (1 - k) * sm(0.15, 0.5, t); c = blend(c, PALE, 0.35 * line); // the white line of the bite
    } else {
      const t = (v - IN) / (1 - IN), d = t * 27; // mm outwards from the edge
      const red = (up ? 7.6 + 1.3 * bell(abs(x) - 4.6, 3) - 0.8 * bell(x, 2.2) : 8.8) * mix(0.42, 1, k); // how tall the red of the lip is
      const n = [cf * 0.9, up ? r : -r], nl = hypot(...n) || 1;
      const roll = sm(0, red * 0.62, d), far = max(0, d - red * 0.5);
      const fwd = 6.2 * mix(0.55, 1, k) * sin(min(1, d / (red * 1.05)) * PI * 0.5) - 0.11 * far - 1.1 * bell(d - red, 1.6) - (abs(x) / 30) * far * 0.42 + (up ? 0 : -0.5 * bell(d - red - 5, 4));
      const o = [E[0] + (n[0] / nl) * d * 0.96, E[1] + (n[1] / nl) * d * 0.96, E[2] + fwd];
      if (up) o[2] -= 0.7 * bell(x, 2) * sm(red - 1, red + 3, d); // the groove under the nose
      if (!up) { const back = 0.42 * open * far * k; o[2] -= back; }
      p = o; run = d;
      const skin = sm(red - 0.9, red + 0.9, d); c = blend(blend(PINK, LIP, roll), SKIN, skin);
      al = 1 - sm(red + 0.5 + (up ? 7 * k : 0), red + 8.5 + (up ? 9 * k : 0), d); bump = -(1 - skin) * roll; wet = mix(1, 0.32, sm(0, 3, d)) * (1 - 0.75 * skin); ves = (1 - roll) * 0.7;
      for (const l of lumps) if (l.v >= 0) p[2] += l.h * sm(l.r, l.r * 0.2, hypot(nearest(X - l.x, 200), d - l.v));
    }
    p[0] *= wide; if (p[2] > 0) p[2] *= deep;
    return { p, uv: [X, run], c: [...c, al], f: [bump, ves, wet] };
  });
}
const nearest = (d, n) => d - n * Math.round(d / n);
function onLip(jaw, x) { // how far forward the lip edge sits in front of the teeth
  const { out } = archLine(jaw), ax = min(abs(x), 24); let i = 1; while (i < out.length - 1 && out[i][0] < ax) i++;
  const k = (ax - out[i - 1][0]) / max(1e-6, out[i][0] - out[i - 1][0]);
  return max(2, mix(out[i - 1][1], out[i][1], min(1, k)) + 5.6);
}

/* ---------- soft palate, uvula, folds beside the throat ---------- */
// A ring round the way to the throat. `edge`: the back of the hard palate as points [x, y, z] from the patient's right to left.
export function velum(sheet, open, shape, edge, lumps = [], lift = 0) {
  const a = open * JAW, low = turn([0, -34, -40], a);
  const backAt = (s) => { const x = ((s + 1) / 2) * (edge.length - 1), i = min(edge.length - 2, Math.floor(x)); return edge[i].map((q, j) => mix(q, edge[i + 1][j], x - i)); };
  sheet.fill((uu, v) => {
    const f = uu * 2 * PI, cf = cos(f), sf = sin(f), up = sf >= 0, side = sign(cf || 1), s = -cf; // -1 patient's right
    // the opening: two arches with the uvula between them, straight folds down to the tongue
    const hx = 14.5 * spow(cf, 0.7), uv = 1 - sm(1.3, 4.4, abs(hx));
    const H = up ? [hx, 1 + 8.6 * pow(sf, 0.6) - 12 * uv * (1 - 0.35 * lift) + lift * 4 * sf, -43 - 3 * sf + 2.2 * uv] : [hx * (1 + 0.1 * -sf), mix(1, low[1] - 6, pow(-sf, 0.7)), mix(-43, low[2] - 5, -sf)];
    let B;
    if (up) { const g = backAt(max(-1, min(1, cf * 1.02))); B = [mix(side * 34.5, g[0], sm(0, 0.45, sf)), mix(-2, g[1], sm(0, 0.5, sf)), mix(-45, g[2], sm(0, 0.6, sf))]; }
    else B = [side * mix(34.5, 16, pow(-sf, 1.5)), mix(-2, low[1] - 10, -sf), mix(-45, low[2] + 4, -sf)];
    const k = min(1, v / 0.86), t = k;
    let p = B.map((q, i) => mix(q, H[i], t));
    if (up) { p[1] += 5.2 * sin(PI * t) * sf * (1 - 0.5 * t); p[1] -= 0.5 * bell(p[0], 0.8) * (1 - t) * sf; }
    const pillar = (1 - abs(sf)) * bell(t - 0.8, 0.18); p[2] += 2.4 * pillar;
    if (v > 0.86) { const q = (v - 0.86) / 0.14; p[2] -= 4.2 * q; p[1] += (up ? 1.6 : 0) * sin(q * PI * 0.5); p[0] += side * 1.1 * q; if (uv > 0.4) p[0] *= 1; }
    if (uv > 0.05 && t > 0.5) p[2] += 1.5 * uv * sm(0.5, 0.9, t) * (v > 0.86 ? 1 - (v - 0.86) / 0.14 : 1); // the uvula is round
    const mm = (0.25 - uu) * 110; for (const l of lumps) p[1] -= l.h * sm(l.r, l.r * 0.2, hypot(mm - l.x, k * 26 - l.y));
    let c = blend(lin3.velum, DEEP, 0.35 + 0.35 * t); c = blend(c, PINK, 0.5 * uv * t); c = blend(c, DARK, 0.3 * sm(0.3, 1, t) + 0.5 * (up ? 0 : -sf));
    return { p: [p[0] * (shape.wide || 1), p[1], p[2]], uv: [mm, k * 26], c: [...c, 1], f: [0, 1, 1] };
  });
}
const lin3 = { velum: lin('#D08782'), tonsil: lin('#BF5D5C') };

export function tonsil(sheet, side, size = 1, shape = {}) {
  sheet.fill((u, v) => {
    const a = u * 2 * PI, b = v * PI, n = [pow(sin(b), 0.75) * cos(a), cos(b), pow(sin(b), 0.75) * sin(a)];
    const pit = 1 - 0.13 * sin(b) * (0.5 + 0.5 * sin(n[1] * 11 + n[0] * 6)) * (0.5 + 0.5 * cos(a * 5 + n[1] * 7)), r = size * pit;
    const inwards = (size - 1) * 4.2;
    return { p: [side * (15.6 - inwards) * (shape.wide || 1) + n[0] * 4.6 * r, -7.5 + n[1] * 8.6 * r, -46.5 + n[2] * 4.6 * r], uv: [u * 28 + 60 * side, v * 24], c: [...blend(lin3.tonsil, DARK, 0.2 + 0.25 * (1 - n[2])), 1], f: [0, 1, 1] };
  });
}

export function pharynx(sheet, open) {
  const low = turn([0, -44, -46], open * JAW);
  sheet.fill((u, v) => {
    const s = u * 2 - 1, y = mix(20, mix(-27, low[1] - 12, sm(0, 0.6, open)), v), x = s * 30;
    return { p: [x, y, -58 + 9 * s * s + 0.5 * sin(y * 0.6 + x * 0.3)], uv: [x, y], c: [...blend(DEEP, DARK, 0.62 + 0.3 * v), 1], f: [0, 1, 0.8] };
  });
}

// The dark back of the mouth: from where the lips and cheeks start, straight back and then closed. Fills what the other parts leave open.
export function bag(sheet, from, open) {
  const a = open * JAW, end = turn([0, -16, -62], a * 0.5);
  sheet.fill((u, v) => {
    const F = from[Math.round(u * (from.length - 1))], k = sm(0.45, 1, v), q = min(1, v / 0.6), z = mix(F[2], -60, q), high = F[1] > -5, back = high ? max(F[1], 27) : turn([0, -30, -42], a)[1], y = mix(F[1], back, high ? sm(0, 0.4, q) * sm(0, 14, F[1]) : q);
    return { p: [mix(F[0] * mix(1, F[1] > 10 ? 1 : 1.45, sm(0, 0.25, v)), end[0], k), mix(y, end[1], k), z], uv: [u * 180, v * 70], c: [...blend(DEEP, DARK, 0.55 + 0.4 * sm(0, 0.6, v)), 1], f: [0, 0.8, 0.7] };
  });
}

// The band between the upper lip and the gum. `tie` 1: thick, down to between the front teeth. gum/lip: (t 0 top..1 low) => point.
export function lipBand(sheet, tie, gum, lip) {
  const low = mix(0.3, 1, tie), w0 = mix(0.6, 1.5, tie), a = gum(low), b = lip(mix(0.35, 0.85, tie));
  sheet.fill((u, v) => { // u: from the gum to the lip along the free edge, v: across
    const s = v * 2 - 1, ends = abs(2 * u - 1) ** 3, sag = sin(PI * u) * 1.1;
    const p = a.map((q, i) => mix(q, b[i], u)); p[1] += sag + 5 * abs(s) ** 1.5; p[0] += s * (w0 + 2.2 * ends); p[2] -= 0.6 * abs(s) * (1 - u);
    return { p, uv: [s * 5 + 90, u * 12 + 330], c: [...blend(PINK, PALE, (1 - abs(s)) * mix(0.3, 0.8, tie)), 1], f: [0, 0.7, 1] };
  });
}

// A clear guard over the biting side of the upper teeth: a trough that follows the arch.
export function guard(sheet, shape) {
  const A = 25.4 * (shape.wide || 1), B = 53 * (shape.deep || 1), P = 2.3, L = (x) => 28 - B * (1 - (1 - min(1, abs(x) / A) ** P) ** (1 / P));
  sheet.fill((u, v) => {
    const t = (u * 2 - 1), x = A * 0.992 * Math.sign(t) * (1 - (1 - abs(t)) ** 1.7), z = L(x), e = 0.05, x1 = x + (t < 0 ? e : -e) || e, dz = (L(x1) - z) / (x1 - x || e);
    const l = hypot(dz, 1), n = [-dz / l, 1 / l].map((q) => q); // outwards, seen from above
    const back = sm(0.35, 1, abs(t)), half = mix(4.4, 6.6, back), th = v * 2 * PI, cy = Math.cos(th), sy = Math.sin(th), endcap = 1 - sm(0.94, 1, abs(t)) * 0.4;
    const o = half * endcap * spow(cy, 0.55), y = -0.4 + (sy > 0 ? 4.6 : 2.6) * spow(sy, 0.7);
    return { p: [x + n[0] * o, y, z + n[1] * o - 1.5 * (1 - back)], uv: [u * 100, v * 30], c: [1, 1, 1, 1], f: [0, 0, 1] };
  });
}
