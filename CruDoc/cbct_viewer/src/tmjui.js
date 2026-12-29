// Jaw joints (TMJ): lets the dentist click the right and left condyles on the
// CBCT scan, rotate each condylar axis if needed, and view slices along and
// across both condyles side by side (pictures only, no judgement).
import { Enums } from '@cornerstonejs/core';
import { core, vp, add, mul, sub, dot } from './core.js';
import { state, set, subscribe, bus, readOnly } from './state.js';
import { h, svgEl, section, row, slider } from './chrome.js';
import { scanKind } from './presets3d.js';
import { sessionFiles } from './session.js';
import { condyleAxes, sliceCondyle, sidesSwapped } from './tmj.js';

const ALLOW_ORTHO = typeof location === 'undefined' || new URLSearchParams(location.search).get('ortho') !== '0';
const isTmjAllowed = () => ALLOW_ORTHO && !!core.meta && scanKind(core.meta) === 'dental';
const COLOR_R = '#E9AE45';
const COLOR_L = '#2FC1AE';
const SCALE_BAR_MM = 10;

let ui = null;
let panel = null;
let overlay = null;
let axialGroup = null;
let open = false;
let roOffsets = { rightOffset: null, leftOffset: null };
let drawQueued = false;

const els = {};

function tmjState() {
  const t = state.plan && state.plan.tmj;
  return {
    right: t && Array.isArray(t.right) ? t.right : null,
    left: t && Array.isArray(t.left) ? t.left : null,
    rightAngle: Number.isFinite(t && t.rightAngle) ? t.rightAngle : 0,
    leftAngle: Number.isFinite(t && t.leftAngle) ? t.leftAngle : 0,
    rightOffset: readOnly && roOffsets.rightOffset != null ? roOffsets.rightOffset : (Number.isFinite(t && t.rightOffset) ? t.rightOffset : 0),
    leftOffset: readOnly && roOffsets.leftOffset != null ? roOffsets.leftOffset : (Number.isFinite(t && t.leftOffset) ? t.leftOffset : 0),
  };
}

function setTmj(patch) {
  if (readOnly) {
    if ('rightOffset' in patch) roOffsets.rightOffset = patch.rightOffset;
    if ('leftOffset' in patch) roOffsets.leftOffset = patch.leftOffset;
    if (panel) panel.render();
    drawSideBySide();
    return;
  }
  const cur = (state.plan && state.plan.tmj) || {};
  set({ plan: { tmj: { ...cur, ...patch } } });
}

export function tmjDebug() {
  return {
    allowed: isTmjAllowed(),
    open,
    tmj: tmjState(),
  };
}

function paintSlice(canvas, slice) {
  if (!slice) return;
  const { width, height, data, valid } = slice;
  if (canvas.width !== width || canvas.height !== height) {
    canvas.width = width;
    canvas.height = height;
  }
  const { low, high, invert } = state.contrast;
  const lo = low - core.valueOffset;
  const k = 255 / (high - low || 1);
  const ctx = canvas.getContext('2d');
  const img = ctx.createImageData(width, height);
  const px = img.data;
  for (let i = 0, j = 0; i < data.length; i++, j += 4) {
    if (!valid[i]) {
      px[j] = px[j + 1] = px[j + 2] = 0;
      px[j + 3] = 255;
      continue;
    }
    let g = (data[i] - lo) * k;
    g = g < 0 ? 0 : g > 255 ? 255 : g;
    if (invert) g = 255 - g;
    px[j] = px[j + 1] = px[j + 2] = g;
    px[j + 3] = 255;
  }
  ctx.putImageData(img, 0, 0);
}

function drawAxialOverlay() {
  if (!ui || !ui.frames || !ui.frames.axial) return;
  if (!axialGroup) {
    axialGroup = svgEl('g', { class: 'tmj-marks' });
    ui.frames.axial.svg.append(axialGroup);
  }
  axialGroup.replaceChildren();
  const v = vp('axial');
  if (!v || !core.geo || !isTmjAllowed()) return;
  const t = tmjState();
  const cam = v.getCamera();
  const onSlice = Math.max(2, Math.max(...core.geo.spacing) * 3);

  for (const [side, pt, ang, col, lbl] of [
    ['right', t.right, t.rightAngle, COLOR_R, 'R'],
    ['left', t.left, t.leftAngle, COLOR_L, 'L'],
  ]) {
    if (!pt) continue;
    const near = Math.abs(dot(sub(pt, cam.focalPoint), cam.viewPlaneNormal)) <= onSlice;
    const p = v.worldToCanvas(pt);
    const { along, across } = condyleAxes(ang);
    const a1 = v.worldToCanvas(sub(pt, mul(along, 14)));
    const a2 = v.worldToCanvas(add(pt, mul(along, 14)));
    const c1 = v.worldToCanvas(sub(pt, mul(across, 14)));
    const c2 = v.worldToCanvas(add(pt, mul(across, 14)));
    const op = near ? 0.95 : 0.4;

    axialGroup.append(svgEl('line', {
      x1: a1[0], y1: a1[1], x2: a2[0], y2: a2[1],
      stroke: col, 'stroke-width': 1.5, 'stroke-opacity': op,
    }));
    axialGroup.append(svgEl('line', {
      x1: c1[0], y1: c1[1], x2: c2[0], y2: c2[1],
      stroke: col, 'stroke-width': 1.2, 'stroke-dasharray': '4 3', 'stroke-opacity': op,
    }));
    axialGroup.append(svgEl('circle', {
      cx: p[0], cy: p[1], r: 3.5, fill: col, stroke: '#0B0E14', 'stroke-width': 1.2, opacity: op,
    }));
    const txt = svgEl('text', {
      x: p[0] + 7, y: p[1] - 5, 'font-size': 10, 'font-weight': 600,
      fill: col, opacity: op, 'font-family': 'Geist, system-ui, sans-serif',
    });
    txt.textContent = `${lbl} TMJ`;
    axialGroup.append(txt);
    void side;
  }
}

function drawSideBySide() {
  if (!overlay) return;
  overlay.classList.toggle('open', open && isTmjAllowed());
  if (!open || !core.voxels || !core.geo || !isTmjAllowed()) return;

  const t = tmjState();
  const pad = core.meta && core.meta.values && core.meta.values.padValue != null
    ? core.meta.values.padValue - core.valueOffset
    : null;

  for (const [side, center, angleDeg, offsetMm] of [
    ['right', t.right, t.rightAngle, t.rightOffset],
    ['left', t.left, t.leftAngle, t.leftOffset],
  ]) {
    const colEls = els[side];
    colEls.empty.style.display = center ? 'none' : '';
    colEls.grid.style.display = center ? '' : 'none';
    if (!center) continue;

    for (const mode of ['along', 'across']) {
      const slice = sliceCondyle(core.voxels, core.geo, center, {
        mode,
        angleDeg,
        offsetMm,
        fovMm: 36,
        stepMm: 0.2,
        pad,
      });
      paintSlice(colEls[mode].canvas, slice);
      colEls[mode].sub.textContent = offsetMm === 0 ? `${angleDeg}°` : `${angleDeg}° · ${offsetMm > 0 ? '+' : ''}${offsetMm.toFixed(1)} mm`;
      // The square picture is fitted inside its cell, so the bar follows the shorter side.
      const cv = colEls[mode].canvas;
      const shown = Math.min(cv.clientWidth, cv.clientHeight);
      colEls[mode].bar.style.width = `${((SCALE_BAR_MM / 36) * shown).toFixed(1)}px`;
    }
  }
}

function scheduleDraw() {
  if (drawQueued) return;
  drawQueued = true;
  requestAnimationFrame(() => {
    drawQueued = false;
    try {
      drawAxialOverlay();
      drawSideBySide();
    } catch (err) {
      console.warn('CBCT viewer: tmj', err);
    }
  });
}

const toBlob = (canvas) => new Promise((resolve) => canvas.toBlob(resolve, 'image/png'));

async function saveTmjPicture() {
  if (readOnly || !core.voxels || !core.geo || !isTmjAllowed()) return;
  const t = tmjState();
  if ((!t.right && !t.left) || sidesSwapped(t.right, t.left)) return;

  const wasOpen = open;
  if (!wasOpen) {
    open = true;
    drawSideBySide();
  }

  // Compose a crisp 2x2 PNG of Right (Along, Across) and Left (Along, Across).
  const cell = 240;
  const pad = 16;
  const head = 28;
  const w = pad * 3 + cell * 2;
  const hh = pad * 3 + head * 2 + cell * 2;
  const out = document.createElement('canvas');
  out.width = w;
  out.height = hh;
  const ctx = out.getContext('2d');
  ctx.fillStyle = '#06080C';
  ctx.fillRect(0, 0, w, hh);

  const slots = [
    { x: pad, y: pad + head, title: 'Right · Along', cv: els.right.along.canvas, has: !!t.right, lt: ['R', 'L'] },
    { x: pad * 2 + cell, y: pad + head, title: 'Left · Along', cv: els.left.along.canvas, has: !!t.left, lt: ['R', 'L'] },
    { x: pad, y: pad * 2 + head * 2 + cell, title: 'Right · Across', cv: els.right.across.canvas, has: !!t.right, lt: ['A', 'P'] },
    { x: pad * 2 + cell, y: pad * 2 + head * 2 + cell, title: 'Left · Across', cv: els.left.across.canvas, has: !!t.left, lt: ['A', 'P'] },
  ];

  ctx.font = '600 13px Geist, system-ui, sans-serif';
  for (const s of slots) {
    ctx.fillStyle = '#E7EAF0';
    ctx.fillText(s.title, s.x, s.y - 8);
    ctx.fillStyle = '#000000';
    ctx.fillRect(s.x, s.y, cell, cell);
    if (s.has && s.cv.width > 0) {
      ctx.drawImage(s.cv, s.x, s.y, cell, cell);
      ctx.fillStyle = '#8C94A3';
      ctx.font = '600 11px Geist, system-ui, sans-serif';
      ctx.fillText(s.lt[0], s.x + 6, s.y + cell / 2);
      ctx.fillText(s.lt[1], s.x + cell - 14, s.y + cell / 2);
      ctx.fillText('S', s.x + cell / 2 - 4, s.y + 14);
      ctx.fillText('I', s.x + cell / 2 - 2, s.y + cell - 6);
    } else {
      ctx.fillStyle = '#5D6573';
      ctx.font = '12px Geist, system-ui, sans-serif';
      ctx.fillText('Not marked', s.x + 12, s.y + 24);
    }
    ctx.font = '600 13px Geist, system-ui, sans-serif';
  }

  const blob = await toBlob(out);
  if (!wasOpen) {
    open = false;
    drawSideBySide();
  }
  if (!blob) return;
  const name = `snap_${Date.now() % 1000000000}.png`;
  if (await sessionFiles.put(name, blob)) {
    bus.emit('post', { type: 'snapshot', file: name, view: 'tmj' });
    return;
  }
  const a = document.createElement('a');
  a.href = URL.createObjectURL(blob);
  a.download = 'tmj_condyles.png';
  a.click();
  setTimeout(() => URL.revokeObjectURL(a.href), 4000);
}

function buildOverlay() {
  const makeCell = (sideLabel, kindLabel, leftLt, rightLt) => {
    const canvas = h('canvas', { class: 'tmj-cv' });
    const sub = h('small');
    const bar = h('i', { class: 'bar' });
    const cell = h(
      'div',
      { class: 'tmj-cell' },
      canvas,
      h('div', { class: 'tmj-tag' }, h('span', { text: `${sideLabel} · ${kindLabel}` }), sub),
      h('span', { class: 'tmj-lt t', text: 'S' }),
      h('span', { class: 'tmj-lt b', text: 'I' }),
      h('span', { class: 'tmj-lt l', text: leftLt }),
      h('span', { class: 'tmj-lt r', text: rightLt }),
      h('div', { class: 'scale' }, h('span', { class: 'lbl', text: `${SCALE_BAR_MM} mm` }), bar),
    );
    return { cell, canvas, sub, bar };
  };

  const makeCol = (side, titleText) => {
    const along = makeCell(titleText, 'Along', 'R', 'L');
    const across = makeCell(titleText, 'Across', 'A', 'P');
    const grid = h('div', { class: 'tmj-slices' }, along.cell, across.cell);
    const empty = h('div', { class: 'tmj-empty', text: `Click the ${side} condyle in a slice or 3D view to show slices here.` });
    els[side] = { along, across, grid, empty };
    return h('div', { class: 'tmj-col' }, h('div', { class: 'tmj-colhead', text: `${titleText} condyle` }), empty, grid);
  };

  const saveBtn = h('button', {
    class: 'chip',
    type: 'button',
    text: 'Save picture',
    onclick: saveTmjPicture,
  });
  els.overlaySaveBtn = saveBtn;

  const closeBtn = h('button', {
    class: 'chip',
    type: 'button',
    text: 'Close',
    onclick: () => {
      open = false;
      if (panel) panel.render();
      drawSideBySide();
    },
  });

  const bar = h(
    'div',
    { class: 'tmj-bar' },
    h('span', { class: 'tmj-title', text: 'Jaw joints (TMJ) · side by side' }),
    h('span', { class: 'spacer' }),
    saveBtn,
    closeBtn,
  );

  // Radiological left-right: Right condyle on left, Left condyle on right.
  const cols = h('div', { class: 'tmj-cols' }, makeCol('right', 'Right'), makeCol('left', 'Left'));
  const el = h('div', { class: 'tmj-view' }, bar, cols);
  return el;
}

function buildPanel() {
  const chip = (text, title, onclick) => h('button', { class: 'chip', type: 'button', text, title, onclick });
  const pickR = chip('Pick right', 'Click the right condyle in any slice or 3D view', () =>
    set({ tool: state.tool === 'tmj-right' ? 'crosshair' : 'tmj-right' }),
  );
  const pickL = chip('Pick left', 'Click the left condyle in any slice or 3D view', () =>
    set({ tool: state.tool === 'tmj-left' ? 'crosshair' : 'tmj-left' }),
  );
  const clearBtn = chip('Clear', 'Clear condyle points', () => {
    open = false;
    setTmj({ right: null, left: null, rightAngle: 0, leftAngle: 0, rightOffset: 0, leftOffset: 0 });
    if (state.tool === 'tmj-right' || state.tool === 'tmj-left') set({ tool: 'crosshair' });
  });

  const mkAngle = (labelText, key) => {
    const val = h('span', { class: 'val' });
    const s = slider(-45, 45, 1, (v) => setTmj({ [key]: v }));
    return {
      row: row(labelText, s.el, val),
      set(v) {
        s.set(v, -45, 45);
        val.textContent = `${Math.round(v)}°`;
      },
    };
  };
  const mkOffset = (labelText, key) => {
    const val = h('span', { class: 'val' });
    const s = slider(-10, 10, 0.5, (v) => setTmj({ [key]: v }));
    return {
      row: row(labelText, s.el, val),
      set(v) {
        s.set(v, -10, 10);
        val.textContent = `${v > 0 ? '+' : ''}${v.toFixed(1)} mm`;
      },
    };
  };

  const rAng = mkAngle('Right angle', 'rightAngle');
  const lAng = mkAngle('Left angle', 'leftAngle');
  const rOff = mkOffset('Right slice', 'rightOffset');
  const lOff = mkOffset('Left slice', 'leftOffset');

  const viewBtn = chip('Side by side', 'View right and left condyle slices side by side', () => {
    open = !open;
    render();
    drawSideBySide();
  });
  const saveBtn = chip('Save picture', 'Save side-by-side TMJ picture to the study', saveTmjPicture);
  const note = h('p', { class: 'pnote' });
  const editWrap = h('div', {}, h('div', { class: 'chips' }, pickR, pickL, clearBtn));
  const angWrap = h('div', {}, rAng.row, lAng.row);
  const offWrap = h('div', {}, rOff.row, lOff.row);
  const actWrap = h('div', { class: 'chips' }, viewBtn, saveBtn);

  const el = section('Jaw joints (TMJ)', editWrap, note, angWrap, offWrap, actWrap);

  const render = () => {
    const t = tmjState();
    const hasAny = !!(t.right || t.left);
    const swapped = sidesSwapped(t.right, t.left);
    note.classList.toggle('bad', swapped && !String(state.tool).startsWith('tmj'));
    const show = isTmjAllowed() && !(readOnly && !hasAny);
    el.style.display = show ? '' : 'none';
    if (!show) return;

    editWrap.style.display = readOnly ? 'none' : '';
    angWrap.style.display = !readOnly && hasAny ? '' : 'none';
    rAng.row.style.display = t.right ? '' : 'none';
    lAng.row.style.display = t.left ? '' : 'none';
    rAng.set(t.rightAngle);
    lAng.set(t.leftAngle);

    offWrap.style.display = hasAny ? '' : 'none';
    rOff.row.style.display = t.right ? '' : 'none';
    lOff.row.style.display = t.left ? '' : 'none';
    rOff.set(t.rightOffset);
    lOff.set(t.leftOffset);

    pickR.classList.toggle('on', state.tool === 'tmj-right');
    pickL.classList.toggle('on', state.tool === 'tmj-left');
    clearBtn.disabled = !hasAny;

    viewBtn.classList.toggle('on', open);
    viewBtn.disabled = !hasAny || state.phase !== 'full';
    saveBtn.style.display = readOnly ? 'none' : '';
    saveBtn.disabled = !hasAny || swapped || state.phase !== 'full';
    if (els.overlaySaveBtn) {
      els.overlaySaveBtn.style.display = readOnly ? 'none' : '';
      els.overlaySaveBtn.disabled = swapped;
    }

    if (state.tool === 'tmj-right') {
      note.textContent = 'Click the right condyle in any slice or 3D view.';
    } else if (state.tool === 'tmj-left') {
      note.textContent = 'Click the left condyle in any slice or 3D view.';
    } else if (!hasAny) {
      note.textContent = 'Mark right and left condyles to view slices along and across each joint.';
    } else if (sidesSwapped(t.right, t.left)) {
      note.textContent = 'Right and left look swapped. Mark both joints again.';
    } else {
      const parts = [
        t.right ? 'Right marked' : 'Right not marked',
        t.left ? 'Left marked' : 'Left not marked',
      ];
      note.textContent = parts.join(' · ');
    }
  };

  return { el, render };
}

function handlePick(point) {
  if (readOnly || !point) return;
  if (state.tool === 'tmj-right') {
    setTmj({ right: [...point], rightOffset: 0 });
    set({ tool: tmjState().left ? 'crosshair' : 'tmj-left' });
  } else if (state.tool === 'tmj-left') {
    setTmj({ left: [...point], leftOffset: 0 });
    set({ tool: 'crosshair' });
  }
}

export function initTmj(userInterface) {
  ui = userInterface;
  overlay = buildOverlay();
  const grid = document.querySelector('.grid');
  if (grid) grid.append(overlay);

  panel = buildPanel();
  const pin = document.querySelector('.panel .pin');
  if (pin) pin.append(panel.el);
  panel.render();

  for (const id of ['axial', 'coronal', 'sagittal']) {
    const host = core.hosts[id];
    host.addEventListener(Enums.Events.CAMERA_MODIFIED, scheduleDraw);
    let down = null;
    host.addEventListener('pointerdown', (e) => {
      const active = state.tool === 'tmj-right' || state.tool === 'tmj-left';
      down = !readOnly && e.button === 0 && active ? { x: e.clientX, y: e.clientY } : null;
    }, true);
    host.addEventListener('pointerup', (e) => {
      if (!down || !core.volumeId) return;
      const moved = Math.hypot(e.clientX - down.x, e.clientY - down.y) > (e.pointerType === 'touch' ? 9 : 4);
      down = null;
      if (moved) return;
      const r = host.getBoundingClientRect();
      handlePick(vp(id).canvasToWorld([e.clientX - r.left, e.clientY - r.top]));
    }, true);
  }

  bus.on('cbct-3d-pick', (p) => {
    if (state.tool === 'tmj-right' || state.tool === 'tmj-left') handlePick(p);
  });

  window.addEventListener('resize', scheduleDraw);
  subscribe((s, changed) => {
    if (changed.has('phase') && s.phase === 'empty') {
      open = false;
      roOffsets = { rightOffset: null, leftOffset: null };
    }
    if (['plan', 'tool', 'phase', 'meta'].some((k) => changed.has(k))) panel.render();
    if (['plan', 'phase', 'contrast', 'layout', 'focus', 'panelOpen'].some((k) => changed.has(k))) {
      scheduleDraw();
    }
  });
}
