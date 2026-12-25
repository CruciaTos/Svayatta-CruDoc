import * as THREE from 'three';
import { SURFACES, SHADES, MATERIALS } from '../data/treatments.js';
import { ORTHO_EXAMPLE } from '../data/orthoExample.js';
import { isGumCare, applyGumCare, gumLook, LOOSE } from './gumCare.js';

export const ARCH_ORDER = {
  upper: [18, 17, 16, 15, 14, 13, 12, 11, 21, 22, 23, 24, 25, 26, 27, 28],
  lower: [48, 47, 46, 45, 44, 43, 42, 41, 31, 32, 33, 34, 35, 36, 37, 38],
};

export const archOfFdi = (fdi) => (ARCH_ORDER.upper.includes(+fdi) ? 'upper' : 'lower');

const clamp = (v, min, max) => Math.min(max, Math.max(min, v));

// ---- braces and aligners: both move a whole jaw of teeth into line
export const isOrtho = (tr) => tr?.type === 'braces' || tr?.type === 'aligners';
export const orthoCovers = (tr, arch) => (Array.isArray(tr.arches) && tr.arches.length ? tr.arches.includes(arch) : true);
// First and last visit: put on at `visit`, off (teeth in line) at `endVisit`.
export const orthoEnd = (tr) => Math.max((tr.visit ?? 1) + 1, tr.options?.endVisit ?? (tr.visit ?? 1) + 2);
// Teeth that get a small button for the tray to grip.
const BUTTONS = [14, 13, 23, 24, 44, 43, 33, 34];
// Wisdom teeth are left out of the appliance.
export const inAppliance = (fdi) => +fdi % 10 <= 7;

// How far one treatment has moved the teeth of `arch` (0..1) and whether it is worn now; null = no effect.
function orthoState(state, tr) {
  const pv = state.preview;
  if (pv && pv.id === tr.id) return { progress: clamp(pv.progress ?? 0, 0, 1), worn: !!pv.on && pv.brackets !== false };
  if (tr.status === 'completed') return { progress: 1, worn: false };
  const cur = state.currentVisit ?? 0, from = tr.visit ?? 1, to = orthoEnd(tr);
  if (cur < from) return null;
  return { progress: clamp((cur - from) / (to - from), 0, 1), worn: cur < to };
}

// Kind of braces or aligners, and the colour of the ties. The explainer can show another kind than planned.
export const orthoKind = (state, tr) => (state.preview?.id === tr.id && state.preview.kind) || tr.material || (tr.type === 'braces' ? 'bracesMetal' : 'alignClear');
export const tieColour = (state, tr) => (state.preview?.id === tr.id && state.preview.ties) || tr.options?.ties || 'mix';

// The clear tray on a jaw (an aligner, or the retainer after either treatment): { progress: the tooth positions it is made for, lift: 0 seated .. 1 away }; null = none.
export function trayOf(state, arch) {
  for (const tr of state?.treatments || []) {
    if (!isOrtho(tr) || !orthoCovers(tr, arch)) continue;
    const pv = state.preview;
    if (pv && pv.id === tr.id) {
      if (!pv.on || pv.tray == null) continue;
      return { id: tr.id, progress: pv.tray, lift: pv.lift || 0 };
    }
    if (tr.type !== 'aligners' || !orthoState(state, tr)?.worn) continue;
    return { id: tr.id, progress: null, lift: 0 };
  }
  return null;
}

// True when the patient's own teeth in these jaws are recorded as out of line (fitted, or set by hand).
export function outOfLine(state, tr) {
  return Object.entries(state.teeth || {}).some(([fdi, t]) => t.present !== false && inAppliance(fdi) && orthoCovers(tr, archOfFdi(fdi))
    && (Object.values(t.shift || {}).some((v) => Math.abs(v) > 0.3) || Object.values(t.rotate || {}).some((v) => Math.abs(v) > 3)));
}

export function effectiveTooth(state, fdi) {
  fdi = +fdi;
  const raw = state?.teeth?.[fdi];
  if (!raw) return null;

  // Clone tooth state deeply
  const t = JSON.parse(JSON.stringify(raw));
  if (!t.shift) t.shift = { md: 0, bl: 0, v: 0 };
  if (!t.rotate) t.rotate = { tip: 0, torque: 0, spin: 0 };
  if (!t.scale) t.scale = { w: 1, h: 1 };

  // The explainer shows a treatment on a tooth without that problem: it is drawn, and labelled as an example.
  const drawn = state.preview?.problem;
  if (drawn?.teeth.includes(fdi)) Object.assign(t, drawn.is);

  const currentVisit = state.currentVisit ?? 0;
  const arch = archOfFdi(fdi);
  const profile = state.profile || { baseShade: 'A2' };

  // Track surface states: 5 surfaces M, O, D, B, L
  const surfCaries = [0, 0, 0, 0, 0];
  const surfFill = Array.from({ length: 5 }, () => ({ r: 0, g: 0, b: 0, a: 0, metal: 0 }));

  // Check initial conditions
  if (Array.isArray(t.conditions)) {
    for (const c of t.conditions) {
      if (c && c.type === 'caries') {
        const surfs = (Array.isArray(c.surfaces) && c.surfaces.length) ? c.surfaces : ['O'];
        for (const s of surfs) {
          const idx = SURFACES.indexOf(s);
          if (idx >= 0) surfCaries[idx] = 1.0;
        }
      }
    }
  }

  // Treatment flags for visuals
  t.rctDone = false;
  t.crowned = false;
  t.veneer = false;
  t.implant = false;
  t.pontic = false;
  t.brackets = false; // braces on: { kind, ties }
  t.buttons = false;
  gumLook(t);

  const treatments = Array.isArray(state.treatments) ? state.treatments : [];
  // The explainer shows one treatment before / after its result: `preview` overrides when it counts.
  const pv = state.preview || null;
  const inEffectOf = (tr) => (pv && pv.id === tr.id
    ? !!pv.on
    : tr.status === 'completed' || (tr.visit != null && tr.visit <= currentVisit));

  // The gum disease guide shows its own mouth, the same for every tooth.
  if (pv?.sick && t.present !== false) {
    Object.assign(t, pv.sick, { conditions: [] });
    if (pv.wobble && LOOSE.includes(fdi)) t.rotate = { ...t.rotate, torque: t.rotate.torque + pv.wobble * (fdi % 2 ? 1 : 0.6) };
  }

  // Pass 1: braces and aligners move the teeth into line. An implant is fused to the bone and stays.
  const fused = (before) => treatments.some((x) => x?.type === 'implant' && (x.teeth || []).map(Number).includes(fdi)
    && (x.status === 'completed' || (x.visit ?? 1) < before));
  for (const tr of treatments) {
    if (!isOrtho(tr) || !orthoCovers(tr, arch)) continue;
    const o = orthoState(state, tr);
    if (!o || fused(tr.visit ?? 1)) continue;
    // No positions recorded for this patient: the explainer starts from the labelled example.
    if (pv?.example && pv.id === tr.id) {
      const ex = ORTHO_EXAMPLE[fdi];
      if (ex) { t.shift = { ...ex.shift }; t.rotate = { ...ex.rotate }; }
    }
    for (const g of [t.shift, t.rotate]) for (const k of Object.keys(g)) g[k] *= 1 - o.progress;
    if (tr.type === 'braces' && o.worn && t.present !== false && inAppliance(fdi)) t.brackets = { kind: orthoKind(state, tr), ties: tieColour(state, tr) };
    if (tr.type === 'aligners' && o.worn && t.present !== false && BUTTONS.includes(fdi) && orthoKind(state, tr) === 'alignButtons') t.buttons = true;
  }

  // While one gum treatment is explained the others stay out of it, or they would clean away what it is about to show.
  const careShown = pv && treatments.some((x) => x?.id === pv.id && isGumCare(x));

  // Pass 2: Tooth-specific & arch treatments
  for (const tr of treatments) {
    if (!tr) continue;
    if (!inEffectOf(tr)) continue;

    const includesTooth = Array.isArray(tr.teeth) && tr.teeth.map(Number).includes(fdi);
    const includesArch = Array.isArray(tr.arches) ? tr.arches.includes(arch) : (!tr.teeth || !tr.teeth.length);

    // Cleaning and gum treatments
    if (isGumCare(tr) && !pv?.sick && (!careShown || tr.id === pv.id)) applyGumCare(t, state, tr, fdi);

    // Extraction
    if (tr.type === 'extraction' && includesTooth) {
      t.present = false;
    }

    // Root canal treatment
    if (tr.type === 'rct' && includesTooth) {
      t.conditions = (t.conditions || []).filter((c) => c.type !== 'abscess');
      t.rctDone = true;
    }

    // Filling
    if (tr.type === 'filling' && includesTooth) {
      const surfs = (Array.isArray(tr.surfaces) && tr.surfaces.length) ? tr.surfaces : ['O'];
      const matKey = tr.material || 'composite';
      const matInfo = MATERIALS[matKey] || MATERIALS.composite;
      let fillCol;
      const metal = matInfo.metalness || 0;

      if (matInfo.color) {
        fillCol = new THREE.Color(matInfo.color);
      } else {
        const toothShadeKey = t.shade ?? profile.baseShade ?? 'A2';
        const hex = SHADES[toothShadeKey] || (/^#[0-9a-f]{6}$/i.test(toothShadeKey) ? toothShadeKey : SHADES.A2);
        fillCol = new THREE.Color(hex).multiplyScalar(1.04);
      }

      for (const s of surfs) {
        const idx = SURFACES.indexOf(s);
        if (idx >= 0) {
          surfCaries[idx] = 0.0;
          surfFill[idx] = { r: fillCol.r, g: fillCol.g, b: fillCol.b, a: 1.0, metal };
        }
      }
    }

    // Bonding: the broken or worn edge is built up again
    if (tr.type === 'bonding' && includesTooth) t.chip = t.wear = 0;

    // Crown
    if (tr.type === 'crown' && includesTooth) {
      t.crowned = true;
      t.crownMaterial = tr.material || 'emax';
      t.shade = tr.options?.shade ?? 'A1';
      t.stain = 0;
      t.chip = 0;
      t.wear = 0;
      if (tr.options?.shape) {
        if ('w' in tr.options.shape) t.scale.w *= tr.options.shape.w;
        if ('md' in tr.options.shape) t.shift.md += tr.options.shape.md;
        if ('torque' in tr.options.shape) t.rotate.torque += tr.options.shape.torque;
      }
    }

    // Veneer
    if (tr.type === 'veneer' && includesTooth) {
      t.veneer = true;
      t.veneerMaterial = tr.material || 'emax';
      t.shade = tr.options?.shade ?? 'A1';
      t.stain = 0;
      t.chip = 0;
      t.wear = 0;
      if (tr.options?.shape) {
        if ('w' in tr.options.shape) t.scale.w *= tr.options.shape.w;
        if ('md' in tr.options.shape) t.shift.md += tr.options.shape.md;
        if ('torque' in tr.options.shape) t.rotate.torque += tr.options.shape.torque;
      }
    }

    // Implant
    if (tr.type === 'implant' && includesTooth) {
      t.present = true;
      t.implant = true;
      t.implantMaterial = tr.material || 'zirconia';
      t.shade = tr.options?.shade ?? 'A1';
      t.stain = 0;
      t.chip = 0;
      t.wear = 0;
    }

    // Bridge
    if (tr.type === 'bridge' && Array.isArray(tr.teeth) && tr.teeth.length >= 2) {
      const bridgeTeeth = tr.teeth.map(Number);
      const toothIdx = bridgeTeeth.indexOf(fdi);
      if (toothIdx >= 0) {
        if (toothIdx === 0 || toothIdx === bridgeTeeth.length - 1) {
          t.crowned = true;
          t.crownMaterial = tr.material || 'zirconia';
          t.shade = tr.options?.shade ?? 'A1';
          t.stain = 0;
          t.chip = 0;
          t.wear = 0;
        } else {
          t.pontic = true;
          t.present = true;
          t.crownMaterial = tr.material || 'zirconia';
          t.shade = tr.options?.shade ?? 'A1';
          t.stain = 0;
          t.chip = 0;
          t.wear = 0;
        }
      }
    }

    // Whitening (only if not crowned and not implant)
    if (tr.type === 'whitening' && (includesArch || includesTooth)) {
      if (!t.crowned && !t.implant && !t.pontic && !t.veneer) {
        t.shade = tr.options?.targetShade ?? 'BL3';
      }
    }
  }

  t.surfCaries = surfCaries;
  t.surfFill = surfFill;
  return t;
}
