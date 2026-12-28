// Tongue, cheeks, palate, joints: every part can be shown and picked, every finding changes the picture and is told to
// the app, every treatment plays at every place and leaves nothing behind.   node tests/mouth.mjs [1|2]   (two halves, to run side by side)
import puppeteer from 'puppeteer-core';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.join(path.dirname(fileURLToPath(import.meta.url)), '..'), half = +process.argv[2] || 0, BASE = 'http://127.0.0.1:5174/';
let pass = 0, fail = 0;
const check = (name, ok, detail = '') => { if (ok) { pass++; console.log(`  ok   ${name}`); } else { fail++; console.log(`  FAIL ${name}  ${JSON.stringify(detail)}`); } };
let closeServer = async () => { };
try { if (!(await fetch(BASE)).ok) throw 0; } catch {
  const { createServer } = await import('vite');
  const server = await createServer({ root, logLevel: 'error', server: { hmr: false, watch: null } });
  await server.listen(); closeServer = () => server.close();
}
const browser = await puppeteer.launch({ channel: 'chrome', headless: 'new', protocolTimeout: 300000, args: [`--use-angle=${process.env.ANGLE || 'swiftshader'}`, '--enable-unsafe-swiftshader', '--ignore-gpu-blocklist', '--enable-webgl'] });
const page = await browser.newPage(), errors = [];
await page.setViewport({ width: 420, height: 420 });
page.on('pageerror', (e) => errors.push(e.message));
page.on('console', (m) => { if (m.type() === 'error') errors.push(m.text()); });
await page.goto(`${BASE}?q=low`);
await page.waitForFunction('window.App3DBridge && window.__dental3d', { timeout: 120000 });
await page.evaluate('window.App3DBridge.ready');
await page.evaluate(async () => {
  const d = window.__dental3d, S = document.createElement('canvas'), x = S.getContext('2d', { willReadFrequently: true }); S.width = S.height = 210;
  const { MOUTH_PARTS } = await import('/src/data/mouth.js'), { MOUTH_CARE } = await import('/src/treatments/mouthCare.js'), { LENGTH } = await import('/src/treatments/animations.js');
  await d.mouth.needJoint();
  d.cameraRig.timeScale = 60;
  window.__t = {
    d, MOUTH_PARTS, MOUTH_CARE, LENGTH, sent: [], sleep: (ms) => new Promise((r) => setTimeout(r, ms)),
    async still() { for (let i = 0; i < 60; i++) { await this.sleep(25); if (!d.cameraRig.flying && Math.abs(d.explode.current.jawOpen - d.store.get().jawOpen) < 1e-3) break; } await this.sleep(60); },
    picture() { d.stage.renderer.render(d.stage.scene, d.stage.camera); x.drawImage(d.stage.canvas, 0, 0, 210, 210); return x.getImageData(0, 0, 210, 210).data; },
    differs(a, b) { let n = 0; for (let i = 0; i < a.length; i += 4) if (Math.abs(a[i] - b[i]) + Math.abs(a[i + 1] - b[i + 1]) + Math.abs(a[i + 2] - b[i + 2]) > 36) n++; return n; },
    find: (part, l) => { const s = d.store.get(); d.store.set({ mouth: { ...s.mouth, findings: l.length ? { [part]: l } : {} } }); },
    shown: () => d.mouth.targets().length,
  };
  addEventListener('app3d', (e) => { if (['CHART_MOUTH', 'PLAN_ADD', 'PLAN_REMOVE'].includes(e.detail.type)) window.__t.sent.push([e.detail.type, e.detail.payload]); });
});

if (half !== 2) {
  console.log('findings');
  const parts = await page.evaluate('__t.MOUTH_PARTS.map((p) => p.id)');
  for (const id of parts) {
    const r = await page.evaluate(async (id) => {
      const t = window.__t, P = t.MOUTH_PARTS.find((p) => p.id === id); t.find(id, []); t.d.studio.pick(`mouth_${id}`); await t.still(); await t.still();
      const out = { shown: t.shown(), card: document.querySelector('#card h2')?.textContent, none: [] }, clean = t.picture();
      for (const issue of P.issues) { t.find(id, [issue]); await t.sleep(700 * (issue === 'tongueTie') + 30); const n = t.differs(clean, t.picture()); if (n < 25 && issue !== 'limited') out.none.push([issue, n]); }
      t.find(id, []); await t.sleep(30); out.name = P.name; return out;
    }, id);
    check(`${r.name}: shown, on the card, every finding can be seen`, r.shown > 1 && r.card === r.name && !r.none.length, r);
  }
}
if (half !== 1) {
  console.log('picking and telling');
  const at = await page.evaluate(async () => {
    const t = window.__t, out = {}, C = t.d.stage.canvas.getBoundingClientRect();
    for (const id of ['tongueTop', 'tongueUnder', 'floor', 'lipLower', 'lipUpper', 'cheekL', 'cheekR', 'palateHard', 'palateSoft', 'throat', 'jointL']) {
      t.d.studio.pick(`mouth_${id}`); await t.still(); await t.still();
      const { Raycaster, Vector2 } = await import('/node_modules/three/build/three.module.js'), ray = new Raycaster(), hits = {};
      for (let x = -0.9; x <= 0.9; x += 0.1) for (let y = -0.9; y <= 0.9; y += 0.1) { ray.setFromCamera(new Vector2(x, y), t.d.stage.camera); const h = ray.intersectObjects([...t.d.mouth.targets(), ...[...t.d.registry.teeth.values()].flatMap((o) => o.userData.meshes)], false)[0]; const k = h && (h.object.userData.partAt ? h.object.userData.partAt(h) : h.object.userData.ownerId); hits[k] = (hits[k] || 0) + 1; }
      out[id] = hits[`mouth_${id}`] || 0;
    }
    return out;
  });
  for (const [id, n] of Object.entries(at)) check(`${id} can be tapped in its own view`, n >= 6, n);
  const told = await page.evaluate(async () => {
    const t = window.__t, q = (s) => document.querySelector(s), S = t.d.store; t.sent.length = 0;
    t.d.studio.pick('mouth_cheekL'); q('[data-see=whitePatch]').click(); q('[data-see=ulcer]').click(); q('[data-see=whitePatch]').click();
    q('[data-care=ulcerCare]').click(); await t.sleep(50); const site = t.d.player.currentTreatment.site, example = t.d.player.example;
    q('.put').click(); const added = S.get().treatments.filter((x) => x.site === 'cheekL').length; q('.put').click(); const left = S.get().treatments.filter((x) => x.site === 'cheekL' && !x.demo).length;
    q('#modes [data-mode=chart]').click(); await t.still(); const back = S.get().mouth.part; q('[data-heal]').click();
    return { site, example, added, left, back, sent: t.sent, now: S.get().mouth.findings };
  });
  check('every change is told, with the whole list of the part', JSON.stringify(told.sent.filter((m) => m[0] === 'CHART_MOUTH').map((m) => m[1].issues)) === '[["whitePatch"],["whitePatch","ulcer"],["ulcer"],[]]', told.sent);
  check('its treatment opens at that place, not as an example', told.site === 'cheekL' && told.example === false, told);
  check('put in the plan and taken out again, with the place', told.added >= 1 && told.left === 0 && told.sent.some((m) => m[0] === 'PLAN_ADD' && m[1].site === 'cheekL') && told.sent.some((m) => m[0] === 'PLAN_REMOVE' && m[1].site === 'cheekL'), told);
  check('back on the chart the same part is open', told.back === 'cheekL', told.back);

  console.log('treatments');
  for (const id of await page.evaluate('Object.keys(__t.MOUTH_CARE)')) {
    const r = await page.evaluate(async (id) => {
      const t = window.__t, { player, studio, store } = t.d, bad = []; store.set({ jawOpen: 0 }); studio.setMode('chart'); t.d.studio.pick(null);
      const { TREATMENTS } = await import('/src/data/treatments.js'), T = TREATMENTS.find((x) => x.id === id);
      const was = JSON.stringify([store.get().layers, store.get().gumStyle, store.get().mode]);
      for (const site of t.MOUTH_CARE[id].sites) {
        studio.setMode('treat', { id, site }); player.auto = false;
        for (let i = 0; i < T.steps.length; i++) { player.go(i); const pics = []; for (const k of [0.05, 0.5, 1]) { player.toggle(); player.clock.t = t.LENGTH[T.steps[i].visual] * k; t.d.stage.invalidate(); await t.sleep(35); pics.push(t.shown()); player.toggle(); } if (!store.get().preview?.mouth || Math.min(...pics) < 1) bad.push([site, i, pics]); }
      }
      studio.setMode('chart'); await t.sleep(60);
      return { bad, sites: t.MOUTH_CARE[id].sites.length, same: was === JSON.stringify([store.get().layers, store.get().gumStyle, store.get().mode]), preview: store.get().preview };
    }, id);
    check(`${id}: plays at ${r.sites} place${r.sites > 1 ? 's' : ''} and leaves nothing behind`, !r.bad.length && r.same && r.preview === null, r);
  }

  console.log('teeth and mouth');
  const end = await page.evaluate(async () => {
    const t = window.__t, d = t.d, S = d.store, out = {}; const names = () => { const l = []; d.stage.scene.traverse((o) => { if (/^mouth_/.test(o.name) && o.visible) l.push(o.name); }); return l; };
    d.studio.pick(null); await t.still(); out.on = names().length;
    d.studio.setMode('treat', { id: 'filling', tooth: 36 }); await t.sleep(100); out.filling = names(); d.studio.setMode('chart'); await t.sleep(100); out.again = names().length;
    document.querySelector('#zone [data-z=teeth]').click(); await t.still(); out.off = names(); out.jaw = S.get().jawOpen; out.solid = d.gums.meshes.gum_upper.material.userData.solid.value; out.shadow = d.stage.scene.getObjectByName('contact_shadow').visible;
    App3DBridge.applyStateSnapshot({ mouth: { cheekR: ['tight', 'nonsense'], nowhere: ['ulcer'], floor: 'x' }, treatments: [{ id: 'c1', type: 'biopsy', site: 'cheekR', teeth: [], status: 'planned', visit: 1 }] }); out.kept = S.get().mouth.findings; out.plan = S.get().treatments.map((x) => x.site);
    App3DBridge.applyStateSnapshot({ mouth: {} }); out.gone = S.get().mouth.findings; return out;
  });
  check('a treatment on a tooth puts the mouth away and the chart brings it back', end.on > 5 && !end.filling.length && end.again > 5, end);
  const look = await page.evaluate(async () => {
    const t = window.__t, d = t.d, S = d.store, out = {}, q = (s) => document.querySelector(s), soft = () => { const l = []; d.stage.scene.traverse((o) => { if (/^mouth_/.test(o.name) && o.visible) l.push(o.name); }); return l.length; };
    const has = () => { const s = S.get(); return [s.mode, s.gumStyle, s.layers.lower]; };
    App3DBridge.applyStateSnapshot({ mouth: {}, treatments: [] }); d.studio.setMode('chart'); d.studio.pick(null); q('#zone [data-z=teeth]').click(); await t.still();
    S.set({ mode: 'xray', gumStyle: 'glass', layers: { lower: false } }); q('#zone [data-z=mouth]').click(); await t.still(); out.soft = soft(); out.inside = has(); out.kept = App3DBridge.getPersist?.()?.gumStyle; App3DBridge.applyStateSnapshot({ teeth: {}, saved: { gumStyle: 'glass' }, mouth: { cheekL: ['ulcer'] } }); out.again = has();
    d.studio.setMode('treat', { id: 'tongueClean', site: 'tongueTop' }); await t.sleep(80); d.studio.setMode('treat', { id: 'filling', tooth: 36 }); await t.sleep(80); out.tooth = [S.get().gumStyle, S.get().jawOpen < 0.05];
    d.studio.setMode('chart'); await t.still(); out.back = soft(); q('#zone [data-z=teeth]').click(); await t.still(); out.out = has();
    App3DBridge.applyStateSnapshot({ treatments: [{ id: 'c1', type: 'biopsy', site: 'cheekR', teeth: [], status: 'planned', visit: 1 }] }); d.studio.setMode('plan'); d.studio.toStep?.(1); await t.sleep(80); out.plan = [S.get().mouth.on, S.get().mode];
    App3DBridge.applyStateSnapshot({ treatments: [] }); await t.sleep(80); out.empty = [S.get().mouth.on, ...has()]; d.studio.setMode('chart'); q('#zone [data-z=teeth]').click(); S.set({ mode: 'pbr', gumStyle: 'solid', layers: { lower: true } }); return out;
  });
  check('X-ray, clear gums and a hidden jaw step aside in the mouth and come back after it', look.soft > 5 && look.back > 5 && look.inside.join() === 'pbr,solid,true' && look.out.join() === 'xray,glass,false' && look.again.join() === 'pbr,solid,true' && (look.kept ?? 'glass') === 'glass', look);
  check('from a tongue treatment straight to a filling: the teeth look as they did', look.tooth.join() === 'glass,true', look);
  check('a plan that empties on a mouth step closes the mouth', look.plan.join() === 'true,pbr' && look.empty.join() === 'false,xray,glass,false', look);
  check('back to the teeth: nothing of the mouth stays', !end.off.length && end.jaw === 0 && end.solid === 0 && end.shadow, end);
  check('the app\'s findings are shown, what is not known is left out', JSON.stringify(end.kept) === '{"cheekR":["tight"]}' && end.plan.includes('cheekR') && JSON.stringify(end.gone) === '{}', end);
}
check('no errors', !errors.length, errors.slice(0, 4));
console.log(`\n${pass} passed, ${fail} failed`);
await browser.close(); await closeServer(); process.exit(fail ? 1 : 0);
