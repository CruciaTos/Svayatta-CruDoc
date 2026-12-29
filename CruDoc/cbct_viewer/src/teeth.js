// "3D mouth": mark the biting edge and root end of each tooth in the slice views, and the app's 3D mouth takes
// the patient's own positions and sizes from them (dental3d/src/fit). For explaining only.
// Shown only when the app says the scan can be used for it (?fit=1), saved with the scan in state.json.
import { Enums } from '@cornerstonejs/core';
import { core, vp, MPR } from './core.js';
import { state, set, subscribe, bus, readOnly } from './state.js';
import { h, svgEl, section, segmented, chipRow } from './chrome.js';
import { scanKind } from './presets3d.js';
import { planeDistance } from './plan.js';
import { ORDER, archOf, addPoint, undoPoint, toggleMissing, nextTooth, canFit, fitRequest, askFor, isFull } from './teethmarks.js';

const COLOR = '#6FB7FF';
const NEAR = 1.5; // mm from the slice: drawn solid
const FAR = 4; // further away: not drawn, except the tooth being marked
const params = new URLSearchParams(location.search);
const allowed = readOnly ? null : params.get('fit'); // '1', or 'link' when the scan has no patient yet
export const chartMissing = (params.get('gone') || '').split(',').map(Number).filter(Boolean);

const groups = {};
let ui = null;
let queued = false;
let refused = params.get('note') || '';

const teeth = () => state.teeth;
const isDental = () => !!core.meta && scanKind(core.meta) === 'dental';
const put = (t) => { refused = ''; set({ teeth: t }); };
const look = (p) => { if (p && core.crosshair) core.crosshair.setToolCenter([...p]); };

function mark(p) {
  const was = teeth().now;
  if (!was) return;
  put(addPoint(teeth(), p));
  // the other views turn to this tooth; once it is done, back to the height of the crowns for the next one
  const m = teeth().marks[was];
  look(isFull(teeth(), was) ? m.edge : p);
}

function undo() { put(undoPoint(teeth())); }

function drawView(id) {
  if (!groups[id]) {
    groups[id] = svgEl('g', { class: 'teethmarks' });
    ui.frames[id].svg.append(groups[id]);
  }
  const g = groups[id];
  g.replaceChildren();
  const v = vp(id);
  if (!v || !core.geo || !allowed || !isDental()) return;
  const { viewPlaneNormal: n, focalPoint: o } = v.getCamera();
  for (const [fdi, m] of Object.entries(teeth().marks)) {
    const at = (p) => { const mm = Math.abs(planeDistance(p, o, n)); return { xy: v.worldToCanvas(p), near: mm <= NEAR, mm }; };
    const now = Number(fdi) === teeth().now;
    const pts = Object.entries(m).map(([k, p]) => [k, at(p)]).filter(([, q]) => now || q.mm <= FAR);
    if (m.edge && m.apex && pts.length > 1) {
      const [a, b] = [at(m.edge), at(m.apex)];
      g.append(svgEl('line', { x1: a.xy[0], y1: a.xy[1], x2: b.xy[0], y2: b.xy[1], stroke: COLOR, 'stroke-width': 1.25, 'stroke-opacity': a.near && b.near ? 0.9 : 0.2 }));
    }
    for (const [k, { xy, near }] of pts) {
      const op = near ? 1 : 0.35;
      g.append(svgEl('circle', { cx: xy[0], cy: xy[1], r: now ? 4.5 : 3.5, fill: k === 'apex' ? '#0B0E14' : COLOR, stroke: k === 'apex' ? COLOR : '#0B0E14', 'stroke-width': 1.5, opacity: op }));
      if (k !== 'edge' && !(k === 'apex' && !m.edge)) continue;
      const t = svgEl('text', { x: xy[0] + 7, y: xy[1] + 4, 'font-size': 11, 'font-weight': 600, fill: COLOR, stroke: '#0B0E14', 'stroke-width': 3, 'paint-order': 'stroke', opacity: op, 'font-family': 'Geist, sans-serif' });
      t.textContent = fdi;
      g.append(t);
    }
  }
}

function redraw() {
  if (queued) return;
  queued = true;
  requestAnimationFrame(() => {
    queued = false;
    for (const id of MPR) drawView(id);
  });
}

function buildPanel() {
  let arch = 'upper';
  const button = (text, title, onclick) => h('button', { class: 'chip', type: 'button', text, title, onclick });
  const markBtn = button('Mark teeth', 'Click each tooth in the slice views (T)', () => set({ tool: state.tool === 'teeth' ? 'crosshair' : 'teeth' }));
  const undoBtn = button('Undo', 'Take back the last click', undo);
  const goneBtn = button('Not there', 'This tooth is missing', () => put(toggleMissing(teeth())));
  const sidesBtn = button('Sides too', 'Also click the mesial and distal side of each tooth: shows turned teeth, and closer widths', () => {
    const t = { ...teeth(), sides: !teeth().sides };
    put({ ...t, now: nextTooth(t) });
  });
  const archSeg = segmented([['upper', 'Upper'], ['lower', 'Lower']], (a) => {
    arch = a;
    const open = ORDER[a].find((f) => f % 10 !== 8 && !isFull(teeth(), f) && !teeth().missing.includes(f));
    put({ ...teeth(), now: open || ORDER[a][1] });
  });
  const pickTooth = (key) => {
    const f = Number(key);
    put({ ...teeth(), now: f });
    const m = teeth().marks[f];
    if (m) look(m.edge || m.apex);
    if (state.tool !== 'teeth') set({ tool: 'teeth' });
  };
  const strips = Object.fromEntries(Object.entries(ORDER).map(([a, list]) => [a, chipRow(list.map((f) => [String(f), String(f)]), pickTooth)]));
  for (const s of Object.values(strips)) s.el.classList.add('teethstrip');
  const say = h('p', { class: 'pnote', role: 'status' });
  const fitBtn = button('Fit 3D mouth', 'Open the 3D mouth with these positions', () => bus.emit('post', { type: 'fit-teeth', ...fitRequest(teeth()) }));
  const tools = h('div', {}, archSeg.el, strips.upper.el, strips.lower.el, h('div', { class: 'chips' }, undoBtn, goneBtn, sidesBtn, fitBtn));
  const el = section('3D mouth', h('div', { class: 'chips' }, markBtn), say, tools);

  const render = () => {
    el.style.display = allowed && isDental() ? '' : 'none';
    const t = teeth();
    const linked = allowed === '1';
    const on = state.tool === 'teeth';
    markBtn.style.display = linked ? '' : 'none';
    markBtn.classList.toggle('on', on);
    el.classList.toggle('marking', on);
    const count = Object.keys(t.marks).length;
    tools.style.display = linked && (on || count) ? '' : 'none';
    if (t.now) arch = archOf(t.now);
    archSeg.mark(arch);
    for (const [a, s] of Object.entries(strips)) {
      s.el.style.display = a === arch ? '' : 'none';
      s.mark(String(t.now));
      [...s.el.children].forEach((b, i) => {
        const f = ORDER[a][i];
        b.classList.toggle('done', isFull(t, f));
        b.classList.toggle('gone', t.missing.includes(f));
      });
    }
    undoBtn.disabled = !t.history.length;
    goneBtn.disabled = !t.now;
    goneBtn.textContent = t.missing.includes(t.now) ? 'It is there' : 'Not there';
    sidesBtn.classList.toggle('on', t.sides);
    fitBtn.disabled = !canFit(t);
    fitBtn.classList.toggle('on', canFit(t) && !t.now);
    say.textContent = !linked
      ? 'Link this scan to a patient to fit their 3D mouth.'
      : refused || (on ? askFor(t) : count ? `${count} teeth marked. For explaining only.` : 'Shows this patient’s own tooth positions and roots in 3D. For explaining only.');
    say.classList.toggle('bad', !!refused);
  };
  return { el, render };
}

export function initTeeth(userInterface) {
  ui = userInterface;
  if (!allowed) return;
  const panel = buildPanel();
  const pin = document.querySelector('.panel .pin');
  if (pin) pin.append(panel.el);
  panel.render();
  if (refused) set({ panelOpen: true });
  for (const id of MPR) {
    const host = core.hosts[id];
    host.addEventListener(Enums.Events.CAMERA_MODIFIED, redraw);
    let down = null;
    host.addEventListener('pointerdown', (e) => {
      down = e.button === 0 && e.isPrimary && state.tool === 'teeth' ? { x: e.clientX, y: e.clientY } : null;
    }, true);
    host.addEventListener('pointerup', (e) => {
      if (!down || state.tool !== 'teeth' || !core.volumeId) return;
      const moved = Math.hypot(e.clientX - down.x, e.clientY - down.y) > (e.pointerType === 'touch' ? 9 : 4);
      down = null;
      if (moved) return;
      const r = host.getBoundingClientRect();
      mark([...vp(id).canvasToWorld([e.clientX - r.left, e.clientY - r.top])]);
    }, true);
  }
  window.addEventListener('resize', redraw);
  window.addEventListener('keydown', (e) => {
    if (e.target instanceof HTMLInputElement || e.target instanceof HTMLTextAreaElement || e.ctrlKey || e.metaKey || e.altKey) return;
    if (e.key.toLowerCase() === 't' && allowed === '1' && isDental()) set({ tool: 'teeth', panelOpen: true });
    else if (state.tool === 'teeth' && (e.key === 'Backspace' || e.key === 'Delete')) undo();
    else return;
    e.preventDefault();
  });
  subscribe((s, changed) => {
    if (['teeth', 'tool', 'phase'].some((k) => changed.has(k))) panel.render();
    if (['teeth', 'phase', 'layout', 'focus', 'panelOpen'].some((k) => changed.has(k))) redraw();
  });
}
