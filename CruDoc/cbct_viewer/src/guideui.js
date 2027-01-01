// Surgical guide on screen: the sleeve sizes, the guide's settings, the build in a
// worker, the guide in 3D and on the slices, and its STL. The shape is from guide.js.
import { Enums } from '@cornerstonejs/core';
import vtkActor from '@kitware/vtk.js/Rendering/Core/Actor.js';
import vtkMapper from '@kitware/vtk.js/Rendering/Core/Mapper.js';
import vtkPolyData from '@kitware/vtk.js/Common/DataModel/PolyData.js';
import vtkDataArray from '@kitware/vtk.js/Common/Core/DataArray.js';
import GuideWorker from './guide.worker.js?worker&inline';
import { core, vp, MPR, centre } from './core.js';
import { state, set, subscribe, bus, readOnly } from './state.js';
import { h, svgEl, section, row, slider } from './chrome.js';
import { scanKind } from './presets3d.js';
import { applyCut, is3dHidden } from './view3d.js';
import { addExtraActor, removeExtraActor } from './surface.js';
import { implantAxis } from './plan.js';
import { reports } from './planning.js';
import { addEntry } from './library.js';
import { mouthScanForGuide } from './joinui.js';
import { applyInverseTransform, sliceMeshPlane } from './join.js';
import { stlOf } from './stl.js';
import { GUIDE_DEFAULTS, SLEEVE_RANGE, sleeveReady } from './guide.js';

const COLOR = [0.42, 0.66, 0.95];
const LINE = '#6BA8F2';
const LEVELS = { bad: '#E8674F', warn: '#E8A33D', info: '#9AA4B2' };
const FIELDS = [['hole', 'Hole width'], ['height', 'Height'], ['distance', 'Distance from implant top']];
const AS_IS = { r: [1, 0, 0, 0, 1, 0, 0, 0, 1], t: [0, 0, 0] };
const MAX_NODES = { phone: 2.5e6, tablet: 5e6 };

let ui = null;
let host = null; // { put(name, body), post(msg) }
let panel = null;
const groups = {};
let worker = null;
let job = 0;
let built = null; // { result, jaw, numbers, key, transform }
let failure = null; // { key, message }
let actor = null; // { uid, actor }
let actorCount = 0;
let visible = true;
let saving = false;
let saveFailed = false;
let queued = false;
let waitTimer = 0;

const isDental = () => !!core.meta && scanKind(core.meta) === 'dental';
const implants = () => state.plan.implants;
const settings = () => ({ ...GUIDE_DEFAULTS, ...(state.plan.guide || {}) });
const shownIndex = () => (implants()[state.plan.selected] ? state.plan.selected : 0);
const jawOf = (im) => (im.jaw === 'upper' ? 'upper' : 'lower');
const inJaw = (jaw) => implants().map((im, i) => ({ im, i })).filter((x) => jawOf(x.im) === jaw);
const ready = (im) => !!im.sleeve && sleeveReady(im.sleeve);

// What the worker gets, without the mouth scan's triangles.
function inputFor(jaw, scan) {
  return {
    fileId: scan.fileId,
    transform: scan.transform,
    jaw,
    implants: inJaw(jaw).map(({ im, i }) => {
      const { top, apex } = implantAxis(im);
      return { number: i + 1, top, apex, sleeve: im.sleeve };
    }),
    params: settings(),
    midX: centre()[0], // which side a short mouth scan is on
    maxNodes: MAX_NODES[state.deviceClass] || 12e6,
  };
}

const isStale = (scan) => !!built && JSON.stringify(inputFor(built.jaw, scan)) !== built.key;

// ───────────────────────── Changing the plan ─────────────────────────

function setGuide(patch) {
  if (readOnly) return;
  set({ plan: { guide: { ...settings(), ...patch } } });
}

// The clinic list's own entry for this implant's product, with all its fields.
const listEntry = (im) => {
  if (!im.maker || !im.name || !Array.isArray(state.library)) return null;
  const low = (x) => String(x || '').trim().toLowerCase();
  return state.library.find((e) => e && low(e.maker) === low(im.maker) && low(e.name) === low(im.name)) || null;
};

function setSleeves(indices, sleeve) {
  if (readOnly) return;
  set({ plan: { implants: implants().map((im, i) => (indices.includes(i) ? { ...im, sleeve: { ...sleeve } } : im)) } });
}

// Kept on the product too, so the next case can take it.
function rememberSleeve(im, sleeve) {
  const entry = listEntry(im);
  if (!entry || !sleeveReady(sleeve)) return;
  const list = addEntry(state.library, { ...entry, sleeve: { ...sleeve } });
  set({ library: list });
  bus.emit('post', { type: 'implant-library-save', list });
}

// ───────────────────────── Building ─────────────────────────

function stopWorker() {
  job++;
  if (worker) worker.terminate();
  worker = null;
}

function build() {
  const scan = mouthScanForGuide();
  const im = implants()[shownIndex()];
  if (readOnly || worker || !scan || !im) return;
  const jaw = jawOf(im);
  if (!inJaw(jaw).every((x) => ready(x.im))) return;
  const input = inputFor(jaw, scan);
  const key = JSON.stringify(input);
  const numbers = input.implants.map((x) => x.number);
  const { positions, indices, triangles } = scan.mesh;
  const { fileId, ...rest } = input;
  const id = ++job;
  failure = null;
  const fail = (err) => {
    if (id !== job) return;
    console.warn('CBCT viewer: surgical guide', err);
    stopWorker();
    failure = { key, message: 'The guide could not be built.' };
    render();
  };
  try {
    worker = new GuideWorker();
    worker.onmessage = (e) => {
      if (id !== job || state.phase === 'empty') return;
      const { result, error } = e.data;
      if (error) return fail(error);
      stopWorker();
      if (result.ok) {
        built = { result, jaw, numbers, key, transform: scan.transform };
        visible = true;
        saveFailed = false;
        showMesh(result.mesh);
      } else failure = { key, message: result.message };
      render();
      redraw();
    };
    worker.onerror = (e) => fail(e.message);
    worker.postMessage({ id, input: { ...rest, mesh: { positions, indices, triangles } } });
  } catch (err) {
    fail(err);
  }
  render();
}

function dropGuide() {
  built = null;
  failure = null;
  saveFailed = false;
  dropMesh();
  redraw();
}

// In the mouth scan file's own coordinates, so it opens on top of that scan.
async function saveStl() {
  const scan = mouthScanForGuide();
  if (saving || !built || !scan || isStale(scan)) return;
  saving = true;
  saveFailed = false;
  render();
  const { points, polys } = built.result.mesh;
  const own = new Float32Array(points.length);
  for (let i = 0; i < points.length; i += 3) own.set(applyInverseTransform(built.transform, [points[i], points[i + 1], points[i + 2]]), i);
  const name = `mesh_${Date.now() % 1000000000}.stl`;
  if (await host.put(name, stlOf([{ points: own, polys }]))) host.post({ type: 'mesh', file: name, what: 'Surgical guide' });
  else saveFailed = true;
  saving = false;
  render();
}

// ───────────────────────── 3D ─────────────────────────

function showMesh(m) {
  dropMesh();
  const pd = vtkPolyData.newInstance();
  pd.getPoints().setData(m.points, 3);
  pd.getPolys().setData(m.polys);
  pd.getPointData().setNormals(vtkDataArray.newInstance({ numberOfComponents: 3, values: m.normals, name: 'Normals' }));
  const mapper = vtkMapper.newInstance({ scalarVisibility: false });
  mapper.setInputData(pd);
  const a = vtkActor.newInstance();
  a.setMapper(mapper);
  const p = a.getProperty();
  p.setColor(...COLOR);
  p.setAmbient(0.22);
  p.setDiffuse(0.82);
  p.setSpecular(0.25);
  p.setSpecularPower(24);
  actor = { uid: `cbctGuide${++actorCount}`, actor: a };
  addExtraActor(a);
  syncActor();
}

// Also puts it back after a new volume took every actor off.
function syncActor() {
  const v = vp('threeD');
  if (!actor || !v) return;
  const scan = mouthScanForGuide();
  const added = !v.getActor(actor.uid);
  if (added) {
    v.addActor(actor);
    applyCut(false);
  }
  const p = actor.actor.getProperty();
  const opacity = scan && isStale(scan) ? 0.35 : 0.9;
  const on = visible && isDental();
  if (!added && p.getOpacity() === opacity && !!actor.actor.getVisibility() === on) return;
  p.setOpacity(opacity);
  p.setBackfaceCulling(true);
  actor.actor.setVisibility(on);
  if (!is3dHidden()) v.render();
}

function dropMesh() {
  if (!actor) return;
  const v = vp('threeD');
  if (v && v.getActor(actor.uid)) v.removeActors([actor.uid]);
  removeExtraActor(actor.actor);
  const m = actor.actor.getMapper();
  actor.actor.delete();
  if (m) m.delete();
  actor = null;
  if (v && !is3dHidden()) v.render();
}

// ───────────────────────── Slice views ─────────────────────────

function drawView(id) {
  if (!groups[id]) {
    groups[id] = svgEl('g', { class: 'guide-lines' });
    ui.frames[id].svg.append(groups[id]);
  }
  const g = groups[id];
  g.replaceChildren();
  const v = vp(id);
  if (!v || !built || !visible || !core.geo || !isDental()) return;
  const cam = v.getCamera();
  const { points: positions, indices } = built.result.mesh;
  const segs = sliceMeshPlane({ positions, indices }, built.result.bvh, cam.focalPoint, cam.viewPlaneNormal, AS_IS);
  const d = [];
  for (let i = 0; i + 5 < segs.length; i += 6) {
    const a = v.worldToCanvas([segs[i], segs[i + 1], segs[i + 2]]);
    const b = v.worldToCanvas([segs[i + 3], segs[i + 4], segs[i + 5]]);
    if (Math.hypot(b[0] - a[0], b[1] - a[1]) < 0.4) continue;
    d.push(`M${a[0].toFixed(1)} ${a[1].toFixed(1)}L${b[0].toFixed(1)} ${b[1].toFixed(1)}`);
  }
  if (!d.length) return;
  const scan = mouthScanForGuide();
  g.append(svgEl('path', { d: d.join(''), fill: 'none', stroke: LINE, 'stroke-width': 1.6, 'stroke-linecap': 'round', opacity: scan && isStale(scan) ? 0.35 : 0.95 }));
}

function redraw() {
  if (queued || !ui) return;
  queued = true;
  requestAnimationFrame(() => {
    queued = false;
    try {
      for (const id of MPR) drawView(id);
      syncActor();
    } catch (err) {
      console.warn('CBCT viewer: guide overlay', err);
    }
  });
}

// ───────────────────────── Panel ─────────────────────────

function buildPanel() {
  const chip = (text, onclick) => h('button', { class: 'chip', type: 'button', text, onclick });
  const note = (text) => h('p', { class: 'pnote', text });
  const need = note('');

  // Sleeve sizes of the selected implant. Nothing is filled in for the user.
  const title = h('h3', { class: 'psub' });
  const errors = {};
  let fieldsFor = '';
  let fieldIndex = 0;
  const inputs = FIELDS.map(([key, label]) => {
    const input = h('input', { class: 'field', type: 'text', inputmode: 'decimal', 'aria-label': `${label} in mm`, autocomplete: 'off' });
    input.addEventListener('keydown', (e) => {
      if (e.key === 'Enter') input.blur();
      e.stopPropagation();
    });
    input.addEventListener('change', () => {
      const im = implants()[fieldIndex];
      if (!im) return;
      const text = input.value.trim().replace(',', '.');
      const n = /^(\d+(\.\d*)?|\.\d+)$/.test(text) ? Number(text) : NaN;
      const [lo, hi] = SLEEVE_RANGE[key];
      const sleeve = { ...(im.sleeve || {}) };
      delete errors[key];
      if (n >= lo && n <= hi) sleeve[key] = n;
      else {
        delete sleeve[key];
        if (text) errors[key] = `${label}: type a number from ${lo} to ${hi} mm.`;
      }
      setSleeves([fieldIndex], sleeve);
      rememberSleeve(im, sleeve);
      render();
    });
    return { key, label, input };
  });
  const fields = h('div', { class: 'guidefields' }, inputs.flatMap((f) => [h('label', { text: f.label }), f.input, h('em', { text: 'mm' })]));
  const fieldError = h('p', { class: 'pnote bad', role: 'alert' });
  const lastBtn = chip('', () => {
    const im = implants()[fieldIndex];
    const e = im && listEntry(im);
    if (!e || !e.sleeve) return;
    for (const k of Object.keys(errors)) delete errors[k];
    const { hole, height, distance } = e.sleeve;
    setSleeves([fieldIndex], { hole, height, distance });
  });
  const allBtn = chip('Same for all implants', () => {
    const im = implants()[fieldIndex];
    if (im && ready(im)) setSleeves(inJaw(jawOf(im)).map((x) => x.i), im.sleeve);
  });
  const sleeveChips = h('div', { class: 'chips' }, lastBtn, allBtn);

  // The guide's own settings.
  const sliders = [];
  const setting = (key, label, min, max, step, unit) => {
    const s = slider(min, max, step, (x) => setGuide({ [key]: x }));
    const val = h('span', { class: 'val' });
    const el = row(label, s.el, val);
    const digits = String(step).split('.')[1]?.length || 0;
    const name = el.querySelector('label');
    s.el.setAttribute('aria-label', label);
    sliders.push({ key, name, show: (p) => {
      s.set(p[key]);
      val.textContent = `${p[key].toFixed(digits)}${unit}`;
    } });
    return el;
  };
  const shape = h('div', {},
    setting('right', 'Length, right', 0, 60, 1, ' mm'),
    setting('left', 'Length, left', 0, 60, 1, ' mm'),
    setting('depth', 'Down the teeth', 2, 8, 0.5, ' mm'),
    note('Keep the edge of the guide above the gum.'),
    setting('thickness', 'Thickness', 1.5, 5, 0.1, ' mm'),
    setting('bar', 'Bar', 2, 10, 0.5, ' mm'),
  );

  const addWindow = chip('Add at crosshair', () => setGuide({ windows: [...settings().windows, [...((core.crosshair && core.crosshair.toolCenter) || centre())]] }));
  const undoWindow = chip('Undo', () => setGuide({ windows: settings().windows.slice(0, -1) }));
  const clearWindows = chip('Clear', () => setGuide({ windows: [] }));
  const windowCount = note('');
  const windows = h('div', {},
    h('h3', { class: 'psub', text: 'Windows' }),
    note('Holes to see that the guide sits fully on a tooth.'),
    h('div', { class: 'chips' }, addWindow, undoWindow, clearWindows),
    setting('windowSize', 'Window size', 2, 8, 0.5, ' mm'),
    windowCount,
  );

  const fit = h('details', { class: 'guidefit' },
    h('summary', { text: 'Fit and printer' }),
    setting('gap', 'Gap to the teeth', 0, 0.5, 0.01, ' mm'),
    setting('gumGap', 'Gap to the gum', 0, 2, 0.1, ' mm'),
    setting('tolerance', 'Sleeve tolerance', 0, 0.3, 0.01, ' mm'),
    setting('tiltAP', 'Seating tilt A–P', -20, 20, 1, '°'),
    setting('tiltLR', 'Seating tilt L–R', -20, 20, 1, '°'),
  );

  const buildBtn = chip('Build guide', build);
  const buildRow = h('div', { class: 'chips' }, buildBtn);
  const missing = note('');
  const working = h('div', {},
    h('p', { class: 'pnote', role: 'status', text: 'Building the guide…' }),
    h('div', { class: 'chips' }, chip('Stop', () => {
      stopWorker();
      render();
    })),
  );
  const problem = h('p', { class: 'pnote bad', role: 'alert' });

  // The guide that was built.
  const staleNote = h('p', { class: 'pnote bad', role: 'status', text: 'The plan changed. Build the guide again.' });
  const notes = h('div', { class: 'pnote' });
  const saveBtn = chip('Save guide as STL', saveStl);
  const showBtn = chip('Hide', () => {
    visible = !visible;
    render();
    redraw();
  });
  const saveError = h('p', { class: 'pnote bad', role: 'alert', text: 'The file could not be saved. Try again.' });
  const done = h('div', {},
    staleNote,
    notes,
    h('div', { class: 'chips' }, saveBtn, showBtn),
    saveError,
    note('Saved in the mouth scan file’s own position, so it opens on top of that scan.'),
    note('A dentist must check the guide on a printed model before surgery.'),
  );

  const body = h('div', {},
    title,
    fields,
    note('From your drill kit. Hole width is the sleeve’s outside width, or the drill’s width when printing without a sleeve. Distance is from the implant’s top to the sleeve’s lower edge.'),
    fieldError,
    sleeveChips,
    shape,
    windows,
    fit,
    buildRow,
    missing,
    working,
    problem,
    done,
  );
  const el = section('Surgical guide', need, body);
  el.classList.add('guide');

  const show = (node, on) => (node.style.display = on ? '' : 'none');
  const paint = () => {
    clearTimeout(waitTimer);
    const on = !readOnly && isDental();
    show(el, on);
    if (!on) return;
    const list = implants();
    const scan = mouthScanForGuide();
    const needs = !list.length ? 'Place an implant first.' : !scan ? 'Join a mouth scan first (Mouth scan, above).' : '';
    need.textContent = needs;
    show(need, !!needs);
    show(body, !needs);
    if (needs) {
      stopWorker();
      if (built || failure) dropGuide();
      // The mouth scan's file arrives without a state change: look again shortly.
      if (list.length && state.plan.mouthScan && state.plan.mouthScan.transform && state.phase !== 'empty') waitTimer = setTimeout(render, 700);
      return;
    }

    const i = shownIndex();
    const im = list[i];
    const group = inJaw(jawOf(im));
    title.textContent = `Sleeve · Implant ${i + 1}`;
    const now = `${i}/${list.length}`;
    if (now !== fieldsFor) {
      fieldsFor = now;
      for (const k of Object.keys(errors)) delete errors[k];
      for (const f of inputs) f.input.value = '';
    }
    fieldIndex = i;
    for (const f of inputs) {
      if (errors[f.key] || document.activeElement === f.input) continue;
      const x = im.sleeve && im.sleeve[f.key];
      f.input.value = Number.isFinite(x) ? String(x) : '';
    }
    fieldError.textContent = Object.values(errors).join(' ');
    show(fieldError, !!fieldError.textContent);
    const entry = listEntry(im);
    const last = !ready(im) && entry && entry.sleeve && sleeveReady(entry.sleeve) ? entry.sleeve : null;
    show(lastBtn, !!last);
    if (last) lastBtn.textContent = `Use ${last.hole} / ${last.height} / ${last.distance} mm (last time)`;
    show(allBtn, group.length > 1);
    allBtn.disabled = !ready(im);
    show(sleeveChips, !!last || group.length > 1);

    const p = settings();
    const sides = built && built.result.sides;
    for (const s of sliders) {
      s.show(p);
      if (s.key === 'right' || s.key === 'left') s.name.textContent = `Length, ${sides ? sides[s.key].toLowerCase() : s.key}`;
    }
    undoWindow.disabled = clearWindows.disabled = !p.windows.length;
    show(windowCount, !!p.windows.length);
    windowCount.textContent = p.windows.length === 1 ? '1 window' : `${p.windows.length} windows`;

    const wanting = group.filter((x) => !ready(x.im)).map((x) => `Implant ${x.i + 1}`);
    show(buildRow, !worker);
    show(working, !!worker);
    buildBtn.disabled = !!wanting.length;
    missing.textContent = !worker && wanting.length ? `${wanting.join(', ')} ${wanting.length > 1 ? 'need their' : 'needs its'} sleeve sizes.` : '';
    show(missing, !!missing.textContent);
    problem.textContent = failure && failure.key === JSON.stringify(inputFor(jawOf(im), scan)) ? failure.message : '';
    show(problem, !!problem.textContent);

    show(done, !!built);
    if (!built) return;
    const stale = isStale(scan);
    show(staleNote, stale);
    const checked = reports();
    const all = [
      ...built.numbers.filter((n) => checked[n - 1] && checked[n - 1].level === 'danger').map((n) => ({ level: 'bad', text: `Implant ${n} has a red warning in the plan above.` })),
      ...(Number.isFinite(scan.maxGap) ? [{ level: 'warn', text: `The mouth scan is up to ${scan.maxGap.toFixed(1)} mm off at your points. The implant can be off by at least that much.` }] : []),
      ...(built.result.notes || []),
    ];
    notes.replaceChildren(...all.map((x) => h('span', { class: 'check' }, h('i', { style: `background:${LEVELS[x.level] || LEVELS.info}` }), x.text)));
    show(notes, !!all.length);
    saveBtn.disabled = saving || stale;
    showBtn.textContent = visible ? 'Hide' : 'Show';
    show(saveError, saveFailed);
  };
  return { el, render: paint };
}

const render = () => panel && panel.render();

export const guideDebug = () => {
  const scan = mouthScanForGuide();
  return {
    building: !!worker,
    triangles: built ? built.result.mesh.indices.length / 3 : 0,
    stale: !!(scan && isStale(scan)),
    visible,
    actor: actor ? actor.uid : null,
    notes: built ? built.result.notes : [],
    stats: built ? built.result.stats : null,
    failure: failure && failure.message,
  };
};

// ───────────────────────── Wiring ─────────────────────────

export function initGuide(userInterface, sessionHost) {
  ui = userInterface;
  host = sessionHost;
  panel = buildPanel();
  const pin = document.querySelector('.panel .pin');
  if (pin) pin.append(panel.el);
  render();
  for (const id of MPR) core.hosts[id].addEventListener(Enums.Events.CAMERA_MODIFIED, redraw);
  core.hosts.threeD.addEventListener(Enums.Events.CAMERA_MODIFIED, redraw);
  window.addEventListener('resize', redraw);
  subscribe((s, changed) => {
    if (changed.has('phase') && s.phase === 'empty') {
      stopWorker();
      clearTimeout(waitTimer);
      saving = false;
      visible = true;
      dropGuide();
    }
    if (['plan', 'phase', 'meta', 'library', 'mouthScans', 'deviceClass'].some((k) => changed.has(k))) render();
    if (['plan', 'phase', 'layout', 'focus', 'panelOpen'].some((k) => changed.has(k))) redraw();
  });
}
