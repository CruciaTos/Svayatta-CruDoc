// The whole plan, played from today to the finished mouth: one step for each treatment.
import { TREATMENTS } from '../data/treatments.js';
import { isOrtho, outOfLine } from './effective.js';
import { mouthPart } from '../data/mouth.js';

const info = (t) => TREATMENTS.find((x) => x.id === t.type);
export const isDone = (t) => t.status === 'completed';
// The app's own name for it when it has one ("Zirconia crown").
export const nameOf = (t) => t.name || info(t)?.label || t.type;
export function whereOf(t) {
  if (t.site) return mouthPart(t.site)?.name || '';
  const n = (t.teeth || []).map(Number), a = t.arches || [];
  if (t.type === 'bridge' && n.length > 2) return `Teeth ${n[0]} to ${n[n.length - 1]}`;
  if (n.length) return `${n.length > 1 ? 'Teeth' : 'Tooth'} ${n.join(', ')}`;
  return a.length === 1 ? (a[0] === 'upper' ? 'Upper jaw' : 'Lower jaw') : 'Both jaws';
}

// Where to stand for work on a tooth: the other jaw is out of the way, and work on a biting surface is seen from above.
export function viewOf(t) {
  const f = +(t?.teeth?.[0] || 0);
  if (!f || t.type === 'gumGraft') return { above: 0, hide: null };
  const flat = f % 10 > 3 && ['filling', 'sealant', 'rct'].includes(t.type) && !(t.type === 'filling' && t.surfaces?.length && !t.surfaces.includes('O'));
  return { above: flat ? 1.5 : f % 10 > 3 ? 0.45 : 0.15, hide: f < 30 ? 'lower' : 'upper' };
}

// The app keeps no visits yet, so each planned treatment gets one of its own here, only while it plays.
// Visits that were really set apart stay as they are.
export function arrange(state) {
  const open = state.treatments.filter((t) => !isDone(t) && !t.demo);
  const steps = [{ visit: 0, title: 'Today', text: 'How the mouth is now.' }];
  if (!open.length) return null;
  const apart = state.visits.filter((v) => !v.auto);
  if (apart.length > 1) {
    for (let v = 1; v <= state.visits.length; v++) {
      const here = open.filter((t) => (t.visit ?? 1) === v), label = state.visits[v - 1].label || `Visit ${v}`;
      steps.push({ visit: v, title: label, text: here.map((t) => `${nameOf(t)}, ${whereOf(t).toLowerCase()}`).join('. ') || 'Nothing new at this visit.', tr: here.length === 1 ? here[0] : null });
    }
    return { treatments: state.treatments, visits: state.visits, steps };
  }
  let v = 0;
  const visit = new Map();
  for (const t of open) {
    visit.set(t.id, ++v);
    if (!isOrtho(t)) { steps.push({ visit: v, title: nameOf(t), text: `${whereOf(t)}. ${info(t).summary}`, tr: t }); continue; }
    const trays = t.type === 'aligners';
    steps.push({ visit: v, title: trays ? 'First tray' : 'Braces on', text: `${nameOf(t)}, ${whereOf(t).toLowerCase()}. ${info(t).summary}`, tr: t },
      { visit: ++v, title: 'Teeth move', text: outOfLine(state, t) ? 'Each tooth moves a little at a time.' : 'Each tooth moves a little at a time. The teeth here are drawn straight, because this mouth has not been matched to the patient yet.', tr: t },
      { visit: ++v, title: trays ? 'Last tray off' : 'Braces off', text: 'The teeth are in line. A retainer keeps them there.', tr: t });
  }
  if (steps.at(-1).tr?.teeth?.length) steps.push({ visit: v, title: 'All done', text: 'The result we plan for.' });
  return {
    treatments: state.treatments.map((t) => (visit.has(t.id) ? { ...t, status: 'planned', visit: visit.get(t.id), ...(isOrtho(t) ? { options: { ...t.options, endVisit: visit.get(t.id) + 2 } } : {}) } : t)),
    visits: Array.from({ length: v }, (_, i) => ({ id: i + 1, label: `Visit ${i + 1}` })),
    steps,
  };
}
