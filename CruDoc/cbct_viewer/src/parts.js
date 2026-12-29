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
import { surfaceMeshes, setParts, placeParts, setPartOpacity, partStates, readPart } from './surface.js';
import { applyCut, is3dHidden, isSurfaceMode } from './view3d.js';
import { stlOf } from './stl.js';
import { toothCloud } from './checks.js';

const GROUPS = [
  ['jaw', 'Jaws', [0.85, 0.75, 0.6]],
  ['tooth', 'Teeth', [0.93, 0.9, 0.83]],
  ['pulp', 'Pulp spaces', [0.86, 0.27, 0.25]],
  ['nerve', 'Nerve canals', [0.96, 0.62, 0.2]],
  ['sinus', 'Sinuses', [0.66, 0.78, 0.87]],
  ['airway', 'Airway', [0.55, 0.75, 0.9]],
];
// The two jaws side by side in one colour are hard to tell apart.
const OWN_COLOR = { lower_jaw: [0.48, 0.65, 0.8] };

let host = null; // { load(name, optional), loadBytes(name), put(name, body), post(msg) }
let parts = []; // [{ id, name, group, points, polys }]
let absent = []; // what to say about parts that are not there
const hidden = new Set();
const glass = new Set(); // the groups shown see-through
const CLEAR = 0.2; // how solid a see-through part is
const rest = (p) => (hidden.has(p.id) ? 0 : glass.has(p.group) ? CLEAR : 1);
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
// The scan surface, in %, once there are parts: gone when the jaws are among
// them (it is the same bone again), else see-through so the parts inside show.
const surfaceBeside = () => (parts.some((p) => p.group === 'jaw') ? 0 : 25);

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
    // Only what has something inside it is worth seeing through.
    const see = ['jaw', 'tooth'].includes(key) && h('button', { class: `chip${glass.has(key) ? ' on' : ''}`, type: 'button', 'aria-pressed': String(glass.has(key)), text: 'See through', onclick: () => seeThrough(key) });
    ui.groups.append(h('div', { class: 'prow partshead' }, h('label', { text: label }), ...[see, button].filter(Boolean)), chips);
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
  const mine = parts.filter((p) => p.id === id);
  if (!hidden.delete(id)) hidden.add(id);
  else if (mine.some((p) => p.group === 'jaw')) dimSurface();
  settle(mine);
}

function seeThrough(group) {
  if (!glass.delete(group)) glass.add(group);
  settle(parts.filter((p) => p.group === group));
}

// Fades these parts to how they should now look.
function settle(list) {
  const now = new Map(partStates().map((p) => [p.id, p.visible ? p.opacity : 0]));
  for (const p of list) if (now.has(p.id)) fade(p.id, now.get(p.id), rest(p), { ms: 200, apply: (a) => setPartOpacity(p.id, a) });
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
      const id = String(p.id);
      found.push({ id, name: String(p.name || p.id), group: p.group, color: OWN_COLOR[id] || group[2], shine: p.group === 'tooth' ? 0.35 : 0.12, ...(await readPart(await host.loadBytes(p.file), p.file)) });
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
  glass.clear();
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
    else if (isSurfaceMode() && state.view3d.opacity > surfaceBeside()) set({ view3d: { opacity: surfaceBeside() } });
  }
  render();
}

// The scan surface turns see-through (the Opacity slider shows it, and puts it
// back) while each part fades in just after the one before.
function dimSurface() {
  const solid = state.view3d.opacity;
  if (isSurfaceMode() && solid > surfaceBeside()) fade('surface', solid, surfaceBeside(), { ms: 250, apply: (v) => set({ view3d: { opacity: Math.round(v) } }) });
}

// A look picked while the scan surface is off would show nothing. The surface
// comes back, and the jaw parts, which are the same bone, make way for it.
let look = null;
function lookPicked() {
  const picked = state.view3d.preset;
  if (picked === look) return;
  const first = look === null;
  look = picked;
  if (first || !parts.length || state.view3d.opacity > 0) return;
  const jaws = parts.filter((p) => p.group === 'jaw' && !hidden.has(p.id));
  for (const p of jaws) hidden.add(p.id);
  settle(jaws);
  set({ view3d: { opacity: 100 } });
}

function reveal() {
  dimSurface();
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
    if (changed.has('view3d')) lookPicked();
    if (changed.has('phase')) render();
  });
  bus.on('look', render);
}
