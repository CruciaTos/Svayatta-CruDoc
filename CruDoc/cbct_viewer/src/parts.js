// The scan as solid 3D models: the surface on screen saved as an STL file, and
// the separate parts (jaws, teeth, nerve canals).
// Parts come from the 3D scan AI as `parts.json` beside the scan:
//   { parts: [{ id, name, group, file: 'part_<id>.stl' }], missing: [name] }
// (millimetres; `missing` = looked for and not found)
// The app writes it after "Split into parts". It opens the page with
// `ai3d=ready` when its 3D AI can do that, `ai3d=off` when the clinic has not
// switched it on; else the panel says it is not connected. While it works it
// calls CbctViewer.partsState({ state, progress, text }), then loadParts().
import { core, vp } from './core.js';
import { state, set, subscribe, bus } from './state.js';
import { h, section, chipRow } from './chrome.js';
import { icon } from './icons.js';
import { buildLook } from './presets3d.js';
import { surfaceMeshes, setParts, placeParts, setPartOpacity, partStates } from './surface.js';
import { applyCut, is3dHidden, isSurfaceMode } from './view3d.js';
import { parseMesh } from './mesh/parse.js';
import { stlOf } from './stl.js';
import { toothCloud } from './checks.js';

const GROUPS = [
  ['jaw', 'Jaws', [0.93, 0.88, 0.79]],
  ['tooth', 'Teeth', [0.95, 0.93, 0.89]],
  ['nerve', 'Nerve canals', [0.95, 0.7, 0.35]],
  ['sinus', 'Sinuses', [0.66, 0.78, 0.87]],
  ['airway', 'Airway', [0.55, 0.75, 0.9]],
];

let host = null; // { load(name, optional), loadBytes(name), put(name, body), post(msg) }
let parts = []; // [{ id, name, group, points, polys }]
let absent = []; // what to say about parts that are not there
const hidden = new Set();
let saving = false;
let failed = false;
let ui = null;

const ai3d = new URLSearchParams(location.search).get('ai3d');
let split = { state: 'idle' }; // idle asking sending splitting loading failed
let loadRun = 0;

// ───────────────────────── Fades ─────────────────────────
// Frames are asked for only while something is fading.

const fades = new Map(); // key -> { from, to, start, ms, apply }
let frame = 0;
const SEE_THROUGH = 25; // the scan surface, in %, so the parts inside show

const draw = () => {
  if (vp('threeD') && !is3dHidden()) vp('threeD').render();
};

function fade(key, from, to, { ms, delay = 0, apply }) {
  if (state.reduced || is3dHidden()) {
    fades.delete(key);
    apply(to);
    return;
  }
  apply(from);
  fades.set(key, { from, to, start: performance.now() + delay, ms, apply });
  if (!frame) frame = requestAnimationFrame(tick);
}

function tick(now) {
  for (const [key, f] of fades) {
    const t = Math.min(1, Math.max(0, (now - f.start) / f.ms));
    f.apply(f.from + (f.to - f.from) * (1 - (1 - t) ** 3)); // easeOutCubic
    if (t >= 1) fades.delete(key);
  }
  draw();
  frame = fades.size ? requestAnimationFrame(tick) : 0;
}

function stopFades() {
  cancelAnimationFrame(frame);
  frame = 0;
  fades.clear();
}

// The teeth the scan AI split off, for the implant's root check.
let teeth = { of: null, list: [] };
export function toothClouds() {
  if (teeth.of !== parts) teeth = { of: parts, list: parts.filter((p) => p.group === 'tooth').map((p) => toothCloud(p.points)) };
  return teeth.list;
}

export const partsDebug = () => ({ parts: partStates(), fading: fades.size > 0 });

// ───────────────────────── Panel ─────────────────────────

async function save(what, meshes) {
  if (saving || !meshes.length) return;
  saving = true;
  failed = false;
  render();
  const name = `mesh_${Date.now() % 1000000000}.stl`;
  const body = stlOf(meshes);
  if (await host.put(name, body)) host.post({ type: 'mesh', file: name, what });
  else failed = true;
  saving = false;
  render();
}

function render() {
  if (!ui) return;
  const surfaces = isSurfaceMode() && core.meta ? buildLook(core.meta, state.view3d).surfaces || [] : [];
  ui.el.style.display = core.meta ? '' : 'none';
  ui.save.setItems(surfaces.map((s) => [s.name, `Save ${s.name.toLowerCase()} as STL`]));
  for (const b of ui.save.el.children) b.disabled = saving;
  const g = core.geo;
  const step = g && surfaceMeshes().length ? surfaceMeshes()[0].step : 0;
  ui.note.textContent = failed
    ? 'The file could not be saved. Try again.'
    : saving
      ? 'Making the file…'
      : surfaces.length
        ? `The surface you see, in real size${step ? `, with a point about every ${step.toFixed(1)} mm` : ''}. The cut is left out.`
        : 'Pick a solid look above, such as Bone or Teeth, to save it as a 3D file.';
  ui.note.classList.toggle('bad', failed);
  renderAi();

  ui.groups.replaceChildren();
  for (const [key, label] of GROUPS) {
    const mine = parts.filter((p) => p.group === key);
    if (!mine.length) continue;
    const chips = h('div', { class: 'chips' }, mine.map((p) => {
      const on = !hidden.has(p.id);
      return h('button', { class: `chip${on ? ' on' : ''}`, type: 'button', 'aria-pressed': String(on), text: p.name, onclick: () => toggle(p.id) });
    }));
    const shown = mine.filter((p) => !hidden.has(p.id));
    const button = h('button', { class: 'chip', type: 'button', text: 'Save as STL', onclick: () => save(label, shown) });
    button.disabled = saving || !shown.length;
    ui.groups.append(h('div', { class: 'prow partshead' }, h('label', { text: label }), button), chips);
  }
}

// The note above the parts, the "Split into parts" button and what it is doing.
function renderAi() {
  const { note, button, work, text, percent, bar } = ui.ai;
  const working = ['sending', 'splitting', 'loading'].includes(split.state);
  const can = !parts.length && ai3d === 'ready';
  const bad = can && split.state === 'failed';
  note.className = `pnote${parts.length ? ' ai' : bad ? ' bad' : ''}`;
  note.textContent = parts.length
    ? ['Split by AI. Check each part against the scan.', ...absent].join('\n')
    : ai3d === 'off'
      ? '3D AI is off. Turn it on in Settings, AI assistance.'
      : !can
        ? 'Jaws, teeth and nerve canals as separate parts need the 3D scan AI, which is not connected yet.'
        : bad
          ? split.text
          : working
            ? 'Keep this scan open until it is done.'
            : "Jaws, teeth and nerve canals as separate parts. The scan goes to CruDoc's computers, only if the patient agrees.";
  note.setAttribute('role', bad ? 'alert' : 'note');
  button.hidden = !can || working;
  button.disabled = split.state === 'asking';
  work.hidden = !can || !working;
  if (work.hidden) {
    work.classList.remove('busy');
    return;
  }
  const sent = split.state === 'sending' && typeof split.progress === 'number' ? split.progress : null;
  text.textContent = { sending: 'Sending the scan…', splitting: 'Splitting the scan…', loading: 'Opening the parts…' }[split.state];
  percent.textContent = sent === null ? '' : `${Math.round(sent * 100)}%`;
  work.classList.toggle('busy', sent === null);
  bar.style.transform = sent === null ? '' : `scaleX(${sent})`;
}

function askSplit() {
  split = { state: 'asking' };
  render();
  host.post({ type: 'split-parts' });
}

// From the app.
function partsState(next) {
  if (!next || !['idle', 'sending', 'splitting', 'failed'].includes(next.state)) return;
  split = next;
  render();
}

function toggle(id) {
  const show = hidden.delete(id);
  if (!show) hidden.add(id);
  const now = partStates().find((p) => p.id === id);
  if (now) fade(id, now.visible ? now.opacity : 0, show ? 1 : 0, { ms: 150, apply: (a) => setPartOpacity(id, a) });
  draw();
  render();
}

// `appear`: they have just been made, so they come into view one by one.
// Parts that were already there when the scan opened are simply there.
async function loadParts(appear = false) {
  const run = ++loadRun;
  const scan = core.meta;
  if (appear) {
    split = { state: 'loading' };
    render();
  }
  const list = await host.load('parts.json', true).catch(() => null);
  const found = [];
  const unread = [];
  for (const p of (list && Array.isArray(list.parts) && list.parts) || []) {
    const group = GROUPS.find(([k]) => k === p.group);
    if (!group || !/^part_[a-z0-9_]{1,40}\.stl$/.test(p.file || '')) continue;
    try {
      const m = parseMesh(await host.loadBytes(p.file), p.file);
      const n = m.indices.length / 3;
      const polys = new Uint32Array(n * 4);
      for (let i = 0; i < n; i++) polys.set([3, m.indices[i * 3], m.indices[i * 3 + 1], m.indices[i * 3 + 2]], i * 4);
      found.push({ id: String(p.id), name: String(p.name || p.id), group: p.group, color: group[2], points: m.positions, normals: m.normals, polys });
    } catch (err) {
      console.warn('CBCT viewer: part', p.file, err);
      unread.push(`${p.name || p.id}: could not be opened.`);
    }
  }
  if (run !== loadRun) return; // a newer load took over
  if (core.meta !== scan || state.phase !== 'full') {
    split = { state: 'idle' }; // closed meanwhile
    return;
  }
  stopFades();
  hidden.clear();
  parts = found;
  const missing = (list && Array.isArray(list.missing) && list.missing) || [];
  absent = [
    ...missing.filter((n) => typeof n === 'string').map((n) => `${n}: not found.${/nerve/i.test(n) ? ' Mark them by hand.' : ''}`),
    ...unread,
  ];
  setParts(parts);
  set({ plan: { implants: [...state.plan.implants] } }); // check the implants against the new teeth
  if (appear) split = parts.length ? { state: 'idle' } : { state: 'failed', text: 'The parts could not be shown. Try again.' };
  if (parts.length && vp('threeD')) {
    if (appear) parts.forEach((p) => setPartOpacity(p.id, 0));
    placeParts(vp('threeD'));
    applyCut(!appear);
    if (appear) reveal();
  }
  render();
}

// The scan surface turns see-through (the Opacity slider shows it, and puts it
// back) while each part fades in just after the one before.
function reveal() {
  const solid = state.view3d.opacity;
  if (solid > SEE_THROUGH) fade('surface', solid, SEE_THROUGH, { ms: 250, apply: (v) => set({ view3d: { opacity: Math.round(v) } }) });
  parts.forEach((p, i) => fade(p.id, 0, 1, { ms: 250, delay: i * 40, apply: (a) => setPartOpacity(p.id, a) }));
  draw();
}

export function initParts(h3) {
  host = h3;
  const saveRow = chipRow([], (name) => {
    const looks = buildLook(core.meta, state.view3d).surfaces || [];
    const m = surfaceMeshes()[looks.findIndex((s) => s.name === name)];
    if (m) save(name, [m]);
  });
  const ai = {
    note: h('p'),
    button: h('button', { class: 'aibtn', type: 'button', onclick: askSplit }, icon('sparkle', 14), 'Split into parts'),
    text: h('span'),
    percent: h('span'),
    bar: h('i'),
  };
  ai.work = h('div', { class: 'aiwork', role: 'status' }, h('div', { class: 'ailine' }, ai.text, ai.percent), h('div', { class: 'aibar' }, ai.bar));
  ui = { save: saveRow, note: h('p', { class: 'pnote' }), groups: h('div'), ai };
  ui.el = section('3D models', ui.note, saveRow.el, h('h3', { class: 'psub', text: 'Parts' }), ai.note, ai.button, ai.work, ui.groups);
  Object.assign(window.CbctViewer, { partsState, loadParts: () => loadParts(true) });
  const pin = document.querySelector('.panel .pin');
  if (pin) pin.append(ui.el);
  render();
  subscribe((s, changed) => {
    if (changed.has('phase') && s.phase === 'empty') {
      loadRun++;
      stopFades();
      split = { state: 'idle' };
      parts = [];
      absent = [];
      hidden.clear();
      setParts([]);
    }
    if (changed.has('phase') && s.phase === 'full') loadParts();
    if (changed.has('phase')) render();
  });
  bus.on('look', render);
}
