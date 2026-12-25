// Implant explainer (the screw is really on the picture) and braces / clear aligners (the teeth, brackets,
// wire and trays really move, together). Headless Chrome, dev server.   node tests/ortho.mjs
import puppeteer from 'puppeteer-core';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.join(path.dirname(fileURLToPath(import.meta.url)), '..');
const CHROME = 'C:/Program Files/Google/Chrome/Application/chrome.exe';
const BASE = 'http://127.0.0.1:5174/';
let pass = 0, fail = 0;
const check = (name, ok, detail = '') => { if (ok) { pass++; console.log(`  ok   ${name}`); } else { fail++; console.log(`  FAIL ${name}  ${JSON.stringify(detail)}`); } };
let closeServer = async () => { };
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
await page.goto(`${BASE}?q=low&compact=1`, { waitUntil: 'load' });
await page.waitForFunction('window.App3DBridge && window.__dental3d', { timeout: 120000 });
await page.evaluate('window.App3DBridge.ready');

await page.evaluate(() => {
  const d = window.__dental3d;
  d.cameraRig.timeScale = 40;
  // Movements run by drawn frames (120 ms each), so a slow computer sees every part of them too.
  const from = performance.now(); performance.now = () => from + window.__frames * 120;
  const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
  const T = window.__t = {
    sleep,
    async settle(max = 30000) {
      const t0 = Date.now(); let n = -1, at = t0;
      while (Date.now() - t0 < max) {
        await sleep(80);
        const f = d.stats().renderedFrames;
        if (f !== n) { n = f; at = Date.now(); } else if (Date.now() - at > 700 && d.flyDone()) return true;
      }
      return false;
    },
    tooth: (f) => d.registry.teeth.get(f),
    role: (f, role) => T.tooth(f).children.find((c) => c.userData.role === role),
    shown(o) { for (let p = o; p; p = p.parent) if (!p.visible) return false; return !!o; },
    wire(arch) { let w = null; d.registry.nodes['arch_' + arch].traverse((o) => { if (o.userData.isArchWire) w = o; }); return w; },
    tray(arch) { return d.registry.nodes['arch_' + arch].children.find((o) => o.userData.isTray) || null; },
    pos: (f) => T.tooth(f).position.toArray(),
    // gap between each bracket's slot and the nearest point of the wire, in mm (largest of the jaw)
    wireGap(arch) {
      const w = T.wire(arch); if (!w?.visible) return null;
      const p = w.geometry.attributes.position; let worst = 0;
      for (const f of w.userData.teeth) {
        const o = T.tooth(f), b = T.role(f, 'bracket'); if (!b) return 99;
        const at = b.position.clone().multiply(o.scale).applyQuaternion(o.quaternion).add(o.position);
        let best = 1e9;
        for (let i = 0; i < p.count; i++) best = Math.min(best, Math.hypot(p.getX(i) - at.x, p.getY(i) - at.y, p.getZ(i) - at.z));
        worst = Math.max(worst, best);
      }
      return worst;
    },
    off: (f) => { const o = T.tooth(f), r = o.userData.part; return Math.hypot(...o.position.toArray().map((v, i) => v - r.position[i])); },
    // plays the current step and looks at every frame it can
    async film(fn) {
      const out = []; const t0 = Date.now(); let n = -1, at = t0;
      while (Date.now() - t0 < 40000) {
        await new Promise((r) => requestAnimationFrame(r));
        const f = d.stats().renderedFrames;
        if (f !== n) { n = f; at = Date.now(); out.push(fn()); } else if (Date.now() - at > 700 && d.flyDone()) break;
      }
      return out;
    },
    // what of the braces is on the picture now, over both jaws
    parts() {
      const n = { bracket: 0, tie: 0, gel: 0, button: 0 };
      for (const o of d.registry.teeth.values()) for (const c of o.children) if (c.userData.role in n && T.shown(c)) n[c.userData.role]++;
      n.wires = 0; n.run = 0;
      for (const a of ['upper', 'lower']) { const w = T.wire(a); if (w && T.shown(w)) { n.wires++; n.run += w.geometry.drawRange.count === Infinity ? w.geometry.index.count : w.geometry.drawRange.count; } }
      return n;
    },
    // the colours of the appliance, as hex
    look() {
      const hex = (o) => { let m = null; o?.traverse((c) => { if (!m && c.isMesh) m = c.material; }); return m?.color.getHexString() || null; };
      const ties = new Set();
      for (const f of d.registry.teeth.keys()) { const t = T.role(f, 'tie'); if (t) ties.add(hex(t)); }
      return { bracket: hex(T.role(11, 'bracket')), ties: [...ties].sort(), wire: hex(T.wire('upper')) };
    },
    title: () => document.querySelector('.explainer-title').textContent,
    dots: () => document.querySelectorAll('.explainer-dot').length,
    put(type, arches, extra = {}, more = {}) {
      const B = window.App3DBridge; B.closeExplainer(); B.loadPreset('healthy'); B.selectPart(null);
      B.applyStateSnapshot({ treatments: [{ id: 'o', type, teeth: [], arches, visit: 1, status: 'planned', ...more }], visits: [{ id: 1, label: 'Planned treatment' }], currentVisit: 0, ...extra });
    },
  };
});

// ---- implant: hiding a part must change the picture, or nobody could see it
const partsWanted = { 2: ['fixture'], 3: ['fixture'], 4: ['fixture', 'abutment'], 5: ['fixture', 'cap'] };
for (const [fdi, id, preset] of [[11, 't_implant_11', 'missing_front'], [46, 't_implant_46', 'worn_gum_disease']]) {
  await page.evaluate(async (preset, id) => { const B = window.App3DBridge; B.closeExplainer(); B.loadPreset(preset); B.selectPart(null); await window.__t.settle(); B.playExplainer(id); await window.__t.settle(); }, preset, id);
  const bad = [];
  const picture = async () => Buffer.from(await page.screenshot({ type: 'png' })).toString('base64');
  for (let step = 2; step <= 5; step++) {
    await page.evaluate(async () => { window.__dental3d.player.next(); await window.__t.settle(); });
    const st = await page.evaluate((f) => { const T = window.__t; return {
      natural: T.tooth(f).userData.meshes[0].userData.natural.visible,
      shown: ['fixture', 'abutment', 'cap'].filter((r) => T.shown(T.role(f, r))) }; }, fdi);
    if (st.natural) bad.push(`step ${step}: the natural tooth is drawn`);
    const want = { 2: 'fixture', 3: 'fixture', 4: 'fixture,abutment', 5: 'fixture,abutment,cap' }[step];
    if (st.shown.join() !== want) bad.push(`step ${step}: shows ${st.shown}`);
    const full = await picture();
    for (const role of partsWanted[step]) {
      const flip = (on) => page.evaluate(async (f, role, on) => { window.__t.role(f, role).visible = on; window.__dental3d.stage.invalidate(); await window.__t.settle(); }, fdi, role, on);
      await flip(false); const without = await picture(); await flip(true);
      if (without === full) bad.push(`step ${step}: ${role} is hidden behind something`);
    }
  }
  check(`implant ${fdi}: the screw, connector and cap are on the picture in every step from placement on`, !bad.length, bad);
}

// ---- braces
const braces = await page.evaluate(async () => {
  const T = window.__t, d = window.__dental3d; T.put('braces', ['upper', 'lower']); await T.settle();
  const before = JSON.stringify(d.store.get().teeth), rest = T.off(12);
  window.App3DBridge.playExplainer('o'); await T.settle();
  const r = { rest, badge: document.querySelector('.explainer-badge').textContent, note: document.querySelector('.explainer-text').textContent, now: T.off(12), kept: JSON.stringify(d.store.get().teeth) === before };
  r.titles = [T.title()]; r.dots = T.dots(); r.start = T.parts();
  const step = async (fn = T.parts) => { d.player.next(); const frames = await T.film(fn); r.titles.push(T.title()); return frames; };
  r.prep = await step(); r.prepEnd = T.parts();
  r.bond = await step(); r.bondEnd = T.parts(); r.wisdom = !!T.role(18, 'bracket'); r.crooked = T.off(12);
  r.wireIn = await step(); r.wireEnd = T.parts();
  r.tieOn = await step(); r.tieEnd = T.parts();
  r.fit = [T.wireGap('upper'), T.wireGap('lower')];
  r.move = await step(() => ({ off: T.off(12), low: T.off(42), up: T.wireGap('upper'), lo: T.wireGap('lower') }));
  r.end = T.off(12);
  r.removing = await step(); r.offEnd = T.parts(); r.last = T.off(12);
  await step(); const tray = (a) => T.tray(a); r.retainer = ['upper', 'lower'].map((a) => !!tray(a) && T.shown(tray(a)) && tray(a).position.length() < 1e-3); r.retEnd = T.parts(); r.retOff = T.off(12);
  window.App3DBridge.closeExplainer(); await T.settle(); r.after = JSON.stringify(d.store.get().teeth) === before && T.off(12) < 1e-3 && d.store.get().preview === null && !T.tray('upper') && !T.wire('upper') && !T.role(12, 'bracket');
  return r;
});
check('braces: with no positions recorded, a labelled example starts out of line and is never saved', braces.rest < 1e-3 && braces.now > 1 && braces.crooked > 1 && braces.kept && /Example/.test(braces.badge) && /example/.test(braces.note), braces.badge + ' | ' + braces.note);
check('braces: eight steps, in order', braces.dots === 8 && braces.titles.join() === ['Now', 'Clean and prepare', 'Brackets', 'Wire', 'Ties', 'Teeth move', 'Braces off', 'Retainer'].join(), braces.titles);
const falling = (a) => a.every((v, i) => !i || v <= a[i - 1] + 1e-6);
const rising = (a) => a.every((v, i) => !i || v >= a[i - 1] - 1e-6);
const between = (a, from) => new Set(a.filter((v) => v > 0.02 && v < from - 0.02).map((v) => v.toFixed(3))).size;
const none = (n) => !n.bracket && !n.tie && !n.gel && !n.wires;
check('braces: gel goes on first, and is washed off before any bracket', none(braces.start) && rising(braces.prep.map((n) => n.gel)) && braces.prepEnd.gel === 28 && braces.prep.every((n) => !n.bracket && !n.tie && !n.wires) && braces.bond.every((n) => !n.gel || !n.bracket) && !braces.bondEnd.gel, [braces.start, braces.prepEnd, Math.max(...braces.prep.map((n) => n.gel))]);
check('braces: then the brackets, one after another, without wire or ties', rising(braces.bond.map((n) => n.bracket)) && new Set(braces.bond.map((n) => n.bracket)).size >= 4 && braces.bond.every((n) => !n.tie && !n.wires) && braces.bondEnd.bracket === 28, [braces.bond.map((n) => n.bracket), braces.bondEnd]);
check('braces: then the wire runs through, without ties', rising(braces.wireIn.map((n) => n.run)) && new Set(braces.wireIn.map((n) => n.run)).size >= 4 && braces.wireIn.every((n) => !n.tie && n.bracket === 28) && braces.wireEnd.wires === 2 && braces.wireEnd.tie === 0, [braces.wireIn.map((n) => n.run), braces.wireEnd]);
check('braces: then the ties, one after another', rising(braces.tieOn.map((n) => n.tie)) && new Set(braces.tieOn.map((n) => n.tie)).size >= 4 && braces.tieOn.every((n) => n.wires === 2) && braces.tieEnd.tie === 28 && braces.fit.every((g) => g < 1.6), [braces.tieOn.map((n) => n.tie), braces.tieEnd, braces.fit]);
check('braces: the teeth really move, steadily, to in line', falling(braces.move.map((m) => m.off)) && between(braces.move.map((m) => m.off), braces.now) >= 5 && braces.move.at(-1).low < 1e-3 && braces.end < 1e-3, braces.move.map((m) => m.off));
check('braces: the wire stays in every bracket while they move', braces.move.every((m) => m.up < 1.6 && m.lo < 1.6), braces.move.map((m) => [m.up, m.lo]));
const full = braces.tieEnd.run;
check('braces: taken off ties first, then wire, then brackets', braces.removing.every((n) => (n.run === full || !n.tie) && (n.bracket === 28 || !n.wires)) && none(braces.offEnd), [braces.removing, braces.offEnd]);
check('braces: the retainer tray is on at the end, teeth in line', braces.retainer.every(Boolean) && none(braces.retEnd) && braces.retOff < 1e-3, [braces.retainer, braces.retEnd, braces.retOff]);
check('braces: none on wisdom teeth; taken off at the end; closing restores the patient', !braces.wisdom && none(braces.offEnd) && braces.last < 1e-3 && braces.after, [braces.wisdom, braces.offEnd, braces.last, braces.after]);

// ---- the kinds of braces, and the tie colours
const kinds = await page.evaluate(async () => {
  const T = window.__t, d = window.__dental3d, B = window.App3DBridge, r = { planned: {} };
  for (const m of ['bracesMetal', 'bracesCeramic', 'bracesColour']) {
    T.put('braces', ['upper', 'lower'], { currentVisit: 1 }, { material: m }); await T.settle();
    r.planned[m] = T.look();
  }
  T.put('braces', ['upper', 'lower'], { currentVisit: 1 }, { material: 'bracesColour', options: { ties: 'red' } }); await T.settle();
  r.red = T.look().ties;
  T.put('braces', ['upper', 'lower'], {}, { material: 'bracesMetal' }); await T.settle();
  B.playExplainer('o');
  for (let i = 0; i < 4; i++) { d.player.next(); await T.settle(); }
  const tr = () => d.store.get().treatments[0];
  const press = async (sel) => { document.querySelector(sel).click(); await T.settle(); return { look: T.look(), title: T.title(), material: tr().material, ties: tr().options?.ties || null, swatches: !document.querySelector('.explainer-ties').hidden }; };
  r.metal = { look: T.look(), title: T.title() };
  r.ceramic = await press('.explainer-kinds button[aria-label="Ceramic (tooth-coloured)"]');
  r.colour = await press('.explainer-kinds button[aria-label="Metal with coloured ties"]');
  r.blue = await press('.explainer-ties button[aria-label="Blue ties"]');
  B.closeExplainer(); await T.settle();
  // the app sends the plan again without options; the saved view carries the colour
  const saved = JSON.parse(JSON.stringify(B.getPersist()));
  B.loadPreset('healthy'); B.applyStateSnapshot({ treatments: [], visits: [], currentVisit: 0 });
  B.applyStateSnapshot({ schema: 1, teeth: {}, treatments: [{ id: 'o', type: 'braces', teeth: [], arches: ['upper', 'lower'], material: 'bracesColour', status: 'planned', visit: 1 }], visits: [{ id: 1, label: 'Planned treatment' }], currentVisit: 0, saved });
  B.applyStateSnapshot({ currentVisit: 1 }); await T.settle();
  r.reopened = { ties: tr().options?.ties || null, look: T.look().ties };
  B.playExplainer('o'); for (let i = 0; i < 4; i++) { d.player.next(); await T.settle(); }
  r.again = T.look().ties; B.closeExplainer(); await T.settle();
  return r;
});
const P = kinds.planned;
check('braces kinds: metal, ceramic and coloured each have their own bracket and tie colour',
  P.bracesMetal.bracket !== P.bracesCeramic.bracket && P.bracesMetal.bracket === P.bracesColour.bracket && P.bracesMetal.wire !== P.bracesCeramic.wire
  && P.bracesMetal.ties.length === 1 && P.bracesCeramic.ties.length === 1 && P.bracesMetal.ties[0] !== P.bracesCeramic.ties[0] && P.bracesColour.ties.length >= 4 && kinds.red.join() === 'dc2626', { P, red: kinds.red });
check('braces kinds: switching in the card changes the look, not the planned material',
  kinds.metal.title === 'Ties' && kinds.ceramic.title === 'Ties' && kinds.colour.title === 'Ties' && JSON.stringify(kinds.metal.look) === JSON.stringify(P.bracesMetal)
  && JSON.stringify(kinds.ceramic.look) === JSON.stringify(P.bracesCeramic) && JSON.stringify(kinds.colour.look) === JSON.stringify(P.bracesColour)
  && [kinds.ceramic, kinds.colour, kinds.blue].every((k) => k.material === 'bracesMetal') && !kinds.ceramic.swatches && kinds.colour.swatches, kinds);
check('braces kinds: a chosen tie colour is shown, kept in options.ties and survives reopening',
  kinds.blue.look.ties.join() === '2563eb' && kinds.blue.ties === 'blue' && kinds.reopened.ties === 'blue' && kinds.reopened.look.join() === '2563eb' && kinds.again.join() === '2563eb', { blue: kinds.blue, reopened: kinds.reopened, again: kinds.again });

// ---- clear aligners
const al = await page.evaluate(async () => {
  const T = window.__t, d = window.__dental3d; T.put('aligners', ['upper', 'lower']); await T.settle();
  window.App3DBridge.playExplainer('o'); await T.settle();
  const r = { steps: T.dots(), jaw: d.store.get().jawOpen, none: !T.tray('upper'), titles: [T.title()], buttons: T.parts().button };
  d.player.next(); await T.settle(); r.titles.push(T.title()); d.player.next(); r.titles.push(T.title());
  const shell = () => { const t = T.tray('upper'); if (!t) return null; const s = t.children.find((c) => c.userData.fdi === 12); return { lift: t.position.length(), gap: s.position.distanceTo(T.tooth(12).position), off: T.off(12) }; };
  r.on = await T.film(shell);
  d.player.next(); r.titles.push(T.title()); r.move = await T.film(shell);
  d.player.next(); r.titles.push(T.title()); await T.settle(); r.gone = !T.tray('upper') || !T.tray('upper').visible; r.end = T.off(12);
  d.player.next(); r.titles.push(T.title()); await T.settle();
  r.retainer = ['upper', 'lower'].map((a) => !!T.tray(a) && T.shown(T.tray(a)) && T.tray(a).position.length() < 1e-3);
  r.shells = T.tray('upper')?.children.length; r.retOff = T.off(12);
  window.App3DBridge.closeExplainer(); await T.settle(); r.after = T.off(12) < 1e-3 && !T.tray('upper') && d.store.get().jawOpen === 0;
  return r;
});
check('aligners: six steps with the mouth open, no buttons; the first tray comes from outside and seats', al.steps === 6 && al.titles.join() === ['Now', 'Scan', 'First tray', 'Teeth move', 'In line', 'Retainer'].join() && al.buttons === 0 && al.jaw > 0.5 && al.none && al.on[0]?.lift > 5 && al.on.at(-1).lift < 1e-3 && al.on.at(-1).gap < 1.2, { steps: al.steps, titles: al.titles, on: al.on });
const lifts = al.move.map((m) => m.lift > 3), changes = lifts.filter((v, i) => v && !lifts[i - 1]).length;
check('aligners: teeth move only while a tray is on, tray after tray, and end in line', changes === 3 && falling(al.move.map((m) => m.off)) && between(al.move.map((m) => m.off), 9) >= 5
  && al.move.every((m, i) => !i || m.lift < 0.5 || al.move[i - 1].lift < 0.5 || Math.abs(m.off - al.move[i - 1].off) < 1e-6) && al.move.at(-1).gap < 1e-3 && al.end < 1e-3 && al.gone && al.after, { changes, move: al.move });
check('aligners: the retainer tray is on at the end', al.retainer.every(Boolean) && al.retOff < 1e-3, [al.retainer, al.retOff]);

const bt = await page.evaluate(async () => {
  const T = window.__t, d = window.__dental3d; T.put('aligners', ['upper', 'lower'], {}, { material: 'alignButtons' }); await T.settle();
  window.App3DBridge.playExplainer('o'); await T.settle();
  const r = { steps: T.dots(), titles: [T.title()], start: T.parts().button };
  const step = async () => { d.player.next(); const f = await T.film(() => T.parts().button); r.titles.push(T.title()); return f; };
  await step(); r.scan = T.parts().button;
  r.put = await step(); r.on = T.parts().button;
  await step(); await step(); await step(); r.polished = T.parts().button;
  await step(); r.retButtons = T.parts().button; r.shells = T.tray('upper')?.children.length;
  // switching the kind in the card adds and removes the step
  window.App3DBridge.closeExplainer(); await T.settle(); window.App3DBridge.playExplainer('o'); await T.settle(); d.player.next(); await T.settle();
  const press = async (label) => { document.querySelector(`.explainer-kinds button[aria-label="${label}"]`).click(); await T.settle(); return [T.dots(), T.title(), d.store.get().treatments[0].material]; };
  r.toClear = await press('Clear trays'); r.back = await press('Clear trays with small buttons');
  window.App3DBridge.closeExplainer(); await T.settle(); r.after = T.parts().button === 0 && !T.tray('upper');
  return r;
});
check('aligners with buttons: seven steps, the buttons are added after the scan and polished off at the end',
  bt.steps === 7 && bt.titles.join() === ['Now', 'Scan', 'Small buttons', 'First tray', 'Teeth move', 'In line', 'Retainer'].join() && bt.start === 0 && bt.scan === 0 && rising(bt.put) && new Set(bt.put).size >= 3 && bt.on === 8 && bt.polished === 0 && bt.retButtons === 0 && bt.after, bt);
check('aligners with buttons: the retainer has no bumps for the buttons that were polished away', bt.shells === al.shells, { withButtons: bt.shells, without: al.shells });
check('aligners: the buttons step exists only for trays with buttons, switched in the card without changing the plan',
  JSON.stringify([bt.toClear, bt.back]) === JSON.stringify([[6, 'Scan', 'alignButtons'], [7, 'Scan', 'alignButtons']]), [bt.toClear, bt.back]);

// ---- one jaw; the patient's own positions; visits
const more = await page.evaluate(async () => {
  const T = window.__t, d = window.__dental3d, B = window.App3DBridge, r = {};
  T.put('braces', ['upper']); B.playExplainer('o'); d.player.next(); await T.settle();
  r.upper = [T.off(12) > 1, T.off(42) < 1e-3, !!T.wire('upper'), !T.wire('lower')];
  B.closeExplainer();
  T.put('braces', ['upper', 'lower'], { teeth: { 41: { shift: { md: 0, bl: 2, v: 0 } }, 46: { present: false } } });
  r.visits = d.store.get().visits.map((v) => v.label);
  B.playExplainer('o'); await T.settle();
  r.own = [document.querySelector('.explainer-badge').textContent, T.off(41), T.off(12)];
  B.closeExplainer(); await T.settle();
  r.visit = [];
  for (let v = 0; v <= 3; v++) { B.applyStateSnapshot({ currentVisit: v }); await T.settle(); r.visit.push([+T.off(41).toFixed(2), !!T.wire('lower'), !!T.role(46, 'bracket')]); }
  B.applyStateSnapshot({ treatments: [{ ...d.store.get().treatments[0], status: 'completed' }] }); await T.settle();
  r.done = [T.off(41), !!T.wire('lower'), d.store.get().visits.length];
  return r;
});
check('one jaw: only that jaw is out of line and wears braces', more.upper.every(Boolean), more.upper);
check("the patient's own positions are used when they are known, without the example note", !/Example/.test(more.own[0]) && more.own[1] > 1.9 && more.own[2] < 1e-3, more.own);
check('timeline: on at the start, half way, off and in line at the end; no bracket on a missing tooth',
  JSON.stringify(more.visit) === JSON.stringify([[2, false, false], [2, true, false], [1, true, false], [0, false, false]]) && more.visits.length === 3 && more.done[0] < 1e-3 && !more.done[1] && more.done[2] === 1, more);

// ---- added in the viewer with nothing selected, saved and opened again
const added = await page.evaluate(async () => {
  const T = window.__t, d = window.__dental3d, B = window.App3DBridge, el = document.getElementById('treatment-panel');
  B.loadPreset('healthy'); B.applyStateSnapshot({ treatments: [], visits: [], currentVisit: 0 }); B.selectPart(null); await T.settle();
  const press = (t) => [...el.querySelectorAll('button')].find((b) => b.textContent === t).click();
  const choose = (label, v) => { const s = el.querySelector(`select[aria-label="${label}"]`); s.value = v; s.dispatchEvent(new Event('change')); };
  press('+ Add braces, aligners or gum care');
  const types = [...el.querySelector('select[aria-label="Treatment type"]').options].map((o) => o.value);
  choose('Treatment type', 'aligners'); choose('Jaw', 'lower'); press('Save'); await T.settle();
  const saved = JSON.parse(JSON.stringify(B.getPersist()));
  B.loadPreset('healthy'); B.applyStateSnapshot({ treatments: [], visits: [], currentVisit: 0 });
  B.applyStateSnapshot({ schema: 1, teeth: {}, treatments: [{ id: 'plan_1', origin: 'chart', type: 'braces', teeth: [], arches: ['upper'], surfaces: [], status: 'planned', visit: 1 }], visits: [{ id: 1, label: 'Planned treatment' }], currentVisit: 0, saved });
  await T.settle();
  return { types, list: d.store.get().treatments.map((t) => [t.type, t.arches.join()]), rows: el.textContent, plays: B.playExplainer('plan_1') && d.player.isPlaying };
});
check('whole mouth: aligners added for the lower jaw survive saving and reopening beside the app\'s braces',
  added.types.join() === 'braces,aligners,scaling,deepClean,flapSurgery' && JSON.stringify(added.list) === JSON.stringify([['braces', 'upper'], ['aligners', 'lower']]) && /Lower jaw/.test(added.rows) && /Upper jaw/.test(added.rows) && added.plays, added);
check('no page errors', !errors.length, errors.slice(0, 3));

await browser.close();
await closeServer();
console.log(`\n${pass} passed, ${fail} failed`);
process.exit(fail ? 1 : 0);
