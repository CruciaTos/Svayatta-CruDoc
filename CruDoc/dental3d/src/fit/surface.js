// Settles each tooth onto the patient's real surface: an STL/PLY scan, or the enamel surface of a CBCT.
// Starts from the marked points (solve.js), then slides, turns and resizes every crown until it lies on the scan.
import * as THREE from 'three';
import { MeshBVH } from 'three-mesh-bvh';
import { align, move, fitMarks, toSnapshot, LIMITS, SWAPPED } from './solve.js';

// positions: xyz triples in mm, three corners per triangle, or with an index.
export function readScan(positions, index = null) {
  if (positions?.isBufferGeometry || positions?.geometry) return positions; // already read
  const g = new THREE.BufferGeometry();
  g.setAttribute('position', new THREE.BufferAttribute(positions instanceof Float32Array ? positions : new Float32Array(positions), 3));
  if (index) g.setIndex(new THREE.BufferAttribute(index instanceof Uint32Array ? index : new Uint32Array(index), 1));
  return new MeshBVH(g);
}

// Even spread of points over the crown, above where the gum usually covers it.
function crownPoints(meshes, count = 260) {
  const all = [];
  for (const m of meshes) {
    const p = m.geometry.attributes.position, n = m.geometry.attributes.normal;
    for (let i = 0; i < p.count; i++) if (p.getY(i) > 2.4) all.push({ p: new THREE.Vector3().fromBufferAttribute(p, i), n: new THREE.Vector3().fromBufferAttribute(n, i) });
  }
  const step = Math.max(1, all.length / count), out = [];
  for (let i = 0; i < all.length; i += step) out.push(all[Math.floor(i)]);
  return out;
}

const _hit = {}, _n = new THREE.Vector3(), _a = new THREE.Vector3(), _b = new THREE.Vector3(), _c = new THREE.Vector3();
function normalAt(bvh, face) {
  const g = bvh.geometry, ix = g.index, p = g.attributes.position, id = (k) => (ix ? ix.getX(face * 3 + k) : face * 3 + k);
  _a.fromBufferAttribute(p, id(0)); _b.fromBufferAttribute(p, id(1)); _c.fromBufferAttribute(p, id(2));
  return _n.subVectors(_b, _a).cross(_c.sub(_a)).normalize();
}

// pose: from solve.js, in the model's frame. place: patient frame -> model frame.
function settle(tooth, points, pose, bvh, place) {
  const inv = { q: place.q.clone().invert(), t: place.t };
  const back = (v) => v.clone().sub(inv.t).divideScalar(place.s).applyQuaternion(inv.q);
  let { p, q, w } = pose; const tall = pose.h / pose.w; let left = Infinity, share = 0;
  p = p.clone(); q = q.clone();
  for (let k = 0; k < 30; k++) {
    const reach = Math.max(0.6, 2.4 - k * 0.12), pairs = [];
    for (const c of points) {
      const at = c.p.clone().multiplyScalar(w).applyQuaternion(q).add(p);
      const hit = bvh.closestPointToPoint(back(at), _hit, 0, reach / place.s);
      if (!hit) continue;
      const facing = normalAt(bvh, hit.faceIndex).applyQuaternion(place.q).dot(c.n.clone().applyQuaternion(q));
      if (facing < 0.55) continue; // the neighbour's side or the gum, not this tooth
      pairs.push({ from: c.p, to: move(place, hit.point), d: hit.distance * place.s });
    }
    if (pairs.length < points.length * 0.3) return null;
    share = pairs.length / points.length;
    pairs.sort((x, y) => x.d - y.d); pairs.length = Math.ceil(pairs.length * 0.85);
    left = pairs.reduce((s, x) => s + x.d, 0) / pairs.length;
    const T = align(pairs.map((x) => x.from), pairs.map((x) => x.to), pairs.map((x) => 1 / (0.15 + x.d)), true);
    const s = Math.min(LIMITS.max, Math.max(LIMITS.min, T.s));
    const still = T.t.distanceTo(p) < 0.002 && Math.abs(s - w) < 1e-4;
    p = T.t; q = T.q; w = s;
    if (still) break;
  }
  // a tooth that ran far from its marks fitted something else
  const mid = new THREE.Vector3(0, tooth.pts.top * 0.7, 0), was = mid.clone().multiplyScalar(pose.w).applyQuaternion(pose.q).add(pose.p), now = mid.clone().multiplyScalar(w).applyQuaternion(q).add(p);
  if (was.distanceTo(now) > 3.5 || left > 0.6) return null;
  return { p, q, w, h: Math.min(LIMITS.max, Math.max(LIMITS.min, w * (Number.isFinite(tall) ? tall : 1))), left, score: left + (1 - share) * 0.8 };
}

// A single tap on a tooth doesn't say which way it is turned: try several turns about the marked point, keep the best match.
function settleAnyTurn(tooth, points, pose, bvh, place) {
  const top = new THREE.Vector3(...tooth.pts.edge), up = new THREE.Vector3(0, 1, 0); let best = null;
  const at = top.clone().multiplyScalar(pose.w).applyQuaternion(pose.q).add(pose.p);
  const few = points.filter((_, i) => i % 4 === 0); // a rough look is enough to choose the turn
  for (const turn of [0, -14, 14, -28, 28]) {
    const q = pose.q.clone().multiply(new THREE.Quaternion().setFromAxisAngle(up, THREE.MathUtils.degToRad(turn)));
    const got = settle(tooth, few, { ...pose, q, p: at.clone().sub(top.clone().multiplyScalar(pose.w).applyQuaternion(q)) }, bvh, place);
    if (got && (!best || got.score < best.score)) best = got;
  }
  return best && settle(tooth, points, best, bvh, place);
}

// scan: { upper, lower } or { both }, each from readScan. rootsKnown: marks carry real root ends (CBCT).
export async function fitSurface(registry, model, marks, scan, missing = [], { rootsKnown = false, onStep = null } = {}) {
  const start = fitMarks(model, marks, missing);
  if (start.error) return start;
  const poses = {}, quality = {}, all = Object.entries(start.poses); let done = 0;
  for (const [f, pose] of all) {
    if (onStep) { onStep(++done, all.length); await new Promise((r) => setTimeout(r)); } // lets the screen show progress
    const t = model[f], bvh = scan.both || scan[t.arch];
    const find = marks[f].m && marks[f].d ? settle : settleAnyTurn;
    const got = bvh && find(t, crownPoints(registry.teeth.get(+f).userData.meshes), pose, bvh, start.place[t.arch]);
    if (!got) { poses[f] = pose; quality[f] = null; continue; }
    poses[f] = { p: got.p, q: got.q, w: got.w, h: rootsKnown && marks[f].apex ? got.w * (pose.h / pose.w) : got.w };
    quality[f] = Math.round(got.left * 100) / 100;
  }
  const lost = Object.values(quality).filter((v) => v === null).length;
  if (lost > all.length / 2) return { error: `The teeth do not settle on this scan. ${SWAPPED}` };
  const out = toSnapshot(model, poses, missing);
  for (const [f, v] of Object.entries(quality)) if (v === null) out.warnings.push({ fdi: +f, why: 'loose' });
  return { ...out, poses, place: start.place, quality };
}
