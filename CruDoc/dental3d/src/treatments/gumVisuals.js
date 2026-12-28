import * as THREE from 'three';
import { cropGeometry } from '../engine/crop.js';
import { effectiveTooth, archOfFdi, ARCH_ORDER } from './effective.js';
import { careTeeth, focusTooth, isGumCare, inTurn } from './gumCare.js';

const grey = new THREE.MeshStandardMaterial({ color: '#5B6470', metalness: 0.2, roughness: 0.55 });
const steel = new THREE.MeshStandardMaterial({ color: '#C3C8CE', metalness: 0.9, roughness: 0.25 });
const dark = new THREE.MeshStandardMaterial({ color: '#15181C', metalness: 0.3, roughness: 0.5 });
const blood = new THREE.MeshPhysicalMaterial({ color: '#A30E1A', roughness: 0.12, clearcoat: 1, clearcoatRoughness: 0.05 });
const thread = new THREE.MeshStandardMaterial({ color: '#33489A', roughness: 0.5 });
// paler than the gum around it, as a layer from the palate is
const pink = () => new THREE.MeshPhysicalMaterial({ color: '#F3CFC2', roughness: 0.42, clearcoat: 0.4, clearcoatRoughness: 0.3, transparent: true });
// The graft ends in a curve round the neck of the tooth, as the healed gum does.
const curved = (geo, half) => {
  const p = geo.attributes.position;
  for (let i = 0; i < p.count; i++) p.setY(i, Math.min(p.getY(i), 1.1 + 2.2 * Math.min(1, Math.abs(p.getX(i)) / half) ** 2.5));
  return geo;
};
const V = (x = 0, y = 0, z = 0) => new THREE.Vector3(x, y, z);
const tag = (o, role) => { o.userData.isTreatmentVisual = true; o.userData.role = role; o.userData.sharedMat = true; return o; };

// Blood points, the pocket probe, the cleaning tip, the graft and the stitches. `follow()` puts
// each where the state says; the charted bleeding points also show outside the explainer.
export function createGumVisuals(registry, store, gums) {
  const ray = new THREE.Raycaster(); ray.firstHitOnly = true;
  const probeMesh = new THREE.Mesh();
  // the cheek side of the bare tooth at (x, y), in the tooth's own space
  const surfaces = new Map();
  function surface(fdi, x, y) {
    const key = `${fdi}:${x.toFixed(1)}:${y.toFixed(1)}`;
    if (!surfaces.has(key)) {
      const obj = registry.teeth.get(fdi);
      probeMesh.geometry = obj.userData.meshes[0].geometry;
      ray.set(V(x, y, 30), V(0, 0, -1)); ray.far = Infinity;
      const hit = ray.intersectObject(probeMesh, false)[0];
      surfaces.set(key, hit ? { p: hit.point.clone(), n: hit.face.normal.clone() } : { p: V(x, y, 0.4 * obj.userData.part.dims.cervBl), n: V(0, 0, 1) });
    }
    return surfaces.get(key);
  }

  // ---- bleeding points along the gum edge
  const drop = new THREE.SphereGeometry(1, 14, 10);
  function bleed(obj, fdi, t) {
    let list = obj.children.filter((c) => c.userData.role === 'blood');
    const amount = t.present === false || t.implant ? 0 : (t.bleeding || 0) * Math.max(0, 1 - (t.flap || 0) / 2);
    if (!list.length && amount > 0.02) {
      list = [0, 1, 2].map((i) => {
        const m = tag(new THREE.Mesh(drop, blood), 'blood'); m.userData.sharedGeom = true; m.userData.n = i; obj.add(m); return m;
      });
    }
    const { md, rootLength } = obj.userData.part.dims;
    for (const m of list) {
      const i = m.userData.n, grow = Math.min(1, Math.max(0, amount * 3 - i * 0.7));
      m.visible = grow > 0.03;
      if (!m.visible) continue;
      const x = [0.18, -0.3, 0.02][i] * md, y = Math.max(-0.4 * rootLength, [1.9, 2.7, 1.6][i] - (t.recession || 0));
      const s = surface(fdi, x, y);
      m.position.copy(s.p).addScaledVector(s.n, 0.1);
      m.quaternion.setFromUnitVectors(V(0, 0, 1), s.n);
      m.scale.set(0.34 * grow, (0.55 + 0.25 * (i % 2)) * grow, 0.2 * grow);
    }
  }

  // ---- instruments
  const probe = tag(new THREE.Group(), 'probe');
  {
    const rod = (r, from, to, mat) => { const m = new THREE.Mesh(new THREE.CylinderGeometry(r, r, to - from, 14), mat); m.position.y = (from + to) / 2; probe.add(m); };
    rod(0.24, 0, 3, steel); rod(0.25, 3, 5, dark); rod(0.24, 5, 8, steel); rod(0.25, 8, 10, dark); rod(0.27, 10, 16, steel); rod(0.55, 16, 34, steel);
    probe.add(new THREE.Mesh(new THREE.SphereGeometry(0.3, 14, 10), steel));
  }
  const tips = Object.fromEntries(['upper', 'lower'].map((arch) => {
    const g = tag(new THREE.Group(), 'tip');
    // in the tooth's frame: y towards the bite, z towards the cheek; the working end is at the origin
    const curve = new THREE.CatmullRomCurve3([V(0, 0, 0), V(0, 1.6, 0.9), V(0, 3.4, 3.2), V(0, 5, 7.5)]);
    g.add(new THREE.Mesh(new THREE.TubeGeometry(curve, 24, 0.33, 10), steel), new THREE.Mesh(new THREE.SphereGeometry(0.33, 12, 8), steel));
    // a slim handle with a soft ribbed grip, leaning to one side so its length shows; the two jaws lean apart
    const hand = new THREE.Group(), side = arch === 'upper' ? 1 : -1;
    const turned = (pts, mat) => hand.add(new THREE.Mesh(new THREE.LatheGeometry(pts.map(([r, y]) => new THREE.Vector2(r, y)), 28), mat));
    turned([[0.33, -0.4], [0.75, 3], [1.35, 6], [1.45, 9]], steel);
    turned([[1.45, 9], ...Array.from({ length: 29 }, (_, i) => [1.7 + 0.13 * Math.cos(i * Math.PI / 2), 9.4 + i * 0.5]), [1.45, 23.8]], grey);
    turned([[1.45, 23.8], [1.45, 33], [1.1, 34.4], [0.5, 35], [0, 35]], steel);
    hand.position.set(0, 5, 7.5); hand.quaternion.setFromUnitVectors(V(0, 1, 0), V(0.75 * side, 0.55, 0.6).normalize()); g.add(hand);
    registry.nodes['arch_' + arch].add(g); g.visible = false;
    return [arch, g];
  }));
  probe.visible = false; registry.nodes.arch_upper.add(probe);

  const _inv = new THREE.Matrix4();
  function placeProbe(state, tr, pv) {
    probe.visible = pv?.probe != null && pv.probe >= 0;
    if (!probe.visible) return;
    const f = focusTooth(state, tr), obj = registry.teeth.get(f), t = effectiveTooth(state, f), { md, bl, crownHeight: H } = obj.userData.part.dims;
    const node = registry.nodes['arch_' + archOfFdi(f)];
    if (probe.parent !== node) node.add(probe);
    const x = -0.26 * md * obj.userData.part.mesialSign, edge = 1.6 - (t.recession || 0), depth = Math.max(2, t.pocket || 2);
    const tip = surface(f, x, edge - depth).p.clone(); tip.z += 0.35;
    // lean out just enough to clear the crown
    let slope = 0;
    for (let y = edge; y < H; y += 0.8) slope = Math.max(slope, (surface(f, x, y).p.z + 0.35 - tip.z) / (y - tip.y));
    const dir = V(0, 1, slope).normalize();
    probe.position.copy(tip).addScaledVector(dir, (1 - pv.probe) * (depth + 5)).applyMatrix4(obj.matrix);
    probe.quaternion.setFromUnitVectors(V(0, 1, 0), dir.transformDirection(obj.matrix));
  }

  // One tip goes along the upper jaw, then the lower, a little up and down on every tooth.
  const at = (f, y) => { const s = surface(f, 0, y), o = registry.teeth.get(f); return { p: s.p.clone().addScaledVector(s.n, 0.35).applyMatrix4(o.matrix), q: o.quaternion }; };
  function placeTips(state, tr, pv) {
    const k = pv?.tool, list = tr && k > 0 && k < 1 ? careTeeth(state, tr) : [];
    const now = list.length ? archOfFdi(list[Math.floor(Math.min(list.length - 1e-4, k * list.length))]) : null;
    for (const arch of ['upper', 'lower']) {
      const g = tips[arch];
      g.visible = arch === now;
      if (!g.visible) continue;
      const pos = Math.min(list.length - 1e-4, k * list.length), i = Math.floor(pos), part = pos - i;
      const deep = tr.type === 'scaling' ? 0.4 : Math.max(1, (effectiveTooth(state, list[i]).pocket || 3) - 2);
      const y = 1.4 - (0.5 - 0.5 * Math.cos(part * Math.PI * 4)) * (1 + deep);
      const a = at(list[i], y), slide = Math.max(0, (part - 0.8) / 0.2), next = list[i + 1];
      g.position.copy(a.p); g.quaternion.copy(a.q);
      if (next && slide > 0 && archOfFdi(next) === arch) { const b = at(next, y); g.position.lerp(b.p, slide); g.quaternion.slerp(b.q, slide); }
    }
  }

  // ---- graft: a thin layer shaped to the bare root
  const extra = []; // made for one explainer, removed by clear()
  let graft = null, donor = null;
  const hideGraft = () => graft?.forEach((m) => { m.visible = false; });
  function placeGraft(state, tr, pv) {
    const on = pv?.graft != null || pv?.take != null;
    if (!on) { hideGraft(); if (donor) donor.visible = false; return; }
    if (pv.graft != null) {
      if (!graft) {
        graft = []; // each piece on its own jaw, so it opens and closes with it
        for (const f of careTeeth(state, tr)) {
          const base = effectiveTooth({ ...state, preview: { ...pv, heal: 0 } }, f), rec = Math.max(1, base.recession), obj = registry.teeth.get(f);
          const m = new THREE.Mesh(curved(cropGeometry(obj.userData.meshes[0].geometry, [[0, 1, 0, rec + 1.4], [0, -1, 0, 3.4], [0, 0, 1, 0]], { grow: 0.55 }), obj.userData.part.dims.md / 2), pink());
          m.userData.fdi = f; tag(m, 'graft'); extra.push(m); obj.parent.add(m); graft.push(m);
        }
      }
      for (const m of graft) {
        const obj = registry.teeth.get(m.userData.fdi);
        m.position.copy(obj.position); m.quaternion.copy(obj.quaternion); m.scale.copy(obj.scale);
        m.position.add(V(0, 0, (1 - pv.graft) * 11).applyQuaternion(m.quaternion));
        m.material.opacity = 1 - Math.max(0, ((pv.heal || 0) - 0.45) / 0.55);
        m.visible = m.material.opacity > 0.01;
      }
    } else hideGraft();
    if (pv.take != null) {
      if (!donor) {
        // on the roof of the mouth beside the back teeth, seen from below
        const node = registry.nodes.arch_upper, gum = gums.meshes.gum_upper; node.updateWorldMatrix(true, true);
        const a = registry.teeth.get(24).position, from = V(a.x * 0.62, -20, a.z - 3);
        ray.set(from.clone().applyMatrix4(node.matrixWorld), V(0, 1, 0).transformDirection(node.matrixWorld)); ray.far = Infinity;
        const hit = ray.intersectObject(gum, false)[0];
        donor = tag(new THREE.Group(), 'donor'); extra.push(donor); node.add(donor);
        const shape = new THREE.SphereGeometry(1, 28, 16);
        const bed = new THREE.Mesh(shape, new THREE.MeshPhysicalMaterial({ color: '#B4343A', roughness: 0.3, clearcoat: 0.6 })); bed.scale.set(3.1, 4.6, 1.1);
        const piece = new THREE.Mesh(shape, pink()); piece.scale.set(3, 4.5, 0.55); piece.name = 'piece';
        donor.add(bed, piece);
        donor.position.copy(hit ? node.worldToLocal(hit.point.clone()) : from.setY(3));
        const n = hit ? hit.face.normal.clone() : V(0, -1, 0); if (n.y > 0) n.negate();
        donor.quaternion.setFromUnitVectors(V(0, 0, 1), n);
      }
      donor.visible = true;
      const piece = donor.getObjectByName('piece');
      piece.position.set(0, 0, 0.6 + pv.take * 9);
      // turns flat towards the viewer as it lifts off
      piece.quaternion.identity().slerp(donor.quaternion.clone().invert().multiply(new THREE.Quaternion().setFromUnitVectors(V(0, 0, 1), V(0, -1, 0))), pv.take);
    } else if (donor) donor.visible = false;
  }

  // ---- stitches between the teeth (or beside the graft)
  let stitches = null;
  function placeStitches(state, tr, pv) {
    const on = pv?.stitch > 0;
    if (!on) { stitches?.forEach((g) => { g.visible = false; }); return; }
    if (!stitches) {
      stitches = [];
      registry.root.updateMatrixWorld(true);
      // a short thread over the edge, in and out of the gum, tied in the middle
      const line = (r, ...p) => new THREE.TubeGeometry(new THREE.CatmullRomCurve3(p.map((x) => V(...x))), 16, r, 8);
      const shapes = [line(0.15, [0, -1.7, -0.35], [0, -1.1, 0.14], [0, 1.1, 0.14], [0, 1.7, -0.35]), new THREE.SphereGeometry(0.3, 12, 8).translate(0, 0, 0.3),
        line(0.1, [0, 0, 0.35], [0.5, 0.25, 0.4], [0.85, 0.75, 0.25]), line(0.1, [0, 0, 0.35], [-0.45, 0.35, 0.4], [-0.6, 0.9, 0.25])];
      const list = careTeeth(state, tr), single = tr.type === 'gumGraft';
      for (const f of list) {
        const obj = registry.teeth.get(f), part = obj.userData.part, order = ARCH_ORDER[part.arch], near = order[order.indexOf(f) + 1];
        const spots = single ? [[-0.42, 0.5], [0.42, 0.5], [-0.38, -1.6], [0.38, -1.6]] : list.includes(near) ? [[0.52, 1.6]] : [];
        for (const [sx, y] of spots) {
          const side = single ? sx : sx * (near > f === (part.arch === 'upper') ? 1 : 1) * Math.sign(obj.worldToLocal(registry.teeth.get(near).getWorldPosition(V())).x || 1);
          const o = V(side * part.dims.md, y, 25).applyMatrix4(obj.matrixWorld), d = V(0, 0, -1).transformDirection(obj.matrixWorld);
          ray.set(o, d); ray.far = 60;
          const targets = [gums.meshes['gum_' + part.arch], ...(single && graft ? graft : [])];
          const hit = ray.intersectObjects(targets, false)[0];
          if (!hit) continue;
          const g = tag(new THREE.Group(), 'stitch');
          g.add(...shapes.map((s) => new THREE.Mesh(s, thread)));
          const n = hit.face.normal.clone().transformDirection(hit.object.matrixWorld); if (n.dot(d) > 0) n.negate();
          const jaw = obj.parent;
          n.transformDirection(_inv.copy(jaw.matrixWorld).invert());
          // across the edge: along the tooth between two teeth, sideways beside a graft
          const run = V(single ? 1 : 0, single ? 0 : 1, 0).applyQuaternion(obj.quaternion); run.addScaledVector(n, -run.dot(n)).normalize();
          g.quaternion.setFromRotationMatrix(new THREE.Matrix4().makeBasis(V().crossVectors(run, n), run, n));
          g.position.copy(jaw.worldToLocal(hit.point.clone()));
          jaw.add(g); extra.push(g); stitches.push(g);
        }
      }
    }
    stitches.forEach((g, i, a) => { const k = inTurn(pv.stitch, i, a.length); g.visible = k > 0; g.scale.setScalar(Math.max(0.01, k)); });
  }

  function clear() {
    for (const o of extra.splice(0)) { o.removeFromParent(); o.traverse((m) => { if (m.isMesh && ![thread, steel].includes(m.material)) m.material.dispose(); if (m.isMesh) m.geometry.dispose(); }); }
    graft = donor = stitches = null;
  }

  return {
    clear,
    follow() {
      const state = store.get(), pv = state.preview;
      for (const [fdi, obj] of registry.teeth) bleed(obj, fdi, effectiveTooth(state, fdi));
      const tr = pv && (state.treatments || []).find((t) => t.id === pv.id && isGumCare(t));
      const running = tr ? pv : null;
      placeProbe(state, tr, running); placeTips(state, tr, running); placeGraft(state, tr, running); placeStitches(state, tr, running);
    },
  };
}
