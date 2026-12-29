// "Slices of a tooth": pick a marked tooth, see six small cuts through it and put them in the report.
// Pictures only, no judgement. The maths is in toothslices.js; nothing here is saved with the scan.
import { core } from './core.js';
import { state, subscribe, bus, readOnly } from './state.js';
import { h, section, chipRow } from './chrome.js';
import { scanKind } from './presets3d.js';
import { sessionFiles } from './session.js';
import { runAsync } from './steps.js';
import { toothPlanes, sliceSteps, wholeTeeth } from './toothslices.js';

const BAR_MM = 5;
const canMark = !readOnly && typeof location !== 'undefined' && new URLSearchParams(location.search).get('fit') === '1';
const estimated = 'Cheek and tongue sides are estimated from the teeth next to it.';

// The slice with its side letters and a 5 mm bar, the same on screen and in the report.
// picture, sheet and handover are shared with jawslicesui.js.
function draw(canvas, s) {
  const { width, height, pixels, letters } = s;
  canvas.width = width;
  canvas.height = height;
  const ctx = canvas.getContext('2d');
  const img = ctx.createImageData(width, height);
  for (let i = 0, j = 0; i < pixels.length; i++, j += 4) {
    img.data[j] = img.data[j + 1] = img.data[j + 2] = pixels[i];
    img.data[j + 3] = 255;
  }
  ctx.putImageData(img, 0, 0);
  ctx.font = '600 18px Geist, system-ui, sans-serif';
  ctx.textBaseline = 'middle';
  ctx.lineJoin = 'round';
  ctx.lineWidth = 4;
  ctx.strokeStyle = '#000000';
  ctx.fillStyle = '#E7EAF0';
  const write = (text, x, y, align) => {
    ctx.textAlign = align;
    ctx.strokeText(text, x, y);
    ctx.fillText(text, x, y);
  };
  write(letters.top, width / 2, 14, 'center');
  write(letters.bottom, width / 2, height - 14, 'center');
  write(letters.left, 6, height / 2, 'left');
  write(letters.right, width - 6, height / 2, 'right');
  const bar = BAR_MM / s.mmPerPixel;
  ctx.strokeRect(8, height - 12, bar, 3);
  ctx.fillRect(8, height - 12, bar, 3);
  write(`${BAR_MM} mm`, 8 + bar / 2, height - 26, 'center');
}

export const picture = (s) => {
  const canvas = document.createElement('canvas');
  draw(canvas, s);
  return canvas;
};

function wrap(ctx, text, wide) {
  const lines = [];
  let line = '';
  for (const word of text ? text.split(' ') : []) {
    const next = line ? `${line} ${word}` : word;
    if (line && ctx.measureText(next).width > wide) {
      lines.push(line);
      line = word;
    } else line = next;
  }
  return line ? [...lines, line] : lines;
}

// One PNG: a title, a note, then rows of slices, each slice with its name over it.
export function sheet(title, rows, note) {
  const gap = 12;
  const caption = 22;
  const shown = rows.filter((r) => r.length);
  const wide = Math.max(648, ...shown.map((r) => r.reduce((n, s) => n + s.width + gap, gap)));
  const out = document.createElement('canvas');
  const ctx = out.getContext('2d');
  ctx.font = '12px Geist, system-ui, sans-serif';
  const lines = wrap(ctx, note, wide - 2 * gap);
  const head = lines.length ? 36 + lines.length * 16 : 32;
  out.width = wide;
  out.height = head + gap + shown.reduce((n, r) => n + caption + r[0].height + gap, 0);
  ctx.fillStyle = '#06080C';
  ctx.fillRect(0, 0, out.width, out.height);
  ctx.fillStyle = '#E7EAF0';
  ctx.font = '600 16px Geist, system-ui, sans-serif';
  ctx.fillText(title, gap, 24);
  ctx.fillStyle = '#8C94A3';
  ctx.font = '12px Geist, system-ui, sans-serif';
  lines.forEach((line, i) => ctx.fillText(line, gap, 44 + i * 16));
  let y = head + gap;
  for (const row of shown) {
    let x = gap;
    for (const s of row) {
      ctx.fillStyle = '#8C94A3';
      ctx.font = '600 12px Geist, system-ui, sans-serif';
      ctx.fillText(s.name, x, y + 14);
      ctx.drawImage(picture(s), x, y + caption);
      x += s.width + gap;
    }
    y += caption + row[0].height + gap;
  }
  return out;
}

// Gives the picture to the app as a key image named `cbct.<view>`.
export async function handover(canvas, view) {
  const blob = await new Promise((resolve) => canvas.toBlob(resolve, 'image/png'));
  if (!blob) return;
  const name = `snap_${Date.now() % 1000000000}.png`;
  if (await sessionFiles.put(name, blob)) {
    bus.emit('post', { type: 'snapshot', file: name, view });
    return;
  }
  // Outside the app (dev harness): offer the picture as a download.
  const link = document.createElement('a');
  link.href = URL.createObjectURL(blob);
  link.download = `${view.replace('-', '_')}.png`;
  link.click();
  setTimeout(() => URL.revokeObjectURL(link.href), 4000);
}

function buildPanel() {
  let picked = null;
  let made = null; // { fdi, slices, note }, only while the pictures are up to date
  let shown = null; // whose pictures are in the grid
  let run = 0;
  let saving = false;

  const strip = chipRow([], (key) => {
    picked = Number(key);
    update();
  });
  strip.el.classList.add('teethstrip');
  const note = h('p', { class: 'pnote', role: 'status' });
  const grid = h('div', { style: 'display:grid;grid-template-columns:1fr 1fr;gap:8px;align-items:start;margin-bottom:8px' });
  const addBtn = h('button', { class: 'chip', type: 'button', text: 'Add to report', onclick: add });
  const acts = h('div', { class: 'chips' }, addBtn);
  const el = section('Slices of a tooth', strip.el, note, grid, acts);

  const buttons = () => {
    acts.style.display = !readOnly && made ? '' : 'none';
    addBtn.disabled = saving || !made;
  };
  const clear = () => {
    made = null;
    shown = null;
    grid.replaceChildren();
    buttons();
  };

  async function update() {
    const mine = ++run; // anything older stops
    const teeth = wholeTeeth(state.teeth.marks);
    const dental = !!core.meta && scanKind(core.meta) === 'dental';
    el.style.display = dental && (teeth.length || canMark) ? '' : 'none';
    if (!teeth.includes(picked)) picked = null;
    strip.setItems(teeth.map((f) => [String(f), String(f)]));
    strip.mark(String(picked));
    note.classList.remove('bad');

    const ready = dental && state.phase === 'full' && !!core.voxels && !!core.geo;
    if (!picked || !ready) {
      clear();
      note.textContent = !teeth.length
        ? 'Mark a tooth’s biting edge and root end to see its slices.'
        : !picked ? 'Pick a marked tooth.' : 'Waiting for the full scan.';
      return;
    }
    const fdi = picked;
    const plan = toothPlanes(state.teeth.marks, fdi);
    const words = plan.note || (plan.sides === 'neighbours' ? estimated : '');
    note.textContent = words;
    note.classList.toggle('bad', !!plan.redo);
    // another tooth's pictures never stay up; the same tooth's stay, unsaveable, while they are redrawn
    if (shown !== fdi) grid.replaceChildren();
    made = null;
    buttons();

    const pad = core.meta.values && core.meta.values.padValue != null ? core.meta.values.padValue - core.valueOffset : null;
    const { low, high, invert } = state.contrast;
    const slices = await runAsync(sliceSteps(core.voxels, core.geo, plan.planes, { low, high, invert, offset: core.valueOffset, pad }), 8, () => mine !== run);
    if (mine !== run || !slices) return;
    grid.replaceChildren(...slices.map((s) => {
      const canvas = picture(s);
      canvas.setAttribute('style', 'display:block;width:100%;height:auto;background:#000');
      canvas.setAttribute('role', 'img');
      canvas.setAttribute('aria-label', `${fdi}: ${s.name}`);
      return h('div', {}, canvas, h('div', { class: 'pnote', style: 'margin:4px 0 0', text: s.name }));
    }));
    shown = fdi;
    made = slices.length ? { fdi, slices, note: plan.sides === 'neighbours' ? estimated : '' } : null;
    buttons();
  }

  async function add() {
    if (readOnly || !made || saving) return;
    const { fdi, slices, note: words } = made;
    saving = true;
    buttons();
    try {
      await handover(sheet(`Tooth ${fdi}`, [slices.slice(0, 3), slices.slice(3)], words), `tooth-${fdi}`);
    } finally {
      saving = false;
      buttons();
    }
  }

  return {
    el,
    update,
    forget: () => {
      picked = null;
    },
  };
}

export function initToothSlices() {
  const panel = buildPanel();
  const pin = document.querySelector('.panel .pin');
  if (pin) pin.append(panel.el);
  panel.update();
  subscribe((s, changed) => {
    if (changed.has('phase') && s.phase === 'empty') panel.forget();
    if (['teeth', 'phase', 'contrast'].some((k) => changed.has(k))) panel.update();
  });
}
