import * as THREE from 'three';

// Pure geometry: builds the gum and the bone of one arch from tooth data.
// Cross-section plane per station: n = outward (facial +), c = coronal height
// (c = 0 at the neck, + towards the crown). Upper arch: crown is -Y, lower: +Y.
const STEP = 0.5;          // mm between stations
const EXT = 8;             // mm extension past the last molars
const FN = 14;             // wall rows (margin -> base)
const KT = 7;              // interior points across the top
const BN = 3;              // interior points across the bottom
const R = (FN + 1) * 2 + KT + BN;   // ring size
const M_GAP = -1.5;
const END_TAPER = 3.0;     // mm over which the distal ends round off
const ATT_M = 5;           // wall row (counted from the margin) where the palate leaves the lingual wall
const FADE_MM = 3.2;       // far edge dissolves over this many mm
const sm = (a, b, x) => { const t = Math.min(1, Math.max(0, (x - a) / (b - a))); return t * t * (3 - 2 * t); };
const lerp = (a, b, t) => a + (b - a) * t;
const bump = (x, c, wd) => { const t = (x - c) / wd; return t * t >= 1 ? 0 : (1 - t * t) * (1 - t * t); };
const rgb = (hex) => { const c = new THREE.Color(hex); return [c.r, c.g, c.b]; };

// ---- the real surface of a tooth around its neck ------------------------
// The points of a tooth between 3 mm below and 5.5 mm above its neck, in its own space.
const NY = 17, Y0 = -3, CELL = 0.5;
export function neckPoints(meshes) {
  const out = [];
  for (const m of meshes) {
    const p = m.geometry.attributes.position;
    for (let i = 0; i < p.count; i++) { const y = p.getY(i); if (y > -3.4 && y < 5.6) out.push(p.getX(i), y, p.getZ(i)); }
  }
  return new Float32Array(out);
}
const BONE_TOP = rgb('#F1EBDA'), BONE_LOW = rgb('#D6C9A8');
// wall row -> fraction of the depth (dense at the margin and at the rounded base)
const SROW = new Float32Array(FN + 1);
for (let m = 0; m <= FN; m++) SROW[m] = 0.5 - 0.5 * Math.cos(Math.PI * m / FN);

// ---- shared sampling of the arch ---------------------------------------
export function sampleArch(teeth, upper) {
  // The jaw keeps a smooth line of its own: teeth pushed out of it by crowding stand in front of or behind it.
  const off = teeth.map((t) => (t.home ? [t.C.x - t.home.x, t.C.z - t.home.z] : [0, 0]));
  const calm = (i, a) => { let s = 0, w = 0; for (let k = -2; k <= 2; k++) { const o = off[Math.min(off.length - 1, Math.max(0, i + k))], g = [0.36, 0.24, 0.08][Math.abs(k)]; s += o[a] * g; w += g; } return s / w; };
  const pts = teeth.map((t, i) => (t.home ? new THREE.Vector3(t.home.x + calm(i, 0), 0, t.home.z + calm(i, 1)) : new THREE.Vector3(t.C.x, 0, t.C.z)));
  const d0 = pts[0].clone().sub(pts[1]).setY(0).normalize();
  const d1 = pts[pts.length - 1].clone().sub(pts[pts.length - 2]).setY(0).normalize();
  const ctrl = [pts[0].clone().addScaledVector(d0, EXT), ...pts, pts[pts.length - 1].clone().addScaledVector(d1, EXT)];
  const curve = new THREE.CatmullRomCurve3(ctrl, false, 'centripetal');
  curve.arcLengthDivisions = 500;
  const L = curve.getLength();
  const N = Math.max(8, Math.round(L / STEP));
  const stepLen = L / N;
  const cen = new THREE.Vector3();
  pts.forEach((p) => cen.add(p));
  cen.divideScalar(pts.length);

  const px = new Float32Array(N + 1), pz = new Float32Array(N + 1);
  const nx = new Float32Array(N + 1), nz = new Float32Array(N + 1);
  const tx = new Float32Array(N + 1), tz = new Float32Array(N + 1);
  let dotSum = 0;
  for (let k = 0; k <= N; k++) {
    const u = k / N;
    const P = curve.getPointAt(u); const T = curve.getTangentAt(u);
    const l = Math.hypot(T.x, T.z) || 1;
    px[k] = P.x; pz[k] = P.z; tx[k] = T.x / l; tz[k] = T.z / l;
    nx[k] = tz[k]; nz[k] = -tx[k];
    dotSum += nx[k] * (P.x - cen.x) + nz[k] * (P.z - cen.z);
  }
  if (dotSum < 0) for (let k = 0; k <= N; k++) { nx[k] = -nx[k]; nz[k] = -nz[k]; }

  // key station of each tooth (closest station, kept monotonic)
  const key = [];
  let from = 0;
  for (const t of teeth) {
    let best = from, bd = Infinity;
    for (let k = from; k <= N; k++) {
      const d = (px[k] - t.C.x) ** 2 + (pz[k] - t.C.z) ** 2;
      if (d < bd) { bd = d; best = k; }
    }
    key.push(best); from = best;
  }

  const S = {
    N, upper, stepLen, px, pz, nx, nz, tx, tz, key, teeth,
    w: new Float32Array(N + 1), yc: new Float32Array(N + 1), miss: new Float32Array(N + 1),
    infl: new Float32Array(N + 1), bl: new Float32Array(N + 1), cm: new Float32Array(N + 1),
    cms: new Float32Array(N + 1), nf: new Float32Array((N + 1) * NY), nl: new Float32Array((N + 1) * NY),
    pap: new Float32Array(N + 1), emin: new Float32Array(N + 1),
    rl: new Float32Array(N + 1), flap: new Float32Array(N + 1), bot: new Float32Array(N + 1), hn: new Float32Array(N + 1), tau: new Float32Array(N + 1),
  };
  // lean of each tooth's root: horizontal part of the long axis (along the outward normal) per mm of depth
  const lean = teeth.map((t, j) => {
    const k = key[j];
    const h = (t.ax * S.nx[k] + t.az * S.nz[k]) / Math.max(0.4, Math.abs(t.ay));
    return Math.max(-0.8, Math.min(0.8, h));
  });
  const T = teeth;
  const m = T.map((t) => (t.present ? 1.0 - t.rec - (t.flap || 0) : M_GAP));
  const ant = T.map((t) => (t.cls === 'incisor' || t.cls === 'canine' ? 1 : 0));
  const eAt = (j, k) => {
    const t = T[j]; if (!t.present) return 0;
    const hw = t.md / 2; const d = Math.abs(k - key[j]) * stepLen;
    return d < hw ? 0.5 * Math.cos((Math.PI / 2) * (d / hw)) ** 2 : 0;
  };
  for (let k = 0; k <= N; k++) {
    let i = -1;
    while (i + 1 < T.length && key[i + 1] <= k) i++;
    const a = Math.max(0, i), b = Math.min(T.length - 1, i + 1);
    let al = 0;
    if (i >= 0 && i + 1 < T.length && key[b] > key[a]) al = (k - key[a]) / (key[b] - key[a]);
    const s = sm(0, 1, al);
    S.w[k] = lerp(T[a].cervBl, T[b].cervBl, s) / 2;
    S.yc[k] = lerp(T[a].C.y, T[b].C.y, s);
    S.miss[k] = lerp(T[a].present ? 0 : 1, T[b].present ? 0 : 1, sm(0.3, 0.7, al));
    S.infl[k] = lerp(T[a].infl, T[b].infl, s);
    S.bl[k] = lerp(T[a].bl, T[b].bl, s);
    S.rl[k] = lerp(T[a].rl, T[b].rl, s);
    S.flap[k] = lerp(T[a].flap || 0, T[b].flap || 0, s);
    S.hn[k] = lerp(lean[a], lean[b], s);
    const ue = Math.min(1, Math.min(k, N - k) * stepLen / END_TAPER);
    S.tau[k] = Math.sqrt(Math.max(0, 1 - (1 - ue) * (1 - ue)));
    let cm = lerp(m[a], m[b], sm(0.25, 0.75, al));
    if (a !== b && T[a].present && T[b].present) {
      const ac = T[a].md / (T[a].md + T[b].md);
      const d = al < ac ? (ac - al) / ac : (al - ac) / (1 - ac);
      const f = Math.pow(Math.max(0, 1 - d / 0.85), 1.6);
      const peak = lerp(3.3, 4.1, (ant[a] + ant[b]) / 2) // up to where the two teeth touch
        - 0.5 * (T[a].rec + T[b].rec) / 2 - ((T[a].flap || 0) + (T[b].flap || 0)) * 0.7;
      cm = lerp(cm, peak, f);
      S.pap[k] = f;
    }
    S.cm[k] = cm;
    S.emin[k] = a === b ? eAt(a, k) : Math.max(eAt(a, k), eAt(b, k));
  }
  // Lay every tooth, as it stands in the jaw, onto the stations: how far it
  // reaches to the cheek (nf) and to the tongue (nl) side at each height.
  const NONE = -99;
  S.nf.fill(NONE); S.nl.fill(NONE);
  const up = upper ? -1 : 1;
  T.forEach((t, j) => {
    if (!t.present || !t.neck) return;
    const e = t.m, P = t.neck;
    for (let i = 0; i < P.length; i += 3) {
      const x = P[i], y = P[i + 1], z = P[i + 2];
      const wx = e[0] * x + e[4] * y + e[8] * z + e[12], wy = e[1] * x + e[5] * y + e[9] * z + e[13], wz = e[2] * x + e[6] * y + e[10] * z + e[14];
      let k = key[j];
      for (let r = 0; r < 2; r++) k = Math.min(N, Math.max(0, Math.round(k + ((wx - px[k]) * tx[k] + (wz - pz[k]) * tz[k]) / stepLen)));
      const n = (wx - px[k]) * nx[k] + (wz - pz[k]) * nz[k];
      const yi = Math.round((up * (wy - S.yc[k]) - Y0) / CELL);
      if (yi < 0 || yi >= NY) continue;
      const o = k * NY + yi;
      if (n > S.nf[o]) S.nf[o] = n;
      if (-n > S.nl[o]) S.nl[o] = -n;
    }
  });
  // soften the tables along the jaw: no corner where one tooth hands over to the next
  for (const T2 of [S.nf, S.nl]) {
    for (let pass = 0; pass < 6; pass++) {
      const old = T2.slice();
      for (let k = 0; k <= N; k++) for (let y = 0; y < NY; y++) {
        const o = k * NY + y, l = old[Math.max(0, k - 1) * NY + y], r = old[Math.min(N, k + 1) * NY + y];
        if (pass < 2) T2[o] = Math.max(old[o], l, r);          // no point missed between two stations
        else if (old[o] > NONE && l > NONE && r > NONE) T2[o] = (l + 2 * old[o] + r) / 4;
      }
    }
  }
  // the pale firm band ends in a calm line, not in a copy of every scallop
  for (let k = 0; k <= N; k++) {
    let sum = 0, n = 0;
    for (let q = -12; q <= 12; q++) { sum += S.cm[Math.min(N, Math.max(0, k + q))]; n++; }
    S.cms[k] = sum / n;
  }
  // Where the gum ends, far from the crowns: one gentle line along the jaw,
  // deep enough for every root, instead of a peak over each long root.
  const dir = upper ? -1 : 1;
  const reach = Math.round(16 / stepLen);
  const level = (k) => dir * S.yc[k] - S.rl[k];
  let short = 0;
  for (let k = 0; k <= N; k++) {
    let sum = 0, wt = 0;
    for (let q = -reach; q <= reach; q++) {
      const x = q / reach, g = (1 - x * x) * (1 - x * x);
      sum += g * level(Math.min(N, Math.max(0, k + q))); wt += g;
    }
    S.bot[k] = sum / wt - dir * S.yc[k];
    short = Math.max(short, S.bot[k] + S.rl[k]);
  }
  for (let k = 0; k <= N; k++) S.bot[k] -= short;
  return S;
}


// ---- profiles -----------------------------------------------------------
// Each station writes R ring points: facial wall (base -> margin), the rolled
// top, lingual wall (margin -> base), then the base. out.n = offset along the
// outward normal, out.c = height above the neck, out.col = RGBA.
const _o = { n: new Float32Array(R), c: new Float32Array(R), col: new Float32Array(R * 4), d: new Float32Array(R) };
const reachAt = (T, k, c) => {
  const f = Math.min(NY - 1.001, Math.max(0, (c - Y0) / CELL)), j = f | 0, o = k * NY + j;
  return lerp(T[o], T[o + 1], f - j);
};

function fillGum(S, k, out) {
  const w = S.w[k], cm = S.cm[k], miss = S.miss[k], pap = S.pap[k], infl = S.infl[k];
  const E = Math.min(1, S.emin[k] * 2), rl = S.rl[k], hn = S.hn[k];
  const tau = 0.04 + 0.96 * S.tau[k], fold = Math.min(1, S.flap[k] / 3); // folded back: lies outside the bone
  const cbot = S.bot[k] - 1.8, span = cm - cbot, halfRoot = 0.5 * rl;
  // outward half-width of the tissue at height c (root + soft tissue + eminence, rounded in at the base)
  const wall = (c, facial) => {
    const d = cm - c;
    const u = c < 0 ? -c : 0;
    let rw = w * (1.15 - 0.55 * Math.min(1, u / rl));
    const base = 1.5 + 1.2 * sm(0, halfRoot, u);
    // a thin edge lying on the tooth, a soft roll behind it, then the full thickness
    let th = lerp(0.2 + 0.42 * sm(0, 0.9, d) - 0.12 * bump(d, 1.7, 0.6), base, sm(1.4, 4.2, d));
    th = lerp(th, base + 0.3, miss);
    const near = (1 - sm(1.2, 4.6, d)) * (1 - miss);
    if (near > 0) {
      const side = facial ? -hn * c : hn * c;                // walls are measured from the leaning root axis
      const hug = Math.max(reachAt(facial ? S.nf : S.nl, k, c) + side, 1.0);
      rw = Math.max(lerp(rw, hug, near), rw * fold);
    }
    th -= 0.3 * pap * (1 - sm(0, 1.8, d)) * (1 - miss);
    th = Math.max(th, 1.6 * fold);
    const env = sm(1.0, 3.0, d) * (1 - sm(halfRoot, rl, u));
    const em = (facial ? 0.5 : 0.15) * E * env;
    const x = (u - (-cbot - 4)) / 4;
    const rho = x > 0 ? Math.sqrt(Math.max(0, 1 - x * x)) : 1;
    return Math.max(0.03, (rw + th + em) * rho * tau);
  };
  const paint = (idx, c, top, facial) => {
    const d = Math.max(0, cm - c);
    const u = c < 0 ? -c : 0;
    out.col[idx * 4] = facial ? E * sm(1, 3, d) * (1 - sm(halfRoot, rl, u)) : 0;
    out.col[idx * 4 + 1] = top ? infl * 0.4 : Math.min(1, infl) * (0.15 + 0.8 * (1 - sm(2, 8, d)));
    out.col[idx * 4 + 2] = !facial && !top && S.upper ? sm(1.5, 4, d) : 0; // the palate side stays firm and pale
    out.d[idx] = top ? -top : lerp(d, Math.max(1, S.cms[k] - c), sm(1.5, 4.5, d));
    out.col[idx * 4 + 3] = sm(0, FADE_MM, c - cbot);
  };
  let i = 0;
  for (let j = 0; j <= FN; j++, i++) {
    const c = cm - SROW[FN - j] * span;
    out.n[i] = hn * c + wall(c, true); out.c[i] = c; paint(i, c, false, true);
  }
  const hF = wall(cm, true), hL = wall(cm, false), cc = hn * cm;
  for (let q = 1; q <= KT; q++, i++) {
    const th = Math.PI * q / (KT + 1);
    out.n[i] = cc + 0.5 * (hF - hL) + 0.5 * (hF + hL) * Math.cos(th);
    // The top never dips: it climbs a little from both edges until it meets the
    // tooth, and between two teeth it closes the corner as one full papilla.
    out.c[i] = cm + Math.sin(th) * lerp(0.35 + 0.25 * pap, 1.3, miss);
    paint(i, cm, 0.02 + 0.2 * Math.sin(th) * (1 - miss), false);
  }
  for (let m = 0; m <= FN; m++, i++) {
    const c = cm - SROW[m] * span;
    out.n[i] = hn * c - wall(c, false); out.c[i] = c; paint(i, c, false, false);
  }
  const nbF = out.n[0], nbL = out.n[i - 1];
  for (let q = 1; q <= BN; q++, i++) {
    out.c[i] = cbot; out.n[i] = lerp(nbL, nbF, q / (BN + 1)); paint(i, cbot, false, false);
  }
}

function fillBone(S, k, out) {
  const w = S.w[k], rl = S.rl[k], hn = S.hn[k], tau = 0.04 + 0.96 * S.tau[k];
  const crest = Math.min(-2 - S.bl[k], S.cm[k] + S.flap[k] - 1.3); // a folded-back gum leaves the bone where it is
  const bbot = S.bot[k] - 1.4, span = crest - bbot;
  const wall = (c) => {
    const u = c < 0 ? -c : 0;
    const rw = w * (1.15 - 0.55 * Math.min(1, u / rl));
    const x = (u - (-bbot - 3.5)) / 3.5;
    const rho = x > 0 ? Math.sqrt(Math.max(0, 1 - x * x)) : 1;
    return Math.max(0.03, (rw + 0.85) * rho * tau);
  };
  const paint = (idx, c) => {
    const t = sm(bbot, crest, c);
    out.col[idx * 4] = lerp(BONE_LOW[0], BONE_TOP[0], t); out.col[idx * 4 + 1] = lerp(BONE_LOW[1], BONE_TOP[1], t);
    out.col[idx * 4 + 2] = lerp(BONE_LOW[2], BONE_TOP[2], t); out.col[idx * 4 + 3] = sm(0, FADE_MM, c - bbot);
  };
  let i = 0;
  for (let j = 0; j <= FN; j++, i++) { const c = crest - SROW[FN - j] * span; out.n[i] = hn * c + wall(c); out.c[i] = c; paint(i, c); }
  const hc = wall(crest);
  for (let q = 1; q <= KT; q++, i++) {
    const th = Math.PI * q / (KT + 1);
    out.n[i] = hn * crest + hc * Math.cos(th); out.c[i] = crest + 0.9 * Math.sin(th); paint(i, crest);
  }
  for (let m = 0; m <= FN; m++, i++) { const c = crest - SROW[m] * span; out.n[i] = hn * c - wall(c); out.c[i] = c; paint(i, c); }
  const nbF = out.n[0], nbL = out.n[i - 1];
  for (let q = 1; q <= BN; q++, i++) { out.c[i] = bbot; out.n[i] = lerp(nbL, nbF, q / (BN + 1)); paint(i, bbot); }
}

// ---- mesh assembly --------------------------------------------------------
// Flip triangles idx[from..to) if the triangle starting at `probe` faces away from `want`.
function orient(idx, probe, from, to, pos, want) {
  const a = idx[probe] * 3, b = idx[probe + 1] * 3, c = idx[probe + 2] * 3;
  const ux = pos[b] - pos[a], uy = pos[b + 1] - pos[a + 1], uz = pos[b + 2] - pos[a + 2];
  const vx = pos[c] - pos[a], vy = pos[c + 1] - pos[a + 1], vz = pos[c + 2] - pos[a + 2];
  const nx = uy * vz - uz * vy, ny = uz * vx - ux * vz, nz = ux * vy - uy * vx;
  if (nx * want[0] + ny * want[1] + nz * want[2] < 0) {
    for (let i = from; i < to; i += 3) { const t = idx[i + 1]; idx[i + 1] = idx[i + 2]; idx[i + 2] = t; }
  }
}

const PAL_M = 16;

export function buildGeometry(S, kind) {
  const { N, upper } = S;
  const dir = upper ? -1 : 1;                 // +c direction in world Y
  const nRing = (N + 1) * R;
  const attachIdx = (FN + 1) + KT + ATT_M;     // lingual wall point the palate grows from
  const keep = upper ? attachIdx : R;          // upper arch: ring pairs from here on are not built (the palate closes it)
  const rows = Math.floor(N / 2);
  const nPal = upper ? (rows + 1) * (PAL_M - 1) : 0;
  const total = nRing + nPal + 2 * (R + 1);
  const gum = kind === 'gum';
  const uv = gum ? new Float32Array(total * 2) : null;   // mm across the surface
  const dist = gum ? new Float32Array(total) : null;     // mm from the gum edge (below 0 = inside the edge)
  const pos = new Float32Array(total * 3);
  const colr = new Float32Array(total * 4);
  const out = _o;
  const fill = kind === 'gum' ? fillGum : fillBone;
  for (let k = 0; k <= N; k++) {
    fill(S, k, out);
    const yc = S.yc[k];
    for (let i = 0; i < R; i++) {
      const o = (k * R + i) * 3;
      pos[o] = S.px[k] + out.n[i] * S.nx[k];
      pos[o + 1] = yc + dir * out.c[i];
      pos[o + 2] = S.pz[k] + out.n[i] * S.nz[k];
    }
    colr.set(out.col, k * R * 4);
    if (gum) {
      dist.set(out.d, k * R);
      let run = 0;
      for (let i = 0; i < R; i++) {
        if (i) run += Math.hypot(out.n[i] - out.n[i - 1], out.c[i] - out.c[i - 1]);
        uv[(k * R + i) * 2] = k * S.stepLen; uv[(k * R + i) * 2 + 1] = run;
      }
    }
  }

  const idx = new Uint32Array(N * keep * 6 + rows * PAL_M * 6 + 2 * R * 3);
  let ni = 0;
  for (let k = 0; k < N; k++) {
    for (let i = 0; i < keep; i++) {
      const a = k * R + i, b = k * R + (i + 1) % R, c = (k + 1) * R + i, d = (k + 1) * R + (i + 1) % R;
      idx[ni++] = a; idx[ni++] = c; idx[ni++] = b; idx[ni++] = b; idx[ni++] = c; idx[ni++] = d;
    }
  }
  const mid = Math.floor(N / 2);
  orient(idx, (mid * keep + Math.floor(FN / 2)) * 6, 0, ni, pos, [S.nx[mid], 0, S.nz[mid]]);

  // palate vault between the left and right lingual walls (upper arch), fading out at the back
  if (upper) {
    const vi = (r, m) => {
      if (m === 0) return r * R + attachIdx;
      if (m === PAL_M) return (N - r) * R + attachIdx;
      return nRing + r * (PAL_M - 1) + (m - 1);
    };
    const fadeRows = 3.4 / STEP;
    // the vault rests on a smoothed edge, so the scallops of the gum do not cross it as ribs
    const calm = (r, side) => {
      let s = 0, n = 0;
      for (let q = -9; q <= 9; q++) { const kk = Math.min(rows, Math.max(0, r + q)); s += pos[((side ? N - kk : kk) * R + attachIdx) * 3 + 1]; n++; }
      return s / n;
    };
    // the vault stays under the top edge of the jaw's outer wall, or it would show above it from the front
    let top = Infinity;
    for (let k = 0; k <= N; k++) { let y = -Infinity; for (let i = 0; i < R; i++) y = Math.max(y, pos[(k * R + i) * 3 + 1]); top = Math.min(top, y); }
    const under = (y) => { const from = top - 7; return y <= from ? y : from + 4 * (1 - Math.exp((from - y) / 4)); };
    for (let r = 0; r <= rows; r++) {
      const A = (r * R + attachIdx) * 3, B = ((N - r) * R + attachIdx) * 3;
      const span = Math.hypot(pos[B] - pos[A], pos[B + 2] - pos[A + 2]);
      const rise = Math.min(13, 0.36 * span);
      const al = sm(0, fadeRows, r);
      const yA = calm(r, 0), yB = calm(r, 1), front = r / rows;
      for (let m = 1; m < PAL_M; m++) {
        const v = m / PAL_M, o = vi(r, m) * 3;
        const h = Math.pow(4 * v * (1 - v), 0.85);
        pos[o] = lerp(pos[A], pos[B], v);
        const edge = Math.min(1, Math.min(v, 1 - v) * 5);
        // rugae: a few uneven folds behind the front teeth; and the shallow midline seam
        const off = Math.abs(v - 0.5), side = v < 0.5 ? 0 : 1.7;
        const fold = gum ? sm(0.66, 0.74, front) * (1 - sm(0.84, 0.93, front)) * sm(0.03, 0.09, off) * (1 - sm(0.24, 0.36, off)) : 0;
        const wave = Math.sin(front * 74 + side + off * 9 + Math.sin(off * 21 + side * 3) * 0.7);
        const lift = 0.42 * fold * Math.max(0, wave) - (gum ? 0.3 * (1 - sm(0, 0.05, off)) * sm(0.1, 0.3, front) * (1 - sm(0.86, 0.95, front)) : 0);
        pos[o + 1] = under(lerp(lerp(pos[A + 1], pos[B + 1], v), lerp(yA, yB, v), edge) - dir * rise * h) + dir * lift;
        pos[o + 2] = lerp(pos[A + 2], pos[B + 2], v);
        const t = gum ? [0, 0, 1] : BONE_TOP;
        if (gum) { const vv = vi(r, m); uv[vv * 2] = pos[o]; uv[vv * 2 + 1] = pos[o + 2]; dist[vv] = 4; }
        const o4 = vi(r, m) * 4;
        colr[o4] = t[0]; colr[o4 + 1] = t[1]; colr[o4 + 2] = t[2]; colr[o4 + 3] = al;
      }
      for (const e of [r * R + attachIdx, (N - r) * R + attachIdx]) colr[e * 4 + 3] = Math.min(colr[e * 4 + 3], al);
    }
    const from = ni;
    for (let r = 0; r < rows; r++) {
      for (let m = 0; m < PAL_M; m++) {
        const v00 = vi(r, m), v01 = vi(r, m + 1), v10 = vi(r + 1, m), v11 = vi(r + 1, m + 1);
        idx[ni++] = v00; idx[ni++] = v10; idx[ni++] = v01; idx[ni++] = v01; idx[ni++] = v10; idx[ni++] = v11;
      }
    }
    if (ni > from) orient(idx, from, from, ni, pos, [0, dir, 0]);
  }

  // end caps (the ends are already rounded off by the taper, so the caps are tiny)
  for (let cap = 0; cap < 2; cap++) {
    const k = cap === 0 ? 0 : N;
    const base = nRing + nPal + cap * (R + 1);
    let cx = 0, cy = 0, cz = 0;
    for (let i = 0; i < R; i++) {
      const s = (k * R + i) * 3, d = (base + i) * 3;
      pos[d] = pos[s]; pos[d + 1] = pos[s + 1]; pos[d + 2] = pos[s + 2];
      colr.copyWithin((base + i) * 4, (k * R + i) * 4, (k * R + i) * 4 + 4);
      if (gum) { dist[base + i] = dist[k * R + i]; uv[(base + i) * 2] = pos[d]; uv[(base + i) * 2 + 1] = pos[d + 1]; }
      cx += pos[s]; cy += pos[s + 1]; cz += pos[s + 2];
    }
    const cc = (base + R) * 3;
    pos[cc] = cx / R; pos[cc + 1] = cy / R; pos[cc + 2] = cz / R;
    if (gum) { dist[base + R] = 3; uv[(base + R) * 2] = pos[cc]; uv[(base + R) * 2 + 1] = pos[cc + 1]; }
    colr.copyWithin((base + R) * 4, base * 4, base * 4 + 4);
    const from = ni;
    for (let i = 0; i < keep; i++) { idx[ni++] = base + R; idx[ni++] = base + i; idx[ni++] = base + (i + 1) % R; }
    const sign = cap === 0 ? -1 : 1;
    if (ni > from) orient(idx, from, from, ni, pos, [sign * S.tx[k], 0, sign * S.tz[k]]);
  }

  const g = new THREE.BufferGeometry();
  g.setAttribute('position', new THREE.BufferAttribute(pos, 3));
  g.setAttribute('color', new THREE.BufferAttribute(colr, 4));
  if (gum) { g.setAttribute('uv', new THREE.BufferAttribute(uv, 2)); g.setAttribute('gumD', new THREE.BufferAttribute(dist, 1)); }
  g.setIndex(new THREE.BufferAttribute(idx.subarray(0, ni), 1));
  g.computeVertexNormals();
  g.computeBoundingSphere();
  g.computeBoundingBox();
  // the roof of the mouth as a grid, row 0 at the back: the soft palate hangs from it
  if (upper) g.userData.vault = { rows, cols: PAL_M, at: (r, m) => (m === 0 ? r * R + attachIdx : m === PAL_M ? (N - r) * R + attachIdx : nRing + r * (PAL_M - 1) + (m - 1)) };
  return g;
}
