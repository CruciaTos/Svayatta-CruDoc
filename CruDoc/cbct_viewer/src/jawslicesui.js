// "Slices for the report": front teeth, molars or both jaws, each as one sheet for the report.
// Pictures only, no judgement. The maths is in jawslices.js; nothing here is saved with the scan.
import { core } from './core.js';
import { state, subscribe, readOnly } from './state.js';
import { h, section, chipRow } from './chrome.js';
import { scanKind } from './presets3d.js';
import { runAsync } from './steps.js';
import { sliceSteps } from './toothslices.js';
import { findArchAsync } from './arch.js';
import { archPath } from './panoramic.js';
import { picture, sheet, handover } from './toothslicesui.js';
import { FRONT, MOLARS, toothSet, jawPlanes } from './jawslices.js';

const SETS = {
  front: { label: 'Front teeth', title: 'Front teeth, side-on', list: FRONT, none: 'Mark the biting edge and root end of a front tooth first.' },
  molar: { label: 'Molars', title: 'Molars, cheek to tongue', list: MOLARS, none: 'Mark the biting edge and root end of a first or second molar first.' },
  jaw: { label: 'Jaws', title: 'Jaw cross-sections' },
};

let arch = null; // { voxels, points } — the same curve the panoramic view draws (pano.js)

async function archPoints() {
  const { voxels, geo } = core;
  if (arch?.voxels === voxels) return arch.points;
  const teeth = core.meta.landmarks && core.meta.landmarks.teeth;
  const found = teeth == null ? null : await findArchAsync(voxels, geo, teeth - core.valueOffset, 8);
  const points = found ? archPath(found.points, 0.5, geo).points : null;
  arch = { voxels, points };
  return points;
}

async function plan(key) {
  const marks = state.teeth.marks;
  if (key !== 'jaw') return toothSet(state.teeth, SETS[key].list);
  const points = await archPoints();
  if (!points) return { rows: [], notes: ['No dental arch was found in this scan. Check that the panoramic view shows one first.'], count: 0 };
  const made = ['upper', 'lower'].map((jaw) => jawPlanes(points, core.geo, jaw, { marks, bitePoints: state.plan.bite?.points }));
  return {
    rows: made.map((m, i) => m.planes.map((p) => ({ ...p, name: `${i ? 'Lower' : 'Upper'}, ${p.name}` }))),
    notes: ['Cut across the arch curve of the panoramic view.', ...new Set(made.flatMap((m) => m.notes))],
    count: made[0].planes.length + made[1].planes.length,
  };
}

function buildPanel() {
  let picked = null;
  let made = null; // { key, rows, note }, only while the pictures are up to date
  let drawn = ''; // what the pictures on screen were made from
  let run = 0;
  let saving = false;

  const chips = chipRow(Object.entries(SETS).map(([key, set]) => [key, set.label]), (key) => {
    picked = key;
    update();
  });
  const note = h('p', { class: 'pnote', role: 'status' });
  const grid = h('div', { style: 'margin-bottom:8px' });
  const addBtn = h('button', { class: 'chip', type: 'button', text: 'Add to report', onclick: add });
  const acts = h('div', { class: 'chips' }, addBtn);
  const el = section('Slices for the report', chips.el, note, grid, acts);

  const buttons = () => {
    acts.style.display = !readOnly && made ? '' : 'none';
    addBtn.disabled = saving || !made;
  };
  const clear = (words) => {
    made = null;
    drawn = '';
    grid.replaceChildren();
    note.textContent = words;
    buttons();
  };

  async function update() {
    const dental = !!core.meta && scanKind(core.meta) === 'dental';
    el.style.display = dental ? '' : 'none';
    chips.mark(picked);
    const ready = dental && state.phase === 'full' && !!core.voxels && !!core.geo;
    if (!picked || !ready) {
      run++;
      clear(picked ? 'Waiting for the full scan.' : 'Pick a set.');
      return;
    }
    const { low, high, invert } = state.contrast;
    const bite = state.plan.bite?.points || {};
    // the plan changes often (implants, canals): redraw only for what these pictures use
    const from = JSON.stringify([picked, core.meta.id, core.valueOffset, state.teeth.marks, state.teeth.missing, bite.UM, bite.LM, low, high, invert]);
    if (from === drawn) return;
    const mine = ++run; // anything older stops
    const key = picked;
    if (!made || made.key !== key) grid.replaceChildren();
    made = null;
    drawn = from;
    buttons();
    note.textContent = 'Making the slices.';

    const wanted = await plan(key);
    if (mine !== run) return;
    if (!wanted.count) {
      grid.replaceChildren();
      // the list of unmarked teeth says nothing when none is marked
      note.textContent = key === 'jaw' ? wanted.notes.join(' ') : [SETS[key].none, ...wanted.notes.filter((n) => !n.startsWith('Not marked'))].join(' ');
      return;
    }
    const pad = core.meta.values && core.meta.values.padValue != null ? core.meta.values.padValue - core.valueOffset : null;
    const slices = await runAsync(sliceSteps(core.voxels, core.geo, wanted.rows.flat(), { low, high, invert, offset: core.valueOffset, pad }), 8, () => mine !== run);
    if (mine !== run || !slices) return;
    let n = 0;
    const rows = wanted.rows.map((row) => slices.slice(n, (n += row.length)));
    note.textContent = wanted.notes.join(' ');
    grid.replaceChildren(...rows.filter((r) => r.length).map((row) => h(
      'div',
      { style: 'display:grid;grid-template-columns:repeat(3,1fr);gap:8px;align-items:start;margin-bottom:8px' },
      row.map((s) => {
        const canvas = picture(s);
        canvas.setAttribute('style', 'display:block;width:100%;height:auto;background:#000');
        canvas.setAttribute('role', 'img');
        canvas.setAttribute('aria-label', s.name);
        return h('div', {}, canvas, h('div', { class: 'pnote', style: 'margin:4px 0 0', text: s.name }));
      }),
    )));
    made = { key, rows, note: wanted.notes.join(' ') };
    buttons();
  }

  async function add() {
    if (readOnly || !made || saving) return;
    const { key, rows, note: words } = made;
    saving = true;
    buttons();
    try {
      await handover(sheet(SETS[key].title, rows, words), `ortho-${key}`);
    } finally {
      saving = false;
      buttons();
    }
  }

  return {
    update,
    el,
    forget: () => {
      picked = null;
      arch = null;
      drawn = '';
    },
  };
}

export function initJawSlices() {
  const panel = buildPanel();
  const pin = document.querySelector('.panel .pin');
  if (pin) pin.append(panel.el);
  panel.update();
  subscribe((s, changed) => {
    if (changed.has('phase') && s.phase === 'empty') panel.forget();
    if (['teeth', 'phase', 'contrast', 'plan', 'meta'].some((k) => changed.has(k))) panel.update();
  });
}
