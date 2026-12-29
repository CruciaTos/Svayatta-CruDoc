// The controls of the full-screen 3D teeth: the chart, the plan and the treatments, laid out, coloured and moving
// like the 3D body (assets/body_viewer/studio.js). The app keeps the records: what is changed here is shown at
// once and told to it, and its next snapshot has the last word.
import './studio.css';
import { CONDITIONS, GUIDES, MATERIALS, TIES, TREATMENTS } from '../data/treatments.js';
import { arrange, isDone, nameOf, viewOf, whereOf } from '../treatments/plan.js';
import { ARCH_ORDER, archOfFdi } from '../treatments/effective.js';
import { MOUTH_ISSUES, MOUTH_PARTS, WATCH, mouthPart, isJoint } from '../data/mouth.js';
import { MOUTH_CARE, careFor, siteFor } from '../treatments/mouthCare.js';
import { esc, fill } from './dom.js';
import { DEPTH_COLOURS, STEPS, depthWords, filmWords, hasDepth, hasXray } from '../engine/colourViews.js';
import { gumWords } from './markers.js';

const EASE = 'cubic-bezier(.32,.72,0,1)';
const GROUPS = [
  { name: 'Repair', hue: '#2f9fb5', ids: ['filling', 'bonding', 'sealant'] },
  { name: 'Root and cap', hue: '#d08148', ids: ['rct', 'crown'] },
  { name: 'Replace a tooth', hue: '#6b7ce0', ids: ['extraction', 'implant', 'bridge'] },
  { name: 'Gums', hue: '#d9668b', ids: ['scaling', 'deepClean', 'gumGraft', 'flapSurgery', 'gumDisease'] },
  { name: 'Straighten', hue: '#4aa584', ids: ['braces', 'aligners'] },
  { name: 'Look', hue: '#d3a83c', ids: ['whitening', 'veneer'] },
  { name: 'Mouth and tongue', hue: '#c4607a', ids: ['ulcerCare', 'biopsy', 'lesionRemoval', 'tongueClean', 'tongueTie', 'lipTie', 'stoneRemoval'] },
  { name: 'Jaw', hue: '#5f8fb8', ids: ['nightGuard', 'mouthOpening'] },
];
const ALL = GROUPS.flatMap((g) => g.ids);
const infoOf = (id) => TREATMENTS.find((t) => t.id === id) || GUIDES.find((g) => g.id === id);
const hueOf = (id) => GROUPS.find((g) => g.ids.includes(id))?.hue;
// What is wrong with a tooth, in the app's words (ToothCondition) and in plain ones.
const ISSUES = { caries: 'Decay', fractured: 'Broken', missing: 'Missing', unerupted: 'Not erupted', impacted: 'Stuck under the gum', periapicalLesion: 'Infection at root tip', boneLoss: 'Bone loss', restored: 'Filled', rootCanal: 'Root canal done' };
const SHORT = { bracesMetal: 'Metal', bracesCeramic: 'Ceramic', bracesColour: 'Coloured', alignClear: 'Clear', alignButtons: 'With buttons', composite: 'White', amalgam: 'Silver', gic: 'Glass ionomer', emax: 'Ceramic', pfm: 'Porcelain on metal' };
const shortOf = (m) => SHORT[m] || MATERIALS[m]?.label || m;
const front = (f) => f % 10 <= 3;
const low = (s) => s.replace(/^./, (c) => c.toLowerCase());

const svg = (d, w = 1.7) => `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="${w}" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${d}</svg>`;
const TOOTH = svg('<path d="M12 6.200c-1.600-1.300-3.200-1.900-4.700-1.700C5.200 4.800 4 6.700 4.200 9.100c.2 2 .9 3 1.300 5 .4 2.100.6 5.400 2.100 5.400 1.900 0 1.300-5.200 4.400-5.200s2.500 5.200 4.400 5.200c1.500 0 1.700-3.300 2.100-5.400.4-2 1.100-3 1.300-5 .2-2.400-1-4.300-3.100-4.600-1.500-.2-3.100.4-4.700 1.700z"/>');
const I = {
  back: svg('<path d="M14.5 6l-6 6 6 6"/>', 2),
  plan: svg('<path d="M4 7h3M4 12h3M4 17h3M11 7h9M11 12h9M11 17h6"/>'),
  treat: svg('<path d="M14.500 4.500l5 5M17 7L8.500 15.500l-4 4M12 9l3 3M6.500 14l3.500 3.500"/>'),
  find: svg('<circle cx="11" cy="11" r="6"/><path d="M15.500 15.500L20 20"/>'),
  dots: svg('<circle cx="5.500" cy="12" r="1.200" fill="currentColor"/><circle cx="12" cy="12" r="1.200" fill="currentColor"/><circle cx="18.500" cy="12" r="1.200" fill="currentColor"/>'),
  cal: svg('<rect x="4" y="5.500" width="16" height="14.500" rx="3"/><path d="M4 10h16M8.500 3.500v3.500M15.500 3.500v3.500"/>', 1.8),
  x: svg('<path d="M7 7l10 10M17 7L7 17"/>', 2),
  up: '<svg class="ch" viewBox="0 0 24 24"><path d="M7 14l5-5 5 5" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/></svg>',
  list: svg('<path d="M5 7h14M5 12h14M5 17h9"/>', 2),
  prev: '<svg viewBox="0 0 24 24"><path d="M20 6.200v11.600L12 12zM12 6.200v11.600L4 12z" fill="currentColor"/></svg>',
  next: '<svg viewBox="0 0 24 24"><path d="M4 6.200v11.600L12 12zM12 6.200v11.600L20 12z" fill="currentColor"/></svg>',
  play: '<svg viewBox="0 0 24 24"><path d="M8 5.200v13.600L19 12z" fill="currentColor"/></svg>',
  pause: '<svg viewBox="0 0 24 24"><path d="M7 5h3.600v14H7zM13.400 5H17v14h-3.600z" fill="currentColor"/></svg>',
  add: svg('<path d="M12 6v12M6 12h12"/>', 2),
  ok: svg('<path d="M6 12.500l4 4 8-9"/>', 2.2),
  show: svg('<path d="M7 17H5.500A2.500 2.500 0 0 1 3 14.500v-7A2.500 2.500 0 0 1 5.500 5h13A2.500 2.500 0 0 1 21 7.500v7a2.500 2.500 0 0 1-2.500 2.500H17"/><path d="M12 14l4.500 5.500h-9z" fill="currentColor"/>', 1.8),
};
// The picture of a treatment (tools/art.mjs).
const art = (id) => `<img class="art" src="./art/${id}.webp" alt="" loading="lazy" draggable="false">`;

const HTML = `
  <header>
    <button id="out" class="pill" aria-label="Back" hidden>${I.back}</button>
    <div class="seg" id="modes" role="group" aria-label="Section"><button data-mode="chart">${TOOTH}Chart</button><button data-mode="plan">${I.plan}Plan</button><button data-mode="treat">${I.treat}Treatments</button></div>
    <div class="seg" id="looks" role="group" aria-label="Look"><button data-look="pbr">Natural</button><button data-look="xray">X-ray</button><button data-look="heatmap">Status</button></div>
    <div class="seg" id="zone" role="group" aria-label="Teeth or mouth"><button data-z="teeth">Teeth</button><button data-z="mouth">Mouth</button></div>
    <button id="libB" class="pill" aria-label="All treatments">${I.find}</button><button id="viewB" class="pill" aria-expanded="false" aria-label="View">${I.dots}</button>
  </header>
  <div id="rail">
    <div class="opt"><span>Gums</span><div class="seg up" id="gums" role="group" aria-label="Gums"><button data-g="solid">Solid</button><button data-g="glass">Clear</button><button data-g="off">Off</button></div></div>
    <div class="opt"><span>Show</span><div class="seg up" id="parts" role="group" aria-label="Show"><button data-l="upper">Upper jaw</button><button data-l="lower">Lower jaw</button><button data-l="bone">Bone</button></div></div>
    <div class="opt"><span>View</span><div class="seg up" id="views" role="group" aria-label="View"><button data-v="front">Front</button><button data-v="upper">Upper</button><button data-v="lower">Lower</button><button data-v="right">Right</button><button data-v="left">Left</button></div></div>
    <div class="opt" id="colours" hidden><span>Colour</span><div class="seg up" role="group" aria-label="Colour"><button data-c="findings">X-ray findings</button><button data-c="depth">Gum depth</button></div></div>
  </div>
  <div id="key" hidden></div>
  <div id="more">
    <label>Open the mouth<input id="jaw" type="range" min="0" max="100" value="0"></label>
    <label>Move the parts apart<input id="apart" type="range" min="0" max="100" value="0"></label>
    <label>Picture</label><div class="seg" id="qual" role="group" aria-label="Picture"><button data-q="low">Fast</button><button data-q="medium">Good</button><button data-q="high">Best</button></div>
    <button id="fitB">Fit to patient</button>
    <p id="credit">Jaw joint from Z-Anatomy, CC BY-SA 4.0</p>
  </div>
  <section id="list" aria-label="All treatments"></section>
  <aside id="info"></aside>
  <div id="bar"></div>
  <div id="show"></div>
  <aside id="card" aria-live="polite"></aside>`;

export function createStudio({ el, store, actions, registry, stage, cameraRig, player, timeline, match, emit, mini, inApp, openFit, fitChip, examples }) {
  const $ = (s) => el.querySelector(s), $$ = (s) => [...el.querySelectorAll(s)], body = document.body;
  el.insertAdjacentHTML('beforeend', HTML);
  let mode = 'chart', edit = true, title = 'Tooth chart', choose = false;
  body.dataset.mode = 'chart';
  body.toggleAttribute('data-mini', mini);
  const phoneMq = matchMedia('(max-width:820px),(max-height:500px)'), still = matchMedia('(prefers-reduced-motion:reduce)');
  const phone = () => phoneMq.matches, calm = () => body.hasAttribute('data-lite') || still.matches;
  const say = (type, payload = {}) => emit(type, payload);

  /* ---------- what is charted and planned ---------- */
  const real = () => (actions.real || store.get()).treatments.filter((t) => !t.demo);
  const planned = () => real().filter((t) => !isDone(t) && infoOf(t.type));
  const partOf = (f) => registry.teeth.get(+f)?.userData.part;
  const toothName = (f) => { const [, a, b, c] = partOf(f).displayName.match(/^(\w+) (\w+) (.*)$/); return { side: `${a} ${b.toLowerCase()}`, name: `${c[0].toUpperCase()}${c.slice(1).toLowerCase()}` }; };
  const surfaceName = (f, s) => ({ M: 'Side nearer the front', D: 'Side further back', O: front(f) ? 'Edge' : 'Biting surface', B: front(f) ? 'Lip side' : 'Cheek side', L: archOfFdi(f) === 'upper' ? 'Palate side' : 'Tongue side' })[s];
  const issueOf = (t) => {
    if (t.chart?.condition) return t.chart.condition;
    const c = (t.conditions || []).map((x) => x.type);
    return c.includes('caries') ? 'caries' : c.includes('fracture') ? 'fractured' : c.includes('abscess') ? 'periapicalLesion' : c.includes('impacted') ? 'impacted' : t.present === false ? 'missing' : null;
  };
  const surfacesOf = (t) => t.chart?.surfaces || t.conditions?.find((c) => c.surfaces)?.surfaces || [];
  const others = (t) => (t.conditions || []).map((c) => c.type).filter((c) => !['caries', 'fracture', 'abscess', 'impacted', 'missing'].includes(c)).map((c) => CONDITIONS.find((x) => x.id === c)?.label).filter(Boolean);
  const sameWork = (a, b) => a.type === b.type && a.site === b.site && JSON.stringify((a.teeth || []).map(Number).sort()) === JSON.stringify((b.teeth || []).map(Number).sort()) && jaws(a) === jaws(b);
  const jaws = (t) => (t.teeth?.length ? '' : (t.arches?.length ? [...t.arches].sort().join() : 'lower,upper'));

  // The state colour of a tooth, by the same rule as the app's snapshot.
  function statusOf(f, teeth, list) {
    const l = list.filter((t) => !t.demo && (t.teeth || []).map(Number).includes(+f)).map((t) => t.status), t = teeth;
    return l.includes('inProgress') ? 'inProgress' : l.includes('planned') ? 'planned' : l.length ? 'completed'
      : t.conditions?.length || t.pocket >= 4 || t.bleeding > 0 || t.recession >= 1 || t.pus || t.loose >= 1 ? 'flagged' : 'normal';
  }
  function setIssue(f, issue, surfaces) {
    realAgain();
    const s = store.get(), t = s.teeth[f], was = t.chart?.condition;
    const c = { caries: 'caries', fractured: 'fracture', impacted: 'impacted', periapicalLesion: 'abscess' }[issue];
    const doneAs = { restored: 'filling', rootCanal: 'rct' };
    let list = s.treatments.filter((x) => !(doneAs[was] === x.type && isDone(x) && x.origin === 'chart' && (x.teeth || []).length === 1 && +x.teeth[0] === f));
    if (doneAs[issue]) list = [...list, { id: `chart_new_${f}`, origin: 'chart', type: doneAs[issue], teeth: [f], surfaces: issue === 'restored' ? surfaces : [], status: 'completed', visit: 0 }];
    const next = {
      present: !['missing', 'unerupted'].includes(issue),
      conditions: c ? [{ type: c, surfaces }] : [],
      chart: { condition: issue, surfaces },
      ...(issue === 'fractured' ? { chip: 0.5 } : was === 'fractured' || t.conditions?.some((x) => x.type === 'fracture') ? { chip: 0 } : {}),
      ...(was === 'boneLoss' ? { boneLoss: 0 } : {}),
    };
    actions.applyStateSnapshot({ treatments: list, teeth: { [f]: { ...next, status: statusOf(f, { ...t, ...next }, list) } } });
    say('CHART_TOOTH', { fdi: f, condition: issue, surfaces });
  }
  let made = 0;
  function addToPlan(what) {
    realAgain();
    const s = store.get(), t = { id: `new_${++made}`, origin: 'chart', type: what.type, teeth: what.teeth || [], ...(what.arches ? { arches: what.arches } : {}), ...(what.site ? { site: what.site } : {}), ...(what.material ? { material: what.material } : {}), surfaces: [], status: 'planned', visit: 1 };
    const list = [...s.treatments, t];
    actions.applyStateSnapshot({ treatments: list, ...(s.visits.length ? {} : { visits: [{ id: 1, label: 'Planned treatment' }] }), teeth: Object.fromEntries(t.teeth.map((f) => [f, { status: 'planned' }])) });
    say('PLAN_ADD', { id: t.id, type: t.type, teeth: t.teeth, arches: t.arches || [], material: t.material || null, ...(t.site ? { site: t.site } : {}) });
    return t;
  }
  function dropFromPlan(t, f = null) {
    realAgain();
    if (mode === 'treat' && player.currentTreatment?.id === t.id) player.detach();
    const s = store.get(), rest = (t.teeth || []).map(Number).filter((x) => x !== f), one = f && rest.length && t.type !== 'bridge';
    const list = one ? s.treatments.map((x) => (x.id === t.id ? { ...x, teeth: rest } : x)) : s.treatments.filter((x) => x.id !== t.id);
    actions.applyStateSnapshot({ treatments: list, teeth: Object.fromEntries((one ? [f] : t.teeth || []).map((x) => [x, { status: statusOf(x, s.teeth[x], list) }])) });
    if (t.origin !== 'viewer') say('PLAN_REMOVE', { id: t.id, type: t.type, teeth: t.teeth || [], arches: t.arches || [], ...(t.site ? { site: t.site } : {}), ...(one ? { fdi: f } : {}) });
  }

  /* ---------- the tongue, cheeks, palate and jaw joints ---------- */
  const found = (id) => store.get().mouth.findings[id] || [];
  const parted = () => MOUTH_PARTS.filter((p) => found(p.id).length);
  const saidOf = (id) => found(id).map((x) => MOUTH_ISSUES[x]).join(', ');
  const ALL_MOUTH = { dir: [0, 0.03, 1], target: [0, -13, 0], halfW: 41, halfH: 43, jaw: 1 };
  let gape = 0; // the jaw opening and closing, to show how a joint moves
  let looked = null; // how the teeth were shown before the mouth: X-ray, see-through gums or a hidden jaw would leave parts of it out
  function mouthLook(on) {
    if (on === !!looked) return;
    const s = store.get(), l = looked;
    looked = on ? { mode: s.mode, gumStyle: s.gumStyle, layers: { ...s.layers } } : null;
    store.set(on ? { mode: 'pbr', gumStyle: 'solid', layers: { gums: true, upper: true, lower: true } } : l);
  }
  actions.teethLook = () => looked || (player.isPlaying && player.currentTreatment?.site ? player.before : null);
  // the app sends the saved look again after every finding: it is for the teeth, so it waits
  store.subscribe((s, changed) => {
    if (!changed.has('gumStyle') || s.gumStyle === 'solid') return;
    const l = actions.teethLook();
    if (l) { l.gumStyle = s.gumStyle; store.set({ gumStyle: 'solid' }); }
  });
  function zone(on, part = null, ms = 650) {
    if (on) colourView(null);
    const s = store.get(), was = s.mouth.on;
    gape = 0;
    mouthLook(on);
    if (on || was) store.set({ mouth: { ...s.mouth, on, part: on ? part : null }, ...(on && (s.selectedId || '').startsWith('tooth') ? { selectedId: null } : {}) });
    if (on) { const v = part ? mouthPart(part).view : ALL_MOUTH; if (part && isJoint(part)) store.set({ jawOpen: 0 }); cameraRig.look(v, ms); } else if (was) { store.set({ jawOpen: 0 }); }
    $$('#zone button').forEach((b) => { const q = (b.dataset.z === 'mouth') === on; b.classList.toggle('on', q); b.setAttribute('aria-pressed', q); });
  }
  function mark1(id, issue) {
    const s = store.get(), l = found(id), next = issue === null ? [] : l.includes(issue) ? l.filter((x) => x !== issue) : [...l, issue];
    const findings = { ...s.mouth.findings, [id]: next };
    if (!next.length) delete findings[id];
    store.set({ mouth: { ...s.mouth, findings } });
    say('CHART_MOUTH', { part: id, issues: next });
  }
  stage.addTicker((dt) => {
    if (!gape) return false;
    const id = store.get().mouth.part, max = found(id).some((x) => x === 'limited' || x === 'locked') ? 0.38 : 1;
    gape += dt / 2.1;
    store.set({ jawOpen: gape >= 3 ? 0 : max * (0.5 - 0.5 * Math.cos((gape - 1) * Math.PI * 2)) });
    if (gape >= 3) gape = 0;
    return true;
  });

  /* ---------- the card on the chart ---------- */
  let doing = false; // the picked tooth: what is wrong, or what will be done
  const line = (k, i, b, s, e = '', pic = '') => `<button class="line" data-${k}="${i}">${pic}<span><b>${esc(b)}</b>${s ? `<small>${esc(s)}</small>` : ''}</span>${e}</button>`;
  const sub = (t) => { const m = t.material && !t.name && MATERIALS[t.material] ? shortOf(t.material) : ''; return [whereOf(t), m, t.price].filter(Boolean).join(' · '); };
  const count = (n, w) => (n ? `${n} ${w}${n > 1 ? 's' : ''}` : '');
  function top(name, small, pic = '', extra = '') {
    return `<div class="top"><button class="nm">${pic}<span><b>${esc(name)}${I.up}</b><small>${esc(small)}</small></span></button>${extra}</div>`;
  }
  function card() {
    if (mini) return;
    const K = $('#card'), s = store.get(), part = s.selectedId ? registry.parts.get(s.selectedId) : null, key = s.mouth.on ? `mouth_${s.mouth.part}` : s.selectedId, y = K._id === key ? K.scrollTop : 0;
    K._id = key;
    const f = part?.fdi;
    if (s.mouth.on && s.mouth.part) mouthCard(K, s.mouth.part); else if (s.mouth.on) mouthList(K); else if (f) toothCard(K, s, f); else if (part) gumCard(K, part); else sessionCard(K, s);
    K.scrollTop = y;
    fitted();
  }
  // the whole mouth: every part by name, so none has to be found by tapping
  function mouthList(K) {
    const l = parted(), groups = [...new Set(MOUTH_PARTS.map((p) => p.group))];
    K.innerHTML = `${top('Mouth', l.length ? l.map((p) => p.name).join(', ') : edit ? 'Tap a part to add a finding' : 'Nothing recorded')}<h2>Mouth</h2>
      <div class="plain">${groups.map((g) => `<h3>${esc(g)}</h3>${MOUTH_PARTS.filter((p) => p.group === g).map((p) => line('p', p.id, p.name, saidOf(p.id))).join('')}`).join('')}</div>`;
  }
  function sessionCard(K, s) {
    const teeth = Object.entries(s.teeth).map(([f, t]) => ({ f: +f, t, issue: issueOf(t), more: others(t) }));
    const F = teeth.filter((x) => (x.issue && !['restored', 'rootCanal'].includes(x.issue)) || x.more.length);
    const gums = teeth.filter((x) => gumWords(x.t).length), deep = [...gums].sort((a, b) => b.t.pocket - a.t.pocket)[0];
    const plan = planned(), done = real().filter((t) => isDone(t) && infoOf(t.type));
    const sum = [count(F.length + parted().length, 'finding'), count(plan.length, 'treatment')].filter(Boolean).join(', ') || (edit ? 'Tap a tooth to add a finding' : 'Nothing recorded');
    K.innerHTML = `${top(title, sum, plan[0] ? art(plan[0].type) : `<i class="art none">${TOOTH}</i>`, choose ? `<button class="ico" id="other" aria-label="Change visit">${I.cal}</button>` : '')}<h2>${esc(title)}</h2>
      <div class="sec"><h3>Findings</h3></div>${F.map((x) => { const n = toothName(x.f), w = surfacesOf(x.t).filter(() => x.issue === 'caries' || x.issue === 'fractured').map((q) => low(surfaceName(x.f, q))); return line('f', x.f, `${n.name} ${x.f}`, [[ISSUES[x.issue], ...x.more].filter(Boolean).join(', '), w.length ? w.join(', ') : n.side].join(' · ')); }).join('')}${gums.length ? line('f', deep.f, `Gums, ${count(gums.length, 'place')}`, deep.t.pocket ? `Deepest pocket ${deep.t.pocket} mm, tooth ${deep.f}` : gumWords(deep.t)[0]) : ''}${parted().map((p) => line('p', p.id, p.name, saidOf(p.id))).join('')}${edit ? '<p class="note">Tap a tooth to add one.</p>' : F.length + gums.length + parted().length ? '' : '<p class="note">Nothing recorded.</p>'}
      <div class="sec"><h3>Treatments</h3>${edit ? '<button data-add>Add</button>' : ''}</div>${plan.map((t) => line('t', t.id, nameOf(t), sub(t), '', art(t.type))).join('') || '<p class="note">None planned.</p>'}
      ${done.length ? `<h4>Already done</h4>${done.map((t) => line('t', t.id, nameOf(t), sub(t), '', art(t.type))).join('')}` : ''}`;
    if (fitChip) K.append(fitChip);
  }
  const suited = (f, t) => (t.present === false ? ['implant', 'bridge'] : front(f) ? ['filling', 'bonding', 'veneer', 'rct', 'crown', 'extraction', 'gumGraft'] : ['filling', 'rct', 'crown', 'sealant', 'extraction', 'gumGraft']);
  function toothCard(K, s, f) {
    const t = s.teeth[f], n = toothName(f), issue = issueOf(t), sf = surfacesOf(t);
    const work = real().filter((x) => (x.teeth || []).map(Number).includes(f)), plan = work.filter((x) => !isDone(x)), gum = gumWords(t);
    const said = [issue && ISSUES[issue], ...others(t), ...gum].filter(Boolean);
    // what the colour view on the teeth says about this one, in words
    const films = s.colour === 'findings' && t.xray ? filmWords(t.xray) : null;
    const depths = s.colour !== 'depth' ? null : t.pd ? depthWords(t.pd, surfaceName(f, 'B'), surfaceName(f, 'L')) : ['Not measured'];
    const seen = films || depths;
    const can = [...new Set([...suited(f, t), ...plan.map((x) => x.type)])];
    const chips = (l, on, k) => `<div class="pick">${l.map(([v, x]) => `<button data-${k}="${v}" class="${on(v) ? 'on' : ''}" aria-pressed="${on(v)}">${esc(x)}</button>`).join('')}</div>`;
    K.innerHTML = `${top(`${n.name} ${f}`, (doing ? plan.map(nameOf).join(', ') || 'What will you do?' : seen?.[0] || said.join(', ') || 'What is wrong?'), '', `<button class="x" aria-label="Close">${I.x}</button>`)}<div class="grp">${n.side}</div><h2>${n.name} ${f}</h2>
      ${seen ? `<div class="seen"><h3>${films ? 'On X-ray' : 'Gum depth'}</h3><p>${seen.map(esc).join('<br>')}</p></div>` : ''}
      <div class="seg wide" role="group" aria-label="Finding or treatment"><button data-m="0" class="${doing ? '' : 'on'}">Finding</button><button data-m="1" class="${doing ? 'on' : ''}">Treatment</button></div>
      <h3>${doing ? 'What you will do' : 'What is wrong'}</h3>${!edit ? `<p>${esc((doing ? plan.map(nameOf) : said).join(', ') || 'Nothing recorded')}</p>` : doing ? chips(can.map((x) => [x, infoOf(x).label]), (x) => plan.some((p) => p.type === x), 'do') : chips(Object.entries(ISSUES), (x) => x === issue, 'is')}
      ${!doing && edit && (issue === 'caries' || issue === 'fractured' || issue === 'restored') ? `<h3>Where</h3>${chips(['O', 'M', 'D', 'B', 'L'].map((x) => [x, surfaceName(f, x)]), (x) => sf.includes(x), 'at')}` : ''}
      ${!doing && gum.length ? `<h3>Gum here</h3><p>${esc(gum.join(', '))}</p>` : ''}
      ${work.length ? `<div class="works">${work.map((x) => line('t', x.id, nameOf(x), isDone(x) ? 'Already done · see how' : 'See how it is done', '', art(x.type))).join('')}</div>` : ''}
      ${issue && edit && !doing ? '<button class="clear">Remove finding</button>' : ''}`;
    if (!doing && !work.length) K.append(match.el); else if (!doing) K.querySelector('.works').after(match.el);
    match.sync(s);
    if (inApp) K.insertAdjacentHTML('beforeend', '<button class="clear" data-full>Open the full tooth record</button>');
  }
  // one part of the mouth: more than one thing can be wrong there
  function mouthCard(K, id) {
    const p = mouthPart(id), on = found(id), plan = planned().filter((t) => t.site === id), can = [...new Set([...careFor(id, on), ...plan.map((t) => t.type)])], extra = on.filter((x) => !p.issues.includes(x));
    const chips = (l, is, k) => `<div class="pick">${l.map(([v, x]) => `<button data-${k}="${v}" class="${is(v) ? 'on' : ''}" aria-pressed="${is(v)}">${esc(x)}</button>`).join('')}</div>`;
    K.innerHTML = `${top(p.name, saidOf(id) || 'What do you see?', '', `<button class="x" aria-label="Close">${I.x}</button>`)}<div class="grp">${esc(p.group)}</div><h2>${esc(p.name)}</h2>
      <h3>What you see</h3>${edit ? chips([...p.issues, ...extra].map((x) => [x, MOUTH_ISSUES[x]]), (x) => on.includes(x), 'see') : `<p>${esc(saidOf(id) || 'Nothing recorded')}</p>`}
      ${on.some((x) => WATCH.includes(x)) ? '<p class="note">Look again in two weeks. If it has not healed, test it.</p>' : ''}
      ${isJoint(id) ? '<button class="line" data-gape><span><b>Open and close the jaw</b><small>See how the joint and its disc move</small></span></button>' : ''}
      ${can.length ? `<h3>What can be done</h3><div class="works">${can.map((x) => { const t = plan.find((q) => q.type === x); return line('care', x, infoOf(x).label, t ? 'In the plan · see how it is done' : 'See how it is done', '', art(x)); }).join('')}</div>` : ''}
      ${on.length && edit ? '<button class="clear" data-heal>Remove findings</button>' : ''}`;
  }
  function gumCard(K, part) {
    const upper = part.arch === 'upper' || /upper/.test(part.nodeId || part.displayName.toLowerCase()), jaw = upper ? 'upper' : 'lower';
    K.innerHTML = `${top(part.displayName, 'See how it is treated', '', `<button class="x" aria-label="Close">${I.x}</button>`)}<h2>${esc(part.displayName)}</h2>
      <h3>See how it is treated</h3>${['gumDisease', 'scaling', 'deepClean', 'flapSurgery'].map((id) => line('g', id, infoOf(id).label, infoOf(id).summary || '', '', art(id))).join('')}`;
    K._jaw = jaw;
  }
  $('#card').addEventListener('click', (e) => {
    const b = e.target.closest('button'), d = b?.dataset, s = store.get(), f = s.selectedId && registry.parts.get(s.selectedId)?.fdi;
    if (!b || match.el.contains(b) || b.closest('.fit-chip')) return;
    if (b.id === 'other') say('SESSIONS');
    else if (b.classList.contains('x')) { tidy(); pick(null); }
    else if (d.p) { tidy(); pick(`mouth_${d.p}`); }
    else if (d.see) mark1(s.mouth.part, d.see);
    else if ('heal' in d) mark1(s.mouth.part, null);
    else if ('gape' in d) { gape = gape ? 0 : 1; stage.invalidate(); if (phone()) more(false); }
    else if (d.care) { const site = s.mouth.part, t = planned().find((x) => x.type === d.care && x.site === site); tidy(); setMode('treat', t ? { given: t } : { id: d.care, site }); }
    else if (d.f) { tidy(); pick(`tooth_${d.f}`); }
    else if (d.t) { const t = real().find((x) => x.id === d.t); tidy(); if (t) { D.tab = 'plan'; setMode('treat', { given: t }); } }
    else if (d.g) { tidy(); setMode('treat', { id: d.g, arches: [$('#card')._jaw] }); }
    else if ('add' in d) goTo('treat', true);
    else if (d.m) { doing = d.m === '1'; card(); }
    else if (d.is) setIssue(f, issueOf(s.teeth[f]) === d.is ? null : d.is, d.is === 'caries' ? ['O'] : []);
    else if (d.at) { const l = surfacesOf(s.teeth[f]); setIssue(f, issueOf(s.teeth[f]), ['M', 'O', 'D', 'B', 'L'].filter((x) => (x === d.at ? !l.includes(x) : l.includes(x)))); }
    else if (d.do) { const t = planned().find((x) => x.type === d.do && (x.teeth || []).map(Number).includes(f)); if (t) dropFromPlan(t, f); else addToPlan({ type: d.do, teeth: d.do === 'bridge' ? span(f) : [f], material: firstKind(d.do) }); }
    else if ('full' in d) say('OPEN_TOOTH', { fdi: f });
    else if (b.classList.contains('clear')) setIssue(f, null, []);
  });

  /* ---------- a treatment, on a tooth or a jaw ---------- */
  const D = { id: 'filling', tooth: null, site: null, arches: ['upper', 'lower'], tab: 'all', q: '' };
  const firstKind = (id) => infoOf(id).materials?.find((m) => m !== 'guttaPercha') || null;
  // the false tooth and the nearest teeth that can hold it
  function span(f) {
    const l = ARCH_ORDER[archOfFdi(f)], i = Math.min(l.length - 2, Math.max(1, l.indexOf(+f))), there = (k) => store.get().teeth[l[k]].present !== false;
    let a = i - 1, b = i + 1;
    while (a > 0 && !there(a)) a--;
    while (b < l.length - 1 && !there(b)) b++;
    return l.slice(a, b + 1);
  }
  const START = { filling: 36, sealant: 36, bonding: 11, rct: 46, crown: 46, veneer: 11, extraction: 48, implant: 36, bridge: 36, gumGraft: 43 };
  const NEEDS = { filling: 'caries', rct: 'periapicalLesion', bonding: 'fractured', crown: 'fractured', implant: 'missing', bridge: 'missing', extraction: 'impacted' };
  const scopeOf = (id) => ({ arch: 'arch', mouth: 'mouth' })[infoOf(id).scope] || 'tooth';
  function suits(id, f) {
    const t = store.get().teeth[f];
    if (id === 'implant' || id === 'bridge') return f % 10 < 8;
    return t.present !== false && (id !== 'veneer' || f % 10 <= 5) && (id !== 'sealant' || !front(f));
  }
  function toothFor(id, near) {
    const T = store.get().teeth, l = Object.keys(T).map(Number);
    if (near && suits(id, near)) return near;
    return l.find((f) => f % 10 < 8 && suits(id, f) && (id === 'gumGraft' ? T[f].recession >= 1 : NEEDS[id] && issueOf(T[f]) === NEEDS[id])) || [START[id], 46, 26, 16, 11, 41, ...l].find((f) => f && suits(id, f)) || START[id];
  }
  const what = () => {
    const kind = player.isPlaying && player.kinds.includes(player.kind) ? player.kind : firstKind(D.id);
    if (scopeOf(D.id) === 'mouth') return { type: D.id, teeth: [], site: D.site };
    if (scopeOf(D.id) === 'arch') return { type: D.id, teeth: [], arches: D.arches, ...(kind ? { material: kind } : {}) };
    return { type: D.id, teeth: D.id === 'bridge' ? span(D.tooth) : [D.tooth], ...(kind ? { material: kind } : {}) };
  };
  const mine = () => { const t = player.currentTreatment; return t && !t.id.startsWith('learn:') ? planned().find((x) => x.id === t.id) || planned().find((x) => sameWork(x, t)) : null; };
  // o: { given: one that is in the plan or done, tooth, arches }
  function open(id, o = {}) {
    const t = o.given;
    D.id = t ? t.type : id;
    if (o.arches) D.arches = o.arches;
    hue(hueOf(D.id));
    if (D.id === 'gumDisease') return player.play('learn:gumDisease');
    if (t) {
      if (t.site) D.site = t.site; else if (t.teeth?.length) D.tooth = +t.teeth[t.type === 'bridge' ? 1 : 0]; else D.arches = t.arches?.length ? t.arches : ['upper', 'lower'];
      if (player.play(t.id)) return true;
    }
    if (scopeOf(D.id) === 'mouth') D.site = siteFor(D.id, store.get().mouth.findings, o.site);
    if (scopeOf(D.id) === 'tooth') D.tooth = toothFor(D.id, o.tooth || D.tooth);
    const w = { ...what(), ...(firstKind(D.id) ? { material: firstKind(D.id) } : {}) }, at = planned().find((x) => sameWork(x, w));
    if (at && player.play(at.id)) return true;
    const s = store.get().teeth[D.tooth];
    if (D.id === 'filling') w.surfaces = s && issueOf(s) === 'caries' ? surfacesOf(s) : ['O'];
    if (player.demo(w)) return true;
    // no teeth in that jaw: the whole mouth instead
    if (scopeOf(D.id) !== 'arch' || t || D.arches.length > 1) return false;
    D.arches = ['upper', 'lower'];
    return open(D.id);
  }
  const turn = (d) => {
    const l = planned(), i = l.indexOf(mine());
    if (i >= 0 && l.length > 1) return open(null, { given: l[(i + d + l.length) % l.length] });
    open(ALL[(ALL.indexOf(D.id) + d + ALL.length) % ALL.length]);
  };

  /* ---------- the plan, from today to the end ---------- */
  const P = { steps: [], i: 0, t: 0, run: false, speed: 1, auto: true };
  const PACE = 3400;
  let from = 0; // the visit that was shown before the plan played
  // `again`: the plan changed while it plays, so it goes on from the same step
  function startPlan(again = false) {
    const s = store.get(), a = arrange(s), had = P.steps.length;
    P.steps = a?.steps || [];
    if (!again || !had) { P.i = P.t = 0; P.run = !!a; P.layers = { ...s.layers }; from = s.currentVisit; }
    P.i = Math.max(0, Math.min(P.i, P.steps.length - 1));
    P.arranged = a?.treatments || s.treatments;
    if (!a) { P.run = false; if (s.mouth.on) zone(false); stand(null); cameraRig.preset('front'); hue(null); return; }
    actions.real = { treatments: s.treatments, visits: s.visits, currentVisit: from };
    store.set({ treatments: a.treatments, visits: a.visits, currentVisit: Math.min(s.currentVisit, a.visits.length) });
    toStep(P.i, P.t);
  }
  // the treatments as they were, before anything is changed in them or the plan is left
  function realAgain() {
    if (!actions.real) return;
    const r = actions.real;
    actions.real = null;
    P.arranged = r.treatments;
    store.set({ treatments: r.treatments, visits: r.visits });
  }
  function endPlan() {
    P.run = false;
    mouthLook(false);
    stand(null);
    P.steps = [];
    if (!actions.real) return;
    timeline.snapToVisit(0);
    realAgain();
    store.set({ currentVisit: from });
  }
  function stand(tr) {
    const { above, hide } = viewOf(tr);
    cameraRig.above = above;
    if (P.layers) store.set({ layers: { ...P.layers, ...(hide ? { [hide]: false } : {}) } });
  }
  function toStep(i, t = 0) {
    P.i = i; P.t = t;
    const s = P.steps[i], tr = s.tr;
    timeline.animateToVisit(s.visit);
    const near = !!tr?.site;
    mouthLook(false);
    stand(tr);
    mouthLook(near);
    if (store.get().mouth.on !== near || near) store.set({ mouth: { ...store.get().mouth, on: near, part: tr?.site || null } });
    if (near) cameraRig.look(mouthPart(tr.site).view, 700); else store.set({ jawOpen: 0 });
    if (near) ; else if (tr?.teeth?.length) cameraRig.flyTo(`tooth_${tr.teeth[tr.type === 'bridge' ? 1 : 0]}`, 700, 0.22); else cameraRig.preset('front', 700);
    hue(tr ? hueOf(tr.type) : null);
    changed();
  }
  stage.addTicker((dt) => {
    if (mode !== 'plan' || !P.run) return false;
    P.t += dt * 1000 * P.speed;
    if (P.t >= PACE) {
      if (P.i < P.steps.length - 1 && P.auto) toStep(P.i + 1);
      else { P.t = PACE; P.run = false; changed(); return false; }
    }
    ticked();
    return true;
  });

  /* ---------- one player for both ---------- */
  const deck = () => (mode === 'plan' ? {
    name: 'Treatment plan', pic: P.steps[P.i]?.tr ? art(P.steps[P.i].tr.type) : planned()[0] ? art(planned()[0].type) : `<i class="art none">${TOOTH}</i>`,
    small: P.steps[P.i]?.title, run: P.run, i: P.i, steps: P.steps, at: (P.i + Math.min(1, P.t / PACE)) / (P.steps.length || 1), left: (P.steps.length - P.i) * PACE - P.t, speed: P.speed, w: 'step',
    toggle() { if (P.run) P.run = false; else { if (P.i === P.steps.length - 1 && P.t >= PACE) toStep(0); P.run = true; } stage.invalidate(); changed(); },
    seek(v) { P.run = false; const x = Math.min(P.steps.length - 0.001, v * P.steps.length), i = Math.floor(x); if (i !== P.i) toStep(i, (x - i) * PACE); else P.t = (x - i) * PACE; ticked(); },
    go(i) { P.run = true; toStep(i); stage.invalidate(); }, turn(d) { P.run = true; toStep(Math.min(P.steps.length - 1, Math.max(0, P.i + d))); stage.invalidate(); }, setSpeed(v) { P.speed = v; changed(); },
  } : {
    name: player.currentTreatment ? (mine() ? nameOf(mine()) : infoOf(D.id).label) : infoOf(D.id).label, pic: art(D.id),
    small: player.steps[player.currentStep]?.title, run: player.running, i: player.currentStep, steps: player.steps, at: player.at, left: player.left, speed: player.speed, w: 'treatment',
    toggle: () => player.toggle(), seek: (v) => player.seek(v), go: (i) => player.go(i), turn, setSpeed: (v) => player.setSpeed(v),
  });
  const SPEEDS = [0.5, 1, 1.5, 2];
  let drawn = '';
  function bar() {
    const d = deck(), B = $('#bar'), t = mode === 'treat' && mine(), guide = D.id === 'gumDisease';
    const kinds = mode === 'treat' ? player.kinds : [], tooth = mode === 'treat' && scopeOf(D.id) === 'tooth';
    const sel = (id, name, l, on) => `<label class="ut x2"><select id="${id}" aria-label="${name}">${l.map(([v, x]) => `<option value="${v}"${String(v) === String(on) ? ' selected' : ''}>${esc(x)}</option>`).join('')}</select><span>${name}</span></label>`;
    const html = `<button id="pp" class="big" aria-label="Play or pause"></button><button class="nm" aria-label="${esc(d.name)}, details">${d.pic}<span><b>${esc(d.name)}${I.up}</b><small id="at"></small></span></button>
      <div class="mid"><input id="seek" type="range" min="0" max="1000" value="0" aria-label="Position"><div class="tm"><span id="tl"></span><span id="tr"></span></div></div>
      <button class="sk pv" aria-label="Previous ${d.w}">${I.prev}</button><button class="sk nx" aria-label="Next ${d.w}">${I.next}</button>
      <div class="uts"><button id="sp" class="ut x2"><b>${d.speed}×</b><span>Speed</span></button>${
      tooth ? sel('tooth', 'Tooth', Object.values(ARCH_ORDER).flat().filter((f) => f === D.tooth || suits(D.id, f)).map((f) => [f, f]), D.tooth) : mode === 'treat' && scopeOf(D.id) === 'mouth' ? (MOUTH_CARE[D.id].sites.length > 1 ? sel('site', 'Place', MOUTH_CARE[D.id].sites.map((x) => [x, mouthPart(x).name]), D.site) : '') : mode === 'treat' && !guide ? sel('jaws', 'Jaw', [['upper,lower', 'Both'], ['upper', 'Upper'], ['lower', 'Lower']], D.arches.join()) : ''}${
      kinds.length > 1 ? sel('kind', 'Type', kinds.map((k) => [k, shortOf(k)]), player.kind) : ''}${
      mode === 'plan' && P.steps.length ? '<button id="hold" class="ut x2"><b>Before</b><span>Hold</span></button>' : ''}<button id="pt" class="ut x2">${I.show}<span>Show patient</span></button></div>${
      mode === 'treat' && edit && !guide ? `<button class="ico put${t ? ' in' : ''}" aria-label="${t ? 'Remove from' : 'Add to'} the plan">${t ? I.ok : I.add}</button>` : ''}<button id="ls" class="ico" aria-label="All treatments">${I.list}</button>`;
    if (html !== drawn) { drawn = html; B.innerHTML = html; }
  }
  let used = -1e9, lit = '';
  for (const k of ['pointerdown', 'wheel', 'touchmove']) $('#info').addEventListener(k, () => { used = performance.now(); }, { passive: true });
  let shown = '';
  function info() {
    const N = $('#info'), d = deck(), t = mode === 'treat' ? mine() : null, x = mode === 'treat' ? infoOf(D.id) : null;
    const html = mode === 'plan' && !P.steps.length ? '<h2>Nothing planned yet</h2><p class="goal">Add a treatment to see the way from today to the finished mouth.</p>'
      : `<div class="hd"><h2>${esc(d.name)}</h2>${x && edit && D.id !== 'gumDisease' ? `<button id="give" class="pill ${t ? '' : 'main'}">${t ? 'Remove from plan' : 'Add to plan'}</button>` : ''}</div>
      ${x && D.id !== 'gumDisease' ? `<p class="goal">${esc([whereOf(player.currentTreatment || what()), t?.price].filter(Boolean).join(' · '))}</p>` : ''}
      ${x && player.kind === 'bracesColour' ? `<div class="ties" role="group" aria-label="Colour of the rings">${Object.entries(TIES).map(([k, c]) => `<button data-tie="${k}" class="${k === player.ties ? 'on' : ''}" title="${c.label}" aria-label="${c.label}" aria-pressed="${k === player.ties}"><i style="background:${c.color || `conic-gradient(${Object.values(TIES).map((q) => q.color).filter(Boolean).join(',')})`}"></i></button>`).join('')}</div>` : ''}
      <ol>${d.steps.map((q, i) => `<li><button data-step="${i}"><b>${esc(q.title)}</b>${esc(q.text)}</button></li>`).join('')}</ol>
      ${x?.summary ? `<h3>What it is for</h3><p>${esc(x.summary)}</p>` : ''}`;
    if (html !== shown) { shown = html; lit = ''; const y = N._id === mode + D.id ? N.scrollTop : 0; N.innerHTML = html; N.scrollTop = y; N._id = mode + D.id; }
  }
  // what goes with the time: the slider, the words, the step that is lit
  function ticked() {
    if (mode === 'chart' || !$('#pp')) return;
    const d = deck(), n = d.steps.length, left = Math.ceil(d.left / 1000 / d.speed), q = $('#seek'), pp = d.run ? 'pause' : 'play', small = !n ? 'Nothing planned yet' : `${d.small}${player.example && mode === 'treat' ? ' · example' : ''}`;
    if ($('#pp')._s !== pp) { $('#pp').innerHTML = I[pp]; $('#pp')._s = pp; }
    if (document.activeElement !== q || d.run) q.value = d.at * 1000;
    fill(q);
    if ($('#at').textContent !== small) $('#at').textContent = small;
    $('#tl').textContent = n ? `Step ${d.i + 1} of ${n}` : ''; $('#tr').textContent = n ? `-${Math.floor(left / 60)}:${String(left % 60).padStart(2, '0')}` : '';
    if (lit !== `${mode}${D.id}${d.i}`) {
      lit = `${mode}${D.id}${d.i}`;
      $$('#info li').forEach((l, i) => l.classList.toggle('on', i === d.i));
      const on = $('#info li.on');
      if (on && performance.now() - used > 9000) $('#info').scrollTo({ top: Math.max(0, on.offsetTop - 10), behavior: 'smooth' });
      if (body.hasAttribute('data-show')) caption();
    }
  }
  function changed() { if (mode === 'chart') return; bar(); info(); rows(); ticked(); }
  player.onChange(() => { if (mode === 'treat' && player.isPlaying) changed(); });
  player.onTick(ticked);

  $('#bar').addEventListener('click', (e) => {
    const b = e.target.closest('button'), d = deck();
    if (!b) return;
    if (b.id === 'pp') { if (d.steps.length) d.toggle(); }
    else if (b.classList.contains('pv')) d.steps.length && d.turn(-1);
    else if (b.classList.contains('nx')) d.steps.length && d.turn(1);
    else if (b.id === 'sp') d.setSpeed(SPEEDS[(SPEEDS.indexOf(d.speed) + 1) % SPEEDS.length]);
    else if (b.classList.contains('put')) give();
    else if (b.id === 'pt' && d.steps.length) { more(false, true); tidy(); showing(true); }
    else if (b.id === 'ls') openList(!$('#list').hasAttribute('data-open'));
    else if (b.classList.contains('nm')) more();
  });
  $('#bar').addEventListener('input', (e) => { if (e.target.id === 'seek') deck().seek(e.target.value / 1000); });
  $('#bar').addEventListener('change', (e) => {
    const v = e.target.value;
    if (e.target.id === 'tooth') { D.tooth = +v; open(D.id, { tooth: +v }); }
    else if (e.target.id === 'site') open(D.id, { site: v });
    else if (e.target.id === 'jaws') { D.arches = v.split(','); open(D.id); }
    else if (e.target.id === 'kind') player.setKind(v);
  });
  // hold to see the mouth as it is today
  {
    let at = null;
    const back = () => { if (at === null) return; timeline.snapToVisit(P.steps[P.i].visit); P.run = at; at = null; stage.invalidate(); };
    $('#bar').addEventListener('pointerdown', (e) => { if (!e.target.closest('#hold') || at !== null) return; e.preventDefault(); at = P.run; P.run = false; timeline.snapToVisit(0); });
    for (const k of ['pointerup', 'pointercancel', 'blur']) window.addEventListener(k, back);
  }
  const give = () => { const t = mine(); if (t) dropFromPlan(t); else { const w = player.currentTreatment; addToPlan({ type: w.type, teeth: w.teeth, arches: w.arches, site: w.site, material: player.kinds.length ? player.kind : null }); } changed(); };
  $('#info').addEventListener('click', (e) => {
    const b = e.target.closest('button');
    if (!b) return;
    if (b.dataset.step) deck().go(+b.dataset.step);
    else if (b.dataset.tie) player.setTies(b.dataset.tie);
    else if (b.id === 'give') give();
  });

  /* ---------- the library ---------- */
  function library() {
    $('#list').innerHTML = `<div class="lh"><h2>Treatments</h2><button class="done">Done</button></div><div class="seg" id="tabs"><button data-t="all">All</button><button data-t="plan">In the plan <b></b></button></div><div class="find"><input id="q" type="search" placeholder="Search treatments" aria-label="Search treatments"></div><div id="rows"></div>`;
    $('#q').oninput = (e) => { D.q = e.target.value.trim().toLowerCase(); rows(); };
  }
  let listed = '';
  function rows() {
    if (mini) return;
    if (!$('#rows')) library();
    const plan = D.tab === 'plan', P0 = planned(), now = player.currentTreatment;
    $$('#tabs button').forEach((b) => b.classList.toggle('on', b.dataset.t === D.tab));
    $('#tabs b').textContent = P0.length || '';
    $('.find').hidden = plan;
    const tick = (on) => (edit ? `<button class="add${on ? ' in' : ''}" aria-label="${on ? 'Remove from' : 'Add to'} the plan">${on ? I.ok : I.add}</button>` : '');
    const row = (id, name, small, on, add, key = '') => `<div class="row${on ? ' on' : ''}" data-id="${id}" data-key="${key}"><button class="nm">${art(id)}<span>${esc(name)}${small ? `<small>${esc(small)}</small>` : ''}</span></button>${add}</div>`;
    let html = '';
    if (plan) html = P0.map((t) => row(t.type, nameOf(t), sub(t), mode === 'treat' && now?.id === t.id, tick(true), t.id)).join('') || `<p class="none">${edit ? 'Tap + next to a treatment to add it to the plan.' : 'No treatments in the plan.'}</p>`;
    else {
      for (const g of GROUPS) {
        const l = g.ids.filter((id) => !D.q || `${infoOf(id).label} ${g.name}`.toLowerCase().includes(D.q));
        if (l.length) html += `<h3>${g.name}</h3>${l.map((id) => row(id, infoOf(id).label, '', mode === 'treat' && id === D.id, id === 'gumDisease' ? '' : tick(P0.some((t) => t.type === id)))).join('')}`;
      }
      html ||= '<p class="none">No treatment matches that.</p>';
    }
    if (html !== listed) { listed = html; $('#rows').innerHTML = html; }
  }
  $('#list').addEventListener('click', (e) => {
    const c = (s) => e.target.closest(s), r = c('.row');
    if (c('.done')) return openList(false);
    if (c('#tabs button')) { D.tab = c('#tabs button').dataset.t; return rows(); }
    if (!r) return;
    const t = planned().find((x) => x.id === r.dataset.key), id = r.dataset.id;
    if (c('.add')) {
      if (t) dropFromPlan(t);
      else if (planned().some((x) => x.type === id)) planned().filter((x) => x.type === id).forEach((x) => dropFromPlan(x));
      else { const w = toPlan(id); addToPlan(w); }
      return mode === 'chart' ? rows() : changed();
    }
    openList(false);
    if (mode !== 'treat') setMode('treat', t ? { given: t } : { id }); else open(id, t ? { given: t } : {});
  });
  // where + puts it: on the picked tooth, or on one that needs it
  function toPlan(id) {
    if (scopeOf(id) === 'mouth') return { type: id, teeth: [], site: siteFor(id, store.get().mouth.findings, store.get().mouth.part || (mode === 'treat' && id === D.id ? D.site : null)) };
    if (scopeOf(id) === 'arch') return { type: id, teeth: [], arches: ['upper', 'lower'], material: firstKind(id) };
    const f = toothFor(id, last || (mode === 'treat' ? D.tooth : null));
    return { type: id, teeth: id === 'bridge' ? span(f) : [f], material: firstKind(id) };
  }

  /* ---------- turned towards the patient ---------- */
  function caption() {
    const d = deck(), s = d.steps[d.i];
    $('#show').innerHTML = `<div class="say"><h2>${esc(mode === 'plan' ? `${d.name}: step ${d.i + 1} of ${d.steps.length}` : `${d.name}: ${low(s.title)}${player.example ? ' · example' : ''}`)}</h2><p>${esc(mode === 'plan' ? s.title : s.text)}</p></div><button id="back" class="pill">Close</button>`;
  }
  function showing(v) {
    body.toggleAttribute('data-show', v);
    if (v) { caption(); if (!deck().run) deck().toggle(); }
    fitted();
  }
  $('#show').addEventListener('click', (e) => { if (e.target.closest('#back')) showing(false); });

  /* ---------- room for the panels: the teeth stay in the middle of what is left ---------- */
  let busy = false, first = true;
  const box = (s) => { const r = $(s)?.getBoundingClientRect(); return r && r.width ? r : null; };
  function room() {
    const w = el.clientWidth, h = el.clientHeight, p = { l: 0, t: 0, r: 0, b: 0 };
    if (mini) return p;
    const J = box(mode === 'chart' ? '#card' : '#info'), B = box('#bar'), H = box('header'), L = box('#list');
    if (body.hasAttribute('data-show')) { p.t = phone() ? 60 : 16; p.b = h - (box('.say')?.top ?? B?.top ?? h); return p; }
    p.t = H ? H.bottom : 0;
    if (phone()) {
      p.t = Math.max(p.t, box('#key')?.bottom || 0);
      document.documentElement.style.setProperty('--bh', `${B ? B.height : 0}px`);
      if (h <= 500 && body.hasAttribute('data-more')) { p.r = w - (B || J || { left: w }).left; return p; }
      p.b = Math.max(J ? h - J.top : 0, B ? h - B.top : 0);
      return p;
    }
    p.r = J ? w - J.left : 0; p.b = B ? h - B.top : 0; p.l = L ? L.right : 0;
    return p;
  }
  const mark = () => { const m = $('#modes'), b = m.querySelector('.on'); if (b?.offsetWidth) { m.style.setProperty('--x', `${b.offsetLeft}px`); m.style.setProperty('--w', `${b.offsetWidth}px`); } };
  function fitted() {
    if (busy) return;
    mark();
    const p = room(), ms = first || calm() ? 0 : 340, css = document.documentElement.style;
    css.setProperty('--l', `${p.l}px`); css.setProperty('--b', `${p.b}px`); css.setProperty('--r', `${p.r}px`);
    if (stage.setPads(p, ms)) cameraRig.refit(ms || 1);
    first = false;
  }
  const ro = new ResizeObserver(fitted);
  for (const s of ['#card', '#info', '#bar', '#list', '#key']) ro.observe($(s));
  ro.observe(el);

  /* ---------- phone: how the teeth are drawn sits behind one button ---------- */
  function place() {
    if (phone()) { $('#rail').prepend($('#looks')); $('#rail').append($('#more')); el.append($('#modes')); } else { $('#libB').before($('#modes'), $('#looks'), $('#zone')); el.append($('#more')); }
    if (mini) $('#rail').prepend($('#looks'));
    fitted();
  }
  phoneMq.addEventListener('change', place);

  /* the small player grows into the whole one, and goes back into itself */
  const has = () => body.hasAttribute('data-more');
  let runs = [], closing = false;
  const parts = () => (mode === 'chart' ? [$('#card')] : [$('#bar'), $('#info')]);
  const stop = () => { runs.forEach((a) => a.cancel()); runs = []; busy = closing = false; };
  function slide(a, b, done) {
    busy = true;
    runs = parts().map((e) => e.animate([{ transform: `translateY(${a}px)` }, { transform: `translateY(${b}px)` }], { duration: 360, easing: EASE, fill: 'both' }));
    runs[0].onfinish = () => { stop(); done?.(); fitted(); };
  }
  function more(v = !has(), quick = false, from = 0) {
    const set = (q) => { body.toggleAttribute('data-more', q); ticked(); }, y0 = () => parts()[0].getBoundingClientRect().top;
    if ((v === has() && !closing && !from) || (!v && closing && !quick)) return;
    stop();
    if (!phone() || quick || calm()) { set(v); fitted(); return; }
    if (v) { const y = has() ? null : y0(); set(true); const d = y === null ? from : y - y0(); fitted(); slide(d, 0); return; }
    const y = y0(); set(false); const d = y0() - y; fitted(); set(true); slide(from, d, () => set(false)); closing = true;
  }
  let shut = null;
  function openList(v) {
    const L = $('#list'), at = L.hasAttribute('data-open');
    shut?.cancel(); shut = null;
    if (!v && at && phone() && !calm()) {
      shut = L.animate([{ transform: 'none' }, { transform: 'translateY(100%)' }], { duration: 300, easing: EASE, fill: 'both' });
      shut.onfinish = () => { L.toggleAttribute('data-open', false); shut?.cancel(); shut = null; };
      return;
    }
    if (v) rows();
    L.toggleAttribute('data-open', v);
    if (v) { view(false); if (phone()) more(false); L.querySelector('.row.on')?.scrollIntoView({ block: 'center' }); }
    fitted();
  }
  const viewOpen = () => $('#rail').hasAttribute('data-open') || $('#more').hasAttribute('data-open');
  function view(v) { $('#rail').toggleAttribute('data-open', v && (phone() || mini)); $('#more').toggleAttribute('data-open', v && !(phone() || mini)); $('#viewB').setAttribute('aria-expanded', v); if (v && phone()) more(false); }
  // on a phone the details close whenever something else is picked
  const tidy = () => { view(false); openList(false); if (phone()) more(false); };

  let zoneWas = false; // the mouth was open on the chart before a treatment or the plan was shown
  function setMode(m, o = {}) {
    if (m !== 'chart') colourView(null);
    if (m === 'treat' && mode === 'chart') D.back = store.get().mouth.part;
    const was = mode;
    if (m === 'treat' && was === 'plan') endPlan();
    if (m === 'plan' && was === 'plan' && !o.again) return;
    if (m !== 'treat') { mode = m; if (player.isPlaying) player.close({ stay: true }); }
    if (was === 'plan' && m === 'chart') endPlan();
    const inMouth = store.get().mouth.on;
    if (m !== 'chart' && inMouth) { zoneWas = true; zone(false); }
    mode = m; body.dataset.mode = m; drawn = shown = listed = lit = '';
    $$('#modes button').forEach((b) => b.classList.toggle('on', b.dataset.mode === m));
    if (m === 'chart') { hue(null); if (zoneWas || (was !== 'chart' && inMouth)) { const part = was === 'treat' ? D.back : null; zoneWas = false; zone(true, part); } else if (store.get().selectedId) cameraRig.flyTo(store.get().selectedId); else if (was !== 'chart') cameraRig.preset('front'); card(); }
    else {
      actions.select(null);
      if (m === 'plan') startPlan();
      else open(o.id || D.id, o);
      changed();
    }
    fitted();
  }
  let last = null; // the tooth picked last on the chart: treatments start there
  function goTo(m, add) {
    const l = planned(), none = m === 'treat' && edit && (add || !l.length);
    tidy();
    if (none) D.tab = 'all';
    if (m === 'chart') return setMode('chart');
    if (m === 'plan') return setMode('plan');
    if (mode === 'treat' && !add) return;
    const near = last && l.find((t) => (t.teeth || []).map(Number).includes(last));
    setMode('treat', !add && (near || l[0]) ? { given: near || l[0] } : { id: D.id, tooth: last });
    if (none) openList(true);
  }
  $$('#modes button').forEach((b) => { b.onclick = () => goTo(b.dataset.mode); });
  $('#libB').onclick = () => openList(!$('#list').hasAttribute('data-open'));
  $('#viewB').onclick = () => view(!viewOpen());
  $('#out').onclick = () => say('BACK');
  $('#card').addEventListener('click', (e) => { if (e.target.closest('#card .nm') && !e.target.closest('.line')) more(); });
  stage.canvas.addEventListener('pointerdown', () => { if (viewOpen() || $('#list').hasAttribute('data-open') || (phone() && has())) tidy(); }, true);

  /* pull the player up, push it down */
  {
    let y = null, d = 0;
    for (const e of [$('#bar'), $('#card')]) {
      e.addEventListener('touchstart', (v) => { d = 0; y = !phone() || busy || v.target.closest('input,select,.pick,#hold') || (e.id === 'card' && e.scrollTop > 4) ? null : v.touches[0].clientY; }, { passive: true });
      e.addEventListener('touchmove', (v) => {
        if (y === null) return;
        d = v.touches[0].clientY - y;
        if (!has()) { if (d < -14) { y = null; more(true); } return; }
        if (d > 6 && !calm()) { v.preventDefault(); for (const p of parts()) p.style.transform = `translateY(${d}px)`; }
      }, { passive: false });
      const end = () => { if (y === null) return; y = null; for (const p of parts()) p.style.transform = ''; if (has() && d > 6) more(d < 70, false, d); };
      e.addEventListener('touchend', end); e.addEventListener('touchcancel', end);
    }
  }

  /* ---------- how the teeth are drawn ---------- */
  const hue = (c) => { const css = document.documentElement.style; if (c) css.setProperty('--hue', c); else css.setProperty('--hue', getComputedStyle(document.documentElement).getPropertyValue('--accent').trim() || '#3155e0'); };
  // while a treatment plays the choice also holds for afterwards
  const keep = (k, v) => { if (k === 'layers' && beforeColour) Object.assign(beforeColour.layers, v); if (k === 'layers' && P.layers) Object.assign(P.layers, v); if (player.isPlaying && player.before) player.before[k] = typeof v === 'object' ? { ...player.before[k], ...v } : v; };
  $$('#looks button').forEach((b) => { b.onclick = () => { colourView(null); keep('mode', b.dataset.look); actions.setMode(b.dataset.look); }; });
  $$('#gums button').forEach((b) => { b.onclick = () => { const g = b.dataset.g; keep('layers', { gums: g !== 'off' }); store.set({ layers: { gums: g !== 'off' }, ...(g === 'off' ? {} : { gumStyle: g }) }); }; });
  $$('#parts button').forEach((b) => { b.onclick = () => { const v = !store.get().layers[b.dataset.l]; keep('layers', { [b.dataset.l]: v }); actions.setLayer(b.dataset.l, v); }; });
  $$('#views button').forEach((b) => { b.onclick = () => { actions.setCameraPreset(b.dataset.v); if (phone()) view(false); }; });
  /* the colour views: off until picked, picked again to go off */
  let beforeColour = null; // how the teeth were drawn before one
  function colourView(v) {
    const s = store.get(), back = beforeColour;
    if (v === s.colour) return;
    beforeColour = v ? back || { mode: s.mode, layers: { ...s.layers } } : null;
    // gum depth is on the roots: the gums and bone that cover them step aside
    store.set(v ? { colour: v, mode: 'pbr', layers: v === 'depth' ? { ...beforeColour.layers, gums: false, bone: false } : { ...beforeColour.layers } } : { colour: null, ...back });
  }
  $$('#colours button').forEach((b) => { b.onclick = () => { colourView(store.get().colour === b.dataset.c ? null : b.dataset.c); if (phone()) view(false); }; });
  let keyed = '';
  function key(s) {
    const swatch = (c, name) => `<span><i style="background:${c}"></i>${name}</span>`;
    const html = s.colour === 'findings' ? `<b>X-ray findings</b><div>${swatch('var(--bad)', 'Needs care')}${swatch('var(--ok)', 'Treated')}${Object.values(s.teeth).some((t) => t.xray?.state === 'missing' || t.xray?.state === 'notErupted') ? swatch('var(--soft)', 'Missing or not erupted') : ''}</div>`
      : s.colour === 'depth' ? `<b>Gum depth in mm</b><div class="scale">${DEPTH_COLOURS.map((c, i) => swatch(c, i === STEPS ? `${i}+` : i)).join('')}</div><small>No colour: not measured</small>` : '';
    if (html === keyed) return;
    keyed = $('#key').innerHTML = html;
    $('#key').hidden = !html;
  }
  $$('#qual button').forEach((b) => { b.onclick = () => actions.setQuality(b.dataset.q); });
  $('#jaw').oninput = (e) => { actions.setJawOpen(e.target.value / 100); };
  $('#apart').oninput = (e) => { actions.setExplode(e.target.value / 100); };
  $('#fitB').onclick = () => { view(false); openFit(); };
  if (!inApp) {
    $('#more').insertAdjacentHTML('beforeend', `<select id="eg" aria-label="Example patient"><option value="">Example patient</option>${examples.map((n) => `<option value="${n}">${n.replace(/_/g, ' ')}</option>`).join('')}</select>`);
    $('#eg').onchange = (e) => { if (e.target.value) { setMode('chart'); actions.loadPreset(e.target.value); } };
  }
  function looks(s) {
    body.toggleAttribute('data-mouth', !!(s.mouth.on || s.preview?.mouth)); // the choices about teeth and gums step aside
    const on = (l, k, v) => $$(`${l} button`).forEach((b) => { const q = v(b.dataset[k]); b.classList.toggle('on', q); b.setAttribute('aria-pressed', q); });
    on('#looks', 'look', (x) => x === s.mode);
    on('#gums', 'g', (x) => (s.layers.gums ? x === s.gumStyle : x === 'off'));
    on('#parts', 'l', (x) => s.layers[x]);
    on('#qual', 'q', (x) => x === s.quality);
    on('#colours', 'c', (x) => x === s.colour);
    const can = { findings: hasXray(s.teeth), depth: hasDepth(s.teeth) };
    $('#colours').hidden = !can.findings && !can.depth;
    $$('#colours button').forEach((b) => { b.hidden = !can[b.dataset.c]; });
    key(s);
    $$('#views button').forEach((b) => b.removeAttribute('class'));
    for (const [id, v] of [['#jaw', s.jawOpen], ['#apart', s.explode]]) { const q = $(id); if (document.activeElement !== q) q.value = v * 100; fill(q); }
  }

  /* ---------- keys, and what the app sends ---------- */
  document.addEventListener('keydown', (e) => {
    if (e.target.closest?.('input,select,textarea,.fit-panel')) return;
    if (e.key === 'Escape') { if (body.hasAttribute('data-show')) showing(false); else if (viewOpen() || $('#list').hasAttribute('data-open')) tidy(); else if (mode === 'chart') pick(null); }
    else if (mode === 'treat' && e.key === 'ArrowRight') player.next();
    else if (mode === 'treat' && e.key === 'ArrowLeft') player.prev();
    else if (mode === 'plan' && P.steps.length && /^Arrow(Right|Left)$/.test(e.key)) deck().turn(e.key === 'ArrowRight' ? 1 : -1);
    else if (mode !== 'chart' && e.key === ' ' && deck().steps.length) deck().toggle();
    else return;
    e.preventDefault();
  });
  document.addEventListener('contextmenu', (e) => e.preventDefault());

  $$('#zone button').forEach((b) => { b.onclick = () => { const on = b.dataset.z === 'mouth'; tidy(); actions.select(null); zone(on); if (!on) cameraRig.preset('front'); card(); }; });
  function pick(id) {
    doing = false;
    const mp = id && registry.parts.get(id)?.mouth;
    if (mp || (store.get().mouth.on && !id)) { if (store.get().selectedId) actions.select(null); zone(true, mp || null); return card(); }
    if (store.get().mouth.on) zone(false);
    last = (id && registry.parts.get(id)?.fdi) || null;
    actions.select(id);
    if (id) cameraRig.flyTo(id);
  }
  // a tap on the picture
  function tap(id) {
    const f = id && registry.parts.get(id)?.fdi, M = store.get().mouth, mp = id && registry.parts.get(id)?.mouth;
    // with the mouth open only its parts are picked: a near miss on a tooth must not close it
    if (mode === 'chart' && M.on) { if (mp && mp !== M.part) pick(id); return true; }
    if (mode === 'chart') { if ((store.get().selectedId || null) !== id) doing = false; last = f || null; actions.select(id); return true; }
    if (mode === 'treat' && f && !body.hasAttribute('data-show') && scopeOf(D.id) === 'tooth' && f !== D.tooth && suits(D.id, f)) open(D.id, { tooth: f });
    return false;
  }

  store.subscribe((s, ch) => {
    if (ch.size === 1 && (ch.has('hoveredId') || (ch.has('preview') && s.preview?.quick))) return;
    // the readings it showed are gone: the teeth go back to how they were
    if (s.colour && !(s.colour === 'depth' ? hasDepth : hasXray)(s.teeth)) return colourView(null);
    looks(s);
    if (mode === 'chart' && ['teeth', 'treatments', 'selectedId', 'profile', 'mouth', 'colour'].some((k) => ch.has(k))) card();
    // the one playing was taken out somewhere else: it stays as a demo
    if (mode === 'treat' && ch.has('treatments')) { if (!player.isPlaying && D.id) open(D.id); changed(); }
    // the app sent the chart anew while the plan plays: play what it says now
    if (mode === 'plan' && ch.has('treatments') && s.treatments !== P.arranged) { actions.real = null; startPlan(true); changed(); }
  });

  const api = {
    get mode() { return mode; },
    setMode, goTo, open, tap, pick, plan: P, toStep, more, view, openList, showing, room, D,
    play(id) {
      const learn = id.startsWith('learn:'), t = store.get().treatments.find((x) => x.id === id);
      if (learn || t) setMode('treat', learn ? { id: id.slice(6) } : { given: t });
      if (mode === 'treat' && !player.isPlaying) setMode('chart');
      return player.isPlaying;
    },
    // the player was asked to go (App3DBridge.closeExplainer)
    leave() { if (mode === 'treat') setMode('chart'); },
    // what the app says about the frame, or null when only the colours changed
    frame(f) {
      if (f) {
        const css = document.documentElement.style;
        body.toggleAttribute('data-lite', !!f.lite);
        css.setProperty('--st', `${f.top || 0}px`); css.setProperty('--sb', `${f.bottom || 0}px`);
        edit = f.edit !== false; title = f.title || 'Tooth chart'; choose = !!f.choose;
        $('#out').hidden = !f.own;
      }
      if (mode === 'chart') { hue(null); card(); } else changed();
      fitted();
    },
  };
  if (mini) $('#card').hidden = true;
  $$('#modes button').forEach((b) => b.classList.toggle('on', b.dataset.mode === 'chart'));
  place();
  looks(store.get());
  hue(null);
  card();
  return api;
}
