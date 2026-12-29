import * as THREE from 'three';
import { STATUS_COLORS, MATERIALS } from '../data/treatments.js';
import { createToothMaterial, setDepth, setTint, NEUTRAL_LIGHT } from './toothMaterial.js';
import { createGhostMaterial, createGlassMaterial, createPulpMaterial } from './materials.js';
import { effectiveTooth } from '../treatments/effective.js';

const SELECT = '#3B82F6';
const HOVER = '#93C5FD';
export const MODES = ['pbr', 'xray', 'heatmap'];
// X-ray findings view: the app's colours for each tooth state (a healthy one keeps its own).
const XRAY_VARS = { needsCare: '--bad', treated: '--ok', missing: '--soft', notErupted: '--soft' };

// Applies mode / selection / hover / status / layer state to materials and
// visibility. Called from the store subscriber; cheap enough to run in full.
export function createAppearance(registry, store, stage, gums) {
  const ghost = createGhostMaterial();
  stage.ghostMaterial = ghost;
  const glass = { gum: createGlassMaterial('gum'), bone: createGlassMaterial('bone') };
  const pulpMat = createPulpMaterial();
  pulpMat.color.set('#C9A0A0'); pulpMat.emissive.set('#3A2424'); pulpMat.emissiveIntensity = 0.2;
  const pulpSel = createPulpMaterial();
  pulpSel.color.set('#FF5A4F'); pulpSel.emissiveIntensity = 0.9;
  const pulpRct = createPulpMaterial();
  pulpRct.color.set(MATERIALS.guttaPercha.color);
  pulpRct.emissive.set(MATERIALS.guttaPercha.color);
  pulpRct.emissiveIntensity = 0.5;
  const white = new THREE.Color();

  const toothMats = new Map();
  for (const [fdi, obj] of registry.teeth) {
    const part = obj.userData.part;
    const hasColor = obj.userData.meshes.some((m) => m.geometry.attributes.color);
    const mat = createToothMaterial(part, { vertexColors: hasColor });
    toothMats.set(fdi, mat);
    for (const m of obj.userData.meshes) { m.material = mat; m.userData.natural = mat; }
  }
  for (const obj of registry.pulps.values()) {
    for (const m of obj.userData.meshes) { m.material = pulpMat; m.visible = false; }
  }
  const runtime = [...Object.values(gums.meshes)];
  for (const m of runtime) m.userData.natural = m.material;

  function heatColor(t, selected, hovered) {
    let hex = (t.statusColor || STATUS_COLORS[t.status] || NEUTRAL_LIGHT);
    if (!hex) hex = NEUTRAL_LIGHT;
    if (hovered && !selected) { white.set(hex).lerp(new THREE.Color('#FFFFFF'), 0.35); hex = '#' + white.getHexString(); }
    return hex;
  }

  function refresh() {
    const s = store.get();
    const L = s.layers;
    
    registry.nodes.arch_upper.visible = L.upper;
    registry.nodes.arch_lower.visible = L.lower;
    let ghostActive = false;
    const xray = s.mode === 'xray';
    const css = s.colour === 'findings' ? getComputedStyle(document.documentElement) : null;

    for (const [fdi, obj] of registry.teeth) {
      const t = effectiveTooth(s, fdi) || s.teeth[fdi];
      const id = obj.name;
      const sel = s.selectedId === id;
      const hov = s.hoveredId === id && !sel;
      obj.visible = t.present;
      const mat = toothMats.get(fdi);
      const pulp = registry.pulps.get(fdi);
      // Nerves stay hidden everywhere, except in a tooth with a root-canal treatment or finding (soft tone).
      const endo = t.rctDone
        || (Array.isArray(t.conditions) && t.conditions.some((c) => c && /endo|pulp|periapical|abscess|rct/i.test(c.type || '')))
        || (Array.isArray(s.treatments) && s.treatments.some((tr) => tr && tr.type === 'rct' && (tr.tooth == fdi || (Array.isArray(tr.teeth) && tr.teeth.includes(fdi)))));
      const showPulp = (!!endo || (xray && sel)) && t.present;
      const wasTransparent = mat.transparent;
      mat.transparent = false; mat.opacity = 1; mat.depthWrite = true;
      mat.emissive.set('#000000'); mat.emissiveIntensity = 1;
      // X-ray sees through the gums, never through a tooth: enamel, dentine and
      // roots stay solid in every mode, so their shape reads against the glass
      // gums. Nothing here depends on `xray`.
      const found = css && XRAY_VARS[t.xray?.state] ? css.getPropertyValue(XRAY_VARS[t.xray.state]).trim() : '';
      if (found) {
        setTint(mat, found, hov ? 0.8 : 1);
      } else if (s.mode === 'heatmap') {
        setTint(mat, heatColor(t, sel, hov), 1);
      } else {
        setTint(mat, HOVER, hov ? 0.3 : 0);
      }
      setDepth(mat, s.colour === 'depth' ? t.pd : null);
      // a crown, veneer or implant tooth lies over the natural one: it takes the same colour
      for (const c of obj.children) {
        if (c.userData.role !== 'cap') continue;
        c.userData.ownColour ??= c.material.color.clone();
        c.material.color.copy(c.userData.ownColour);
        if (found) c.material.color.set(found);
      }
      if (wasTransparent !== mat.transparent) mat.needsUpdate = true; // OPAQUE define depends on it
      for (const m of obj.userData.meshes) m.material = mat;
      if (pulp) {
        pulp.visible = showPulp;
        const targetPulpMat = pulp.userData.matOverride || (sel ? pulpSel : (t.rctDone ? pulpRct : pulpMat));
        // The crown stays solid, so in x-ray the nerve is drawn over it instead
        // of through it: depth test off and drawn last. Elsewhere it sits inside
        // the tooth as before. Covers matOverride, which the RCT steps clone.
        targetPulpMat.depthTest = !xray;
        targetPulpMat.depthWrite = !xray;
        for (const m of pulp.userData.meshes) {
          m.visible = pulp.visible;
          m.material = targetPulpMat;
          m.renderOrder = xray ? 10 : 0;
        }
      }
    }

    for (const m of runtime) {
      const id = m.name;
      const isGum = m.userData.kind === 'gum';
      const asGlass = s.gumStyle === 'glass' && !xray && L.gums;
      m.visible = isGum ? L.gums : (L.bone && (!L.gums || xray || asGlass || !!s.preview?.open));
      const sel = s.selectedId === id;
      const hov = s.hoveredId === id && !sel;
      const useGhost = xray && !sel;
      m.material = useGhost ? ghost : asGlass && (isGum || !s.preview?.solidBone) ? glass[isGum ? 'gum' : 'bone'] : m.userData.natural;
      if (asGlass && isGum) glass.gum.uniforms.uSel.value = sel ? 1 : 0;
      if (useGhost || asGlass) ghostActive = true;
      const nat = m.userData.natural;
      if (nat.emissive) {
        nat.emissive.set(sel ? SELECT : hov ? HOVER : '#000000');
        nat.emissiveIntensity = sel ? 0.28 : hov ? 0.18 : 1;
      }
    }
    stage.flags.ghost = ghostActive;
    stage.invalidate();
  }

  return { refresh, ghost, toothMats };
}
