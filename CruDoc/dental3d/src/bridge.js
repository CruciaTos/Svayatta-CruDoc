// window.App3DBridge: the contract with the Flutter host (and the test harness).
// Inbound = methods below. Outbound = events sent three ways:
//   flutter_inappwebview handler 'dental3d', parent.postMessage, window 'app3d' CustomEvent.
import { ALL_FDI } from './state/schema.js';
import { readModel, fitMarks, fitPhotos } from './fit/solve.js';
import { readScan, fitSurface } from './fit/surface.js';

export function createBridge({ store, actions, registry, onFrame }) {
  let resolveReady;
  const ready = new Promise((r) => { resolveReady = r; });

  function emit(type, payload) {
    const packet = { type, ts: Date.now(), payload };
    try { window.flutter_inappwebview?.callHandler('dental3d', packet); } catch { /* host not ready */ }
    try { if (window.parent && window.parent !== window) window.parent.postMessage(packet, '*'); } catch { /* ignore */ }
    window.dispatchEvent(new CustomEvent('app3d', { detail: packet }));
  }

  const partPayload = (id) => {
    if (!id) return { nodeId: null, fdi: null, displayName: null, category: null, status: null };
    const part = registry.parts.get(id);
    const t = part.fdi ? store.get().teeth[part.fdi] : null;
    return {
      nodeId: id, fdi: part.fdi ?? null, displayName: part.displayName, category: part.category,
      status: t ? t.status : part.statusFlags?.status ?? 'normal',
    };
  };

  let last = store.get();
  let hoverTimer = 0, hoverPending = false, stateTimer = 0;
  store.subscribe((s, changed) => {
    if (changed.has('selectedId') || (changed.has('teeth') && s.selectedId)) {
      if (last.selectedId !== s.selectedId || changed.has('teeth')) emit('PART_SELECTED', partPayload(s.selectedId));
    }
    if (changed.has('hoveredId') && !hoverTimer) {
      emit('PART_HOVERED', partPayload(s.hoveredId));
      hoverTimer = setTimeout(() => {
        hoverTimer = 0;
        if (hoverPending) { hoverPending = false; emit('PART_HOVERED', partPayload(store.get().hoveredId)); }
      }, 120);
    } else if (changed.has('hoveredId')) hoverPending = true;
    const real = [...changed].some((k) => k !== 'hoveredId' && k !== 'preview'); // the explainer's own frames are not part of the state
    if (real && !stateTimer) {
      stateTimer = setTimeout(() => { stateTimer = 0; emit('STATE_UPDATED', { ...store.snapshot(), persist: actions.getPersist() }); }, 80);
    }
    last = s;
  });

  const bridge = {
    ready,
    selectPart: (id) => actions.select(id ?? null, { fly: true }),
    setPartStatus: (id, status, hex) => actions.setPartStatus(id, status, hex),
    setExplode: (f) => actions.setExplode(f),
    setMode: (m) => actions.setMode(m),
    applyStateSnapshot: (s) => actions.applyStateSnapshot(s),
    loadPreset: (n) => actions.loadPreset(n),
    playExplainer: (id) => actions.playExplainer?.(id),
    closeExplainer: () => actions.closeExplainer?.(),
    resetCamera: () => actions.resetCamera(),
    zoom: (f) => actions.zoom(f),
    setCameraPreset: (n) => actions.setCameraPreset(n),
    setJawOpen: (f) => actions.setJawOpen(f),
    setLayer: (n, b) => actions.setLayer(n, b),
    setGumStyle: (n) => actions.setGumStyle(n),
    // the app's own colours, so the 3D view belongs to the screen around it
    setTheme: (t) => {
      const css = document.documentElement.style;
      for (const k of ['ink', 'soft', 'panel', 'inset', 'line', 'sel', 'accent', 'accentText', 'tint', 'bad', 'mid', 'ok', 'stop', 'top', 'bottom']) {
        if (/^#[0-9a-f]{6}$/i.test(t?.[k] || '')) css.setProperty(`--${k}`, t[k]);
      }
      if (/^#[0-9a-f]{6}$/i.test(t?.panel || '')) {
        const dark = parseInt(t.panel.slice(3, 5), 16) < 128;
        document.documentElement.classList.toggle('dark', dark);
        css.colorScheme = dark ? 'dark' : 'light';
      }
      onFrame?.(null);
    },
    // Full screen in the app: { own, top, bottom, edit, title, choose, lite }. own: the page draws the back button;
    // top, bottom: px of the status bar and the home bar; edit: this person may change the chart; title: the visit
    // changes are saved in; choose: there are visits to pick from; lite: a slow phone.
    setFrame: (f) => onFrame?.(f || {}),
    // Match the mouth to a patient. from: { source:'cbct', marks } | { source:'scan', marks, scan:{upper,lower}|{both} } |
    // { source:'photos', photos }, plus missing:[fdi]. Scans are { positions, index? } in mm. Resolves to { ok, warnings, quality } or { ok:false, error }.
    fitPatient: async (from) => {
      try {
        const model = readModel(registry), missing = (from?.missing || []).map(Number);
        const scan = from?.scan && Object.fromEntries(Object.entries(from.scan).filter(([, v]) => v).map(([k, v]) => [k, readScan(v.geometry ? v : v.positions, v.index)]));
        const r = from?.source === 'photos' ? fitPhotos(model, from.photos || {}, missing)
          : scan ? await fitSurface(registry, model, from.marks || {}, scan, missing, { onStep: from.onStep })
            : fitMarks(model, from?.marks || {}, missing);
        if (r.error) return { ok: false, error: r.error };
        const check = [...new Set(r.warnings.map((w) => w.fdi))];
        r.snapshot.profile.fitted = { from: from.source, on: new Date().toISOString().slice(0, 10), ...(check.length ? { check } : {}) };
        actions.applyStateSnapshot(r.snapshot);
        return { ok: true, warnings: r.warnings, quality: r.quality || null, fitted: Object.keys(r.poses).map(Number) };
      } catch (e) { return { ok: false, error: String(e?.message || e) }; }
    },
    // Back to the average mouth; findings and treatments stay.
    clearFit: () => actions.applyStateSnapshot({
      profile: { archWidth: 1, archDepth: 1, fitted: null },
      teeth: Object.fromEntries(ALL_FDI.map((f) => [f, { shift: { md: 0, bl: 0, v: 0 }, rotate: { tip: 0, torque: 0, spin: 0 }, scale: { w: 1, h: 1 } }])),
    }),
    setQuality: (q) => actions.setQuality(q),
    getState: () => store.snapshot(),
    getPersist: () => actions.getPersist(),
    emit,
  };
  window.App3DBridge = bridge;
  return { bridge, markReady() { resolveReady(true); emit('READY', { parts: registry.map.size }); } };
}
