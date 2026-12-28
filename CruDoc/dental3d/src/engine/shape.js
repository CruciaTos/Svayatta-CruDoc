import * as THREE from 'three';
import { updateToothMaterial } from './toothMaterial.js';
import { effectiveTooth } from '../treatments/effective.js';

const _qZ = new THREE.Quaternion();
const _qX = new THREE.Quaternion();
const _qY = new THREE.Quaternion();
const _zAxis = new THREE.Vector3(0, 0, 1);
const _xAxis = new THREE.Vector3(1, 0, 0);
const _yAxis = new THREE.Vector3(0, 1, 0);

// Where a tooth stands (arch space): its average place plus the shift and turns in `t`.
export function poseOf(part, t, profile, out = { p: new THREE.Vector3(), q: new THREE.Quaternion(), s: new THREE.Vector3() }) {
  const shift = t.shift || { md: 0, bl: 0, v: 0 };
  const rotate = t.rotate || { tip: 0, torque: 0, spin: 0 };
  const scale = t.scale || { w: 1, h: 1 };
  const td = part.frame.tangentDistal;
  const fac = part.frame.facial;
  const cor = part.frame.coronal;
  out.p.set(
    part.position[0] * (profile.archWidth ?? 1) - td[0] * shift.md + fac[0] * shift.bl + cor[0] * shift.v,
    part.position[1] - td[1] * shift.md + fac[1] * shift.bl + cor[1] * shift.v,
    part.position[2] * (profile.archDepth ?? 1) - td[2] * shift.md + fac[2] * shift.bl + cor[2] * shift.v,
  );
  _qZ.setFromAxisAngle(_zAxis, -part.mesialSign * THREE.MathUtils.degToRad(rotate.tip || 0));
  _qX.setFromAxisAngle(_xAxis, THREE.MathUtils.degToRad(rotate.torque || 0));
  _qY.setFromAxisAngle(_yAxis, THREE.MathUtils.degToRad(rotate.spin || 0));
  out.q.set(...part.quaternion).multiply(_qZ).multiply(_qX).multiply(_qY);
  out.s.set(scale.w ?? 1, scale.h ?? 1, scale.w ?? 1);
  return out;
}

// What the gum's shape depended on when it was last followed: steps where only a bracket or a tip moves leave it alone.
let gumsFor = '';

const _pose = { p: new THREE.Vector3(), q: new THREE.Quaternion(), s: new THREE.Vector3() };

// `moving`: the teeth are mid-animation, so the gums follow as often as the device can afford.
export function applyShape(registry, store, explode, gums, changedFdis = null, moving = false) {
  const state = store.get();
  const profile = state.profile || { baseShade: 'A2', archWidth: 1, archDepth: 1 };
  const L = state.layers || { upper: true, lower: true, gums: true, bone: true };
  const changedArches = new Set();

  for (const [fdi, obj] of registry.teeth) {
    const part = obj.userData.part;
    const t = effectiveTooth(state, fdi);
    if (!t) continue;

    poseOf(part, t, profile, _pose);
    obj.scale.copy(_pose.s);
    const archVisible = part.arch === 'upper' ? L.upper : L.lower;
    obj.visible = (t.present !== false) && archVisible;

    obj.userData.rest.p.copy(_pose.p);
    obj.userData.rest.q.copy(_pose.q);
    obj.position.copy(_pose.p);
    obj.quaternion.copy(_pose.q);

    const mat = obj.userData.meshes[0]?.userData?.natural;
    if (mat) {
      updateToothMaterial(mat, t, profile);
    }

    if (!changedFdis || changedFdis.has(+fdi)) {
      changedArches.add(part.arch);
    }
  }

  explode.apply();
  const pv = state.preview || {}, now = `${pv.progress}|${pv.wobble}`;
  if (moving) {
    if (pv.gumMoves || now !== gumsFor) gums.followTeeth(pv.gumMoves ? 1.5 : 5);
  } else if (changedFdis && changedFdis.size) {
    for (const arch of changedArches) gums.rebuildGums(arch);
  } else {
    gums.rebuildAll();
  }
  if (!moving) gumsFor = now;
}

