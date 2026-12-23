// "Fit to patient": add a mouth scan or photos, tap the teeth, and the 3D mouth takes the patient's own shape.
import './fit.css';
import { h, icon } from './dom.js';
import { readScanFile, createScanView } from './fitScan.js';
import { readPhoto, createPhotoView } from './fitPhoto.js';

const UPPER = [18, 17, 16, 15, 14, 13, 12, 11, 21, 22, 23, 24, 25, 26, 27, 28];
const LOWER = [48, 47, 46, 45, 44, 43, 42, 41, 31, 32, 33, 34, 35, 36, 37, 38];
const FRONT = [13, 12, 11, 21, 22, 23, 43, 42, 41, 31, 32, 33];
const KINDS = {
  scan: [
    { id: 'upper', label: 'Upper', arch: 'upper', order: UPPER, taps: 1, add: 'Add the upper jaw' },
    { id: 'lower', label: 'Lower', arch: 'lower', order: LOWER, taps: 1, add: 'Add the lower jaw' },
  ],
  photos: [
    { id: 'biteUpper', label: 'Upper', arch: 'upper', order: UPPER, taps: 2, add: 'Add a photo of the upper biting side' },
    { id: 'biteLower', label: 'Lower', arch: 'lower', order: LOWER, taps: 2, add: 'Add a photo of the lower biting side' },
    { id: 'front', label: 'Front', order: FRONT, taps: 2, add: 'Add a photo of the front teeth' },
  ],
};
const LEAST = 5; // teeth to tap in one view before a fit makes sense
const NOTE = 'For explaining only, not for diagnosis or planning.';

// Two taps on a tooth, in any order: the one nearer the middle of the mouth is its mesial side.
export function sides(order, taps) {
  const out = {}, mid = (f) => { const [a, b] = taps[f]; return [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2]; };
  for (const row of [order.filter((f) => f < 30), order.filter((f) => f > 30)]) {
    const got = row.filter((f) => taps[f]?.length === 2);
    if (got.length < 2) continue;
    got.forEach((f, i) => {
      const right = Math.floor(f / 10) === 1 || Math.floor(f / 10) === 4, step = right ? 1 : -1;
      const mesial = got[i + step], ref = mid(mesial ?? got[i - step]), [a, b] = taps[f];
      const near = Math.hypot(a[0] - ref[0], a[1] - ref[1]) <= Math.hypot(b[0] - ref[0], b[1] - ref[1]);
      const [m, d] = near === (mesial !== undefined) ? [a, b] : [b, a];
      out[f] = { m, d };
    });
  }
  return out;
}

export function createFitPanel({ store, bridge, host }) {
  let kind = null, views = [], cur = null, missing = new Set(), busy = false;
  const file = h('input', { type: 'file', hidden: true });
  const title = h('div', { class: 'fit-title' }, 'Fit to patient');
  const tabs = h('div', { class: 'seg fit-tabs', role: 'group', 'aria-label': 'Which view' });
  const work = h('div', { class: 'fit-work' }), marks = h('div', { class: 'fit-marks' });
  const say = h('div', { class: 'fit-say', role: 'status' }), strip = h('div', { class: 'fit-strip' });
  const btn = (label, onclick, cls = 'pill-btn') => h('button', { type: 'button', class: cls, onclick }, label);
  const undoBtn = btn('Undo', undo), goneBtn = btn('Not there', gone), turnBtn = btn('Turn over', () => cur.view?.turn()), fitBtn = btn('Fit', run, 'fit-go');
  const foot = h('div', { class: 'fit-foot' }, say, strip, h('div', { class: 'fit-btns' }, undoBtn, goneBtn, turnBtn, fitBtn));
  const el = h('div', { class: 'fit-panel', role: 'dialog', 'aria-label': 'Fit to patient', hidden: true },
    h('div', { class: 'fit-head' }, title, tabs, h('button', { type: 'button', class: 'tb-btn', 'aria-label': 'Close', onclick: close }, icon('close'))), work, foot, file);
  host.append(el);

  // what the 3D view shows once a mouth is fitted
  const chipText = h('span'), chip = h('div', { class: 'fit-chip', hidden: true }, chipText, h('button', { type: 'button', onclick: () => bridge.clearFit() }, 'Reset'));
  const from = { scan: 'scan', photos: 'photos', cbct: 'CBCT' };
  const sync = (s) => { const f = s.profile?.fitted; chip.hidden = !f; if (f) chipText.textContent = `Fitted from ${from[f.from] || 'scan'}. ${f.check?.length ? `Check ${f.check.join(', ')}. ` : ''}${NOTE}`; };
  store.subscribe((s, changed) => { if (changed.has('profile')) sync(s); }); sync(store.get());

  function open() { clear(); missing = new Set(Object.entries(store.get().teeth).filter(([, t]) => t.present === false).map(([f]) => +f)); el.hidden = false; choose(); }
  function close() { if (busy) return; clear(); el.hidden = true; }
  function clear() { for (const v of views) v.view?.destroy(); views = []; cur = null; kind = null; work.replaceChildren(); marks.replaceChildren(); }

  function choose() {
    tabs.hidden = foot.hidden = true;
    const card = (k, name, text) => h('button', { type: 'button', class: 'fit-card', 'data-kind': k, onclick: () => start(k) }, h('b', null, name), h('span', null, text));
    work.replaceChildren(h('div', { class: 'fit-choose' },
      card('scan', 'Mouth scan', 'STL or PLY from an intraoral scanner. The closest match.'),
      card('photos', 'Photos', 'Upper, lower and front. Shows position and crowding, sizes are approximate.'),
      h('p', null, `Roots stay average. For the patient's own roots, open their CBCT in 3D and choose Mark teeth. ${NOTE}`)));
  }
  function start(k) {
    kind = k; views = KINDS[k].map((v) => ({ ...v, got: {}, last: [], view: null, now: null }));
    tabs.replaceChildren(...views.map((v) => h('button', { type: 'button', 'data-tab': v.id, onclick: () => show(v) }, v.label)));
    tabs.hidden = false; show(views[0]);
  }
  function show(v) {
    if (busy) return;
    cur = v; for (const b of tabs.children) b.classList.toggle('on', b.dataset.tab === v.id);
    marks.replaceChildren();
    if (!v.view) {
      const other = kind === 'scan' && views.find((o) => o !== v && o.mesh);
      work.replaceChildren(h('div', { class: 'fit-choose' }, btn(v.add, pick, 'fit-go'), other && btn('Both jaws are in the same file', () => { v.mesh = other.mesh; make(v); })));
      foot.hidden = !views.some((o) => o.view); draw(); return;
    }
    work.replaceChildren(v.view.el, marks); foot.hidden = false; v.now ??= next(v); v.view.start(); draw();
  }
  function pick() { file.value = ''; if (kind === 'photos') file.accept = 'image/*'; else file.removeAttribute('accept'); file.click(); }
  file.addEventListener('change', () => { const f = file.files[0]; if (f) load(f); });
  async function load(f) {
    const v = cur; work.replaceChildren(h('div', { class: 'fit-choose' }, h('div', { class: 'spinner' }), h('p', null, 'Opening the file')));
    try { if (kind === 'scan') v.mesh = await readScanFile(f); else v.picture = await readPhoto(f); if (cur === v) make(v); } catch (e) {
      if (cur !== v) return; show(v); work.querySelector('.fit-choose')?.prepend(h('p', { class: 'fit-bad' }, e.message));
    }
  }
  function make(v) {
    const on = { onTap: (p) => tap(p), onMove: () => cur === v && place() };
    v.view = kind === 'scan' ? createScanView({ ...v.mesh }, v.arch, on) : createPhotoView(v.picture, on);
    show(v);
  }

  const full = (v, f) => (v.got[f]?.length || 0) >= v.taps;
  const next = (v, after = null) => {
    const i = after ? v.order.indexOf(after) + 1 : 0, open = (f) => !full(v, f) && !missing.has(f) && f % 10 !== 8;
    return v.order.slice(i).find(open) ?? v.order.find(open) ?? null;
  };
  function tap(p) {
    const v = cur, f = v.now; if (busy || !f) return;
    if (full(v, f)) v.got[f] = [];
    (v.got[f] ??= []).push(p); v.last.push(f); missing.delete(f);
    if (full(v, f)) v.now = next(v, f);
    draw();
  }
  function undo() { const v = cur, f = v.last.pop(); if (!f) return; v.got[f]?.pop(); if (!v.got[f]?.length) delete v.got[f]; v.now = f; draw(); }
  function gone() { const v = cur, f = v.now; if (!f) return; if (missing.has(f)) missing.delete(f); else { missing.add(f); delete v.got[f]; v.last = v.last.filter((x) => x !== f); v.now = next(v, f); } draw(); }

  const ready = () => views.some((v) => v.order.filter((f) => full(v, f)).length >= LEAST);
  function draw() {
    const v = cur; if (!v) return;
    strip.replaceChildren(...v.order.map((f) => h('button', {
      type: 'button', class: `fit-tooth${full(v, f) ? ' done' : ''}${missing.has(f) ? ' gone' : ''}${f === v.now ? ' now' : ''}`, 'data-fdi': f, 'aria-label': `Tooth ${f}`, onclick: () => { v.now = f; draw(); },
    }, String(f))));
    const on = strip.querySelector('.now'); if (on) strip.scrollLeft = on.offsetLeft - strip.clientWidth / 2 + on.clientWidth / 2;
    const one = v.now && (v.got[v.now]?.length || 0) % v.taps === 1;
    say.className = 'fit-say';
    say.textContent = !v.view ? '' : !v.now ? 'All teeth are marked.' : missing.has(v.now) ? `${v.now} is marked as not there.`
      : v.taps === 1 ? `Tap the middle of the biting edge of ${v.now}` : one ? `Tap the other side of ${v.now}` : `Tap one side of ${v.now}, where it meets its neighbour`;
    undoBtn.disabled = !v.last.length; goneBtn.disabled = !v.now; goneBtn.textContent = missing.has(v.now) ? 'It is there' : 'Not there';
    for (const b of [undoBtn, goneBtn]) b.hidden = !v.view; turnBtn.hidden = !v.view?.turn; strip.hidden = !v.view;
    fitBtn.disabled = busy || !ready();
    place();
  }
  function place() {
    const v = cur; if (!v?.view) return; const dots = [];
    for (const [f, list] of Object.entries(v.got)) list.forEach((p, i) => { const at = v.view.project(p); if (at) dots.push(h('i', { class: 'fit-dot', style: `left:${at.x}px;top:${at.y}px` }, i ? '' : f)); });
    marks.replaceChildren(...dots);
  }

  async function run() {
    if (busy || !ready()) return; busy = true; draw(); say.textContent = 'Fitting the teeth';
    let out;
    if (kind === 'scan') {
      const marked = {}, scan = {};
      for (const v of views) { const l = v.order.filter((f) => full(v, f)); if (!l.length) continue; for (const f of l) marked[f] = { edge: v.got[f][0] }; scan[v.arch] = v.view.bvh; }
      out = await bridge.fitPatient({ source: 'scan', marks: marked, scan, missing: [...missing], onStep: (i, n) => { say.textContent = `Fitting tooth ${i} of ${n}`; } });
    } else out = await bridge.fitPatient({ source: 'photos', photos: Object.fromEntries(views.map((v) => [v.id, sides(v.order, v.got)])), missing: [...missing] });
    busy = false; draw();
    if (!out.ok) { say.textContent = out.error; say.classList.add('fit-bad'); return; }
    const check = [...new Set(out.warnings.map((w) => w.fdi))];
    if (check.length) { say.textContent = `Fitted, but check ${check.join(', ')}. Tap a number to mark it again, or close to see the mouth.`; say.classList.add('fit-bad'); return; }
    close();
  }
  // where a point of the scan or photo is on the page (used by the tests)
  const where = (p) => { const at = cur?.view?.project(p), r = work.getBoundingClientRect(); return at && { x: at.x + r.left, y: at.y + r.top }; };
  return { open, close, chip, el, where };
}
