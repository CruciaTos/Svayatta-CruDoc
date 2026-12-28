import * as THREE from 'three';
import { h } from './dom.js';
import { CONDITIONS, TREATMENTS } from '../data/treatments.js';
import { effectiveTooth } from '../treatments/effective.js';

// Floating labels on the 3D teeth, in the style of the physio body: a small
// card beside the model, a thin line and a dot on the exact spot. One card per
// tooth with something charted; and, for the picked tooth seen from inside,
// the names of its parts. Tapping a card picks that tooth and flies to it.
const COND = Object.fromEntries(CONDITIONS.map((c) => [c.id, c.label.replace(' (cavity)', '')]));
const TREAT = Object.fromEntries(TREATMENTS.map((t) => [t.id, t.label.replace(/^(Cap|Removal|Cleaning) \((\w)(\w+)\)$/, (_, a, b, c) => b.toUpperCase() + c)]));
const CURES = { filling: ['caries'], crown: ['caries', 'fracture', 'attrition', 'discolored'], rct: ['abscess'], bonding: ['fracture'], veneer: ['fracture', 'discolored'] };
const NARROW = 560;

// What the gum around a tooth shows, in words.
export function gumWords(t) {
  const mm = (v) => Math.round(v * 10) / 10, out = [];
  if (t.loose > 0) out.push(t.loose >= 2 ? 'Loose tooth' : 'Slightly loose');
  if (t.pus) out.push('Pus from the gum');
  if (t.pocket >= 4) out.push(`Gum pocket ${mm(t.pocket)} mm`);
  if (t.furcation > 0) out.push('Bone loss between roots');
  if (t.bleeding > 0) out.push('Bleeding gum');
  if (t.recession > 0 && !(t.conditions || []).some((c) => c?.type === 'recession')) out.push(`Gum pulled back ${mm(t.recession)} mm`);
  if (t.boneLoss > 0) out.push(`Bone loss ${mm(t.boneLoss)} mm`);
  return out;
}

// What to say about a tooth, and where on the tooth it is.
function describe(s, fdi) {
  const t = s.teeth[fdi];
  if (!t) return null;
  const done = [], planned = [];
  for (const tr of s.treatments || []) {
    if (!tr || !(tr.teeth || []).map(Number).includes(fdi) || !TREAT[tr.type]) continue;
    (tr.status === 'completed' || (tr.visit != null && tr.visit > 0 && tr.visit <= (s.currentVisit ?? 0)) ? done : planned).push(tr);
  }
  const cured = new Set(done.flatMap((tr) => CURES[tr.type] || []));
  const words = [];
  let spot = null, tone = 'ok';
  const flag = (text, where) => { words.push(text); spot ??= where; tone = 'bad'; };
  const replaced = done.some((tr) => ['implant', 'bridge', 'extraction'].includes(tr.type));
  for (const c of t.conditions || []) {
    if (!c || !COND[c.type] || cured.has(c.type) || replaced) continue;
    flag(COND[c.type], c.type === 'caries' || c.type === 'fracture' ? (c.surfaces?.[0] || 'O') : c.type === 'abscess' ? 'apex' : ['calculus', 'recession', 'inflammation'].includes(c.type) ? 'neck' : 'B');
  }
  // the gums as they are at the visit shown, so the card says what the picture shows
  const g = effectiveTooth(s, fdi);
  for (const w of gumWords(g)) flag(w, 'neck');
  if (!t.present && !replaced) flag('Missing', 'gap');
  if (planned.length) { if (!words.length) tone = 'mid'; for (const tr of planned) words.push(`${TREAT[tr.type]} planned`); }
  for (const tr of done) words.push(`${TREAT[tr.type]} done`);
  if (!words.length) return null;
  const low = (x) => x[0].toLowerCase() + x.slice(1);
  const text = words.slice(0, 2).map((x, i) => (i ? low(x) : x)).join(', ') + (words.length > 2 ? ` +${words.length - 2}` : '');
  return { fdi, tone, spot: spot || (done.some((x) => x.type === 'extraction') ? 'gap' : 'B'), text, brief: words[0] + (words.length > 1 ? ` +${words.length - 1}` : '') };
}

export function createMarkers({ stage, registry, store, actions, player }) {
  const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
  svg.setAttribute('class', 'mk-lines'); svg.setAttribute('aria-hidden', 'true');
  const box = h('div', { class: 'mk-tags' });
  const el = h('div', { class: 'markers' }, svg, box);
  let items = [];
  let dirty = true;
  const P = new THREE.Vector3(), D = new THREE.Vector3(), O = new THREE.Vector3();
  const ray = new THREE.Raycaster(); ray.firstHitOnly = true;

  const shortName = (part) => part.displayName.replace(/^(Upper|Lower) (Left|Right) /, '').toLowerCase();

  // Points in the tooth's own space: x = towards the front teeth (by mesialSign), y = towards the bite, z = cheek side.
  function local(part, where) {
    const { crownHeight: H, md, bl, cervBl, rootLength: L } = part.dims, m = part.mesialSign;
    switch (where) {
      case 'O': return [0, H * 0.86, 0];
      case 'M': return [m * md * 0.4, H * 0.55, bl * 0.28];
      case 'D': return [-m * md * 0.4, H * 0.55, bl * 0.28];
      case 'L': return [0, H * 0.5, -bl * 0.45];
      case 'neck': return [0, 0.8, cervBl * 0.5];
      case 'apex': return [0, -L * 0.96, 0];
      case 'root': return [0, -L * 0.55, cervBl * 0.3];
      case 'nerve': return [0, -0.6, 0];
      case 'gap': return [0, 0.6, cervBl * 0.3];
      default: return [0, H * 0.55, bl * 0.46];
    }
  }

  function rebuild() {
    dirty = false;
    const s = store.get();
    const sel = s.selectedId ? registry.parts.get(s.selectedId) : null;
    items = [];
    const wide = stage.size.w >= NARROW;
    el.classList.toggle('narrow', !wide);
    for (const [fdi, obj] of registry.teeth) {
      const d = describe(s, fdi);
      if (d) items.push({ ...d, key: `t${fdi}`, obj, part: obj.userData.part, title: `${fdi} ${shortName(obj.userData.part)}` });
    }
    // looking inside a picked tooth: name its parts
    const inside = s.mode === 'xray' || !s.layers.gums || s.gumStyle === 'glass';
    if (sel?.fdi && inside && s.teeth[sel.fdi]?.present) {
      const obj = registry.teeth.get(sel.fdi);
      const add = (key, title, text, spot) => items.push({ key, fdi: sel.fdi, obj, part: sel, title, text, spot, tone: 'part', isPart: true });
      add('crown', 'Crown', 'The part you see', 'B');
      add('root', 'Root', 'Holds the tooth in the bone', 'root');
      if (s.mode === 'xray') add('nerve', 'Nerve', 'Feels hot, cold and pain', 'nerve');
    }
    box.replaceChildren(...items.map((it) => {
      // a phone has no room beside the jaw: number and first finding only, in full once picked
      const brief = !wide && !it.isPart && it.fdi !== sel?.fdi;
      const b = h('button', { type: 'button', class: `mk ${it.tone}${brief ? ' brief' : ''}`, 'data-fdi': it.fdi, 'aria-label': `${it.title}: ${it.text}` }, h('b', null, brief ? String(it.fdi) : it.title), h('span', null, brief ? it.brief : it.text));
      if (it.isPart) b.tabIndex = -1;
      else b.addEventListener('click', () => actions.select(`tooth_${it.fdi}`, { fly: true }));
      it.el = b;
      return b;
    }));
    // read the sizes once: the cards only move after this
    for (const it of items) { it.w = it.el.offsetWidth; it.h = it.el.offsetHeight; }
  }

  function hidden(p) {
    O.copy(stage.camera.position); D.copy(p).sub(O); const far = D.length(); ray.set(O, D.normalize()); ray.far = far - 1.2;
    const m = [];
    for (const o of registry.teeth.values()) if (o.visible) m.push(...o.userData.meshes);
    return ray.intersectObjects(m, false).length > 0;
  }

  function layout() {
    const s = store.get();
    if (player?.isPlaying || s.preview || s.mouth.on) { el.classList.add('off'); return; }
    el.classList.remove('off');
    if (dirty) rebuild();
    if (!items.length) { svg.replaceChildren(); return; }
    // the labels keep to the part no panel covers
    const { l, t, r, b } = stage.goal, { w, h: H } = stage.size, wide = w >= NARROW;
    const edge = t + 10, bottom = b + 10, left = l + 10, right = w - r - 10, mid = (l + w - r) / 2;
    const selFdi = s.selectedId ? registry.parts.get(s.selectedId)?.fdi : null;
    const shown = [];
    for (const it of items) {
      const arch = it.part.arch === 'upper' ? s.layers.upper : s.layers.lower;
      P.fromArray(local(it.part, it.spot));
      it.obj.updateWorldMatrix(true, false);
      P.applyMatrix4(it.obj.matrixWorld);
      const world = P.clone();
      P.project(stage.camera);
      const x = (P.x + 1) / 2 * w, y = (1 - P.y) / 2 * H;
      const off = !arch || P.z > 1 || x < l || x > w - r || y < t || y > H - b;
      it.on = !off;
      it.el.classList.toggle('on', it.fdi === selFdi && !it.isPart);
      if (off) { it.el.style.visibility = 'hidden'; continue; }
      it.x = x; it.y = y; it.behind = !it.isPart && hidden(world);
      shown.push(it);
    }
    // two columns beside the model; the picked tooth first, then what faces the viewer
    // one tooth picked: only its cards stay, the others keep their dot
    const cards = selFdi ? shown.filter((o) => o.fdi === selFdi) : shown;
    const inner = Math.min((w - l - r) * 0.5, (H - t - b) * 0.62); // half the room the jaw takes
    const rank = (o) => (o.fdi === selFdi ? -2 : 0) + (o.behind ? 1 : 0) + (o.tone === 'ok' ? 0.5 : 0);
    let lines = '';
    for (const side of [0, 1]) {
      const L = cards.filter((o) => (selFdi ? (o.isPart ? 1 : 0) : o.x < mid ? 0 : 1) === side).sort((a, b) => rank(a) - rank(b));
      let room = H - bottom - edge, fit = [];
      // a phone has room for three beside each half of the jaw; the rest keep their dot, and tapping the tooth opens them
      for (const o of L) { if (room >= o.h && (wide || fit.length < 3)) { fit.push(o); room -= o.h + 8; } else o.el.style.visibility = 'hidden'; }
      for (const o of L) if (!fit.includes(o)) lines += `<circle class="${o.tone}${o.behind ? ' far' : ''}" cx="${o.x | 0}" cy="${o.y | 0}" r="4"/>`;
      fit.sort((a, b) => a.y - b.y);
      // place from the top, then push back up from the bottom so none is lost
      let y = edge;
      for (const o of fit) { o.ty = Math.max(y, o.y - o.h / 2 - (wide ? 22 : 14)); y = o.ty + o.h + 8; }
      y = H - bottom;
      for (const o of [...fit].reverse()) { o.ty = Math.min(o.ty, y - o.h); y = o.ty - 8; }
      // cards of a column share one edge, just outside the jaw
      const wmax = Math.max(0, ...fit.map((o) => o.w));
      const line = side ? Math.min(right - wmax, Math.max(mid + inner * 0.8, ...fit.map((o) => o.x + 26))) : Math.max(left + wmax, Math.min(mid - inner * 0.8, ...fit.map((o) => o.x - 26)));
      for (const o of fit) {
        const tx = side ? line : line - o.w;
        o.el.style.visibility = '';
        o.el.style.transform = `translate(${tx | 0}px,${o.ty | 0}px)`;
        const ex = side ? tx : tx + o.w, ey = o.ty + o.h / 2;
        lines += `<path d="M${ex | 0} ${ey | 0}L${(ex + (o.x - ex) * 0.45) | 0} ${ey | 0}L${o.x | 0} ${o.y | 0}"/><circle class="${o.tone}${o.behind ? ' far' : ''}" cx="${o.x | 0}" cy="${o.y | 0}" r="4.5"/>`;
      }
    }
    for (const o of shown) {
      if (cards.includes(o)) continue;
      o.el.style.visibility = 'hidden';
      lines += `<circle class="${o.tone}${o.behind ? ' far' : ''}" cx="${o.x | 0}" cy="${o.y | 0}" r="4"/>`;
    }
    svg.innerHTML = lines;
  }

  store.subscribe((s, changed) => {
    if (['teeth', 'treatments', 'currentVisit', 'selectedId', 'mode', 'layers', 'gumStyle', 'visits'].some((k) => changed.has(k))) { dirty = true; stage.invalidate(); }
  });
  stage.onResize.add(() => { dirty = true; });
  stage.afterRender.add(layout);
  document.fonts?.ready.then(() => { dirty = true; stage.invalidate(); });
  return { el, get items() { return items; } };
}
