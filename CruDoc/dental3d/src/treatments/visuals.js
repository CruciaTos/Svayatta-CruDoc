import * as THREE from 'three';
import { MATERIALS, SHADES, TIES } from '../data/treatments.js';
import { effectiveTooth, trayOf, inAppliance, ARCH_ORDER } from './effective.js';
import { cropGeometry } from '../engine/crop.js';
import { poseOf } from '../engine/shape.js';
import { createGumVisuals } from './gumVisuals.js';

const steelMat = new THREE.MeshStandardMaterial({
  color: '#B0B4BA',
  metalness: 0.92,
  roughness: 0.22,
});

const titaniumMat = new THREE.MeshPhysicalMaterial({
  color: new THREE.Color(MATERIALS.titanium?.color || '#9EA3A8'),
  roughness: 0.35,
  metalness: 0.9,
});

const _matCache = new Map();
// Ceramic is shown in the same light tone as the natural enamel around it (see studioShade in toothMaterial.js).
const _c = new THREE.Color();
function besideEnamel(hex) {
  _c.set(hex);
  const lum = _c.r * 0.2126 + _c.g * 0.7152 + _c.b * 0.0722;
  const t = Math.min(1, Math.max(0, (lum - 0.55) / 0.17)), k = t * t * (3 - 2 * t);
  const f = (v) => v + (Math.min((lum + (v - lum) * 0.4) * 0.98, 0.82) - v) * k;
  return new THREE.Color(f(_c.r), f(_c.g) * 0.985, f(_c.b) * 0.945);
}

function getMaterial(matKey, fallbackColor = '#EFE8D6') {
  const cacheKey = `${matKey}_${fallbackColor}`;
  if (_matCache.has(cacheKey)) return _matCache.get(cacheKey);

  const info = MATERIALS[matKey] || MATERIALS.emax;
  const col = info.color || fallbackColor;
  const mat = new THREE.MeshPhysicalMaterial({
    color: info.metalness ? new THREE.Color(col) : besideEnamel(col),
    roughness: Math.max(0.22, info.roughness ?? 0.18),
    metalness: info.metalness ?? 0,
    transmission: info.transmission ?? 0,
    clearcoat: info.metalness ? 0 : 0.6,
    clearcoatRoughness: 0.18,
  });
  _matCache.set(cacheKey, mat);
  return mat;
}

// Clear aligner: almost invisible face-on, bright where the plastic turns away from the eye.
const trayMat = new THREE.MeshPhysicalMaterial({
  color: '#DCEBF7', roughness: 0.1, metalness: 0, clearcoat: 1, clearcoatRoughness: 0.06,
  transparent: true, opacity: 1, depthWrite: false,
});
trayMat.onBeforeCompile = (shader) => {
  shader.fragmentShader = shader.fragmentShader.replace('#include <opaque_fragment>', `
    float edge = 1.0 - clamp(abs(dot(normal, normalize(vViewPosition))), 0.0, 1.0);
    float shine = max(max(outgoingLight.r, outgoingLight.g), outgoingLight.b);
    diffuseColor.a = opacity * clamp(0.15 + 0.62 * edge * edge + 0.3 * smoothstep(0.9, 1.6, shine), 0.0, 0.85);
    #include <opaque_fragment>`);
};
// Drawn first, depth only: the shells of neighbouring teeth then read as one continuous tray.
const trayDepth = new THREE.MeshBasicMaterial({ colorWrite: false });

// The wire bends straight from slot to slot, so between two crooked teeth it can pass just inside a
// corner. Its depth is read 1.6 mm nearer the eye, which keeps it on top of the tooth it touches.
const nearerWire = (shader) => {
  shader.vertexShader = shader.vertexShader.replace('#include <project_vertex>', `#include <project_vertex>
    vec4 nearer = projectionMatrix * vec4(mvPosition.xyz * (1.0 - 1.6 / length(mvPosition.xyz)), 1.0);
    gl_Position.z = nearer.z / nearer.w * gl_Position.w;`);
};
// Metal or tooth-coloured ceramic brackets, each with its own wire and plain ties.
const ceramic = new THREE.MeshPhysicalMaterial({ color: '#F3EDE0', roughness: 0.28, clearcoat: 0.8, clearcoatRoughness: 0.15 });
const paleWire = new THREE.MeshStandardMaterial({ color: '#D8D6CE', metalness: 0.55, roughness: 0.35 });
const wireOf = { metal: steelMat.clone(), pale: paleWire };
for (const m of Object.values(wireOf)) m.onBeforeCompile = nearerWire;
const rubber = new Map();
function tieMat(hex) {
  if (!rubber.has(hex)) rubber.set(hex, new THREE.MeshPhysicalMaterial({ color: hex, roughness: 0.38, clearcoat: 0.5, clearcoatRoughness: 0.3 }));
  return rubber.get(hex);
}
const MIX = Object.values(TIES).map((t) => t.color).filter(Boolean);
const tieHex = (b, i) => (b.kind === 'bracesCeramic' ? '#ECEFF0' : b.kind === 'bracesMetal' ? '#7B828B' : TIES[b.ties]?.color || MIX[i % MIX.length]);
// The ring sits round the four wings of the bracket.
const tieGeo = (() => {
  const pts = [];
  for (let i = 0; i < 40; i++) {
    const a = (i / 40) * Math.PI * 2, c = Math.cos(a), s = Math.sin(a), p = 0.55;
    pts.push(new THREE.Vector3(Math.sign(c) * Math.abs(c) ** p * 1.68, Math.sign(s) * Math.abs(s) ** p * 1.58, 1.3));
  }
  return new THREE.TubeGeometry(new THREE.CatmullRomCurve3(pts, true), 72, 0.33, 9, true);
})();
// The blue gel that prepares the enamel for the glue.
const gelMat = new THREE.MeshPhysicalMaterial({ color: '#1D6FE0', roughness: 0.15, clearcoat: 1, transparent: true, opacity: 0.9 });
const gelGeo = new THREE.SphereGeometry(1, 20, 12).scale(1.7, 1.55, 0.34);
// 0..1 for each tooth while `k` runs 0..1, from the front teeth back, one after the other.
export const frontToBack = (k, fdi) => { const t = THREE.MathUtils.clamp(k * 9 - (fdi % 10), 0, 1); return t * t * (3 - 2 * t); };

const WIRE_R = 0.24;
const CROWN_FROM = 0.6; // mm below the neck where a cap starts (just under the gum)
const UP = new THREE.Vector3(0, 1, 0);

export function createVisuals(registry, store, stage, gums) {
  const gumVisuals = createGumVisuals(registry, store, gums);
  if (registry.nodes.templates) {
    registry.nodes.templates.visible = false;
  }

  const tplFixture = registry.get('tpl_implant_fixture') || registry.nodes.templates?.getObjectByName('tpl_implant_fixture');
  const tplAbutment = registry.get('tpl_implant_abutment') || registry.nodes.templates?.getObjectByName('tpl_implant_abutment');
  const tplBracket = registry.get('tpl_bracket') || registry.nodes.templates?.getObjectByName('tpl_bracket');

  // A template part in titanium, named so the explainer can find it.
  function addPart(toothObj, tpl, role, y) {
    if (!tpl) return;
    const o = tpl.clone();
    o.userData.isTreatmentVisual = true;
    o.userData.role = role;
    o.position.set(0, y, 0);
    o.traverse((m) => {
      if (m.isMesh) { m.material = titaniumMat; m.userData.sharedGeom = true; m.userData.sharedMat = true; }
    });
    toothObj.add(o);
  }

  // Crown, veneer and tray shapes cut from each tooth once, in the tooth's own space.
  const cuts = new Map();
  function cut(fdi, kind) {
    const key = `${kind}_${fdi}`;
    if (!cuts.has(key)) {
      const obj = registry.teeth.get(fdi), geo = obj.userData.meshes[0].geometry, bl = obj.userData.part.dims.bl;
      cuts.set(key, kind === 'veneer' ? cropGeometry(geo, [[0, 0, 1, 0.15 * bl], [0, 1, 0, 0.8]])
        : kind === 'tray' ? cropGeometry(geo, [[0, 1, 0, -1.1]], { grow: 0.35 })
          : cropGeometry(geo, [[0, 1, 0, CROWN_FROM]], { close: true }));
    }
    return cuts.get(key);
  }

  function addCap(toothObj, fdi, kind, mat, scale, y = 0) {
    const cap = new THREE.Mesh(cut(fdi, kind), mat.clone());
    cap.scale.setScalar(scale);
    cap.position.y = y;
    cap.userData.isTreatmentVisual = true;
    cap.userData.role = 'cap';
    cap.userData.sharedGeom = true;
    toothObj.add(cap);
  }

  // ---- braces: where each bracket sits. All slots of a jaw share one height once the teeth are in
  // line, as a dentist places them, so the wire ends up straight.
  const seats = new Map();
  function seatOf(fdi) {
    if (seats.size) return seats.get(fdi);
    const ray = new THREE.Raycaster(), M = new THREE.Matrix4(), v = new THREE.Vector3();
    ray.firstHitOnly = true;
    const probe = new THREE.Mesh();
    for (const arch of ['upper', 'lower']) {
      const list = ARCH_ORDER[arch].filter(inAppliance).map((f) => {
        const part = registry.teeth.get(f).userData.part;
        M.compose(v.fromArray(part.position).clone(), new THREE.Quaternion(...part.quaternion), new THREE.Vector3(1, 1, 1));
        return { f, part, M: M.clone(), h: 0.47 * part.dims.crownHeight };
      });
      const seat = (o) => {
        const g = registry.teeth.get(o.f).userData.meshes[0].geometry;
        probe.geometry = g;
        ray.set(new THREE.Vector3(0, o.h, 30), new THREE.Vector3(0, 0, -1));
        const hit = ray.intersectObject(probe, false)[0];
        const p = hit ? hit.point.clone() : new THREE.Vector3(0, o.h, 0.475 * o.part.dims.bl);
        const n = hit ? hit.face.normal.clone() : new THREE.Vector3(0, 0, 1);
        n.x *= 0.5; n.z = Math.max(n.z, 0.4); n.normalize();
        // the pad's glue fills the last fraction of a millimetre on a curved tooth
        o.p = p.addScaledVector(n, 0.12); o.n = n;
        o.slot = p.clone().addScaledVector(n, 1.2);
        return v.copy(o.slot).applyMatrix4(o.M).y;
      };
      const level = list.reduce((sum, o) => sum + seat(o), 0) / list.length;
      for (const o of list) {
        const H = o.part.dims.crownHeight, dir = o.part.frame.longAxis[1];
        for (let i = 0; i < 5; i++) o.h = THREE.MathUtils.clamp(o.h + (level - seat(o)) / dir, 0.3 * H, 0.66 * H);
        seat(o);
        const y = UP.clone().addScaledVector(o.n, -UP.dot(o.n)).normalize();
        o.q = new THREE.Quaternion().setFromRotationMatrix(new THREE.Matrix4().makeBasis(new THREE.Vector3().crossVectors(y, o.n), y, o.n));
        seats.set(o.f, o);
      }
    }
    return seats.get(fdi);
  }

  // A small bump glued to the tooth, and the bulge it makes in the tray.
  function button(fdi, grow) {
    const key = `button${grow}_${fdi}`;
    if (!cuts.has(key)) {
      const s = seatOf(fdi);
      cuts.set(key, new THREE.CapsuleGeometry(0.75 + grow, 1.5, 8, 16).scale(1, 1, 0.75)
        .applyMatrix4(new THREE.Matrix4().compose(s.p, s.q, new THREE.Vector3(1, 1, 1))));
    }
    return cuts.get(key);
  }

  const wires = { upper: null, lower: null };
  const trays = { upper: null, lower: null };

  function dropAppliances() {
    for (const arch of ['upper', 'lower']) {
      if (wires[arch]) { wires[arch].removeFromParent(); wires[arch].geometry.dispose(); wires[arch] = null; }
      if (trays[arch]) { trays[arch].removeFromParent(); trays[arch] = null; }
    }
  }

  const _slot = new THREE.Vector3(), _dir = new THREE.Vector3();
  const _p = { p: new THREE.Vector3(), q: new THREE.Quaternion(), s: new THREE.Vector3() };

  // Brackets, wire and trays go where the teeth are now. Cheap: runs on every frame of a movement.
  function follow() {
    const state = store.get();
    // explainer, 0..1 each: brackets glued on, wire in, ties on, gel put on (and washed off), buttons
    const { put = 1, wire: wired = 1, tie = 1, gel = 0, rinse = 0, buttons = 1 } = state.preview || {};
    gelMat.opacity = 0.9 * (1 - rinse);
    for (const obj of registry.teeth.values()) {
      for (const c of obj.children) if (c.userData.role === 'button') { const k = frontToBack(buttons, obj.userData.part.fdi); c.visible = k > 0.02; c.material.opacity = k; }
    }
    for (const arch of ['upper', 'lower']) {
      const wire = wires[arch];
      if (wire) {
        const pts = [];
        wire.userData.teeth.forEach((fdi) => {
          const obj = registry.teeth.get(fdi), seat = seatOf(fdi);
          pts.push(_slot.copy(seat.slot).multiply(obj.scale).applyQuaternion(obj.quaternion).add(obj.position).clone());
          for (const b of obj.children) {
            const role = b.userData.role;
            if (role === 'bracket') {
              const k = frontToBack(put, fdi);
              b.visible = k > 0;
              b.scale.setScalar(0.4 + 0.6 * k);
              b.position.copy(seat.p).addScaledVector(seat.n, (1 - k) * 7);
            } else if (role === 'tie') { // stretched a little, then it snaps on
              const k = frontToBack(tie, fdi);
              b.visible = k > 0 && put > 0.99;
              b.scale.setScalar(1 + 0.45 * (1 - k));
              b.position.copy(seat.p).addScaledVector(seat.n, (1 - k) * 5);
            } else if (role === 'gel') {
              const k = frontToBack(gel, fdi) * (1 - 0.4 * rinse);
              b.visible = gel > 0 && rinse < 1 && k > 0.02;
              b.scale.setScalar(Math.max(0.01, k));
            }
          }
        });
        const n = pts.length;
        pts.unshift(pts[0].clone().add(_dir.subVectors(pts[0], pts[1]).setLength(2.2)));
        pts.push(pts[n].clone().add(_dir.subVectors(pts[n], pts[n - 1]).setLength(2.2)));
        const shape = pts.map((p) => p.toArray().map((x) => x.toFixed(3))).join();
        if (shape !== wire.userData.shape) { // only when a tooth moved
          wire.userData.shape = shape;
          wire.geometry.dispose();
          wire.geometry = new THREE.TubeGeometry(new THREE.CatmullRomCurve3(pts, false, 'centripetal'), 150, WIRE_R, 7, false);
        }
        const run = put > 0.99 ? wired : 0;
        wire.visible = run > 0;
        wire.geometry.setDrawRange(0, Math.round(150 * run) * 7 * 6);
      }
      const tray = trays[arch];
      if (tray) {
        const at = trayOf(state, arch);
        const view = at && at.progress != null ? { ...state, preview: { ...state.preview, progress: at.progress } } : null;
        for (const shell of tray.children) {
          const f = shell.userData.fdi, obj = registry.teeth.get(f);
          // simply worn: on the teeth as they stand in this frame
          if (!view) { shell.position.copy(obj.position); shell.quaternion.copy(obj.quaternion); shell.scale.copy(obj.scale); continue; }
          poseOf(obj.userData.part, effectiveTooth(view, f), state.profile, _p);
          shell.position.copy(_p.p); shell.quaternion.copy(_p.q); shell.scale.copy(_p.s);
        }
        // off: straight away from the teeth first, then out of the mouth
        const lift = at?.lift || 0, down = Math.min(1, lift / 0.55), out = Math.max(0, (lift - 0.55) / 0.45);
        tray.position.set(0, (arch === 'upper' ? -1 : 1) * 10.5 * down, 34 * out);
        trayMat.opacity = 1 - out;
        // a tray that fades must not cut a hole in the gum behind it
        for (const shell of tray.children) if (shell.material === trayDepth) shell.visible = out === 0;
        tray.visible = out < 1;
      }
    }
    gumVisuals.follow();
  }

  function clearVisuals() {
    for (const [, toothObj] of registry.teeth) {
      const toRemove = toothObj.children.filter((c) => c.userData.isTreatmentVisual);
      for (const c of toRemove) {
        toothObj.remove(c);
        if (c.geometry && !c.userData.sharedGeom) c.geometry.dispose();
        if (c.material && !c.userData.sharedMat) c.material.dispose();
      }
      toothObj.position.copy(toothObj.userData.rest.p);
      const natural = toothObj.userData.meshes[0]?.userData.natural;
      if (natural) natural.visible = true;
    }
    dropAppliances();
    gumVisuals.clear();
  }

  function rebuild() {
    clearVisuals();
    const state = store.get();
    const profile = state.profile || { baseShade: 'A2' };

    // Update world matrices for accurate positioning
    registry.root.updateMatrixWorld(true);

    const wired = { upper: [], lower: [] };
    const kindOf = { upper: '', lower: '' };

    for (const [fdi, toothObj] of registry.teeth) {
      const t = effectiveTooth(state, fdi);
      if (!t) continue;
      const part = toothObj.userData.part;
      const baseMesh = toothObj.userData.meshes[0];
      if (!baseMesh) continue;

      const crownShadeKey = t.shade ?? profile.baseShade ?? 'A1';
      const crownHex = SHADES[crownShadeKey] || (/^#[0-9a-f]{6}$/i.test(crownShadeKey) ? crownShadeKey : SHADES.A1);

      // 1. RCT pulp color
      const pulp = registry.pulps.get(fdi);
      if (pulp) {
        pulp.userData.rctDone = t.rctDone;
      }

      // The tooth node is itself the tooth's mesh, so its parts would vanish with `visible = false`
      // on the node: a replaced tooth hides its own material instead.
      const natural = baseMesh.userData.natural;
      const replaced = t.implant || t.pontic;
      if (natural) natural.visible = !replaced;

      // 2. Implant: screw, connector and cap
      if (t.implant) {
        addPart(toothObj, tplFixture, 'fixture', -1.5);
        addPart(toothObj, tplAbutment, 'abutment', -1.5);
        addCap(toothObj, fdi, 'crown', getMaterial(t.implantMaterial || 'zirconia', crownHex), 1.03);
      }
      // 3. Pontic (bridge false tooth), raised so it does not touch the gum line
      else if (t.pontic) addCap(toothObj, fdi, 'crown', getMaterial(t.crownMaterial || 'zirconia', crownHex), 1.03, 0.8);
      // 4. Crown
      else if (t.crowned) addCap(toothObj, fdi, 'crown', getMaterial(t.crownMaterial || 'emax', crownHex), 1.03);
      // 5. Veneer
      else if (t.veneer) addCap(toothObj, fdi, 'veneer', getMaterial(t.veneerMaterial || 'emax', crownHex), 1.02);

      // 6. Braces
      if (t.brackets && tplBracket) {
        const seat = seatOf(fdi);
        const bracket = tplBracket.clone();
        bracket.userData.isTreatmentVisual = true;
        bracket.userData.role = 'bracket';
        bracket.quaternion.copy(seat.q);
        bracket.position.copy(seat.p);
        bracket.traverse((m) => {
          if (m.isMesh) { m.material = t.brackets.kind === 'bracesCeramic' ? ceramic : steelMat; m.userData.sharedGeom = true; m.userData.sharedMat = true; }
        });
        toothObj.add(bracket);
        for (const [role, geo, mat] of [['tie', tieGeo, tieMat(tieHex(t.brackets, ARCH_ORDER[part.arch].indexOf(+fdi)))], ['gel', gelGeo, gelMat]]) {
          const o = new THREE.Mesh(geo, mat);
          Object.assign(o.userData, { isTreatmentVisual: true, role, sharedGeom: true, sharedMat: true });
          o.quaternion.copy(seat.q); o.position.copy(seat.p);
          toothObj.add(o);
        }
        kindOf[part.arch] = t.brackets.kind;
        wired[part.arch].push(+fdi);
      }
    }

    // 7. Small buttons for aligners
    for (const [fdi, toothObj] of registry.teeth) {
      if (!effectiveTooth(state, fdi)?.buttons) continue;
      const o = new THREE.Mesh(button(fdi, 0), ceramic.clone());
      o.material.transparent = true;
      Object.assign(o.userData, { isTreatmentVisual: true, role: 'button', sharedGeom: true });
      toothObj.add(o);
    }

    // 8. Archwires and clear trays
    for (const arch of ['upper', 'lower']) {
      const node = registry.nodes['arch_' + arch];
      if (wired[arch].length >= 2) {
        const wire = new THREE.Mesh(new THREE.BufferGeometry(), kindOf[arch] === 'bracesCeramic' ? wireOf.pale : wireOf.metal);
        wire.userData.isArchWire = true;
        wire.userData.teeth = ARCH_ORDER[arch].filter((f) => wired[arch].includes(f));
        wire.frustumCulled = false;
        node.add(wire);
        wires[arch] = wire;
      }
      if (trayOf(state, arch)) {
        const tray = new THREE.Group();
        tray.userData.isTray = true;
        for (const f of ARCH_ORDER[arch]) {
          if (!inAppliance(f) || effectiveTooth(state, f)?.present === false) continue;
          const shapes = [cut(f, 'tray')];
          if (state.preview?.buttons !== 0 && effectiveTooth(state, f)?.buttons) shapes.push(button(f, 0.3));
          for (const shape of shapes) for (const [mat, order] of [[trayDepth, 5], [trayMat, 6]]) {
            const shell = new THREE.Mesh(shape, mat);
            shell.renderOrder = order;
            shell.userData.fdi = f;
            shell.userData.isTray = true;
            tray.add(shell);
          }
        }
        node.add(tray);
        trays[arch] = tray;
      }
    }
    follow();

    stage.invalidate();
  }

  return { rebuild, clearVisuals, follow };
}
