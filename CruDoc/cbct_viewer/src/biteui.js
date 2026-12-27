// Bite and jaw width: the dentist puts the crosshair on a spot and presses Place.
import { Enums } from '@cornerstonejs/core';
import { core, vp, sub, dot, MPR } from './core.js';
import { state, set, subscribe, readOnly } from './state.js';
import { h, svgEl, section, segmented } from './chrome.js';
import { scanKind } from './presets3d.js';
import { BITE_GROUPS, BITE_POINTS, biteText, measureBite } from './bite.js';

const ALLOW_ORTHO = typeof location === 'undefined' || new URLSearchParams(location.search).get('ortho') !== '0';
const allowed = () => ALLOW_ORTHO && !!core.meta && scanKind(core.meta) === 'dental';
const COLOR = '#E9AE45';

let ui = null;
let panel = null;
let group = BITE_GROUPS[0].key;
let undoStack = [];
let drawQueued = false;
const layers = {};

const points = () => (state.plan.bite && state.plan.bite.points) || {};
const shownGroup = () => BITE_GROUPS.find((g) => g.key === group);

function save(next) {
  if (readOnly) return;
  set({ plan: { bite: { ...state.plan.bite, points: next } } });
}

function change(id, p) {
  if (readOnly) return;
  undoStack.push(points());
  if (undoStack.length > 40) undoStack.shift();
  const next = { ...points() };
  if (p) next[id] = [...p];
  else delete next[id];
  save(next);
}

export function biteDebug() {
  return { allowed: allowed(), points: points(), results: measureBite(points(), state.plan.ortho) };
}

// The chosen group's points on the slices, faint when the slice is not through them.
function draw() {
  for (const id of MPR) {
    if (!layers[id]) {
      layers[id] = svgEl('g', { class: 'bite-marks' });
      ui.frames[id].svg.append(layers[id]);
    }
    layers[id].replaceChildren();
    const v = vp(id);
    if (!v || !core.geo || !allowed()) continue;
    const cam = v.getCamera();
    const near = Math.max(1, Math.max(...core.geo.spacing) * 2);
    for (const key of shownGroup().points) {
      const p = points()[key];
      if (!p) continue;
      const opacity = Math.abs(dot(sub(p, cam.focalPoint), cam.viewPlaneNormal)) <= near ? 0.95 : 0.35;
      const [x, y] = v.worldToCanvas(p);
      const text = svgEl('text', { x: x + 6, y: y - 5, 'font-size': 10, 'font-weight': 600, fill: COLOR, opacity, 'font-family': 'Geist, system-ui, sans-serif' });
      text.textContent = BITE_POINTS[key][0];
      layers[id].append(svgEl('circle', { cx: x, cy: y, r: 3, fill: COLOR, stroke: '#0B0E14', 'stroke-width': 1.2, opacity }), text);
    }
  }
}

function drawSoon() {
  if (drawQueued) return;
  drawQueued = true;
  requestAnimationFrame(() => {
    drawQueued = false;
    draw();
  });
}

function buildPanel() {
  const seg = segmented(BITE_GROUPS.map((g) => [g.key, g.label]), (key) => {
    group = key;
    render();
    drawSoon();
  });
  const hint = h('p', { class: 'pnote', text: 'Level the head first. Then put the crosshair on each spot and press Place.' });
  const list = h('div', { class: 'bitelist' });
  const results = h('div', { class: 'biteresults' });
  const undo = h('button', {
    class: 'chip',
    type: 'button',
    text: 'Undo',
    onclick: () => {
      if (undoStack.length) save(undoStack.pop());
    },
  });
  const undoRow = h('div', { class: 'chips' }, undo);
  const el = section('Bite and jaw width', seg.el, hint, list, undoRow, results);
  el.classList.add('bite');

  function render() {
    const has = Object.keys(points()).length > 0;
    const show = allowed() && !(readOnly && !has);
    el.style.display = show ? '' : 'none';
    if (!show) return;
    seg.mark(group);
    hint.style.display = undoRow.style.display = readOnly ? 'none' : '';
    undo.disabled = !undoStack.length;

    list.replaceChildren(...shownGroup().points.map((id) => {
      const [name, where] = BITE_POINTS[id];
      const p = points()[id];
      const chip = (text, label, onclick) => h('button', { class: 'chip', type: 'button', text, title: label, 'aria-label': label, onclick });
      return h(
        'div',
        { class: 'prow' },
        p
          ? h('button', { class: 'bitename placed', type: 'button', title: `Go to ${name}`, onclick: () => core.crosshair && core.crosshair.setToolCenter([...p]) }, name, h('small', { text: where }))
          : h('span', { class: 'bitename' }, name, h('small', { text: where })),
        readOnly ? null : chip(p ? 'Move' : 'Place', `${p ? 'Move' : 'Place'} ${name} at the crosshair`, () => {
          const at = core.crosshair && core.crosshair.toolCenter;
          if (at && state.phase === 'full') change(id, at);
        }),
        p && !readOnly ? chip('×', `Clear ${name}`, () => change(id, null)) : null,
      );
    }));

    const all = measureBite(points(), state.plan.ortho);
    results.replaceChildren(...shownGroup().results.map((key) => {
      const r = all.find((x) => x.key === key);
      return h(
        'div',
        { class: 'prow' },
        h('span', { class: 'bitename' }, r.label, r.missing.length && !readOnly ? h('small', { text: `Needs ${r.missing.map((id) => BITE_POINTS[id][0].toLowerCase()).join(', ')}` }) : null),
        h('span', { class: r.warn ? 'biteval bad' : r.value == null ? 'biteval none' : 'biteval', text: biteText(r) }),
      );
    }));
  }
  return { el, render };
}

export function initBite(userInterface) {
  ui = userInterface;
  panel = buildPanel();
  const pin = document.querySelector('.panel .pin');
  if (pin) pin.append(panel.el);
  panel.render();
  for (const id of MPR) core.hosts[id].addEventListener(Enums.Events.CAMERA_MODIFIED, drawSoon);
  window.addEventListener('resize', drawSoon);
  subscribe((s, changed) => {
    if (changed.has('phase') && s.phase === 'empty') undoStack = [];
    if (['plan', 'phase', 'meta'].some((k) => changed.has(k))) {
      panel.render();
      drawSoon();
    }
    if (['layout', 'focus', 'panelOpen'].some((k) => changed.has(k))) drawSoon();
  });
}
