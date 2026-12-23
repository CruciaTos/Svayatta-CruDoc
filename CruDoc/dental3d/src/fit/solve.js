// Patient fit: measured points on a patient's teeth in, tooth moves out.
//
// Every source (CBCT, STL/PLY scan, photos) is reduced to the same few points per tooth:
//   m, d   where it touches its neighbours, on the mesial and distal side
//   edge   the middle of the biting edge or surface
//   apex   the end of the root (middle of the roots for a back tooth)
// 3D points may sit in any frame, in mm. Photo points are pixels (see fitPhotos).
// The result is a plain snapshot patch { profile, teeth }, so gums, treatments and saving work as they do today.
// The teeth stay our own teeth, moved and resized: this explains a case, it does not measure one.
import * as THREE from 'three';

const V = (a) => new THREE.Vector3(a[0], a[1], a[2] ?? 0);
const deg = THREE.MathUtils.radToDeg;
const clamp = (v, a, b) => Math.min(b, Math.max(a, v));
const UPPER = [18, 17, 16, 15, 14, 13, 12, 11, 21, 22, 23, 24, 25, 26, 27, 28];
const LOWER = [48, 47, 46, 45, 44, 43, 42, 41, 31, 32, 33, 34, 35, 36, 37, 38];
export const LIMITS = { shift: 14, rotate: 90, min: 0.6, max: 1.5 };

// ---- our own teeth ------------------------------------------------------
// The same points on a tooth of the model, in its own space (y = towards the crown, z = towards the cheek).
export function modelPoints(meshes, mesialSign) {
  const pts = [];
  for (const mesh of meshes) {
    const p = mesh.geometry.attributes.position;
    for (let i = 0; i < p.count; i++) pts.push([p.getX(i), p.getY(i), p.getZ(i)]);
  }
  const mean = (l) => l.reduce((s, q) => [s[0] + q[0] / l.length, s[1] + q[1] / l.length, s[2] + q[2] / l.length], [0, 0, 0]);
  const top = pts.reduce((a, q) => Math.max(a, q[1]), -1e9), low = pts.reduce((a, q) => Math.min(a, q[1]), 1e9);
  const crown = pts.filter((q) => q[1] > 1.5);
  const side = (s) => { const x = Math.max(...crown.map((q) => q[0] * s)); return mean(crown.filter((q) => q[0] * s > x - 0.15)); };
  const m = side(mesialSign), d = side(-mesialSign);
  const cap = mean(crown.filter((q) => q[1] > top - 1.2));
  return { m, d, edge: [cap[0], top - 0.4, cap[2]], apex: [0, low, 0], top, low, width: Math.abs(m[0] - d[0]) };
}

export function readModel(registry) {
  const out = {};
  for (const [fdi, obj] of registry.teeth) {
    const p = obj.userData.part;
    out[fdi] = {
      fdi, arch: p.arch, pts: modelPoints(obj.userData.meshes, p.mesialSign), sign: p.mesialSign,
      p: V(p.position), q: new THREE.Quaternion(...p.quaternion),
      td: V(p.frame.tangentDistal), fac: V(p.frame.facial), cor: V(p.frame.coronal),
    };
  }
  return out;
}

// ---- best rigid (or similarity) move of points a onto points b ----------
// Horn's method with weights; returns { q, s, t } with b = s * q(a) + t.
export function align(a, b, w = null, withScale = false) {
  const n = a.length, W = w || a.map(() => 1), sum = W.reduce((x, y) => x + y, 0) || 1;
  const ca = new THREE.Vector3(), cb = new THREE.Vector3();
  for (let i = 0; i < n; i++) { ca.addScaledVector(a[i], W[i] / sum); cb.addScaledVector(b[i], W[i] / sum); }
  const S = new Float64Array(9); let va = 0;
  for (let i = 0; i < n; i++) {
    const x = [a[i].x - ca.x, a[i].y - ca.y, a[i].z - ca.z], y = [b[i].x - cb.x, b[i].y - cb.y, b[i].z - cb.z];
    for (let r = 0; r < 3; r++) for (let c = 0; c < 3; c++) S[r * 3 + c] += W[i] * x[r] * y[c];
    va += W[i] * (x[0] ** 2 + x[1] ** 2 + x[2] ** 2);
  }
  const [xx, xy, xz, yx, yy, yz, zx, zy, zz] = S;
  const N = [
    [xx + yy + zz, yz - zy, zx - xz, xy - yx], [yz - zy, xx - yy - zz, xy + yx, zx + xz],
    [zx - xz, xy + yx, -xx + yy - zz, yz + zy], [xy - yx, zx + xz, yz + zy, -xx - yy + zz],
  ];
  const e = largestEigenvector(N);
  const q = new THREE.Quaternion(e[1], e[2], e[3], e[0]).normalize();
  let s = 1;
  if (withScale && va > 1e-9) {
    let num = 0; const v = new THREE.Vector3();
    for (let i = 0; i < n; i++) num += W[i] * v.copy(a[i]).sub(ca).applyQuaternion(q).dot(new THREE.Vector3().copy(b[i]).sub(cb));
    s = Math.max(1e-6, num / va);
  }
  return { q, s, t: cb.clone().sub(ca.clone().applyQuaternion(q).multiplyScalar(s)) };
}

function largestEigenvector(M) { // Jacobi rotations, 4x4 symmetric
  const A = M.map((r) => r.slice()), E = [0, 1, 2, 3].map((i) => [0, 1, 2, 3].map((j) => +(i === j)));
  for (let sweep = 0; sweep < 40; sweep++) {
    let off = 0;
    for (let p = 0; p < 3; p++) for (let r = p + 1; r < 4; r++) {
      off += A[p][r] ** 2; if (Math.abs(A[p][r]) < 1e-14) continue;
      const th = (A[r][r] - A[p][p]) / (2 * A[p][r]), t = Math.sign(th || 1) / (Math.abs(th) + Math.hypot(th, 1)), c = 1 / Math.hypot(t, 1), s = t * c;
      for (let k = 0; k < 4; k++) { const x = A[k][p], y = A[k][r]; A[k][p] = c * x - s * y; A[k][r] = s * x + c * y; }
      for (let k = 0; k < 4; k++) { const x = A[p][k], y = A[r][k]; A[p][k] = c * x - s * y; A[r][k] = s * x + c * y; }
      for (let k = 0; k < 4; k++) { const x = E[k][p], y = E[k][r]; E[k][p] = c * x - s * y; E[k][r] = s * x + c * y; }
    }
    if (off < 1e-20) break;
  }
  let b = 0; for (let i = 1; i < 4; i++) if (A[i][i] > A[b][b]) b = i;
  return E.map((r) => r[b]);
}

export const move = (T, v) => v.clone().applyQuaternion(T.q).multiplyScalar(T.s).add(T.t);

// Points that disagree with the rest (a crowded tooth, a slipped tap) count for less.
export function robustAlign(a, b, withScale = false) {
  let w = a.map(() => 1), T = align(a, b, w, withScale);
  for (let k = 0; k < 8; k++) { w = a.map((p, i) => 1 / (0.6 + move(T, p).distanceTo(b[i]))); T = align(a, b, w, withScale); }
  return T;
}

// ---- one tooth ----------------------------------------------------------
// Where a tooth stands (in the model's frame) from its measured points; what wasn't measured stays as it is in the model.
export function toothPose(t, got) {
  const P = t.pts;
  const flank = got.m && got.d;
  // the middle of all the points marked on the crown, so one slipped click counts for less
  const crown = [...(got.edge ? [[got.edge, V(P.edge)]] : []), ...(flank ? [[got.m, V(P.m)], [got.d, V(P.d)]] : [])];
  if (!crown.length) return null;
  const mean = (k) => crown.reduce((a, c) => a.add(c[k]), new THREE.Vector3()).divideScalar(crown.length);
  const top = mean(0), topLocal = mean(1);
  let w = 1, h = 1;
  if (flank) w = clamp(got.m.distanceTo(got.d) / V(P.m).distanceTo(V(P.d)), LIMITS.min, LIMITS.max);
  // direction of the tooth: root end to crown when both are known, else as in the model
  const y = got.apex ? top.clone().sub(got.apex) : new THREE.Vector3(0, 1, 0).applyQuaternion(t.q);
  if (got.apex) h = clamp(y.length() / topLocal.distanceTo(V(P.apex)), LIMITS.min, LIMITS.max); else h = clamp(w, 0.85, 1.15);
  // turn the model tooth so its own two directions meet the measured ones
  const yl = got.apex ? topLocal.clone().sub(V(P.apex)).multiply(new THREE.Vector3(w, h, w)) : new THREE.Vector3(0, 1, 0);
  const xl = V(P.d).sub(V(P.m)).multiply(new THREE.Vector3(w, h, w));
  const x = flank ? got.d.clone().sub(got.m) : xl.clone().applyQuaternion(t.q);
  const basis = (yy, xx) => { const Y = yy.clone().normalize(), Z = new THREE.Vector3().crossVectors(xx, Y).normalize(), X = new THREE.Vector3().crossVectors(Y, Z); return new THREE.Matrix4().makeBasis(X, Y, Z); };
  const R = basis(y, x).multiply(basis(yl, xl).transpose());
  const q = new THREE.Quaternion().setFromRotationMatrix(R);
  const p = top.clone().sub(topLocal.multiply(new THREE.Vector3(w, h, w)).applyQuaternion(q));
  return { p, q, w, h };
}

// A stance as the shift / rotate / scale the viewer already understands (see engine/shape.js).
export function toPatch(t, pose, profile) {
  const base = new THREE.Vector3(t.p.x * profile.archWidth, t.p.y, t.p.z * profile.archDepth);
  const d = pose.p.clone().sub(base);
  const e = new THREE.Euler().setFromQuaternion(t.q.clone().invert().multiply(pose.q), 'ZXY');
  const L = LIMITS, r = (v) => Math.round(v * 1000) / 1000;
  return {
    shift: { md: r(clamp(-d.dot(t.td), -L.shift, L.shift)), bl: r(clamp(d.dot(t.fac), -L.shift, L.shift)), v: r(clamp(d.dot(t.cor), -L.shift, L.shift)) },
    rotate: { tip: r(clamp(-t.sign * deg(e.z), -L.rotate, L.rotate)), torque: r(clamp(deg(e.x), -L.rotate, L.rotate)), spin: r(clamp(deg(e.y), -L.rotate, L.rotate)) },
    scale: { w: r(pose.w), h: r(pose.h) },
  };
}

// ---- a whole mouth ------------------------------------------------------
// poses: { fdi: pose } in the model's frame. missing: teeth the patient doesn't have.
export function toSnapshot(model, poses, missing = []) {
  // the arch's own width and depth first, so single teeth only carry what is special about them
  let xx = 0, xb = 0, zz = 0, zb = 0;
  for (const [f, s] of Object.entries(poses)) { const t = model[f]; xx += t.p.x ** 2; xb += t.p.x * s.p.x; zz += t.p.z ** 2; zb += t.p.z * s.p.z; }
  const ok = Object.keys(poses).length >= 6;
  const profile = { archWidth: ok ? clamp(xb / xx, 0.75, 1.3) : 1, archDepth: ok ? clamp(zb / zz, 0.75, 1.3) : 1 };
  const teeth = {}, warnings = [];
  for (const f of [...UPPER, ...LOWER]) {
    const t = model[f]; if (!t) continue;
    if (missing.includes(f)) { teeth[f] = { present: false }; continue; }
    let pose = poses[f];
    if (!pose) { // not measured: carried along by its measured neighbours
      const d = new THREE.Vector3(); let sum = 0, size = 0;
      for (const [g, s] of Object.entries(poses)) {
        const o = model[g]; if (o.arch !== t.arch) continue;
        const k = 1 / (1 + o.p.distanceTo(t.p)) ** 3; d.addScaledVector(s.p.clone().sub(o.p), k); size += s.w * k; sum += k;
      }
      if (!sum) { // nothing measured in this jaw: average teeth, also when an earlier fit had moved them
        teeth[f] = { shift: { md: 0, bl: 0, v: 0 }, rotate: { tip: 0, torque: 0, spin: 0 }, scale: { w: 1, h: 1 } }; continue;
      }
      pose = { p: t.p.clone().add(d.divideScalar(sum)), q: t.q.clone(), w: size / sum, h: size / sum };
    } else if (Math.abs(pose.w - 1) > 0.3 || Math.abs(pose.h - 1) > 0.35) warnings.push({ fdi: f, why: 'size' });
    teeth[f] = { ...(poses[f] ? { present: true } : {}), ...toPatch(t, pose, profile) };
  }
  for (const list of [UPPER, LOWER]) { // two teeth measured on nearly the same spot: a number was probably mixed up
    const l = list.filter((f) => poses[f]);
    for (let i = 1; i < l.length; i++) {
      const [a, b] = [l[i - 1], l[i]], step = poses[b].p.clone().sub(poses[a].p);
      if (step.length() < 2.2) warnings.push({ fdi: b, why: 'overlap' });
      else if (step.dot(model[b].p.clone().sub(model[a].p)) < 0) warnings.push({ fdi: a, why: 'order' }, { fdi: b, why: 'order' });
    }
    for (const f of l) if (Math.hypot(poses[f].p.x - model[f].p.x * profile.archWidth, poses[f].p.z - model[f].p.z * profile.archDepth) > 8) warnings.push({ fdi: f, why: 'far' });
  }
  return { snapshot: { profile, teeth }, warnings };
}

export const SWAPPED = 'Check the tooth numbers: left and right, or upper and lower, may be swapped.';
const KEYS = ['m', 'd', 'edge', 'apex'];
// Where the patient's own frame sits over the model's: { q, s, t }.
function pairs(model, marks) {
  const a = [], b = [];
  for (const [f, g] of Object.entries(marks)) {
    const t = model[f]; if (!t) continue;
    for (const k of KEYS) if (g[k]) { a.push(V(g[k])); b.push(V(t.pts[k]).applyQuaternion(t.q).add(t.p)); }
  }
  return [a, b];
}
export function placeMouth(model, marks) {
  const [a, b] = pairs(model, marks);
  if (a.length < 4) return null;
  return robustAlign(a, b);
}

// Upper and lower scans saved in the same bite share one place. Saved separately, each jaw gets its own and keeps an average bite.
export function placeJaws(model, marks) {
  const both = placeMouth(model, marks); if (!both) return { error: 'Mark at least four teeth.' };
  const part = (arch) => Object.fromEntries(Object.entries(marks).filter(([f]) => model[f]?.arch === arch));
  const own = { upper: placeMouth(model, part('upper')), lower: placeMouth(model, part('lower')) };
  const off = (T, arch) => { const l = Object.entries(part(arch)).flatMap(([f, g]) => KEYS.filter((k) => g[k]).map((k) => move(T, V(g[k])).distanceTo(V(model[f].pts[k]).applyQuaternion(model[f].q).add(model[f].p)))); return l.reduce((s, v) => s + v, 0) / (l.length || 1); };
  const apart = own.upper && own.lower && off(both, 'upper') + off(both, 'lower') > off(own.upper, 'upper') + off(own.lower, 'lower') + 3;
  const at = apart ? own : { upper: both, lower: both };
  const s = robustAlign(...pairs(model, apart ? part('upper') : marks), true).s;
  if (s < 0.6 || s > 1.6) return { error: 'The size does not match a jaw. Check that the scan is in millimetres, and the tooth numbers.' };
  if (['upper', 'lower'].some((a) => at[a] && off(at[a], a) > 7)) return { error: `The marks do not match a jaw. ${SWAPPED}` };
  return at;
}

// 3D points in mm (CBCT, or taps on an STL/PLY scan).
export function fitMarks(model, marks, missing = []) {
  const at = placeJaws(model, marks);
  if (at.error) return at;
  const poses = {}, lying = [];
  for (const [f, g] of Object.entries(marks)) {
    const T = model[f] && at[model[f].arch]; if (!T) continue;
    const got = {}; for (const k of KEYS) if (g[k]) got[k] = move(T, V(g[k]));
    const pose = toothPose(model[f], got); if (!pose) continue;
    poses[f] = pose;
    // lying down or upside down: rare in a mouth, common when the two ends were marked the wrong way round
    const up = new THREE.Vector3(0, 1, 0); if (up.clone().applyQuaternion(pose.q).angleTo(up.applyQuaternion(model[f].q)) > 0.9) lying.push({ fdi: +f, why: 'lying' });
  }
  const out = toSnapshot(model, poses, missing); out.warnings.push(...lying);
  return { ...out, poses, place: at };
}

// ---- photos -------------------------------------------------------------
// biteUpper / biteLower: photos of the biting side, { fdi: { m:[x,y], d:[x,y] } } in pixels.
// front: { fdi: { m, d } } along the biting edges of the front teeth.
// known: { fdi, mm } the real width of one tooth, if it was measured; else sizes are right only relative to each other.
export function fitPhotos(model, { biteUpper = {}, biteLower = {}, front = {}, known = null }, missing = []) {
  const flat = (t, k) => V(t.pts[k]).applyQuaternion(t.q).add(t.p);
  const poses = {}, bites = [];
  for (const marks of [biteUpper, biteLower]) {
    const list = Object.entries(marks).filter(([f, g]) => model[f] && g.m && g.d);
    if (list.length < 3) continue;
    let best = null;
    for (const flip of [1, -1]) { // mouth photos are often taken in a mirror
      const a = [], b = [];
      for (const [f, g] of list) for (const k of ['m', 'd']) { a.push(new THREE.Vector3(g[k][0] * flip, 0, g[k][1])); const v = flat(model[f], k); b.push(new THREE.Vector3(v.x, 0, v.z)); }
      const T = flatAlign(a, b); const err = a.reduce((s, p, i) => s + move(T, p).distanceTo(b[i]), 0) / a.length;
      if (!best || err < best.err) best = { T, err, flip };
    }
    bites.push({ marks, list, best });
  }
  // one measured tooth sets the size of both jaws
  const seen = known && bites.find((b) => b.marks[known.fdi]?.m), ref = seen?.marks[known.fdi];
  const k = ref ? known.mm / (Math.hypot(ref.m[0] - ref.d[0], ref.m[1] - ref.d[1]) * seen.best.T.s) : 1;
  for (const { list, best } of bites) {
    for (const [f, g] of list) {
      const t = model[f], got = {};
      for (const key of ['m', 'd']) { const v = move(best.T, new THREE.Vector3(g[key][0] * best.flip, 0, g[key][1])).multiplyScalar(k); v.y = flat(t, key).y; got[key] = v; }
      poses[f] = toothPose(t, got);
    }
  }
  const row = Object.entries(front).filter(([f, g]) => model[f] && g.m && g.d);
  for (const arch of ['upper', 'lower']) {
    const list = row.filter(([f]) => model[f].arch === arch); if (list.length < 3) continue;
    const at = (f, key) => { const t = model[f], s = poses[f] || { p: t.p, q: t.q, w: 1, h: 1 }; return V(t.pts[key]).multiply(new THREE.Vector3(s.w, s.h, s.w)).applyQuaternion(s.q).add(s.p); };
    const a = [], b = [];
    for (const [f, g] of list) for (const k of ['m', 'd']) { a.push(new THREE.Vector3(g[k][0], 0, g[k][1])); const v = at(f, k); b.push(new THREE.Vector3(v.x, 0, -v.y)); }
    const T = flatAlign(a, b);
    for (const [f, g] of list) {
      const t = model[f], s = poses[f] || { p: t.p.clone(), q: t.q.clone(), w: 1, h: 1 };
      const M = move(T, new THREE.Vector3(g.m[0], 0, g.m[1])), D = move(T, new THREE.Vector3(g.d[0], 0, g.d[1])), m0 = at(f, 'm'), d0 = at(f, 'd');
      const turn = Math.atan2(-(D.z - M.z), D.x - M.x) - Math.atan2(d0.y - m0.y, d0.x - m0.x);
      const wrap = Math.atan2(Math.sin(turn), Math.cos(turn)), c = m0.clone().add(d0).multiplyScalar(0.5);
      const q = new THREE.Quaternion().setFromAxisAngle(new THREE.Vector3(0, 0, 1), clamp(wrap, -0.6, 0.6));
      const p = s.p.clone().sub(c).applyQuaternion(q).add(c); p.y += clamp(-(M.z + D.z) / 2 - c.y, -5, 5);
      poses[f] = { ...s, p, q: q.multiply(s.q) };
    }
  }
  if (!Object.keys(poses).length) return { error: 'Mark both sides of at least three teeth in a photo.' };
  return { ...toSnapshot(model, poses, missing), poses };
}

// Similarity in the x-z plane (turn, size, move; no mirror).
function flatAlign(a, b) {
  let w = a.map(() => 1), T = null;
  for (let k = 0; k < 8; k++) {
    let s = 0, ax = 0, az = 0, bx = 0, bz = 0; w.forEach((v, i) => { s += v; ax += v * a[i].x; az += v * a[i].z; bx += v * b[i].x; bz += v * b[i].z; }); ax /= s; az /= s; bx /= s; bz /= s;
    let c = 0, n = 0, r = 0; w.forEach((v, i) => { const x = a[i].x - ax, z = a[i].z - az, X = b[i].x - bx, Z = b[i].z - bz; c += v * (x * X + z * Z); n += v * (x * Z - z * X); r += v * (x * x + z * z); });
    const th = Math.atan2(n, c), sc = Math.hypot(c, n) / (r || 1), q = new THREE.Quaternion().setFromAxisAngle(new THREE.Vector3(0, 1, 0), -th);
    T = { q, s: sc, t: new THREE.Vector3(bx, 0, bz).sub(new THREE.Vector3(ax, 0, az).applyQuaternion(q).multiplyScalar(sc)) };
    w = a.map((p, i) => 1 / (0.8 + move(T, p).distanceTo(b[i])));
  }
  return T;
}
