// Gum problems and gum treatments: what each does to the state of a tooth. The pictures of it
// (blood, probe, cleaning tip, graft, stitches) are in gumVisuals.js.
const UPPER = [18, 17, 16, 15, 14, 13, 12, 11, 21, 22, 23, 24, 25, 26, 27, 28];
const LOWER = [48, 47, 46, 45, 44, 43, 42, 41, 31, 32, 33, 34, 35, 36, 37, 38];

const CARE = new Set(['scaling', 'deepClean', 'gumGraft', 'flapSurgery']);
export const isGumCare = (tr) => CARE.has(tr?.type);

// Shown in the explainer, labelled as an example, when nothing is charted for this patient.
const EXAMPLE = {
  scaling: { calculus: 0.7, inflammation: 0.7, bleeding: 0.35 },
  deepClean: { calculus: 1, inflammation: 0.9, bleeding: 0.6, pocket: 6, boneLoss: 2 },
  flapSurgery: { calculus: 1, inflammation: 0.9, bleeding: 0.6, pocket: 7, boneLoss: 3 },
  gumGraft: { recession: 3.2 },
};
// Gum disease left alone, from healthy to loose teeth (the guide's steps go from one to the next).
export const GUM_STAGES = [
  { calculus: 0, inflammation: 0, bleeding: 0, pocket: 0, recession: 0, boneLoss: 0 },
  { calculus: 0.65, inflammation: 0.1, bleeding: 0, pocket: 0, recession: 0, boneLoss: 0 },
  { calculus: 0.7, inflammation: 0.95, bleeding: 0.7, pocket: 0, recession: 0, boneLoss: 0 },
  { calculus: 1, inflammation: 1, bleeding: 0.8, pocket: 5, recession: 0.6, boneLoss: 1.2 },
  { calculus: 1, inflammation: 0.9, bleeding: 0.6, pocket: 6, recession: 1.8, boneLoss: 4 },
];
export const LOOSE = [42, 41, 31, 32]; // the teeth that move in the last step

const clamp01 = (v) => Math.min(1, Math.max(0, v));
const has = (state, f) => state.teeth?.[f]?.present !== false;
const jaws = (tr) => [...(!tr.arches?.length || tr.arches.includes('upper') ? UPPER : []), ...(!tr.arches?.length || tr.arches.includes('lower') ? LOWER : [])];

// The teeth a gum treatment is for, in the order they stand in the jaw.
export function careTeeth(state, tr) {
  const own = (tr.teeth || []).map(Number);
  if (own.length) return [...UPPER, ...LOWER].filter((f) => own.includes(f) && has(state, f));
  const all = jaws(tr).filter((f) => has(state, f));
  if (tr.type !== 'gumGraft') return all;
  const bare = all.filter((f) => state.teeth[f].recession >= 1);
  return bare.length ? bare : [tr.arches?.length === 1 && tr.arches[0] === 'upper' ? 13 : 43].filter((f) => has(state, f));
}

const sore = (t) => t.calculus > 0.05 || t.inflammation > 0.05 || t.bleeding > 0 || t.pocket >= 4 || t.pus;
// Is anything charted that this treatment is for?
export const gumsCharted = (state, tr) => careTeeth(state, tr).some((f) => (tr.type === 'gumGraft' ? state.teeth[f].recession >= 1 : sore(state.teeth[f])));

const tartarCharted = (state, tr) => careTeeth(state, tr).some((f) => state.teeth[f].calculus > 0.05);

// The tooth to look at closely: the deepest pocket (or barest root), otherwise a front tooth.
export function focusTooth(state, tr) {
  const list = careTeeth(state, tr), key = tr.type === 'gumGraft' ? 'recession' : 'pocket';
  let best = null, most = 0;
  for (const f of list) { const v = state.teeth[f][key] || 0; if (v > most) { most = v; best = f; } }
  if (best) return best;
  return [11, 41, 13, 43].find((f) => list.includes(f)) ?? list[0] ?? (tr.arches?.length === 1 && tr.arches[0] === 'lower' ? 41 : 11);
}

// 0..1 for each tooth in turn while `k` runs 0..1 over `n` teeth.
export const inTurn = (k, i, n) => clamp01(k * n - i);

// Bleeding when touched is how an inflamed gum shows: a gum chart alone also colours the gum.
export function gumLook(t) {
  if (t.bleeding > 0) t.inflammation = Math.max(t.inflammation || 0, 0.35 + 0.5 * t.bleeding);
}

// Changes tooth state `t` by one gum treatment that counts now.
export function applyGumCare(t, state, tr, fdi) {
  const list = careTeeth(state, tr);
  if (!list.includes(fdi)) return;
  const pv = state.preview?.id === tr.id ? state.preview : null;
  // A gum chart says how the gums are now, so earlier work does not wipe its readings.
  if (!pv && tr.status === 'completed' && state.profile?.gumExam) { t.calculus = 0; return; }
  if (pv?.example) Object.assign(t, EXAMPLE[tr.type]);
  else if (pv && tr.type !== 'gumGraft') {
    // a gum chart has no tartar in it, so some is drawn where the gum is sore (the step says so)
    const ill = sore(state.teeth[fdi]);
    if (!tartarCharted(state, tr)) t.calculus = Math.max(t.calculus || 0, ill ? 0.8 : tr.type === 'scaling' ? 0.4 : 0);
    if (ill) { t.inflammation = Math.max(t.inflammation || 0, 0.6); t.bleeding = Math.max(t.bleeding || 0, 0.35); }
  }
  const heal = pv ? pv.heal ?? 0 : 1;
  if (tr.type === 'gumGraft') { t.recession *= 1 - heal; return; }
  // tooth by tooth, the upper jaw first
  const clean = pv ? inTurn(pv.clean ?? 0, list.indexOf(fdi), list.length) : 1;
  t.calculus *= 1 - clean;
  t.inflammation *= 1 - heal;
  t.bleeding *= 1 - heal;
  t.pus = !!t.pus && heal < 0.5;
  if (tr.type !== 'scaling' && t.pocket > 3) t.pocket += (3 - t.pocket) * heal;
  t.flap = pv?.open || 0; // the gum folded back
}

// Extra sentence with this patient's own numbers.
export function gumNote(state, tr, visual) {
  const f = focusTooth(state, tr), t = state.teeth[f];
  if (visual === 'probe_pocket' && t?.pocket >= 4) return ` Deepest in your mouth: ${t.pocket} mm, at tooth ${f}.`;
  if (visual === 'show_gums' && !tartarCharted(state, tr)) return ' The tartar here is drawn as an example.';
  if (visual === 'show_root' && t?.recession >= 1) return ` Here ${t.recession} mm of the root is showing.`;
  return '';
}
