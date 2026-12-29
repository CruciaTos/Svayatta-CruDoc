// Gum chart readings (accepted, clamped, shown), the four gum treatments and the gum disease guide: every step
// plays, the gums really change, and closing restores the patient. Headless Chrome, dev server.   node tests/gums.mjs
import puppeteer from 'puppeteer-core';
import fs from 'node:fs';
import * as THREE from 'three';
import { DEPTH_COLOURS, readDepths, readXray, siteAt } from '../src/engine/colourViews.js';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.join(path.dirname(fileURLToPath(import.meta.url)), '..');
const CHROME = 'C:/Program Files/Google/Chrome/Application/chrome.exe';
const BASE = 'http://127.0.0.1:5174/';
let pass = 0, fail = 0;
const check = (name, ok, detail = '') => { if (ok) { pass++; console.log(`  ok   ${name}`); } else { fail++; console.log(`  FAIL ${name}  ${JSON.stringify(detail)}`); } };
let closeServer = async () => { };

// ---- which of a tooth's six charted sites faces where, in the patient's own left and right
const manifest = JSON.parse(fs.readFileSync(path.join(root, 'scene_manifest.json'), 'utf8'));
// MB, B, DB, ML, L, DL as [towards the cheek, towards the front of the arch]
const SITES = [[1, 1], [1, 0], [1, -1], [-1, 1], [-1, 0], [-1, -1]];
for (const fdi of [16, 26, 36, 46]) {
  const part = manifest.parts.find((p) => p.nodeId === `tooth_${fdi}`);
  const buccal = new THREE.Vector3(...part.frame.facial), mesial = new THREE.Vector3(...part.frame.tangentDistal).negate();
  // the patient's right (16, 46) is -x, buccal points away from the middle, mesial of a molar points forwards (+z)
  const right = fdi < 20 || fdi > 40;
  const placed = (part.position[0] < 0) === right && (buccal.x < 0) === right && mesial.z > 0.5;
  const back = new THREE.Quaternion(...part.quaternion).invert(), { md, bl } = part.dims;
  const got = SITES.map(([s, m]) => {
    const b = buccal.clone().applyQuaternion(back).multiplyScalar(s * bl * 0.35), a = mesial.clone().applyQuaternion(back).multiplyScalar(m * md * 0.35);
    return siteAt(b.x + a.x, b.z + a.z, part.mesialSign, md, bl);
  });
  check(`sites: tooth ${fdi} puts MB, B, DB, ML, L, DL on the right sides`, placed && got.join() === '0,1,2,3,4,5', [placed, got]);
}
check('sites: a missing or bad reading stays empty, never 0', JSON.stringify(readDepths([3, null, 'x', -1, 0])) === '[3,null,null,null,0,null]' && readDepths([null, null]) === null && readDepths(3) === null && readXray({ state: 'needsCare', films: [] }) === null && readXray({ state: 'sore', films: [{ found: ['a'] }] }) === null);
try { if (!(await fetch(BASE)).ok) throw 0; } catch {
  const { createServer } = await import('vite');
  const server = await createServer({ root, logLevel: 'error', server: { hmr: false, watch: null } });
  await server.listen();
  closeServer = () => server.close();
}
const browser = await puppeteer.launch({
  executablePath: CHROME, headless: 'new', defaultViewport: null, protocolTimeout: 600000,
  args: [`--use-angle=${process.env.ANGLE || 'swiftshader'}`, '--enable-unsafe-swiftshader', '--ignore-gpu-blocklist', '--enable-webgl', '--no-sandbox', '--disable-dev-shm-usage'],
});
const page = await browser.newPage();
await page.setViewport({ width: 900, height: 640, deviceScaleFactor: 1 });
const errors = [];
page.on('pageerror', (e) => errors.push('pageerror: ' + e.message));
page.on('console', (m) => { if (m.type() === 'error') errors.push(m.text()); });
await page.goto(`${BASE}?q=low`, { waitUntil: 'load' });
await page.waitForFunction('window.App3DBridge && window.__dental3d', { timeout: 120000 });
await page.evaluate('window.App3DBridge.ready');

await page.evaluate(async () => {
  const d = window.__dental3d;
  d.cameraRig.timeScale = 40;
  // Movements run by drawn frames (120 ms each), so a slow computer sees every part of them too.
  const from = performance.now(); performance.now = () => from + window.__frames * 120;
  const { effectiveTooth, ARCH_ORDER } = await import('/src/treatments/effective.js');
  const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
  const r2 = (v) => Math.round(v * 100) / 100;
  d.player.auto = false; d.player.setSpeed(6); // steps wait for each other
  const T = window.__t = {
    ARCH_ORDER,
    async settle(max = 40000) {
      const t0 = Date.now(); let n = -1, at = t0;
      while (Date.now() - t0 < max) {
        await sleep(100);
        const f = d.stats().renderedFrames;
        if (f !== n) { n = f; at = Date.now(); } else if (Date.now() - at > 700 && d.flyDone()) return true;
      }
      return false;
    },
    // looks at every frame of the current step
    async film(fn) {
      const out = []; const t0 = Date.now(); let n = -1, at = t0;
      while (Date.now() - t0 < 60000) {
        await new Promise((r) => requestAnimationFrame(r));
        const f = d.stats().renderedFrames;
        if (f !== n) { n = f; at = Date.now(); out.push(fn()); } else if (Date.now() - at > 700 && d.flyDone()) break;
      }
      return out;
    },
    eff: (f) => effectiveTooth(d.store.get(), f),
    shown(o) { for (let p = o; p; p = p.parent) if (!p.visible) return false; return !!o; },
    // treatment pictures on the screen, by role
    roles() {
      const n = {};
      d.registry.root.traverse((o) => { const r = o.userData.role; if (o.userData.isTreatmentVisual && r && T.shown(o)) n[r] = (n[r] || 0) + 1; });
      return n;
    },
    tartar: (f) => d.registry.teeth.get(f).userData.meshes[0].userData.natural.userData.u.uCalculus.value,
    bone: () => ['upper', 'lower'].map((a) => !!d.registry.map.get(`bone_${a}`)?.visible),
    look() {
      const s = d.store.get();
      return JSON.stringify({ mode: s.mode, layers: s.layers, gumStyle: s.gumStyle, jaw: r2(s.jawOpen), preview: s.preview });
    },
    camera: () => [...d.stage.camera.position.toArray(), ...d.stage.controls.target.toArray()],
    // what a step looks like, to compare going back with going forward
    sig() {
      const s = d.store.get(), teeth = [];
      for (const f of d.registry.teeth.keys()) {
        const t = T.eff(f);
        teeth.push([f, r2(t.calculus), r2(t.inflammation), r2(t.bleeding), r2(t.pocket), r2(t.recession), r2(t.boneLoss), r2(t.flap || 0), r2(T.tartar(f))]);
      }
      return JSON.stringify({ look: T.look(), roles: T.roles(), bone: T.bone(), teeth });
    },
    badge: () => (window.__dental3d.player.example ? 'Example' : ''),
    title: () => window.__dental3d.player.steps[window.__dental3d.player.currentStep].title,
    text: () => window.__dental3d.player.steps[window.__dental3d.player.currentStep].text,
    dots: () => window.__dental3d.player.steps.length,
    load(snap) {
      const B = window.App3DBridge; B.closeExplainer(); B.loadPreset('healthy'); B.selectPart(null);
      B.applyStateSnapshot({ profile: { gumExam: null }, teeth: Object.fromEntries([...d.registry.teeth.keys()].map((f) => [f, { present: true, recession: 0, inflammation: 0, calculus: 0, boneLoss: 0, pocket: 0, bleeding: 0, pus: false, loose: 0, furcation: 0 }])), treatments: [], visits: [], currentVisit: 0 });
      return B.applyStateSnapshot(snap);
    },
  };
});

const sick = { pocket: 6, recession: 2, bleeding: 0.5, pus: true, loose: 2, furcation: 2 };
const exam = { gumExam: '2026-05-01', teeth: { 36: sick } };

// ---- the readings the app sends
const read = await page.evaluate(async (exam) => {
  const T = window.__t, d = window.__dental3d, B = window.App3DBridge;
  const ok = T.load(exam); await T.settle();
  const t = d.store.get().teeth[36];
  const r = { ok, stored: [t.pocket, t.recession, t.bleeding, t.pus, t.loose, t.furcation], exam: d.store.get().profile.gumExam, infl: T.eff(36).inflammation };
  r.blood = T.roles().blood || 0;
  r.label = document.querySelector('.mk[data-fdi="36"]')?.getAttribute('aria-label') || '';
  B.selectPart('tooth_36'); await T.settle();
  r.panel = [...document.querySelectorAll('#card h3')].find((e) => e.textContent === 'Gum here').nextElementSibling.textContent;
  d.studio.openList(true); r.types = [...document.querySelectorAll('#rows .row')].map((e) => e.dataset.id); d.studio.openList(false);
  B.selectPart(null); await T.settle();
  r.saved = B.getPersist().teeth[36].pocket;
  return r;
}, exam);
check('readings: every value and the chart date are accepted', read.ok && JSON.stringify(read.stored) === '[6,2,0.5,true,2,2]' && read.exam === '2026-05-01' && read.saved === 6, read);
check('readings: the label on the tooth and blood at the gum show them', /36/.test(read.label) && /loose tooth/i.test(read.label) && /pus/i.test(read.label) && read.blood === 3 && read.infl > 0.3, [read.label, read.blood, read.infl]);
check('readings: the panel says each finding in plain words',
  ['Gum pocket 6 mm', 'Bleeding gum', 'Pus from the gum', 'Loose tooth', 'Bone loss between roots', 'Gum pulled back 2 mm'].every((x) => read.panel.includes(x)) && !read.panel.includes('Swollen gum'), read.panel);
check('readings: the gum treatments are offered on the tooth', ['scaling', 'deepClean', 'gumGraft', 'flapSurgery'].every((x) => read.types.includes(x)), read.types);

const before = errors.length;
const bad = await page.evaluate(async () => {
  const T = window.__t, d = window.__dental3d, B = window.App3DBridge, r = {};
  const get = (f) => { const t = d.store.get().teeth[f]; return [t.pocket, t.recession, t.bleeding, t.pus, t.loose, t.furcation]; };
  try {
    T.load({ gumExam: 'yesterday', teeth: { 36: { pocket: 'abc', recession: -4, bleeding: {}, pus: 0, loose: null, furcation: 'x' }, 37: { pocket: 99, recession: 99, bleeding: 7, pus: 'yes', loose: 9, furcation: 9 }, 99: { pocket: 3 } } });
    await T.settle();
    r.junk = get(36); r.huge = get(37); r.exam = d.store.get().profile.gumExam || null; r.blood = T.roles().blood || 0;
    B.applyStateSnapshot({ teeth: { 35: null }, gumExam: 12 }); await T.settle();
    r.nullTooth = true;
    // nothing to treat: no teeth in that jaw
    T.load({ teeth: Object.fromEntries(T.ARCH_ORDER.upper.map((f) => [f, { present: false }])), treatments: [{ id: 'u', type: 'deepClean', teeth: [], arches: ['upper'], visit: 1, status: 'planned' }] });
    await T.settle();
    r.empty = B.playExplainer('u') || d.player.isPlaying;
  } catch (e) { r.threw = String(e.stack || e).slice(0, 300); }
  return r;
});
check('malformed values are clamped or dropped, and nothing crashes', !bad.threw && JSON.stringify(bad.junk) === '[0,0,0,false,0,0]' && JSON.stringify(bad.huge) === '[20,20,1,true,3,4]' && !bad.exam && bad.blood === 3 && bad.nullTooth && !bad.empty && errors.length === before, { ...bad, errors: errors.slice(before, before + 3) });

// ---- every step of each treatment, forwards, backwards, and closed again
const CASES = [
  ['scaling', ['Tartar', 'Clean', 'Healthy gums'], {}],
  ['deepClean', ['Sore gums', 'Measure', 'Clean under the gum', 'Smooth the root', 'The gum heals'], {}],
  ['gumGraft', ['Root showing', 'Take a thin layer', 'Cover the root', 'It heals'], { teeth: [43] }],
  ['flapSurgery', ['Deep space', 'Open the gum', 'Clean', 'Close', 'It heals'], {}],
  ['learn:gumDisease', ['Healthy gum', 'Plaque', 'Swollen gum', 'Tartar and pockets', 'Bone is lost', 'Loose teeth'], {}],
];
const runs = {};
for (const [type, titles, more] of CASES) {
  runs[type] = await page.evaluate(async (type, more) => {
    const T = window.__t, d = window.__dental3d, B = window.App3DBridge;
    const learn = type.startsWith('learn:');
    T.load({ treatments: learn ? [] : [{ id: 'g', type, teeth: [], arches: more.teeth ? undefined : ['upper', 'lower'], visit: 1, status: 'planned', ...more }] });
    await T.settle();
    const rest = T.look(), cam = T.camera(), saved = JSON.stringify(d.store.get().teeth);
    const list = d.store.get().treatments.length;
    const r = { started: B.playExplainer(learn ? type : 'g') };
    const frame = () => ({
      look: d.store.get().preview?.quick, roles: T.roles(), bone: T.bone(), gum: d.store.get().gumStyle, lower: d.store.get().layers.lower, jaw: d.store.get().jawOpen,
      tartar: [...T.ARCH_ORDER.upper, ...T.ARCH_ORDER.lower].map(T.tartar), at: Object.fromEntries([43, 41, 11, 36].map((f) => { const t = T.eff(f); return [f, [t.calculus, t.inflammation, t.pocket, t.recession, t.flap || 0, t.boneLoss, t.bleeding]]; })),
      turn: d.registry.teeth.get(41).quaternion.toArray(),
    });
    r.films = [await T.film(frame)];
    r.n = T.dots(); r.titles = [T.title()]; r.badges = [T.badge()]; r.texts = [T.text()];
    const fwd = [T.sig()]; const ends = [frame()];
    for (let k = 1; k < r.n; k++) { d.player.next(); r.films.push(await T.film(frame)); await T.settle(); r.titles.push(T.title()); r.badges.push(T.badge()); r.texts.push(T.text()); fwd.push(T.sig()); ends.push(frame()); }
    r.ends = ends;
    r.back = [];
    for (let k = r.n - 2; k >= 0; k--) {
      d.player.prev(); await T.settle();
      const now = T.sig();
      if (now !== fwd[k] || T.title() !== r.titles[k]) { const a = JSON.parse(fwd[k]), b = JSON.parse(now); r.back.push({ step: k + 1, differs: Object.keys(a).filter((key) => JSON.stringify(a[key]) !== JSON.stringify(b[key])), was: [a.look, a.roles], is: [b.look, b.roles] }); }
    }
    d.player.next(); await T.settle(); r.again = d.player.currentStep === 1;
    B.closeExplainer(); await T.settle();
    const left = T.roles();
    r.restored = {
      look: T.look() === rest ? true : [rest, T.look()], camera: T.camera().every((v, i) => Math.abs(v - cam[i]) < 0.01),
      teeth: JSON.stringify(d.store.get().teeth) === saved, pictures: Object.keys(left).length ? left : true, list: d.store.get().treatments.length === list, playing: !d.player.isPlaying,
      tartar: [...d.registry.teeth.keys()].every((f) => T.tartar(f) === 0),
    };
    return r;
  }, type, more);
  const r = runs[type];
  check(`${type}: plays all ${titles.length} steps`, r.started && r.n === titles.length && r.titles.join('|') === titles.join('|'), [r.started, r.n, r.titles]);
  check(`${type}: stepping back shows each step as it was`, !r.back.length && r.again, r.back.slice(0, 2));
  check(`${type}: closing restores the teeth, layers, gum style, jaw and camera`, Object.values(r.restored).every((v) => v === true), r.restored);
  check(`${type}: labelled as an example when nothing is charted`, r.badges.every((b) => /Example/.test(b)) && /example, not your own gums/.test(r.texts[0]), [r.badges, r.texts[0]]);
}

// ---- what the steps do
const cleaningDown = (r, step) => {
  const film = r.films[step].map((f) => f.tartar);
  const falls = film.every((v, i) => !i || v.every((x, j) => x <= film[i - 1][j] + 1e-6));
  // from one end of the jaw to the other: part way through, a clean tooth and a dirty one stand in the same jaw
  const along = film.some((v) => [v.slice(0, 16), v.slice(16)].some((jaw) => Math.max(...jaw) > 0.3 && jaw.some((x) => x < 0.01)));
  const inOrder = film.every((v) => [v.slice(0, 16), v.slice(16)].every((jaw) => jaw.every((x, i) => !i || jaw[i - 1] <= x + 1e-6)));
  const clean = r.ends[step].tartar.every((x) => x === 0);
  return { ok: falls && along && inOrder && clean && Math.max(...r.ends[step - 1].tartar) > 0.5, falls, along, inOrder, clean, frames: film.length };
};
const saw = (r, step, role) => r.films[step].some((f) => f.roles[role] > 0);
for (const [type, step] of [['scaling', 1], ['deepClean', 2], ['flapSurgery', 2]]) {
  const c = cleaningDown(runs[type], step);
  check(`${type}: tartar goes to 0 along the jaw while cleaning`, c.ok, c);
  check(`${type}: the cleaning tip is there while cleaning and gone after`, saw(runs[type], step, 'tip') && !runs[type].ends[step].roles.tip, runs[type].ends[step].roles);
}
const heals = (r, step, i) => { const f = r.films[step].map((x) => x.at[11][i]); return { from: r.ends[step - 1].at[11][i], to: r.ends[step].at[11][i], falls: f.every((v, k) => !k || v <= f[k - 1] + 1e-6), mid: new Set(f.map((v) => v.toFixed(2))).size }; };
const sc = heals(runs.scaling, 2, 1);
check('scaling: the swelling goes down as the gum heals', sc.from > 0.5 && sc.to === 0 && sc.falls && sc.mid >= 3, sc);
check('scaling and deep cleaning: bleeding is drawn as blood at first and is gone when healed', ['scaling', 'deepClean', 'flapSurgery'].every((k) => runs[k].ends[0].roles.blood > 0 && !runs[k].ends.at(-1).roles.blood), ['scaling', 'deepClean', 'flapSurgery'].map((k) => [runs[k].ends[0].roles.blood, runs[k].ends.at(-1).roles.blood]));
for (const [type, step] of [['deepClean', 4], ['flapSurgery', 4]]) {
  const i = heals(runs[type], step, 1), p = heals(runs[type], step, 2);
  check(`${type}: healing lowers the inflammation and the pocket`, i.from > 0.5 && i.to === 0 && i.falls && p.from >= 6 && p.to <= 3 && p.falls && p.mid >= 3, { i, p });
}
check('deepClean: the probe goes into the pocket', saw(runs.deepClean, 1, 'probe'), runs.deepClean.ends[1].roles);
const g = runs.gumGraft, rec = g.films[3].map((f) => f.at[43][3]);
check('gumGraft: a layer is taken from the palate, placed, stitched, and the recession goes down',
  saw(g, 1, 'donor') && g.films[1].some((f) => f.lower === false) && g.ends[2].lower !== false && saw(g, 2, 'graft') && g.ends[2].roles.stitch > 0
  && g.ends[0].at[43][3] > 3 && rec.every((v, i) => !i || v <= rec[i - 1] + 1e-6) && g.ends[3].at[43][3] === 0 && !g.ends[3].roles.graft && !g.ends[3].roles.stitch && !g.ends[3].roles.donor,
  { ends: g.ends.map((e) => [e.at[43][3], e.lower, e.roles]) });
const f = runs.flapSurgery;
check('flapSurgery: the flap uncovers the bone and closes again with stitches',
  f.ends[1].gum === 'solid' && f.ends[2].gum === 'solid' && f.ends[3].gum === 'solid' && f.ends[1].at[11][4] > 5 && f.ends[1].bone.every(Boolean) && f.ends[2].bone.every(Boolean) && new Set(f.films[1].map((x) => x.at[11][4].toFixed(1))).size >= 3
  && f.ends[3].at[11][4] === 0 && !f.ends[3].bone.some(Boolean) && f.ends[3].roles.stitch > 0 && !f.ends[4].roles.stitch,
  { ends: f.ends.map((e) => [e.at[11][4], e.bone, e.gum, e.roles.stitch || 0]) });
const L = runs['learn:gumDisease'];
const at = L.ends.map((e) => e.at[41]);
const turned = (a, b) => a.some((v, i) => Math.abs(v - b[i]) > 0.005);
check('gum disease guide: from healthy gum to tartar, pockets, bone loss and loose teeth',
  at[0].every((v) => v === 0) && at[1][0] > 0.5 && at[2][1] > 0.8 && at[3][2] >= 5 && at[4][5] >= 4 && L.ends[4].roles.blood > 0
  && L.films[5].some((x) => turned(x.turn, L.ends[4].turn)) && turned(L.ends[5].turn, L.ends[4].turn), { at, frames: L.films[5].length });

// ---- with the patient's own readings
const own = await page.evaluate(async (exam) => {
  const T = window.__t, d = window.__dental3d, B = window.App3DBridge, r = {};
  const plan = (type, status = 'planned') => ({ id: 'g', type, teeth: [], arches: ['upper', 'lower'], visit: 1, status });
  T.load({ ...exam, treatments: [plan('deepClean')] }); await T.settle();
  B.playExplainer('g'); await T.settle();
  r.badge = T.badge(); r.text = T.text(); r.tartar = T.eff(36).calculus; r.pocket = [T.eff(36).pocket, T.eff(11).pocket];
  d.player.next(); await T.settle(); r.probe = T.text();
  B.closeExplainer();
  T.load({ ...exam, treatments: [plan('gumGraft')] }); await T.settle();
  B.playExplainer('g'); await T.settle(); r.graft = [T.badge(), T.text()]; B.closeExplainer();
  // the guide is always the general picture, whatever is charted
  B.playExplainer('learn:gumDisease'); await T.settle(); r.guide = [T.badge(), T.eff(36).pocket, T.roles().blood || 0]; B.closeExplainer(); await T.settle();
  r.restored = [T.eff(36).pocket, T.roles().blood || 0];
  // cleaning done, then a newer gum chart: its readings stay
  T.load({ ...exam, treatments: [plan('deepClean', 'completed')] }); await T.settle();
  r.done = [T.eff(36).pocket, T.eff(36).bleeding, T.eff(36).calculus, T.roles().blood || 0];
  // cleaning done and no gum chart: the gums count as healed
  T.load({ teeth: { 36: { ...exam.teeth[36], calculus: 1 } }, treatments: [plan('deepClean', 'completed')] }); await T.settle();
  r.noChart = [T.eff(36).pocket, T.eff(36).bleeding, T.eff(36).calculus];
  // a newer chart from the app replaces the readings of the saved view, also on teeth it did not measure
  const zero = { recession: 0, pocket: 0, bleeding: 0, pus: false, loose: 0, furcation: 0 };
  T.load(exam); await T.settle();
  const saved = JSON.parse(JSON.stringify(B.getPersist()));
  T.load({ schema: 1, gumExam: '2026-09-01', teeth: { 11: zero }, treatments: [], saved }); await T.settle();
  r.newer = [d.store.get().profile.gumExam, d.store.get().teeth[36].pocket];
  T.load({ schema: 1, teeth: {}, treatments: [], saved }); await T.settle();
  r.gone = [d.store.get().profile.gumExam || null, d.store.get().teeth[36].pocket];
  // a tooth the old chart had flagged is not red under the new one
  T.load({ ...exam, teeth: { 36: { ...exam.teeth[36], status: 'flagged' } } }); await T.settle();
  T.load({ schema: 1, gumExam: '2026-09-01', teeth: { 11: zero }, treatments: [], saved: JSON.parse(JSON.stringify(B.getPersist())) }); await T.settle();
  r.flag = d.store.get().teeth[36].status;
  // the label says what the picture shows at that visit
  T.load({ ...exam, treatments: [plan('deepClean')], visits: [{ id: 1, label: 'Planned treatment' }] }); B.applyStateSnapshot({ currentVisit: 1 }); await T.settle();
  r.after = document.querySelector('.mk[data-fdi="36"]')?.getAttribute('aria-label') || '';
  // another cleaning in the plan does not clean the tartar away before the one being shown
  T.load({ treatments: [{ ...plan('scaling', 'completed'), id: 's' }, plan('deepClean')] }); await T.settle();
  B.playExplainer('g'); await T.settle(); r.two = T.eff(36).calculus; B.closeExplainer();
  // covering a lower root: the jaw closes, the camera ends on the tooth and the graft goes along when the mouth opens
  T.load({ teeth: { 43: { recession: 3 } }, treatments: [{ ...plan('gumGraft'), teeth: [43], arches: undefined }] }); await T.settle();
  B.playExplainer('g'); await T.settle(); d.player.next(); await T.settle(); d.player.next(); await T.settle();
  const tooth = d.registry.teeth.get(43), V3 = tooth.position.constructor, on = tooth.getWorldPosition(new V3()).project(d.stage.camera);
  const gap = () => { let g = null; d.registry.root.traverse((o) => { if (o.userData.role === 'graft') g = o; }); return g.getWorldPosition(new V3()).distanceTo(tooth.getWorldPosition(new V3())); };
  r.seen = [on.x, on.y]; r.gap = [gap()]; d.store.set({ jawOpen: 1 }); await T.settle(); r.gap.push(gap());
  B.closeExplainer(); await T.settle();
  // started from the Lower view: the upper jaw comes back with the next view
  d.cameraRig.preset('lower', 1); await T.settle(); B.playExplainer('g'); await T.settle(); B.closeExplainer(); await T.settle();
  r.hid = d.store.get().layers.upper; d.cameraRig.preset('front', 1); await T.settle(); r.shown = d.store.get().layers.upper;
  return r;
}, exam);
check('a tooth flagged only by an older gum chart is not red under the new one', own.flag === 'normal', own.flag);
check('the label at a later visit says what the picture shows', !/pus|bleeding|pocket/i.test(own.after), own.after);
check('another cleaning in the plan leaves the tartar for the one being shown', own.two > 0.5, own.two);
check('a graft on a lower tooth: the camera ends on it, and it moves with the jaw', Math.abs(own.seen[0]) < 0.5 && Math.abs(own.seen[1]) < 0.7 && Math.abs(own.gap[0] - own.gap[1]) < 1e-3, [own.seen, own.gap]);
check('after a treatment started from the Lower view, the upper jaw is back', own.shown === true, [own.hid, own.shown]);
check("the patient's own readings: no Example badge, and the deepest pocket is named", !/Example/.test(own.badge) && /tartar here is drawn as an example/.test(own.text) && own.tartar > 0.5 && own.pocket[0] === 6 && own.pocket[1] === 0 && /Deepest in your mouth: 6 mm, at tooth 36\./.test(own.probe), own);
check('the graft names how much root is showing', !/Example/.test(own.graft[0]) && /Here 2 mm of the root is showing\./.test(own.graft[1]), own.graft);
check('the guide is labelled an example even with a gum chart, and leaves the readings as they were', /Example/.test(own.guide[0]) && own.guide[1] === 0 && own.guide[2] === 0 && own.restored[0] === 6 && own.restored[1] === 3, [own.guide, own.restored]);
check('a completed cleaning does not hide the readings of a newer gum chart', own.done[0] === 6 && own.done[1] === 0.5 && own.done[2] === 0 && own.done[3] === 3, own.done);
check('a completed cleaning with no gum chart counts as healed', own.noChart[0] === 3 && own.noChart[1] === 0 && own.noChart[2] === 0, own.noChart);
check('a reopened view with no gum chart drops the old readings', own.gone[0] === null && own.gone[1] === 0, own.gone);
check('a reopened view with a newer gum chart drops old readings of teeth that chart did not measure', own.newer[0] === '2026-09-01' && own.newer[1] === 0, own.newer);
// ---- the colour views: X-ray findings and gum depth
const colour = await page.evaluate(async () => {
  const T = window.__t, d = window.__dental3d, B = window.App3DBridge, r = {};
  const button = (c) => document.querySelector(`#colours button[data-c="${c}"]`), group = document.querySelector('#colours');
  const u = (f) => d.registry.teeth.get(f).userData.meshes[0].userData.natural.userData.u;
  T.load({}); await T.settle();
  r.none = group.hidden && document.querySelector('#key').hidden;
  const rest = T.look();
  const xray = { state: 'needsCare', films: [{ date: '3 Jan 2026', found: ['Caries (M)'] }] };
  T.load({ teeth: { 16: { xray, pd: [6, null, 3, null, null, null] }, 26: { xray: { ...xray, state: 'treated' } } } }); await T.settle();
  r.offered = [!group.hidden, !button('findings').hidden, !button('depth').hidden, d.store.get().colour, u(16).uTint.value.w, u(16).uDepthOn.value];
  button('findings').click(); await T.settle();
  r.tint = [u(16).uTint.value.w, u(26).uTint.value.w, u(36).uTint.value.w, u(16).uTint.value.toArray().join() !== u(26).uTint.value.toArray().join()];
  r.key = document.querySelector('#key').textContent;
  B.selectPart('tooth_16'); await T.settle();
  r.card = document.querySelector('#card').textContent;
  r.status = d.store.get().teeth[16].status; r.list = d.store.get().treatments.length;
  button('depth').click(); await T.settle();
  r.depth = [u(16).uTint.value.w, u(16).uDepthOn.value, u(26).uDepthOn.value, u(16).uDepth.value.map((v) => v.w).join(''), d.store.get().layers.gums, d.store.get().layers.bone];
  r.words = document.querySelector('#card').textContent;
  r.persist = [16, 26].map((f) => B.getPersist().teeth[f]).some((t) => 'xray' in t || 'pd' in t);
  button('depth').click(); B.selectPart(null); await T.settle();
  r.off = [d.store.get().colour, T.look() === rest, u(16).uDepthOn.value, u(16).uTint.value.w, document.querySelector('#key').hidden];
  // leaving the chart turns it off and gives the gums back
  button('depth').click(); d.studio.setMode('plan'); await T.settle();
  r.left = [d.store.get().colour, d.store.get().layers.gums];
  d.studio.setMode('chart'); await T.settle();
  // a newer snapshot with nothing to show, over a saved view: the view goes away by itself
  button('findings').click();
  B.applyStateSnapshot({ teeth: {}, treatments: [], saved: JSON.parse(JSON.stringify(B.getPersist())) });
  B.applyStateSnapshot({ teeth: Object.fromEntries([16, 26].map((f) => [f, { xray: null, pd: null }])) }); await T.settle();
  r.gone = [d.store.get().colour, group.hidden, u(16).uTint.value.w];
  return r;
});
check('colour views: not offered when there is nothing to show, and off until picked', colour.none && JSON.stringify(colour.offered) === '[true,true,true,null,0,0]', [colour.none, colour.offered]);
check('X-ray findings: the teeth are coloured by state and the card says what and when', JSON.stringify(colour.tint) === '[1,1,0,true]' && /Needs care.*Treated/.test(colour.key) && /3 Jan 2026: Caries \(M\)/.test(colour.card), [colour.tint, colour.key]);
check('X-ray findings: nothing is charted from them', colour.status === 'normal' && colour.list === 0, [colour.status, colour.list]);
check('gum depth: only the measured sites are coloured, with the gums out of the way', JSON.stringify(colour.depth) === '[0,1,0,"101000",false,false]' && /mesial 6, middle not measured, distal 3 mm/.test(colour.words) && /not measured/.test(colour.words), [colour.depth, colour.words.slice(0, 200)]);
check('colour views: picked again they go off, the look is as before, and nothing of them is saved', JSON.stringify(colour.off) === '[null,true,0,0,true]' && !colour.persist, [colour.off, colour.persist]);
check('colour views: the plan turns them off; a snapshot without the data removes them', JSON.stringify(colour.left) === '[null,true]' && JSON.stringify(colour.gone) === '[null,true,0]', [colour.left, colour.gone]);

// ---- the shader puts each site's colour where the site is: look straight at each one and read the pixel
const seen = await page.evaluate(async (SITES, SCALE) => {
  const T = window.__t, d = window.__dental3d;
  const steps = [0, 2, 4, 6, 8, 10];
  T.load({ teeth: Object.fromEntries([16, 26, 36, 46].map((f) => [f, { pd: steps }])) }); await T.settle();
  document.querySelector('#colours button[data-c="depth"]').click(); await T.settle();
  const { renderer, scene, camera } = d.stage, gl = renderer.getContext(), V = camera.position.constructor;
  const teeth = [...d.registry.teeth.values()], was = camera.position.clone(), turn = camera.quaternion.clone();
  const out = {};
  camera.clearViewOffset();
  for (const fdi of [16, 26, 36, 46]) {
    const obj = d.registry.teeth.get(fdi), part = obj.userData.part;
    for (const t of teeth) t.visible = t === obj;
    d.registry.root.updateMatrixWorld(true);
    const q = obj.getWorldQuaternion(camera.quaternion.clone());
    const arch = q.clone().multiply(obj.quaternion.clone().invert());
    const on = obj.localToWorld(new V(0, -0.2 * part.dims.rootLength, 0));
    out[fdi] = SITES.map(([s, m]) => {
      const dir = new V(...part.frame.facial).multiplyScalar(s * part.dims.bl).addScaledVector(new V(...part.frame.tangentDistal), -m * part.dims.md).applyQuaternion(arch).normalize();
      camera.position.copy(on).addScaledVector(dir, 90); camera.lookAt(on); camera.updateMatrixWorld();
      renderer.render(scene, camera);
      const p = new Uint8Array(4);
      gl.readPixels(gl.drawingBufferWidth >> 1, gl.drawingBufferHeight >> 1, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, p);
      // the step whose colour, a little darker where the surface turns away, fits best
      const errs = SCALE.map((hex) => {
        const c = [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16));
        const k = Math.min(1.01, Math.max(0.85, c.reduce((a, v, i) => a + v * p[i], 0) / c.reduce((a, v) => a + v * v, 0)));
        return Math.hypot(...c.map((v, i) => v * k - p[i]));
      });
      const best = errs.indexOf(Math.min(...errs));
      return errs[best] < 14 ? best : `${p[0]},${p[1]},${p[2]}`;
    });
  }
  camera.position.copy(was); camera.quaternion.copy(turn);
  document.querySelector('#colours button[data-c="depth"]').click(); await T.settle();
  return out;
}, SITES, DEPTH_COLOURS);
for (const [fdi, got] of Object.entries(seen)) check(`gum depth picture: tooth ${fdi} shows 0, 2, 4, 6, 8, 10 mm at MB, B, DB, ML, L, DL`, got.join() === '0,2,4,6,8,10', got);
check('no page errors', !errors.length, errors.slice(0, 3));

await browser.close();
await closeServer();
console.log(`\n${pass} passed, ${fail} failed`);
process.exit(fail ? 1 : 0);
