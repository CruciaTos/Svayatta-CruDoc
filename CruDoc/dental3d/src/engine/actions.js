import { MOUTH_ISSUES, MOUTH_PARTS } from '../data/mouth.js';
import { MODES } from './modes.js';
import { QUALITY_LEVELS } from './quality.js';
import { PRESET_NAMES } from './camera.js';
import { readDepths, readXray } from './colourViews.js';
import { FDI_LIST } from '../state/store.js';
import { TREATMENTS } from '../data/treatments.js';
import { LIMITS } from '../fit/solve.js';
import { PRESETS } from '../data/presets.js';
import { isOrtho, orthoEnd } from '../treatments/effective.js';

export const STATUSES = ['normal', 'flagged', 'planned', 'inProgress', 'completed'];
const IN_APP = new URLSearchParams(window.location.search).get('app') === '1';
const VALID_TREATMENT_TYPES = new Set(TREATMENTS.map((t) => t.id));

const clamp = (v, min, max, def = 0) => {
  const n = Number(v);
  return Number.isFinite(n) ? Math.min(max, Math.max(min, n)) : def;
};
const clamp01 = (v) => clamp(v, 0, 1, 0);
const clampShift = (v) => clamp(v, -LIMITS.shift, LIMITS.shift, 0);
const clampRotate = (v) => clamp(v, -LIMITS.rotate, LIMITS.rotate, 0);
const clampScale = (v, def = 1) => clamp(v, LIMITS.min, LIMITS.max, def);
const clampWear = (v) => clamp(v, 0, 4, 0);
const clampRecession = (v) => clamp(v, 0, 20, 0); // as measured: the gum is drawn to 8 mm at most (gums.js)

function sanitizeToothPatch(t, cur = {}) {
  const o = {};
  if ('present' in t) o.present = !!t.present;
  if (STATUSES.includes(t.status)) o.status = t.status;
  if ('chart' in t) o.chart = t.chart && typeof t.chart === 'object' ? { condition: t.chart.condition || null, surfaces: (t.chart.surfaces || []).map(String) } : null;
  if ('statusColor' in t) o.statusColor = /^#[0-9a-f]{6}$/i.test(t.statusColor || '') ? t.statusColor : null;
  if ('shade' in t) o.shade = t.shade || null;
  if ('stain' in t) o.stain = clamp01(t.stain);
  if ('chip' in t) o.chip = clamp01(t.chip);
  if ('wear' in t) o.wear = clampWear(t.wear);
  if ('recession' in t) o.recession = clampRecession(t.recession);
  if ('inflammation' in t) o.inflammation = clamp01(t.inflammation);
  if ('calculus' in t) o.calculus = clamp01(t.calculus);
  if ('boneLoss' in t) o.boneLoss = clampRecession(t.boneLoss);
  if ('pocket' in t) o.pocket = clamp(t.pocket, 0, 20, 0);
  if ('pd' in t) o.pd = readDepths(t.pd);
  if ('xray' in t) o.xray = readXray(t.xray);
  if ('bleeding' in t) o.bleeding = clamp01(t.bleeding);
  if ('pus' in t) o.pus = !!t.pus;
  if ('loose' in t) o.loose = clamp(t.loose, 0, 3, 0);
  if ('furcation' in t) o.furcation = clamp(t.furcation, 0, 4, 0);

  if (t.shift && typeof t.shift === 'object') {
    const curShift = cur.shift || { md: 0, bl: 0, v: 0 };
    o.shift = {
      md: 'md' in t.shift ? clampShift(t.shift.md) : curShift.md,
      bl: 'bl' in t.shift ? clampShift(t.shift.bl) : curShift.bl,
      v: 'v' in t.shift ? clampShift(t.shift.v) : curShift.v,
    };
  }
  if (t.rotate && typeof t.rotate === 'object') {
    const curRot = cur.rotate || { tip: 0, torque: 0, spin: 0 };
    o.rotate = {
      tip: 'tip' in t.rotate ? clampRotate(t.rotate.tip) : curRot.tip,
      torque: 'torque' in t.rotate ? clampRotate(t.rotate.torque) : curRot.torque,
      spin: 'spin' in t.rotate ? clampRotate(t.rotate.spin) : curRot.spin,
    };
  }
  if (t.scale && typeof t.scale === 'object') {
    const curScale = cur.scale || { w: 1, h: 1 };
    o.scale = {
      w: 'w' in t.scale ? clampScale(t.scale.w, 1) : curScale.w,
      h: 'h' in t.scale ? clampScale(t.scale.h, 1) : curScale.h,
    };
  }
  if ('conditions' in t && Array.isArray(t.conditions)) {
    o.conditions = t.conditions.map((c) => ({
      type: String(c.type || ''),
      ...(Array.isArray(c.surfaces) ? { surfaces: c.surfaces.map(String) } : {}),
    }));
  }
  return o;
}

// Braces and aligners run over several visits. The app only sends one ("Planned treatment"), so the
// visits up to the end are added here (`auto`) and taken away again with the treatment.
function coverOrtho(visits, treatments) {
  const real = visits.filter((v) => !v.auto);
  const open = treatments.filter((t) => isOrtho(t) && t.status !== 'completed' && !t.demo);
  const last = Math.max(0, ...open.map(orthoEnd));
  const starts = new Set(open.map((t) => t.visit ?? 1));
  const out = [...real];
  for (let i = real.length + 1; i <= last; i++) {
    out.push({ id: i, label: i === last ? 'Final result' : starts.has(i) ? 'Treatment starts' : 'Teeth moving', auto: true });
  }
  return out;
}

// What the chart said about a tooth when this view was saved. The app's chart decides that now, so a finding
// that was removed there does not stay behind here. `fitted`: a missing tooth can also come from the mouth scan.
function withoutChart(t, fitted) {
  const o = { ...t, conditions: [], status: 'normal', chart: null, xray: null, pd: null };
  if (!fitted || t.chart) o.present = true;
  if (t.chart?.condition === 'fractured' || t.conditions?.some((c) => c.type === 'fracture')) o.chip = 0;
  if (t.chart?.condition === 'boneLoss') o.boneLoss = 0;
  return o;
}

// Single entry point for every state change (UI, picking and the Flutter bridge).
export function createActions({ store, registry, cameraRig }) {
  const exists = (id) => registry.map.has(id);
  const actions = {
    // the treatments as they are, while the plan is being played with one visit for each
    real: null,
    select(id, { fly = false } = {}) {
      if (id !== null && !exists(id)) return false;
      store.set({ selectedId: id });
      if (id && fly) cameraRig.flyTo(id);
      return true;
    },
    hover(id) { if (id === null || exists(id)) store.set({ hoveredId: id }); },
    setPartStatus(nodeId, status, hex) {
      const obj = registry.get(nodeId);
      if (!obj || obj.userData.part.kind !== 'tooth' || !STATUSES.includes(status)) return false;
      store.setTooth(obj.userData.part.fdi, { status, statusColor: /^#[0-9a-f]{6}$/i.test(hex || '') ? hex : null });
      return true;
    },
    setExplode: (f) => store.set({ explode: clamp01(f) }),
    setJawOpen: (f) => store.set({ jawOpen: clamp01(f) }),
    setMode(m) { if (MODES.includes(m)) store.set({ mode: m }); },
    setLayer(name, on) { if (name in store.get().layers) store.set({ layers: { [name]: !!on } }); },
    setGumStyle(name) { if (name === 'solid' || name === 'glass') store.set({ gumStyle: name }); },
    setQuality(q) { if (QUALITY_LEVELS.includes(q)) store.set({ quality: q }); },
    resetCamera: () => cameraRig.reset(),
    zoom: (factor) => cameraRig.zoomBy(factor),
    setCameraPreset(name) { if (PRESET_NAMES.includes(name)) cameraRig.preset(name); },
    flyTo: (id) => cameraRig.flyTo(id),
    loadPreset(name) {
      const p = PRESETS[name];
      if (p) actions.applyStateSnapshot(JSON.parse(JSON.stringify(p)));
    },
    playExplainer: () => false,
    closeExplainer: () => false,
    getPersist() {
      const s = store.get(), real = actions.real || s;
      const teeth = JSON.parse(JSON.stringify(s.teeth));
      // X-ray findings and site depths are the app's records: it sends them each time, so none is kept here
      for (const t of Object.values(teeth)) { delete t.xray; delete t.pd; }
      return {
        schema: 1,
        profile: JSON.parse(JSON.stringify(s.profile)),
        teeth,
        treatments: JSON.parse(JSON.stringify(real.treatments.filter((t) => !t.demo))),
        visits: JSON.parse(JSON.stringify(real.visits)),
        currentVisit: real.currentVisit,
        gumStyle: (actions.teethLook?.() || s).gumStyle, // the mouth shows solid gums for a while; that is not a choice to keep
      };
    },
    applyStateSnapshot(snap) {
      if (typeof snap === 'string') { try { snap = JSON.parse(snap); } catch { return false; } }
      if (!snap || typeof snap !== 'object') return false;

      if ((snap.saved && typeof snap.saved === 'object') || (IN_APP && 'saved' in snap && snap.teeth)) {
        const { saved: old, ...now } = snap, saved = old || {};
        const savedTreatments = Array.isArray(saved.treatments) ? saved.treatments.filter((t) => t && VALID_TREATMENT_TYPES.has(t.type) && !t.demo) : [];
        const byId = new Map(savedTreatments.map((t) => [t.id, t]));

        // The gum chart belongs to the app, which only sends the teeth it measured: readings of an
        // older chart go, together with the red flag they gave a tooth with nothing else on it.
        const flagged = (t) => t.status === 'flagged' && !t.conditions?.length && (t.pocket >= 4 || t.loose > 0 || t.pus || t.furcation > 0 || t.bleeding > 0 || t.recession > 0);
        const profile = { ...store.get().profile, ...saved.profile }, cur = store.get().teeth;
        const teeth = {};
        for (const f of FDI_LIST) {
          let t = saved.teeth?.[f] || (IN_APP ? cur[f] : null);
          if (t && profile.gumExam) t = { ...t, ...(flagged(t) ? { status: 'normal' } : {}), recession: 0, pocket: 0, bleeding: 0, pus: false, loose: 0, furcation: 0 };
          if (t && IN_APP) t = withoutChart(t, profile.fitted);
          t = { ...t, ...now.teeth?.[f] };
          if (Object.keys(t).length) teeth[f] = t;
        }

        const next = { ...saved, ...now, teeth, profile: { ...saved.profile, ...(profile.gumExam ? { gumExam: null } : {}), ...now.profile } };
        if (Array.isArray(now.treatments)) {
          const list = now.treatments.filter((t) => t && VALID_TREATMENT_TYPES.has(t.type)).map((t) => {
            const was = byId.get(t.id);
            return was ? { ...t, ...('visit' in was ? { visit: was.visit } : {}), ...(was.options ? { options: was.options } : {}) } : t;
          });
          const ids = new Set(list.map((t) => t.id));
          next.treatments = [...list, ...savedTreatments.filter((t) => t.origin !== 'chart' && !ids.has(t.id))];
        }
        return actions.applyStateSnapshot(next);
      }

      const patch = {};
      if (MODES.includes(snap.mode)) patch.mode = snap.mode;
      if ('explode' in snap) patch.explode = clamp01(snap.explode);
      if ('jawOpen' in snap) patch.jawOpen = clamp01(snap.jawOpen);
      if (QUALITY_LEVELS.includes(snap.quality)) patch.quality = snap.quality;
      if (snap.gumStyle === 'solid' || snap.gumStyle === 'glass') {
        // In the app every opening starts with real, solid gums: older saved views all say 'glass', which was forced on them.
        if (!IN_APP) patch.gumStyle = snap.gumStyle;
      }
      if ('selectedId' in snap && (snap.selectedId === null || exists(snap.selectedId))) patch.selectedId = snap.selectedId;
      if (snap.layers && typeof snap.layers === 'object') {
        patch.layers = {};
        for (const k of Object.keys(store.get().layers)) if (k in snap.layers) patch.layers[k] = !!snap.layers[k];
      }
      if (snap.mouth && typeof snap.mouth === 'object') {
        const findings = {};
        for (const p of MOUTH_PARTS) { const l = Array.isArray(snap.mouth[p.id]) ? snap.mouth[p.id].filter((x) => MOUTH_ISSUES[x]) : []; if (l.length) findings[p.id] = l; }
        if (JSON.stringify(findings) !== JSON.stringify(store.get().mouth.findings)) patch.mouth = { ...store.get().mouth, findings };
      }
      if (/^\d{4}-\d{2}-\d{2}$/.test(snap.gumExam || '')) snap = { ...snap, profile: { ...snap.profile, gumExam: snap.gumExam } };
      if (snap.profile && typeof snap.profile === 'object') {
        patch.profile = { ...store.get().profile, ...snap.profile };
        if ('archWidth' in snap.profile) patch.profile.archWidth = clamp(snap.profile.archWidth, 0.5, 2.0, 1);
        if ('archDepth' in snap.profile) patch.profile.archDepth = clamp(snap.profile.archDepth, 0.5, 2.0, 1);
      }
      if (snap.visits && Array.isArray(snap.visits)) {
        patch.visits = snap.visits.map((v, idx) => {
          if (typeof v === 'string') return { id: idx + 1, label: v };
          return { id: idx + 1, ...v };
        });
      }
      if (snap.treatments && Array.isArray(snap.treatments)) {
        patch.treatments = snap.treatments.filter((t) => t && typeof t === 'object' && VALID_TREATMENT_TYPES.has(t.type) && !t.demo);
        // a treatment that is only being shown stays until the player drops it
        patch.treatments.push(...store.get().treatments.filter((t) => t.demo));
      }
      if (patch.visits || patch.treatments) {
        patch.visits = coverOrtho(patch.visits ?? store.get().visits, patch.treatments ?? store.get().treatments);
      }
      const visitsLen = (patch.visits ?? store.get().visits).length;
      const visitNow = 'currentVisit' in snap ? Math.round(Number(snap.currentVisit) || 0) : store.get().currentVisit;
      patch.currentVisit = clamp(visitNow, 0, visitsLen, 0);
      if (snap.teeth && typeof snap.teeth === 'object') {
        patch.teeth = {};
        const curTeeth = store.get().teeth;
        for (const [fdi, t] of Object.entries(snap.teeth)) {
          if (!FDI_LIST.includes(+fdi) || !t) continue;
          patch.teeth[fdi] = sanitizeToothPatch(t, curTeeth[fdi]);
        }
      }
      store.set(patch);
      return true;
    },
  };
  return actions;
}
