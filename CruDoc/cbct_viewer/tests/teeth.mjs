// "Mark teeth" from end to end: a made-up CBCT of a crooked mouth (tilted head, one tooth gone) is clicked tooth by
// tooth like a dentist would, and the built 3D mouth must take the same positions. Needs both viewers built.
//   node tests/teeth.mjs [--touch]        pictures land in tests/out/teeth-*.png
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { chromium } from '@playwright/test';
import { createServer } from './serve.mjs';

const touch = process.argv.includes('--touch');
const tag = touch ? 'tablet' : 'pc';
const root = fileURLToPath(new URL('..', import.meta.url));
const out = path.resolve(root, 'tests/out');
fs.mkdirSync(out, { recursive: true });
const pack = fs.mkdtempSync(path.join(os.tmpdir(), 'mouth-'));
let failures = 0;
const check = (name, ok, extra = '') => { if (!ok) failures++; console.log(`${ok ? 'PASS' : 'FAIL'} ${tag}: ${name}${extra ? `  (${extra})` : ''}`); };
const browser = await chromium.launch({ channel: 'chrome', headless: true, args: ['--use-angle=d3d11', '--ignore-gpu-blocklist'] });
const mouthServer = createServer({ root: '../assets/dental3d' });
const mouthAt = (await mouthServer.start()).base;
const mouth = await (await browser.newContext({ viewport: { width: 1000, height: 700 } })).newPage();
await mouth.goto(`${mouthAt}index.html?app=1&q=low`);
await mouth.waitForFunction('window.__dental3d && window.App3DBridge', null, { timeout: 40000 });
await mouth.evaluate('window.App3DBridge.ready');

// ---- the patient: a mouth we know, in a scanner's coordinates (x left, y back, z up), head tilted ----
const CROOKED = { 12: { shift: { bl: -1.8, md: 1 }, rotate: { tip: 8 } }, 13: { shift: { bl: 1.6, v: -1 } }, 23: { rotate: { torque: 12 } }, 41: { shift: { bl: 1.4 } }, 31: { shift: { bl: -1.2 } }, 46: { rotate: { tip: 14 }, scale: { w: 1.08, h: 1.08 } }, 24: { present: false } };
const truth = await mouth.evaluate((teeth) => {
  const B = window.App3DBridge, R = window.__dental3d.registry; B.applyStateSnapshot({ teeth });
  const c = Math.cos(0.14), s = Math.sin(0.14), res = {};
  for (const [f, o] of R.teeth) {
    if (!o.visible) { res[f] = null; continue; }
    // the points as a dentist sees them: highest part of the crown, end of the root
    let top = -1e9, low = 1e9; const all = [];
    for (const m of o.userData.meshes) { const p = m.geometry.attributes.position; for (let i = 0; i < p.count; i++) { const y = p.getY(i); all.push([p.getX(i), y, p.getZ(i)]); top = Math.max(top, y); low = Math.min(low, y); } }
    const cap = all.filter((q) => q[1] > top - 1.2), mid = (k) => cap.reduce((a, q) => a + q[k], 0) / cap.length;
    const st = (a) => { const v = o.position.clone().fromArray(a).multiply(o.scale).applyQuaternion(o.userData.rest.q).add(o.userData.rest.p); const y = -v.z, z = v.y; return [v.x + 3, y * c - z * s - 6, y * s + z * c + 12]; };
    res[f] = { edge: st([mid(0), top - 0.4, mid(2)]), apex: st([0, low, 0]), rest: o.userData.rest.p.toArray() };
  }
  B.clearFit(); B.applyStateSnapshot({ teeth: { 24: { present: true } } });
  return res;
}, CROOKED);

// ---- its scan ----
const SP = 0.5, lo = [1e9, 1e9, 1e9], hi = [-1e9, -1e9, -1e9];
for (const t of Object.values(truth)) if (t) for (const p of [t.edge, t.apex]) p.forEach((v, k) => { lo[k] = Math.min(lo[k], v - 9); hi[k] = Math.max(hi[k], v + 9); });
const dims = lo.map((v, k) => Math.ceil((hi[k] - v) / SP)), vox = new Int16Array(dims[0] * dims[1] * dims[2]).fill(-1000);
for (const t of Object.values(truth)) {
  if (!t) continue;
  const d = t.edge.map((v, k) => v - t.apex[k]), LL = d.reduce((a, v) => a + v * v, 0), from = [0, 1, 2].map((k) => Math.max(0, Math.floor((Math.min(t.edge[k], t.apex[k]) - 7 - lo[k]) / SP))), to = [0, 1, 2].map((k) => Math.min(dims[k] - 1, Math.ceil((Math.max(t.edge[k], t.apex[k]) + 7 - lo[k]) / SP)));
  for (let z = from[2]; z <= to[2]; z++) for (let y = from[1]; y <= to[1]; y++) for (let x = from[0]; x <= to[0]; x++) {
    const p = [lo[0] + x * SP, lo[1] + y * SP, lo[2] + z * SP], u = Math.min(1, Math.max(0, d.reduce((a, v, k) => a + v * (p[k] - t.apex[k]), 0) / LL)), r = Math.hypot(...p.map((v, k) => v - t.apex[k] - u * d[k]));
    const v = r < 1.2 + 2.2 * u ? (u > 0.6 ? 2900 : 2100) : r < 5.5 && u < 0.55 ? 900 : -1000, i = x + dims[0] * (y + dims[1] * z); if (v > vox[i]) vox[i] = v;
  }
}
fs.writeFileSync(path.join(pack, 'full.i16'), Buffer.from(vox.buffer));
const vol = { file: 'full.i16', factor: 1, dims, spacing: [SP, SP, SP], origin: lo };
fs.writeFileSync(path.join(pack, 'meta.json'), JSON.stringify({ packVersion: 3, seriesKey: 'mouth', source: { fingerprint: 'mouth' }, geometry: { dims, spacing: vol.spacing, origin: lo, direction: [1, 0, 0, 0, 1, 0, 0, 0, 1] }, volumes: { full: vol, mid: null, preview: null, lods: [vol] }, posters: {}, values: { min: -1000, max: 3000, padValue: -1000, valueOffset: 0 }, landmarks: { air: -600, soft: 180, bone: 700, teeth: 2000, metal: 5900 }, presets: { bone: { low: -600, high: 3000 }, teeth: { low: 1100, high: 5900 }, soft: { low: -600, high: 1100 }, fineBone: { low: 180, high: 3000 }, full: { low: -1000, high: 3000 } }, device: { manufacturer: 'TEST', model: 'MOUTH' } }));

// ---- the dentist ----
const server = createServer({ phantom: pack });
const { base } = await server.start();
const page = await (await browser.newContext(touch ? { viewport: { width: 1180, height: 820 }, hasTouch: true } : { viewport: { width: 1440, height: 900 } })).newPage();
const posted = [], errors = [];
let saved = null;
page.on('console', (m) => { const x = m.text(); if (x.startsWith('[cbct->flutter]')) posted.push(JSON.parse(x.slice(15))); else if (m.type() === 'error' && !/404/.test(x)) errors.push(x); });
page.on('pageerror', (e) => errors.push(e.message));
await page.route('**/state.json', (r) => { if (r.request().method() === 'PUT') { saved = r.request().postData(); r.fulfill({ status: 204 }); } else if (saved) r.fulfill({ contentType: 'application/json', body: saved }); else r.fulfill({ status: 404 }); });
const open = async (q) => {
  posted.length = 0;
  await page.goto(`${base}index.html?debug=1&base=/phantom/&title=Mouth&device=${touch ? 'tablet' : 'pc'}${q}`);
  for (let i = 0; i < 120 && !posted.some((m) => m.type === 'full'); i++) await page.waitForTimeout(100);
  await page.waitForTimeout(500);
  if (!(await page.evaluate(() => window.__cbct.state.panelOpen))) { await page.evaluate(() => window.__cbct.set({ panelOpen: true })); await page.waitForTimeout(300); }
};
const press = (text) => page.evaluate((t) => [...[...document.querySelectorAll('.psec')].find((s) => s.querySelector('h3').textContent === '3D mouth').querySelectorAll('button')].find((b) => b.textContent === t && !b.disabled && b.offsetParent)?.click(), text);
const say = () => page.evaluate(() => [...document.querySelectorAll('.psec')].find((s) => s.querySelector('h3').textContent === '3D mouth')?.querySelector('.pnote').textContent ?? null);
const shown = () => page.evaluate(() => { const s = [...document.querySelectorAll('.psec')].find((x) => x.querySelector('h3').textContent === '3D mouth'); return !!s && !!s.offsetParent; });

await open('');
check('not offered unless the app allows it', !(await shown()));
await open('&fit=link');
check('no patient: says what to do', /Link this scan/.test(await say()), await say());
await open('&fit=1&gone=24');
check('offered to a dentist', await shown(), await say());
await press('Mark teeth');
check('asks for the first tooth', /biting edge of 17/.test(await say()), await say());
const seen = () => page.evaluate(() => { const p = [...document.querySelectorAll('.psec')].find((s) => s.querySelector('h3').textContent === '3D mouth'); return [p.querySelector('.pnote'), ...[...p.querySelectorAll('button')].filter((b) => b.offsetParent)].every((e) => { const r = e.getBoundingClientRect(), hit = document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2); return hit && (e.contains(hit) || hit.contains(e)); }); });
const top = await seen(); await page.evaluate(() => { document.querySelector('.panel').scrollTop = 9999; }); await page.waitForTimeout(80); const bottom = await seen(); await page.evaluate(() => { document.querySelector('.panel').scrollTop = 0; });
check('instructions and buttons stay in view while marking', top && bottom, `panel at top ${top}, at bottom ${bottom}`);
await page.screenshot({ path: path.join(out, `teeth-${tag}-1start.png`) });

// Scroll to the point (here: move the crosshair), then click it in one of the slice views.
let clicks = 0;
const views = ['sagittal', 'coronal', 'axial'];
const clickAt = async (p, view) => {
  await page.evaluate((q) => window.__cbct.core.crosshair.setToolCenter(q), p);
  await page.waitForTimeout(60);
  const at = await page.evaluate(({ q, id }) => { const { core } = window.__cbct, v = core.engine.getViewport(id), r = core.hosts[id].getBoundingClientRect(), [x, y] = v.worldToCanvas(q); return { x: x + r.left, y: y + r.top, hit: document.elementFromPoint(x + r.left, y + r.top)?.closest('.vp')?.dataset.id }; }, { q: p, id: view });
  if (at.hit !== view) return false;
  if (touch) await page.touchscreen.tap(at.x, at.y); else await page.mouse.click(at.x, at.y);
  clicks++;
  await page.waitForTimeout(40);
  return true;
};
let missed = 0;
for (let i = 0; i < 80; i++) {
  const s = await page.evaluate(() => { const t = window.__cbct.state.teeth; return { now: t.now, half: !!t.marks[t.now]?.edge }; });
  if (!s.now) break;
  if (!(await clickAt(truth[s.now][s.half ? 'apex' : 'edge'], views[i % 3]))) { missed++; await clickAt(truth[s.now][s.half ? 'apex' : 'edge'], 'axial'); }
  if (i === 3) {
    await press('Undo');
    check('Undo asks again', /root ends of 16/.test(await say()), await say());
  }
  if (i === 25) await page.screenshot({ path: path.join(out, `teeth-${tag}-2half.png`) });
}
const state = await page.evaluate(() => { const { marks, missing, now } = window.__cbct.state.teeth; return { n: Object.keys(marks).length, missing, now, marks }; });
const off = Object.entries(state.marks).flatMap(([f, m]) => ['edge', 'apex'].map((k) => Math.hypot(...m[k].map((v, i) => v - truth[f][k][i]))));
check('27 teeth marked, the missing one skipped', state.n === 27 && state.missing.join() === '24' && !state.now, `${clicks} clicks, ${missed} moved to another view`);
check('each click is stored where it was made', Math.max(...off) < 0.6, `worst ${Math.max(...off).toFixed(2)} mm`);
await page.waitForTimeout(400);
check('says when all are marked', (await say()) === 'All teeth are marked.', await say());
await page.screenshot({ path: path.join(out, `teeth-${tag}-3all.png`) });

await page.evaluate(() => window.CbctViewer.prepareClose());
await open('&fit=1&gone=24');
const again = await page.evaluate(() => { const t = window.__cbct.state.teeth; return { marks: t.marks, tool: window.__cbct.state.tool, missing: t.missing }; });
check('marks come back with the scan, tool off', JSON.stringify(again.marks) === JSON.stringify(state.marks) && again.tool === 'crosshair' && again.missing.join() === '24');
await press('Fit 3D mouth');
await page.waitForTimeout(200);
const msg = posted.find((m) => m.type === 'fit-teeth');
check('Fit sends positions only', !!msg && Object.keys(msg).sort().join() === 'marks,missing,type' && Object.keys(msg.marks).length === 27);

// ---- the 3D mouth ----
const res = await mouth.evaluate(async ({ msg, truth }) => {
  const B = window.App3DBridge, R = window.__dental3d.registry;
  const far = (only) => { const l = Object.entries(truth).filter(([f, t]) => t && f % 10 < 8 && (!only || only.includes(+f))).map(([f, t]) => Math.hypot(...R.teeth.get(+f).userData.rest.p.toArray().map((v, i) => v - t.rest[i]))); return l.reduce((a, b) => a + b, 0) / l.length; };
  const bent = [12, 13, 41, 31, 46], before = far(bent);
  const { type, ...from } = msg; const r = await B.fitPatient({ ...from, source: 'cbct' });
  return { r, before, after: far(bent), all: far(), gone: !R.teeth.get(24).visible, chip: document.querySelector('.fit-chip').textContent };
}, { msg, truth });
check('the 3D mouth takes them', res.r.ok && res.after < 0.7 && res.all < 0.6 && res.gone, `all ${res.all.toFixed(2)} mm off; the crooked ones ${res.after.toFixed(2)} mm (unfitted ${res.before.toFixed(2)} mm) ${res.r.error || ''}`);
check('labelled', /Fitted from CBCT\. For explaining only/.test(res.chip), res.chip);
await mouth.waitForTimeout(500);
await mouth.screenshot({ path: path.join(out, `teeth-${tag}-4mouth.png`) });

await open(`&fit=1&note=${encodeURIComponent('The marks do not match a jaw.')}`);
check('a refusal is shown on the scan', (await say()) === 'The marks do not match a jaw.', await say());
await press('Undo');
check('no page errors', !errors.length, errors.slice(0, 2).join(' | ').slice(0, 300));
await browser.close();
fs.rmSync(pack, { recursive: true, force: true });
console.log(failures ? `${failures} failed` : 'all passed');
process.exit(failures ? 1 : 0);
