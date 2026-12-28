import * as THREE from 'three';

export const PRESET_NAMES = ['front', 'upper', 'lower', 'left', 'right'];
const DEFAULT_PRESET = 'front';

// Direction = from the target towards the camera. halfW/halfH = half extents (mm)
// of what the view should contain. jaw: jaw-open value to animate to (null = keep).
const PRESETS = {
  front: { dir: [0, 0.07, 1], target: [0, 1, -2], halfW: 40, halfH: 38, jaw: 0 },
  upper: { dir: [0, -0.62, 0.78], target: [0, 4, 2], halfW: 36, halfH: 36, jaw: 1 },
  lower: { dir: [0, 0.78, 0.63], target: [0, -27, -14], halfW: 36, halfH: 34, jaw: 1, hideUpper: true },
  // mouth open, both jaws in view: trays need room to go on (not one of the view buttons)
  open: { dir: [0, 0.05, 1], target: [0, -15, -4], halfW: 38, halfH: 45, jaw: 1 },
  palate: { dir: [-0.15, -1, 0.42], target: [0, 2, -5], halfW: 36, halfH: 36, jaw: 1 }, // roof of the mouth, from below
  left: { dir: [1, 0.08, 0.1], target: [0, 0, -4], halfW: 46, halfH: 38, jaw: null },
  right: { dir: [-1, 0.08, 0.1], target: [0, 0, -4], halfW: 46, halfH: 38, jaw: null },
};

const ease = (t) => (t < 0.5 ? 4 * t * t * t : 1 - Math.pow(-2 * t + 2, 3) / 2);

export function createCameraRig(stage, registry, store) {
  const { camera, controls } = stage;
  let flight = null;
  let timeScale = 1; // tests speed flights up
  const box = new THREE.Box3();
  const sphere = new THREE.Sphere();
  const tmpQ = new THREE.Quaternion();

  function halfAngles() {
    // panels cover part of the picture: fit the teeth into what is left
    const { l, t, r, b } = stage.goal, { w, h: H } = stage.size, tan = Math.tan(THREE.MathUtils.degToRad(camera.fov / 2));
    const v = Math.atan(tan * Math.max(0.3, 1 - (t + b) / H));
    const h = Math.atan(tan * camera.aspect * Math.max(0.3, 1 - (l + r) / w));
    return { v, h };
  }

  function fitDistanceBox(halfW, halfH, fill = 0.86) {
    const { v, h } = halfAngles();
    return Math.max(halfH / Math.tan(v), halfW / Math.tan(h)) / fill;
  }

  // How far away the last view belongs in the room there is now (null: nothing framed yet).
  let wants = null, wanted = 0;
  const frame = (fn) => { wants = fn; wanted = fn(); return wanted; };

  function startFlight(toTarget, toDir, toDist, ms = 650) {
    const fromTarget = controls.target.clone();
    const off = camera.position.clone().sub(fromTarget);
    const fromDist = off.length();
    const fromDir = off.normalize();
    flight = {
      t: 0, ms: Math.max(1, ms / timeScale), fromTarget, toTarget: toTarget.clone(), fromDir, toDir: toDir.clone().normalize(),
      fromDist, toDist,
      qd: new THREE.Quaternion().setFromUnitVectors(fromDir, toDir.clone().normalize()),
    };
    stage.invalidate();
  }

  stage.addTicker((dt) => {
    if (!flight) return false;
    flight.t += dt * 1000;
    const k = Math.min(1, flight.t / flight.ms);
    const e = ease(k);
    controls.target.lerpVectors(flight.fromTarget, flight.toTarget, e);
    tmpQ.identity().slerp(flight.qd, e);
    const dir = flight.fromDir.clone().applyQuaternion(tmpQ);
    const dist = THREE.MathUtils.lerp(flight.fromDist, flight.toDist, e);
    camera.position.copy(controls.target).addScaledVector(dir, dist);
    camera.lookAt(controls.target);
    controls.update();
    if (k >= 1) flight = null;
    return !!flight;
  });
  controls.addEventListener('start', () => { flight = null; });
  stage.onResize.add(() => api.refit(1));

  // The upper arch sits directly above the lower one, so the 'lower' preset hides
  // it (and gives it back as soon as another preset / reset is used).
  let autoHidUpper = false;
  store.subscribe((s, changed) => { if (changed.has('layers') && s.layers.upper) autoHidUpper = false; });
  function applyPresetLayers(p) {
    const up = store.get().layers.upper;
    if (p.hideUpper && up) { autoHidUpper = true; store.set({ layers: { upper: false } }); }
    else if (!p.hideUpper && autoHidUpper) { autoHidUpper = false; store.set({ layers: { upper: true } }); }
  }

  const tmpV = new THREE.Vector3();
  let above = 0; // looks down on the biting surface by this much, for work done there
  function aim(obj, nodeId, ms, size) {
    obj.updateWorldMatrix(true, true);
    box.makeEmpty().setFromObject(obj, true);
    if (box.isEmpty()) return false;
    const centre = box.getCenter(new THREE.Vector3());
    box.getBoundingSphere(sphere);
    const part = obj.userData.part;
    const dir = new THREE.Vector3().fromArray(part.cameraFocusOffset || [0, 0, 1]);
    if (dir.lengthSq() < 1e-6) dir.set(0, 0, 1);
    if (above && part.frame?.coronal) dir.normalize().addScaledVector(tmpV.fromArray(part.frame.coronal), above);
    // lower-jaw parts move with the hinge
    if (part.arch === 'lower' || nodeId.endsWith('_lower') || (part.fdi >= 31 && part.fdi <= 48)) {
      registry.nodes.arch_lower.getWorldQuaternion(tmpQ);
      dir.applyQuaternion(tmpQ);
    }
    const radius = sphere.radius;
    const dist = frame(() => {
      const { v, h } = halfAngles();
      return Math.min(controls.maxDistance, Math.max(controls.minDistance + 4, radius / (size * Math.tan(Math.min(v, h)))));
    });
    startFlight(centre, dir, dist, ms);
    return true;
  }

  const api = {
    set timeScale(v) { timeScale = v; },
    presets: PRESETS,
    get flying() { return !!flight; },
    cancelFlight() { flight = null; },
    set above(v) { above = v; },
    // the explainer puts the layers back itself, and this with them
    get autoHidUpper() { return autoHidUpper; },
    set autoHidUpper(v) { autoHidUpper = v; },
    // factor < 1 moves closer, > 1 further away (zoom buttons and +/- keys)
    zoomBy(factor) {
      flight = null;
      const off = camera.position.clone().sub(controls.target);
      const d = THREE.MathUtils.clamp(off.length() * factor, controls.minDistance, controls.maxDistance);
      camera.position.copy(controls.target).add(off.setLength(d));
      controls.update();
      stage.invalidate();
    },
    // `size`: how much of the free half of the picture the part takes
    flyTo(nodeId, ms = 650, size = 0.4) {
      const obj = registry.get(nodeId);
      if (!obj) return false;
      // the jaw may still be on its way: aim at where the part will be
      const hinge = registry.nodes.jaw_hinge, turned = hinge?.rotation.x;
      if (hinge) { hinge.rotation.x = store.get().jawOpen * THREE.MathUtils.degToRad(registry.manifest.jawHinge.maxOpenDeg || 26); hinge.updateMatrixWorld(true); }
      try { return aim(obj, nodeId, ms, size); } finally { if (hinge) { hinge.rotation.x = turned; hinge.updateMatrixWorld(true); } }
    },
    preset(name, ms = 650, withJaw = true) {
      const p = PRESETS[name] || PRESETS[DEFAULT_PRESET];
      applyPresetLayers(p);
      const ex = store.get().explode;
      const dist = frame(() => Math.min(controls.maxDistance, fitDistanceBox(p.halfW + 8 * ex, p.halfH + 36 * ex)));
      startFlight(new THREE.Vector3().fromArray(p.target), new THREE.Vector3().fromArray(p.dir), dist, ms);
      if (withJaw && p.jaw !== null) store.set({ jawOpen: p.jaw });
    },
    // a view of its own, given like the presets above
    look(p, ms = 650) {
      applyPresetLayers(p);
      const dist = frame(() => Math.min(controls.maxDistance, Math.max(controls.minDistance, fitDistanceBox(p.halfW, p.halfH))));
      startFlight(new THREE.Vector3().fromArray(p.target), new THREE.Vector3().fromArray(p.dir), dist, ms);
      if (p.jaw != null) store.set({ jawOpen: p.jaw });
    },
    reset(ms = 650) { api.preset(DEFAULT_PRESET, ms, false); },
    // The free room changed: the same view, nearer or further away by as much as the room grew or shrank.
    refit(ms = 340) {
      if (!wants) return;
      const was = wanted, k = (wanted = wants()) / was;
      if (Math.abs(k - 1) < 0.004) return;
      const near = (d) => THREE.MathUtils.clamp(d, controls.minDistance, controls.maxDistance);
      if (flight) { flight.toDist = near(flight.toDist * k); return; }
      const off = camera.position.clone().sub(controls.target);
      startFlight(controls.target, off, near(off.length() * k), ms);
      if (ms <= 1) flight.t = 1;
    },
    // jump instantly (boot, tests)
    presetNow(name) {
      api.preset(name, 1, false);
      flight.t = 1; // finishes on the next frame
    },
  };
  return api;
}
