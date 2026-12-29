// UI for making orthodontic side & front cephalograms from the leveled 3D CBCT volume.
import { core } from './core.js';
import { state, set, subscribe, bus, readOnly } from './state.js';
import { h, section, row, slider } from './chrome.js';
import { scanKind } from './presets3d.js';
import { sessionFiles } from './session.js';
import {
  orthoPlane,
  levelBasis,
  projectOrtho,
  projectOrthoAsync,
  orthoToGray8,
  inspectCoverage,
  orthoMetaParams,
} from './ortho.js';

const ALLOW_ORTHO = typeof location === 'undefined' || new URLSearchParams(location.search).get('ortho') !== '0';
const isOrthoAllowed = () => ALLOW_ORTHO && !!core.meta && scanKind(core.meta) === 'dental';

let panel = null;
let previewTimer = null;
let exportBusy = false;
let lastCovKey = '';
let coverage = null;
let lastPreviewKey = '';
let lastPreview = { side: null, front: null };

const els = {};

function orthoState() {
  const o = state.plan && state.plan.ortho;
  return {
    roll: Number.isFinite(o && o.roll) ? o.roll : 0,
    pitch: Number.isFinite(o && o.pitch) ? o.pitch : 0,
    yaw: Number.isFinite(o && o.yaw) ? o.yaw : 0,
  };
}

function setOrtho(patch) {
  if (readOnly) return;
  set({ plan: { ortho: { ...state.plan.ortho, ...orthoState(), ...patch } } });
}

export function orthoDebug() {
  return {
    allowed: isOrthoAllowed(),
    level: orthoState(),
    coverage,
    exportBusy,
    previews: {
      side: lastPreview.side ? { width: lastPreview.side.width, height: lastPreview.side.height, mmPerPx: lastPreview.side.mmPerPx } : null,
      front: lastPreview.front ? { width: lastPreview.front.width, height: lastPreview.front.height, mmPerPx: lastPreview.front.mmPerPx } : null,
    },
  };
}

function paintGray8(canvas, gray) {
  const { width, height, pixels } = gray;
  if (canvas.width !== width || canvas.height !== height) {
    canvas.width = width;
    canvas.height = height;
  }
  const ctx = canvas.getContext('2d');
  const img = ctx.createImageData(width, height);
  const d = img.data;
  for (let i = 0, j = 0; i < pixels.length; i++, j += 4) {
    const g = pixels[i];
    d[j] = d[j + 1] = d[j + 2] = g;
    d[j + 3] = 255;
  }
  ctx.putImageData(img, 0, 0);
}

function refreshCoverage() {
  if (!core.voxels || !core.geo || !isOrthoAllowed()) {
    coverage = null;
    lastCovKey = '';
    return;
  }
  const o = orthoState();
  const key = `${core.geo.dims.join(',')}|${o.roll.toFixed(1)}|${o.pitch.toFixed(1)}|${o.yaw.toFixed(1)}|${state.phase}`;
  if (key === lastCovKey) return;
  lastCovKey = key;
  coverage = inspectCoverage(core.voxels, core.geo, core.meta, o);
}

function updatePreviews() {
  if (!core.voxels || !core.geo || !isOrthoAllowed() || !els.sideCanvas) return;
  const o = orthoState();
  const key = JSON.stringify([o, core.geo.dims]);
  if (key === lastPreviewKey) return; // another part of the plan changed
  lastPreviewKey = key;
  const params = orthoMetaParams(core.meta);
  const basis = levelBasis(o.roll, o.pitch, o.yaw);
  for (const [view, canvas] of [['side', els.sideCanvas], ['front', els.frontCanvas]]) {
    const pl = orthoPlane(core.geo, view, basis, { maxSide: 140 });
    const stepMm = Math.max(pl.rayStepMm, pl.tSpan / 120);
    const proj = projectOrtho(core.voxels, core.geo, {
      view,
      ...o,
      ...params,
      maxSide: 140,
      stepMm,
    });
    lastPreview[view] = proj;
    paintGray8(canvas, orthoToGray8(proj));
  }
  refreshCoverage();
  if (panel) panel.render();
}

function schedulePreviews(delay = 60) {
  clearTimeout(previewTimer);
  previewTimer = setTimeout(updatePreviews, delay);
}

const toBlob = (canvas) => new Promise((resolve) => canvas.toBlob(resolve, 'image/png'));

async function exportOrtho(viewKind) {
  if (readOnly || exportBusy || !core.voxels || !core.geo || !isOrthoAllowed()) return;
  exportBusy = true;
  if (panel) panel.render();
  const voxels = core.voxels;
  const geo = core.geo;
  const o = orthoState();
  try {
    const proj = await projectOrthoAsync(
      voxels,
      geo,
      { view: viewKind, ...o, ...orthoMetaParams(core.meta), maxSide: 1200 },
      10,
      () => core.voxels !== voxels,
    );
    if (!proj || core.voxels !== voxels) return;
    const gray = orthoToGray8(proj);
    const canvas = document.createElement('canvas');
    paintGray8(canvas, gray);
    const blob = await toBlob(canvas);
    if (!blob) return;

    refreshCoverage();
    const name = `snap_${Date.now() % 1000000000}.png`;
    if (await sessionFiles.put(name, blob)) {
      bus.emit('post', {
        type: 'ortho-ceph',
        file: name,
        viewKind,
        mmPerPx: proj.mmPerPx,
        width: proj.width,
        height: proj.height,
        partial: !!(coverage && coverage.partial),
        coverageNote: (coverage && coverage.message) || '',
        roll: o.roll,
        pitch: o.pitch,
        yaw: o.yaw,
      });
      return;
    }

    // Dev harness fallback outside Flutter: trigger download.
    const a = document.createElement('a');
    a.href = URL.createObjectURL(blob);
    a.download = `ortho_${viewKind}.png`;
    a.click();
    setTimeout(() => URL.revokeObjectURL(a.href), 4000);
  } catch (err) {
    console.warn('CBCT viewer: ortho projection', err);
  } finally {
    exportBusy = false;
    if (panel) panel.render();
  }
}

function buildPanel() {
  const mkSlider = (labelText, key, title) => {
    const val = h('span', { class: 'val' });
    const s = slider(-30, 30, 0.5, (v) => setOrtho({ [key]: v }));
    const r = row(labelText, s.el, val);
    r.title = title;
    return {
      row: r,
      set(v) {
        s.set(v, -30, 30);
        val.textContent = `${v > 0 ? '+' : ''}${v.toFixed(1)}°`;
      },
    };
  };

  const rollCtl = mkSlider('Tilt L–R', 'roll', 'Level head side to side');
  const yawCtl = mkSlider('Turn L–R', 'yaw', 'Level head rotation');
  const pitchCtl = mkSlider('Chin', 'pitch', 'Tilt chin up or down');
  const resetBtn = h('button', {
    class: 'chip',
    type: 'button',
    text: 'Reset level',
    onclick: () => setOrtho({ roll: 0, pitch: 0, yaw: 0 }),
  });

  const makeCard = (label, leftLt, rightLt) => {
    const cv = h('canvas', { class: 'ortho-cv' });
    const guides = h(
      'div',
      { class: 'ortho-guides' },
      h('i', { class: 'ortho-h' }),
      h('i', { class: 'ortho-v' }),
      h('span', { class: 'ortho-lt l', text: leftLt }),
      h('span', { class: 'ortho-lt r', text: rightLt }),
    );
    const card = h(
      'div',
      { class: 'ortho-card' },
      h('div', { class: 'ortho-frame' }, cv, guides),
      h('span', { class: 'ortho-lbl', text: label }),
    );
    return { card, cv };
  };

  const sideCard = makeCard('Side (L-R sum)', 'P', 'A');
  const frontCard = makeCard('Front (A-P sum)', 'R', 'L');
  els.sideCanvas = sideCard.cv;
  els.frontCanvas = frontCard.cv;

  const previews = h('div', { class: 'ortho-grid' }, sideCard.card, frontCard.card);
  const covNote = h('p', { class: 'pnote bad' });
  const sideBtn = h('button', {
    class: 'chip',
    type: 'button',
    text: 'Open side ceph',
    onclick: () => exportOrtho('side'),
  });
  const frontBtn = h('button', {
    class: 'chip',
    type: 'button',
    text: 'Open front ceph',
    onclick: () => exportOrtho('front'),
  });
  const levelWrap = h('div', {}, rollCtl.row, yawCtl.row, pitchCtl.row, h('div', { class: 'chips' }, resetBtn));
  const actionWrap = h('div', { class: 'chips' }, sideBtn, frontBtn);
  const el = section('Ortho pictures', levelWrap, previews, covNote, actionWrap);

  const render = () => {
    const show = isOrthoAllowed();
    el.style.display = show ? '' : 'none';
    if (!show) return;

    const o = orthoState();
    levelWrap.style.display = readOnly ? 'none' : '';
    actionWrap.style.display = readOnly ? 'none' : '';
    rollCtl.set(o.roll);
    yawCtl.set(o.yaw);
    pitchCtl.set(o.pitch);
    resetBtn.disabled = o.roll === 0 && o.pitch === 0 && o.yaw === 0;

    const ready = !!core.voxels && (state.phase === 'preview' || state.phase === 'full');
    previews.style.display = ready ? '' : 'none';
    sideBtn.disabled = exportBusy || state.phase !== 'full';
    frontBtn.disabled = exportBusy || state.phase !== 'full';
    sideBtn.textContent = exportBusy ? 'Creating…' : 'Open side ceph';
    frontBtn.textContent = exportBusy ? 'Creating…' : 'Open front ceph';

    if (coverage && coverage.partial) {
      covNote.textContent = coverage.message;
      covNote.style.display = '';
    } else {
      covNote.textContent = '';
      covNote.style.display = 'none';
    }
  };

  return { el, render };
}

export function initOrtho() {
  panel = buildPanel();
  const pin = document.querySelector('.panel .pin');
  if (pin) pin.append(panel.el);
  panel.render();

  subscribe((s, changed) => {
    if (changed.has('phase') && s.phase === 'empty') {
      clearTimeout(previewTimer);
      coverage = null;
      lastCovKey = '';
      lastPreviewKey = '';
      lastPreview = { side: null, front: null };
    }
    if (changed.has('phase') && (s.phase === 'preview' || s.phase === 'full')) {
      schedulePreviews(s.phase === 'full' ? 120 : 20);
    }
    if (changed.has('plan')) {
      schedulePreviews(40);
    }
    if (['phase', 'meta', 'plan'].some((k) => changed.has(k))) {
      panel.render();
    }
  });
}
