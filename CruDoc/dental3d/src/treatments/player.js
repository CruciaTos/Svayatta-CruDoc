import { TREATMENTS, GUIDES, MATERIALS } from '../data/treatments.js';
import { createAnimationRunner, TRAYS, FLAP, LENGTH } from './animations.js';
import { isOrtho, outOfLine, orthoKind, tieColour } from './effective.js';
import { viewOf } from './plan.js';
import { isMouthCare, mouthFrame, seenAt, viewFor } from './mouthCare.js';
import { isGumCare, gumsCharted, gumNote, careTeeth, focusTooth, GUM_STAGES } from './gumCare.js';

// Plays a treatment step by step on the 3D teeth. It draws no controls itself: ui/studio.js does, and hears
// through onChange (another treatment, step or kind) and onTick (time passed).
export const DEMO = 'demo'; // the id of a treatment shown without being in the plan

// Visuals that show the finished work: from the first of these onward the treatment counts as done.
// Each entry is how that step STARTS; its animation takes it from there.
const RESULT = {
  polish: {}, seat_crown: {}, seat_veneer: {}, seat_bridge: {}, place_fixture: {}, osseointegrate: {}, place_abutment: {},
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

// What is drawn, labelled as an example, on a tooth that does not have the problem this treatment is for.
function problemFor(tr, state) {
  const teeth = (tr.teeth || []).map(Number), t = teeth.length ? state.teeth[teeth[0]] : null;
  if (!t) return null;
  const has = (...types) => (t.conditions || []).some((c) => types.includes(c.type));
  switch (tr.type) {
    case 'filling': return has('caries') ? null : { teeth, is: { conditions: [{ type: 'caries', surfaces: tr.surfaces?.length ? tr.surfaces : ['O'] }] } };
    case 'rct': return has('abscess', 'caries') ? null : { teeth, is: { conditions: [{ type: 'caries', surfaces: ['O'] }, { type: 'abscess' }] } };
    case 'bonding': return t.chip > 0 || t.wear > 0 ? null : { teeth, is: { chip: 0.8 } };
    case 'veneer': return t.stain > 0 || t.chip > 0 || t.shade ? null : { teeth, is: { stain: 0.7 } };
    case 'implant': return t.present === false ? null : { teeth, is: { present: false } };
    case 'bridge': {
      const gap = teeth.slice(1, -1).filter((f) => state.teeth[f]?.present !== false);
      return gap.length ? { teeth: gap, is: { present: false } } : null;
    }
    default: return null;
  }
}

export function createPlayer({ store, registry, stage, cameraRig, gums, visuals, appearance }) {
  const clock = { t: 0, held: false };
  let tr = null, def = null, steps = [], lens = [], idx = 0;
  let open = false, run = false, speed = 1;
  let example = false, problem = null;
  let kind = null, ties = 'mix'; // braces or aligners: the kind being shown (the plan keeps its own)
  let alone = false; // just taken out of the plan: it plays on as a demo
  let kept = null; // the treatment as planned, while another material is being shown
  let before = null; // how the picture was
  const heard = { change: new Set(), tick: new Set() };
  const tell = (what) => { for (const fn of heard[what]) fn(); };

  // before the runner's own: the clock moves first, then what follows it
  stage.addTicker((dt) => {
    if (!open || !run) return false;
    clock.t += dt * 1000 * speed;
    if (clock.t >= lens[idx]) {
      if (idx < steps.length - 1 && api.auto) runStep(idx + 1);
      else { clock.t = lens[idx]; run = false; clock.held = true; tell('tick'); tell('change'); return false; }
    }
    tell('tick');
    return true;
  });
  const runner = createAnimationRunner({ stage, registry, store, gums, cameraRig, appearance, visuals, clock });

  const stepsOf = (d) => d.steps.filter((st) => !st.only || st.only === kind);
  const target = () => (isGumCare(tr) && focusTooth(store.get(), tr)) || tr.teeth?.[0] || (tr.arches?.includes('lower') && !tr.arches.includes('upper') ? 31 : 11);
  const words = (i) => (steps[i].by?.[kind] || steps[i].text) + (!example && isGumCare(tr) ? gumNote(store.get(), tr, steps[i].visual) : '')
    + (example && !i ? ` This is an example, not your own ${isMouthCare(tr) ? 'mouth' : isOrtho(tr) ? 'teeth' : problem ? 'tooth' : 'gums'}.` : '');
  // moving and reading go on at the same time
  const lengthOf = (i) => Math.max(3500, (LENGTH[steps[i].visual] || 0) + 900, 1400 + 50 * words(i).length);
  const settle = () => { steps = stepsOf(def); lens = steps.map((_, i) => lengthOf(i)); };

  const frameAt = (i, k) => (isMouthCare(tr) ? { mouth: mouthFrame(steps[i].visual, k, tr, store.get().mouth.findings) } : {});
  function previewFor(i) {
    let spec = null;
    for (let k = 0; k <= i; k++) spec = RESULT[steps[k].visual] || spec;
    return {
      id: tr.id, on: !!spec, ...(example && !problem ? { example } : {}), ...(problem ? { problem } : {}), ...(isOrtho(tr) ? { kind, ties } : {}), ...(spec || {}),
      ...frameAt(i, 0), ...(tr.type === 'flapSurgery' && steps[i].visual === 'gums_heal' ? { stitch: 1 } : {}),
    };
  }

  // Back to the patient's state, then earlier steps jump to their end and this one moves.
  function runStep(i, still = false) {
    if (i < 0 || i >= steps.length) return;
    idx = i;
    clock.t = 0;
    runner.reset();
    store.set({ preview: previewFor(i) });
    const base = { treatment: tr, targetFdi: target() };
    for (let k = 0; k < i; k++) runner.runVisual({ ...base, visual: steps[k].visual, instant: true });
    runner.runVisual({ ...base, visual: steps[i].visual, still });
    tell('change');
    stage.invalidate();
  }

  const show = (patch) => { const cur = store.get().preview; if (cur) store.set({ preview: { ...cur, ...patch, quick: false } }); };
  const hold = (v) => { run = !v; clock.held = v; stage.invalidate(); };
  // everything is measured in the time of all steps together
  const total = () => lens.reduce((a, b) => a + b, 0);
  const past = () => lens.slice(0, idx).reduce((a, b) => a + b, 0) + Math.min(clock.t, lens[idx] || 0);

  const planAgain = () => { const k = kept; kept = null; if (k) store.set({ treatments: store.get().treatments.map((t) => (t.id === k.id ? k : t)) }); };

  function start(next, guide) {
    const s = store.get();
    if (open) { runner.reset(); tr = next; planAgain(); next = store.get().treatments.find((t) => t.id === next.id) || next; }
    else {
      before = { mode: s.mode, layers: { ...s.layers }, jawOpen: s.jawOpen, gumStyle: s.gumStyle, owed: !!cameraRig.autoHidUpper, at: stage.camera.position.clone(), to: stage.controls.target.clone() };
    }
    runner.setBaselineMode(before.mode);
    tr = next;
    def = guide || TREATMENTS.find((t) => t.id === tr.type);
    kind = isOrtho(tr) ? orthoKind({ ...s, preview: null }, tr) : null;
    ties = tieColour({ ...s, preview: null }, tr);
    problem = guide ? null : problemFor(tr, s);
    example = !!guide || !!problem || (isOrtho(tr) && !outOfLine(s, tr)) || (isGumCare(tr) && !gumsCharted(s, tr)) || (isMouthCare(tr) && !seenAt(tr, s.mouth.findings).length);
    open = true;
    settle();
    const { above, hide } = viewOf(tr);
    cameraRig.above = above;
    if (isMouthCare(tr)) store.set({ mode: 'pbr', gumStyle: 'solid', layers: { ...before.layers, gums: true, upper: true, lower: true } });
    else store.set({ layers: { ...before.layers, ...(hide ? { [hide]: false } : {}) }, ...(soft ? { mode: before.mode, gumStyle: before.gumStyle, jawOpen: before.jawOpen } : {}) });
    soft = isMouthCare(tr);
    const fdi = target();
    if (isMouthCare(tr)) cameraRig.look(viewFor(tr), 500);
    else if (tr.teeth?.length && !isGumCare(tr)) cameraRig.flyTo(`tooth_${fdi}`, 500); else cameraRig.preset('front', 500);
    hold(false);
    runStep(0);
    return true;
  }

  const dropDemo = () => { const l = store.get().treatments; if (l.some((t) => t.id === DEMO)) store.set({ treatments: l.filter((t) => t.id !== DEMO) }); };
  const able = (t) => !isGumCare(t) || careTeeth(store.get(), t).length > 0; // a tooth must be there to show it on

  let soft = false; // the last one shown was on the soft parts, which need the plain look
  const api = {
    auto: true, // one step after the other; the tests step by hand
    onChange: (fn) => heard.change.add(fn),
    onTick: (fn) => heard.tick.add(fn),

    // a treatment in the snapshot, or 'learn:<guide>'
    play(id) {
      const guide = GUIDES.find((g) => `learn:${g.id}` === id);
      const t = guide ? { id, type: guide.id, arches: ['upper', 'lower'] } : (store.get().treatments || []).find((x) => x.id === id);
      if (!t || (!guide && !TREATMENTS.some((x) => x.id === t.type)) || !able(t)) return false;
      if (id !== DEMO && open && tr.id === DEMO) { runner.reset(); tr = t; dropDemo(); }
      return start(t, guide);
    },
    // a treatment that is not in the plan, only to show it: { type, teeth | arches, material?, surfaces? }
    demo(what) {
      const t = { teeth: [], ...what, id: DEMO, status: 'planned', visit: 999, demo: true };
      if (!able(t)) return false;
      if (open) runner.reset();
      tr = t; // before the store tells: the one shown until now may be the demo that goes
      store.set({ preview: null, treatments: [...store.get().treatments.filter((x) => x.id !== DEMO), t] });
      return start(t);
    },
    // it is about to be taken out of the plan: the picture goes on, only as a demo
    detach() {
      if (!open || tr.id === DEMO || tr.id.startsWith('learn:')) return;
      alone = true;
      kept = null;
      tr = { ...tr, id: DEMO, status: 'planned', visit: 999, demo: true };
      store.set({ treatments: [...store.get().treatments.filter((t) => t.id !== DEMO), tr] });
      show({ id: DEMO });
    },
    next() { if (open && idx < steps.length - 1) { hold(false); runStep(idx + 1); } },
    prev() { if (open && idx > 0) { hold(false); runStep(idx - 1); } },
    go(i) { if (open) { hold(false); runStep(i); } },
    toggle() {
      if (!open) return;
      if (!run && idx === steps.length - 1 && clock.t >= lens[idx]) { hold(false); return runStep(0); }
      hold(run);
      tell('change');
    },
    // 0..1 of the whole treatment; it stays there
    seek(f) {
      if (!open) return;
      let t = Math.min(0.9999, Math.max(0, f)) * total(), i = 0;
      while (i < steps.length - 1 && t >= lens[i]) t -= lens[i++];
      hold(true);
      if (i !== idx || (t < clock.t && runner.ended)) runStep(i, i === idx);
      clock.t = t;
      stage.invalidate();
      tell('tick');
    },
    setSpeed(v) { speed = v; tell('change'); },
    setKind(k) {
      if (!open || k === kind || !def.materials?.includes(k)) return;
      if (!isOrtho(tr)) { // the crown or filling itself changes: shown again from this step
        const t = { ...tr, material: k };
        kept ||= tr;
        runner.reset();
        tr = t;
        store.set({ preview: null, treatments: store.get().treatments.map((x) => (x.id === t.id ? t : x)) });
        return runStep(idx, true);
      }
      const visual = steps[idx].visual, was = steps.length;
      kind = k;
      settle();
      const at = steps.findIndex((st) => st.visual === visual);
      if (steps.length === was) { show({ kind }); tell('change'); } else runStep(at >= 0 ? at : Math.max(0, idx - 1));
    },
    setTies(k) {
      ties = k;
      show({ ties });
      // kept with the treatment, so the colour stays the one the patient picked
      store.set({ treatments: store.get().treatments.map((t) => (t.id === tr.id ? { ...t, options: { ...t.options, ties: k } } : t)) });
      tell('change');
    },
    // `stay`: the camera is left where it is, for whoever moves it next
    close({ stay = false } = {}) {
      if (!open) return;
      open = run = false;
      cameraRig.above = 0;
      runner.reset();
      const b = before;
      store.set({ preview: null, mode: b.mode, layers: b.layers, jawOpen: b.jawOpen, ...(soft ? { gumStyle: b.gumStyle } : {}) });
      soft = false;
      planAgain();
      dropDemo();
      cameraRig.autoHidUpper = b.owed; // the Lower view still owes the upper jaw
      if (!stay) {
        cameraRig.cancelFlight();
        stage.controls.target.copy(b.to);
        stage.camera.position.copy(b.at);
        stage.camera.lookAt(b.to);
        stage.controls.update();
      }
      appearance.refresh();
      visuals.rebuild();
      stage.invalidate();
      tr = def = null; steps = []; lens = []; idx = 0; example = false; problem = null;
      tell('change');
    },
    // the view the patient's mouth had, for the menu while a treatment plays
    get before() { return before; },
    get isPlaying() { return open; },
    get running() { return run; },
    get currentStep() { return idx; },
    get currentTreatment() { return tr; },
    get steps() { return steps.map((st, i) => ({ title: st.title, text: words(i) })); },
    get kinds() { return (def?.materials || []).filter((k) => MATERIALS[k] && k !== 'guttaPercha'); },
    get kind() { return isOrtho(tr) ? kind : tr?.material || def?.materials?.[0] || null; },
    get ties() { return ties; },
    get speed() { return speed; },
    get example() { return example; },
    get at() { const t = total(); return t ? past() / t : 0; },
    get left() { return total() - past(); }, // ms
    get waiting() { return runner.busy; }, // something of this step has still to move (tests)
    get stepLength() { return lens[idx]; },
    get clock() { return clock; },
  };

  // The treatment went out of the plan while its steps were showing, or came back from the app under its own id.
  store.subscribe((s, changed) => {
    if (!open || !changed.has('treatments') || tr.id.startsWith('learn:')) return;
    const same = (a, b) => JSON.stringify([a.type, a.teeth || [], a.arches || [], a.site]) === JSON.stringify([b.type, b.teeth || [], b.arches || [], b.site]);
    const here = s.treatments.some((t) => t.id === tr.id), twin = s.treatments.find((t) => t.id !== tr.id && t.status !== 'completed' && same(t, tr));
    if (!twin) alone = false;
    // a demo that was put in the plan goes on as that treatment
    if (here && (tr.id !== DEMO || !twin || alone)) return;
    if (!twin) return api.close();
    tr = twin;
    kept = null;
    show({ id: twin.id });
    dropDemo();
    tell('change');
  });
  return api;
}
