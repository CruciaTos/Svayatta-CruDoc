import { h, icon } from '../ui/dom.js';
import { TREATMENTS, GUIDES, MATERIALS, TIES } from '../data/treatments.js';
import { createAnimationRunner, TRAYS, FLAP } from './animations.js';
import { isOrtho, outOfLine, orthoKind, tieColour } from './effective.js';
import { isGumCare, gumsCharted, gumNote, careTeeth, focusTooth, GUM_STAGES } from './gumCare.js';

export function createPlayer({ store, actions, registry, stage, cameraRig, gums, explode, visuals, appearance }) {
  const el = h('div', { class: 'explainer-card', role: 'region', 'aria-label': 'Treatment explainer' });
  el.hidden = true;

  const runner = createAnimationRunner({ stage, registry, store, gums, cameraRig, appearance, visuals });

  let curTreatment = null;
  let curDef = null;
  let curSteps = [];
  let curStepIdx = 0;
  let baselineMode = null;
  let baselineLayers = null;
  let baselineJaw = 0;
  let baselineAutoHid = false;
  let baselineCamPos = null;
  let baselineControlsTarget = null;
  let playing = false;
  let example = false; // shown on an example: this patient's tooth positions or gums are not known
  let kind = null; // braces or aligners: the kind being shown (the plan keeps its own)
  let ties = 'mix';

  // UI elements
  const badge = h('span', { class: 'explainer-badge mono' });
  const title = h('h4', { class: 'explainer-title' });
  const closeBtn = h('button', {
    type: 'button',
    class: 'explainer-close',
    'aria-label': 'Close explainer',
    onclick: () => close(),
  }, icon('close', 16));

  const hdr = h('div', { class: 'explainer-hdr' },
    h('div', { class: 'explainer-hdr-left' }, badge, title),
    closeBtn
  );

  const text = h('p', { class: 'explainer-text' });

  const dots = h('div', { class: 'explainer-dots' });
  const prevBtn = h('button', {
    type: 'button',
    class: 'pill-btn explainer-btn',
    onclick: () => prev(),
  }, 'Back');

  const nextBtn = h('button', {
    type: 'button',
    class: 'pill-btn on explainer-btn',
    onclick: () => next(),
  }, 'Next');

  const nav = h('div', { class: 'explainer-nav' },
    dots,
    h('div', { class: 'explainer-btns' }, prevBtn, nextBtn)
  );

  // braces and aligners: compare the kinds, and try colours for the ties
  const kinds = h('div', { class: 'chips explainer-kinds', role: 'group', 'aria-label': 'Type' });
  const swatches = h('div', { class: 'explainer-ties', role: 'group', 'aria-label': 'Tie colour' });
  const SHORT = { bracesMetal: 'Metal', bracesCeramic: 'Ceramic', bracesColour: 'Coloured', alignClear: 'Clear trays', alignButtons: 'With buttons' };
  function syncKinds() {
    const list = isOrtho(curTreatment) ? curDef.materials : [];
    kinds.hidden = !list.length;
    kinds.replaceChildren(...list.map((k) => h('button', { type: 'button', class: `chip${k === kind ? ' on' : ''}`, 'aria-pressed': String(k === kind), 'aria-label': MATERIALS[k].label, onclick: () => setKind(k) }, SHORT[k])));
    swatches.hidden = kind !== 'bracesColour';
    if (!swatches.hidden) {
      swatches.replaceChildren(...Object.entries(TIES).map(([k, t]) => h('button', {
        type: 'button', class: `tie-dot${k === ties ? ' on' : ''}`, title: t.label, 'aria-label': `${t.label} ties`, 'aria-pressed': String(k === ties), onclick: () => setTies(k),
      }, h('span', { style: `background:${t.color || `conic-gradient(${Object.values(TIES).map((x) => x.color).filter(Boolean).join(',')})`}` }))));
    }
  }
  const stepsOf = (def) => def.steps.filter((st) => !st.only || st.only === kind);
  const show = (patch) => { const cur = store.get().preview; if (cur) store.set({ preview: { ...cur, ...patch, quick: false } }); };
  function setKind(k) {
    if (k === kind) return;
    const visual = curSteps[curStepIdx].visual, was = curSteps.length;
    kind = k;
    curSteps = stepsOf(curDef);
    const at = curSteps.findIndex((st) => st.visual === visual);
    if (curSteps.length === was) { syncUI(); show({ kind }); } else runStep(at >= 0 ? at : Math.max(0, curStepIdx - 1));
  }
  function setTies(k) {
    ties = k;
    syncUI();
    show({ ties });
    // kept with the treatment, so the colour stays the one the patient picked
    actions.applyStateSnapshot({ treatments: store.get().treatments.map((t) => (t.id === curTreatment.id ? { ...t, options: { ...t.options, ties: k } } : t)) });
  }

  el.append(hdr, text, kinds, swatches, nav);

  function syncUI() {
    if (!curTreatment || !curSteps.length) return;
    const step = curSteps[curStepIdx];
    const total = curSteps.length;

    badge.textContent = `Step ${curStepIdx + 1} of ${total}${example ? ' · Example' : ''}`;
    title.textContent = step.title;
    text.textContent = (step.by?.[kind] || step.text)
      + (!example && isGumCare(curTreatment) ? gumNote(store.get(), curTreatment, step.visual) : '')
      + (example && curStepIdx === 0 ? ` This is an example, not your own ${isOrtho(curTreatment) ? 'teeth' : 'gums'}.` : '');
    syncKinds();

    if (dots.children.length !== total) {
      dots.replaceChildren();
      for (let i = 0; i < total; i++) {
        dots.append(h('span', { class: 'explainer-dot' }));
      }
    }
    for (let i = 0; i < total; i++) {
      dots.children[i]?.classList.toggle('on', i === curStepIdx);
    }

    prevBtn.disabled = curStepIdx === 0;
    nextBtn.textContent = curStepIdx === total - 1 ? 'Done' : 'Next';
    stage.reframe();
  }

  // Visuals that show the finished work: from the first of these onward the treatment counts as done.
  // Each entry is how that step STARTS; its animation takes it from there.
  const RESULT = {
    seat_crown: {}, seat_veneer: {}, seat_bridge: {}, place_fixture: {}, osseointegrate: {}, place_abutment: {},
    heal_socket: {},
    prep_teeth: { progress: 0, put: 0, wire: 0, tie: 0 },
    bond_brackets: { progress: 0, put: 0, wire: 0, tie: 0 },
    place_wire: { progress: 0, wire: 0, tie: 0 },
    add_ties: { progress: 0, tie: 0 },
    align_teeth: { progress: 0 },
    remove_braces: { progress: 1 },
    place_buttons: { progress: 0, buttons: 0 },
    place_retainer: { progress: 1, put: 0, wire: 0, tie: 0, buttons: 0, tray: 1, lift: 1 },
    // gums: how much is cleaned, healed and folded back
    show_gums: {}, probe_pocket: { probe: 0, solidBone: true }, clean_above: { tool: 0 }, clean_below: { tool: 0, solidBone: true }, smooth_root: { clean: 1, tool: 0, solidBone: true },
    flap_open: { open: 0 }, flap_clean: { open: FLAP, tool: 0 }, flap_close: { open: FLAP, clean: 1 }, gums_heal: { clean: 1 },
    show_root: {}, take_graft: { take: 0 }, place_graft: { graft: 0 }, graft_heals: { graft: 1, stitch: 1 },
    gum_healthy: { sick: GUM_STAGES[0] }, gum_plaque: { sick: GUM_STAGES[0] }, gum_swollen: { sick: GUM_STAGES[1] },
    gum_pocket: { sick: GUM_STAGES[2], solidBone: true }, gum_bone: { sick: GUM_STAGES[3], solidBone: true }, gum_loose: { sick: GUM_STAGES[4], solidBone: true },
    place_aligner: { progress: 0, tray: 1 / TRAYS, lift: 1 },
    aligner_moves: { progress: 0, tray: 1 / TRAYS, lift: 0 },
    remove_aligner: { progress: 1, tray: 1, lift: 0 },
  };
  function previewFor(idx) {
    let spec = null;
    for (let i = 0; i <= idx; i++) spec = RESULT[curSteps[i].visual] || spec;
    return {
      id: curTreatment.id, on: !!spec, ...(example ? { example } : {}), ...(isOrtho(curTreatment) ? { kind, ties } : {}), ...(spec || {}),
      ...(curTreatment.type === 'flapSurgery' && curSteps[idx].visual === 'gums_heal' ? { stitch: 1 } : {}),
    };
  }
  const targetOf = () => (isGumCare(curTreatment) && focusTooth(store.get(), curTreatment)) || curTreatment.teeth?.[0] || (curTreatment.arches?.includes('lower') ? 31 : 11);

  // Back to the patient's state, then earlier steps jump to their end and this one animates.
  function runStep(idx) {
    if (idx < 0 || idx >= curSteps.length) return;
    curStepIdx = idx;
    syncUI();
    runner.reset();
    store.set({ preview: previewFor(idx) });
    const base = { treatment: curTreatment, targetFdi: targetOf() };
    for (let i = 0; i < idx; i++) runner.runVisual({ ...base, visual: curSteps[i].visual, instant: true });
    runner.runVisual({ ...base, visual: curSteps[idx].visual });
    stage.invalidate();
  }

  function onKey(e) {
    if (!playing) return;
    if (e.key === 'Escape') close();
    else if (e.key === 'ArrowRight') next();
    else if (e.key === 'ArrowLeft') prev();
    else return;
    e.preventDefault();
  }

  function play(treatmentId) {
    const s = store.get();
    // 'learn:<guide>' explains something that is not a treatment
    const guide = GUIDES.find((g) => `learn:${g.id}` === treatmentId);
    const tr = guide ? { id: treatmentId, type: guide.id, arches: ['upper', 'lower'] } : (s.treatments || []).find((t) => t.id === treatmentId);
    if (!tr) return false;
    const tDef = guide || TREATMENTS.find((t) => t.id === tr.type);
    if (!tDef || !tDef.steps || !tDef.steps.length) return false;

    if (isGumCare(tr) && !careTeeth(s, tr).length) return false; // no tooth there to show it on

    if (playing) {
      runner.reset();
    } else {
      baselineMode = s.mode;
      baselineLayers = { ...s.layers };
      baselineJaw = s.jawOpen;
      baselineAutoHid = !!cameraRig?.autoHidUpper;
      baselineCamPos = stage.camera.position.clone();
      baselineControlsTarget = stage.controls.target.clone();
      window.addEventListener('keydown', onKey);
    }
    runner.setBaselineMode(baselineMode);

    curTreatment = tr;
    curDef = tDef;
    kind = isOrtho(tr) ? orthoKind({ ...s, preview: null }, tr) : null;
    ties = tieColour({ ...s, preview: null }, tr);
    curSteps = stepsOf(tDef);
    curStepIdx = 0;
    playing = true;
    example = !!guide || (isOrtho(tr) && !outOfLine(s, tr)) || (isGumCare(tr) && !gumsCharted(s, tr));
    if (tr.type === 'boneGraft') store.set({ layers: { bone: true } });

    // Phones: the bottom sheet would sit on top of the card, so fold it away.
    document.getElementById('app')?.classList.remove('sheet-open');
    document.querySelector('.sheet-handle')?.setAttribute('aria-expanded', 'false');

    el.hidden = false;
    el.parentElement?.classList.add('explaining');
    syncUI(); // sizes the card, so the first flight frames the teeth above it
    const fdi = targetOf();
    const nodeId = tr.teeth?.length ? `tooth_${fdi}` : null;
    if (nodeId && cameraRig && !isGumCare(tr)) cameraRig.flyTo(nodeId, 500);
    else cameraRig?.preset('front', 500);

    runStep(0);
    return true;
  }

  function next() {
    if (!playing) return;
    if (curStepIdx < curSteps.length - 1) runStep(curStepIdx + 1);
    else close();
  }

  function prev() {
    if (!playing || curStepIdx <= 0) return;
    runStep(curStepIdx - 1);
  }

  function close() {
    if (!playing) return;
    playing = false;
    window.removeEventListener('keydown', onKey);
    runner.reset();
    store.set({ preview: null, mode: baselineMode, layers: baselineLayers, jawOpen: baselineJaw });
    if (cameraRig) cameraRig.autoHidUpper = baselineAutoHid; // the Lower view still owes the upper jaw
    if (baselineCamPos && baselineControlsTarget) {
      cameraRig?.cancelFlight?.();
      stage.controls.target.copy(baselineControlsTarget);
      stage.camera.position.copy(baselineCamPos);
      stage.camera.lookAt(baselineControlsTarget);
      stage.controls.update();
    }
    appearance.refresh();
    visuals.rebuild();
    stage.invalidate();

    curTreatment = null;
    curDef = null;
    curSteps = [];
    curStepIdx = 0;
    el.hidden = true;
    el.parentElement?.classList.remove('explaining');
    stage.reframe();
  }

  // The treatment was removed while its steps were showing.
  store.subscribe((s, changed) => {
    if (playing && changed.has('treatments') && !curTreatment?.id.startsWith('learn:') && !(s.treatments || []).some((t) => t.id === curTreatment?.id)) close();
  });

  return {
    el,
    play,
    next,
    prev,
    close,
    get isPlaying() { return playing; },
    get currentStep() { return curStepIdx; },
    get currentTreatment() { return curTreatment; },
  };
}
