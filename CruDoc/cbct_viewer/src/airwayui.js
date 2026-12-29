// Airway on screen: the panel, the levels and the filled air in the slice views
// (coloured by cross-section area) and in 3D. The numbers come from airway.js.
import { Enums } from '@cornerstonejs/core';
import vtkActor from '@kitware/vtk.js/Rendering/Core/Actor.js';
import vtkMapper from '@kitware/vtk.js/Rendering/Core/Mapper.js';
import vtkPolyData from '@kitware/vtk.js/Common/DataModel/PolyData.js';
import vtkDataArray from '@kitware/vtk.js/Common/Core/DataArray.js';
import { core, vp, MPR, centre, worldToIndex, add, sub, mul, axes, dot } from './core.js';
import { state, set, subscribe, readOnly } from './state.js';
import { h, svgEl, section, slider } from './chrome.js';
import { scanKind } from './presets3d.js';
import { is3dHidden } from './view3d.js';
import { meshGrid } from './surface.js';
import { fillAirway, defaultLimit, areaAt, areaColor, cropMask, airwayProblem, airwayLines, MAX_CELLS } from './airway.js';

const LINE = '#3FBEC4';
const SLICE_MS = 10;
const SEE_THROUGH = 25; // the scan surface, in %, so the airway inside shows

let ui = null;
let result = null; // of fillAirway, for what is saved now
let range = [0, 0]; // smallest and largest level area, for the colours
let busy = false;
let problem = '';
let job = 0;
let jobKey = '';
let timer = null;
let actor = null; // { uid, actor }
let meshCount = 0;
let queued = false;
let panel = null;
const groups = {};

const isDental = () => !!core.meta && scanKind(core.meta) === 'dental';
const airway = () => state.plan.airway || {};
const complete = (a) => Number.isFinite(a.top) && Number.isFinite(a.bottom) && Array.isArray(a.seed);
const limitOf = (a) => (Number.isFinite(a.limit) ? a.limit : defaultLimit(core.meta.landmarks));
const crosshair = () => [...((core.crosshair && core.crosshair.toolCenter) || centre())];

function setAirway(patch) {
  if (readOnly) return;
  set({ plan: { airway: { ...airway(), ...patch } } });
}

export const airwayResult = () => result;
// For the copied summary: empty when there is nothing to say.
export function airwaySummary() {
  if (!complete(airway())) return [];
  if (result) return ['Airway', ...airwayLines(result).map((l) => `  ${l}`), `  Air limit ${Math.round(limitOf(airway()))} (scan value)`];
  return ['Airway', `  ${busy ? 'Still measuring' : airwayProblem(problem) || 'Not measured'}`];
}

// Fill again when the levels, the point, the limit or the volume changed.
function refill() {
  const a = airway();
  const ready = core.voxels && state.phase === 'full' && isDental() && complete(a);
  const key = ready ? JSON.stringify([a.top, a.bottom, a.seed, limitOf(a), core.geo.dims]) : '';
  if (key === jobKey) return;
  jobKey = key;
  const id = ++job;
  clearTimeout(timer);
  result = null;
  problem = '';
  busy = !!key;
  dropMesh();
  render();
  redraw();
  if (key) timer = setTimeout(() => run(id, a), 250);
}

function run(id, a) {
  const off = core.valueOffset;
  const gen = fillAirway(core.voxels, core.geo, {
    top: a.top,
    bottom: a.bottom,
    seed: a.seed,
    limit: limitOf(a) - off,
    pad: core.meta.values.padValue == null ? null : core.meta.values.padValue - off,
    maxCells: MAX_CELLS[state.deviceClass] || MAX_CELLS.pc,
  });
  const step = () => {
    if (id !== job) return;
    try {
      const until = performance.now() + SLICE_MS;
      let r = gen.next();
      while (!r.done && performance.now() < until) r = gen.next();
      if (!r.done) {
        timer = setTimeout(step, 0);
        return;
      }
      finish(id, r.value);
    } catch (err) {
      console.warn('CBCT viewer: airway', err);
      busy = false;
      problem = 'failed';
      render();
    }
  };
  step();
}

async function finish(id, value) {
  busy = false;
  if (value.error) problem = value.error;
  else {
    result = value;
    const used = [...result.bins.area].filter((x) => x > 0);
    range = [result.min.mm2, Math.max(result.min.mm2, ...used)];
  }
  render();
  redraw();
  if (!result) return;
  try {
    const mesh = await meshGrid(cropMask(result), 0.5, 1);
    if (id !== job || !mesh.points.length) return;
    showMesh(mesh);
  } catch (err) {
    console.warn('CBCT viewer: airway surface', err);
  }
}

// ───────────────────────── 3D ─────────────────────────

const colorAt = (z) => areaColor(areaAt(result, z) || areaAt(result, Math.max(result.zLo, Math.min(result.zHi, z))) || range[0], ...range);

function showMesh(m) {
  const v = vp('threeD');
  if (!v) return;
  const pd = vtkPolyData.newInstance();
  pd.getPoints().setData(m.points, 3);
  pd.getPolys().setData(m.polys);
  pd.getPointData().setNormals(vtkDataArray.newInstance({ numberOfComponents: 3, values: m.normals, name: 'Normals' }));
  const colors = new Uint8Array(m.points.length);
  for (let i = 0; i < m.points.length; i += 3) colors.set(colorAt(m.points[i + 2]), i);
  pd.getPointData().setScalars(vtkDataArray.newInstance({ numberOfComponents: 3, values: colors, name: 'Colors' }));
  const mapper = vtkMapper.newInstance();
  mapper.setInputData(pd);
  const a = vtkActor.newInstance();
  a.setMapper(mapper);
  a.getProperty().setAmbient(0.25);
  a.getProperty().setDiffuse(0.8);
  actor = { uid: `cbctAirway${++meshCount}`, actor: a };
  v.addActor(actor);
  // The airway is inside the head: turn the scan surface see-through once.
  if (state.view3d.opacity > SEE_THROUGH) set({ view3d: { opacity: SEE_THROUGH } });
  if (!is3dHidden()) v.render();
}

function dropMesh() {
  if (!actor) return;
  const v = vp('threeD');
  if (v && v.getActor(actor.uid)) v.removeActors([actor.uid]);
  const m = actor.actor.getMapper();
  actor.actor.delete();
  if (m) m.delete();
  actor = null;
  if (v && !is3dHidden()) v.render();
}

// ───────────────────────── Slice views ─────────────────────────

function drawView(id) {
  if (!groups[id]) {
    groups[id] = svgEl('g', { class: 'airway' });
    ui.frames[id].svg.prepend(groups[id]);
  }
  const g = groups[id];
  g.replaceChildren();
  const v = vp(id);
  const a = airway();
  if (!v || !core.geo || !isDental()) return;
  const host = core.hosts[id];
  const w = host.clientWidth;
  const hh = host.clientHeight;
  if (w < 40 || hh < 40) return;
  // Screen -> world is a straight (affine) map on a flat slice.
  const o = v.canvasToWorld([0, 0]);
  const dx = mul(sub(v.canvasToWorld([w, 0]), o), 1 / w);
  const dy = mul(sub(v.canvasToWorld([0, hh]), o), 1 / hh);

  if (result) {
    const STEP = 2;
    const cw = Math.ceil(w / STEP);
    const ch = Math.ceil(hh / STEP);
    const canvas = document.createElement('canvas');
    canvas.width = cw;
    canvas.height = ch;
    const ctx = canvas.getContext('2d');
    const img = ctx.createImageData(cw, ch);
    const [gx, gy, gz] = result.dims;
    let any = false;
    for (let y = 0; y < ch; y++) {
      for (let x = 0; x < cw; x++) {
        const p = add(o, add(mul(dx, (x + 0.5) * STEP), mul(dy, (y + 0.5) * STEP)));
        const q = worldToIndex(p, result.geo);
        const i = Math.round(q[0]);
        const j = Math.round(q[1]);
        const k = Math.round(q[2]);
        if (i < 0 || j < 0 || k < 0 || i >= gx || j >= gy || k >= gz || result.mask[i + gx * (j + gy * k)] !== 1) continue;
        const at = (y * cw + x) * 4;
        img.data.set([...colorAt(p[2]), 140], at);
        any = true;
      }
    }
    if (any) {
      ctx.putImageData(img, 0, 0);
      g.append(svgEl('image', { x: 0, y: 0, width: cw * STEP, height: ch * STEP, preserveAspectRatio: 'none', href: canvas.toDataURL('image/png') }));
    }
  }

  // The two levels, as lines on the views that see them edge-on.
  if (id !== 'axial') {
    for (const [name, z] of [['Top', a.top], ['Bottom', a.bottom]]) {
      if (!Number.isFinite(z)) continue;
      const c = v.getCamera().focalPoint;
      const q = v.worldToCanvas([c[0], c[1], z]);
      g.append(svgEl('line', { x1: 0, y1: q[1], x2: w, y2: q[1], stroke: LINE, 'stroke-width': 1, 'stroke-dasharray': '6 4' }));
      const t = svgEl('text', { x: 40, y: q[1] - 4, 'font-size': 11, 'font-weight': 600, fill: LINE, 'font-family': 'Geist, system-ui, sans-serif' });
      t.textContent = `Airway ${name.toLowerCase()}`;
      g.append(t);
    }
  }
  if (Array.isArray(a.seed)) {
    const n = v.getCamera().viewPlaneNormal;
    if (Math.abs(dot(sub(a.seed, v.getCamera().focalPoint), n)) <= Math.max(...core.geo.spacing)) {
      const q = v.worldToCanvas(a.seed);
      g.append(svgEl('circle', { cx: q[0], cy: q[1], r: 4, fill: LINE, stroke: '#0B0E14', 'stroke-width': 1.5 }));
    }
  }
}

function redraw() {
  if (queued || !ui) return;
  queued = true;
  requestAnimationFrame(() => {
    queued = false;
    try {
      for (const id of MPR) drawView(id);
      const v = vp('threeD');
      if (actor && v && !v.getActor(actor.uid)) v.addActor(actor); // a new volume took it off
    } catch (err) {
      console.warn('CBCT viewer: airway overlay', err);
    }
  });
}

// ───────────────────────── Panel ─────────────────────────

function buildPanel() {
  const chip = (text, title, onclick) => h('button', { class: 'chip', type: 'button', text, title, onclick });
  const topBtn = chip('Set top', 'The top level goes at the crosshair', () => setAirway({ top: crosshair()[2] }));
  const bottomBtn = chip('Set bottom', 'The bottom level goes at the crosshair', () => setAirway({ bottom: crosshair()[2] }));
  const pickBtn = chip('Click inside', 'Then click inside the airway in a slice view', () => set({ tool: state.tool === 'airway' ? 'crosshair' : 'airway' }));
  const clearBtn = chip('Clear', 'Remove the airway', () => {
    set({ plan: { airway: {} }, tool: 'crosshair' });
  });
  const limit = slider(0, 1, 1, (x) => setAirway({ limit: x }));
  const limitVal = h('span', { class: 'val' });
  const limitRow = h('div', { class: 'prow' }, h('label', { text: 'Air limit' }), limit.el, limitVal);
  const controls = h('div', {}, h('div', { class: 'chips' }, topBtn, bottomBtn, pickBtn, clearBtn), limitRow);
  const note = h('p', { class: 'pnote', role: 'status' });
  const goBtn = chip('Go to smallest area', 'Move the crosshair to the narrowest level', () => {
    if (result && core.crosshair) core.crosshair.setToolCenter([...result.min.centre]);
  });
  const lo = h('span');
  const hi = h('span');
  const legend = h('div', { class: 'awlegend' }, lo, h('i', { style: `background:linear-gradient(90deg, rgb(${areaColor(0, 0, 1)}), rgb(${areaColor(0.5, 0, 1)}), rgb(${areaColor(1, 0, 1)}))` }), hi);
  const el = section('Airway', controls, note, legend, h('div', { class: 'chips' }, goBtn));

  const paint = () => {
    el.style.display = isDental() ? '' : 'none';
    if (!core.meta) return;
    const a = airway();
    el.style.display = isDental() && !(readOnly && !complete(a)) ? '' : 'none';
    controls.style.display = readOnly ? 'none' : '';
    pickBtn.classList.toggle('on', state.tool === 'airway');
    topBtn.classList.toggle('on', Number.isFinite(a.top));
    bottomBtn.classList.toggle('on', Number.isFinite(a.bottom));
    clearBtn.disabled = !Number.isFinite(a.top) && !Number.isFinite(a.bottom) && !a.seed;
    const L = core.meta.landmarks;
    limitRow.style.display = a.seed ? '' : 'none';
    limit.set(limitOf(a), Math.round(L.air), Math.round(L.soft));
    limitVal.textContent = Math.round(limitOf(a));
    const lines = result ? airwayLines(result) : [];
    const next = !Number.isFinite(a.top)
      ? 'Move the crosshair to the top of the airway, then Set top.'
      : !Number.isFinite(a.bottom)
        ? 'Move the crosshair to the bottom of the airway, then Set bottom.'
        : !a.seed
          ? 'Press Click inside, then click the airway in a slice view.'
          : busy
            ? 'Measuring…'
            : problem === 'failed'
              ? 'The airway could not be measured.'
              : airwayProblem(problem);
    note.replaceChildren(...(lines.length ? [lines[0], h('br'), lines[1]] : [next]));
    note.classList.toggle('bad', !lines.length && !!problem);
    legend.style.display = result ? '' : 'none';
    goBtn.style.display = result ? '' : 'none';
    if (result) {
      lo.textContent = `${Math.round(range[0])} mm²`;
      hi.textContent = `${Math.round(range[1])} mm²`;
    }
  };
  return { el, render: paint };
}

const render = () => panel && panel.render();

// ───────────────────────── Wiring ─────────────────────────

export function initAirway(userInterface) {
  ui = userInterface;
  panel = buildPanel();
  const pin = document.querySelector('.panel .pin');
  if (pin) pin.append(panel.el);
  render();
  for (const id of MPR) {
    const host = core.hosts[id];
    host.addEventListener(Enums.Events.CAMERA_MODIFIED, redraw);
    let down = null;
    host.addEventListener('pointerdown', (e) => {
      down = e.button === 0 && state.tool === 'airway' ? { x: e.clientX, y: e.clientY } : null;
    }, true);
    host.addEventListener('pointerup', (e) => {
      if (!down || state.tool !== 'airway' || !core.volumeId) return;
      const moved = Math.hypot(e.clientX - down.x, e.clientY - down.y) > (e.pointerType === 'touch' ? 9 : 4);
      down = null;
      if (moved) return;
      const r = host.getBoundingClientRect();
      setAirway({ seed: [...vp(id).canvasToWorld([e.clientX - r.left, e.clientY - r.top])] });
      set({ tool: 'crosshair' });
    }, true);
  }
  window.addEventListener('resize', redraw);
  subscribe((s, changed) => {
    if (changed.has('phase') && s.phase === 'empty') {
      job++;
      clearTimeout(timer);
      jobKey = '';
      result = null;
      busy = false;
      problem = '';
      dropMesh();
    }
    if (changed.has('plan') || changed.has('phase')) refill();
    if (['plan', 'tool', 'phase', 'meta'].some((k) => changed.has(k))) render();
    if (['plan', 'phase', 'layout', 'focus', 'panelOpen'].some((k) => changed.has(k))) redraw();
  });
  refill();
}
