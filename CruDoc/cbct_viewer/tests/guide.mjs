// The "Surgical guide" panel in a real browser: what it asks for, build, 3D and
// slices, going stale, windows, STL, saving, removing the scan, read-only, phone.
//   node tests/guide.mjs
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { chromium } from '@playwright/test';
import { createServer } from './serve.mjs';
import { stlOf } from '../src/stl.js';
import { scan, spot } from '../src/madejaw.js';

const root = fileURLToPath(new URL('..', import.meta.url));
const outDir = path.join(root, 'tests/out');
const dir = path.join(outDir, 'phantom_guide');
fs.mkdirSync(dir, { recursive: true });
for (const f of fs.readdirSync(path.join(root, 'dev/phantom'))) fs.copyFileSync(path.join(root, 'dev/phantom', f), path.join(dir, f));
const { mesh } = scan([2]);
const polys = [];
for (let t = 0; t < mesh.triangles; t++) polys.push(3, mesh.indices[t * 3], mesh.indices[t * 3 + 1], mesh.indices[t * 3 + 2]);
fs.writeFileSync(path.join(dir, 'mouth.stl'), Buffer.from(stlOf([{ points: mesh.positions, polys }])));
// The gap of the made-up jaw sits in the middle of the phantom.
const [gx, gy] = spot(2);
const shift = [-gx, -gy, 4];
const implant = { jaw: 'lower', diameter: 4, length: 8, tiltAP: 0, tiltLR: 0, top: [0, 0, 2], maker: 'Test', name: 'Made up' };
const plan = { nerves: { right: [], left: [] }, implants: [implant], roots: [], mouthScan: { fileId: 'ms_1', fileName: 'mouth.stl', points: [], transform: { r: [1, 0, 0, 0, 1, 0, 0, 0, 1], t: shift }, visible: true, opacity: 70 } };
const save = (p) => fs.writeFileSync(path.join(dir, 'state.json'), JSON.stringify({ version: 1, plan: p }));
save(plan);

const server = createServer({ root: path.join(root, '../assets/cbct_viewer'), phantom: dir });
const { base } = await server.start();
const browser = await chromium.launch({ channel: 'msedge', headless: true, args: process.env.CBCT_SOFTWARE ? ['--use-angle=swiftshader', '--enable-unsafe-swiftshader'] : [] });
let failed = 0;
const check = (name, ok, detail = '') => {
  if (!ok) failed++;
  console.log(`${ok ? 'PASS' : 'FAIL'} ${name}${ok ? '' : `  ${detail}`}`);
};
const errors = [];
const open = async (viewport, extra = '') => {
  const page = await (await browser.newContext({ viewport })).newPage();
  const logs = [];
  page.on('console', (m) => logs.push(m.text()));
  page.on('pageerror', (e) => errors.push(e.message));
  await page.goto(`${base}index.html?debug=1&base=/phantom/${extra}`);
  for (let i = 0; i < 300 && !logs.some((l) => l.includes('"type":"full"')); i++) await page.waitForTimeout(200);
  await page.evaluate(() => {
    window.CbctViewer.setLibrary([{ maker: 'Test', name: 'Made up', diameters: [4], lengths: [8], kept: 'x' }]);
    window.CbctViewer.setMouthScans({ available: true, linked: true, files: [{ id: 'ms_1', name: 'mouth.stl', sizeBytes: 100 }] });
  });
  return { page, logs, sec: page.locator('.psec.guide') };
};
const giveScan = (page) => page.evaluate(() => window.CbctViewer.setMouthScanFile({ fileId: 'ms_1', name: 'mouth.stl', url: '/phantom/mouth.stl' }));
const until = async (page, test, tries = 200) => {
  for (let i = 0; i < tries; i++) {
    if (await test()) return true;
    await page.waitForTimeout(150);
  }
  return false;
};
const debug = (page) => page.evaluate(() => window.__cbct.guideDebug());
const chip = (sec, text) => sec.locator('.chip', { hasText: text });

const { page, sec, logs } = await open({ width: 1440, height: 913 });
await sec.scrollIntoViewIfNeeded();
check('without the mouth scan it says what it needs', /Join a mouth scan first/.test(await sec.innerText()), await sec.innerText());
await giveScan(page);
check('the panel opens once the scan is there', await until(page, async () => (await chip(sec, 'Build guide').isVisible())));
check('sleeve sizes are never filled in', (await sec.locator('input.field').evaluateAll((all) => all.map((e) => e.value).join(''))) === '');
check('no build without sleeve sizes', (await chip(sec, 'Build guide').isDisabled()) && /Implant 1 needs its sleeve sizes/.test(await sec.innerText()));
const type = async (label, value) => {
  await sec.getByLabel(`${label} in mm`).fill(value);
  await sec.getByLabel(`${label} in mm`).press('Enter');
};
await type('Hole width', '99');
check('a size out of range is refused in words', /Hole width: type a number from 1.5 to 12 mm/.test(await sec.innerText()));
await type('Hole width', '4');
await type('Height', '5');
await type('Distance from implant top', '5');
check('sizes are kept on the product', await page.evaluate(() => { const e = window.__cbct.state.library[0]; return e.sleeve?.hole === 4 && e.sleeve.distance === 5 && e.kept === 'x'; }) && logs.some((l) => l.includes('implant-library-save')));
await chip(sec, 'Build guide').click();
check('it says that it is building', /Building the guide/.test(await sec.innerText()));
check('the guide is built', await until(page, async () => (await debug(page)).triangles > 1000), JSON.stringify(await debug(page)));
await page.waitForTimeout(600);
const first = await debug(page);
console.log('  ', JSON.stringify(first));
check('it is in 3D', await page.evaluate((uid) => window.__cbct.core.engine.getViewport('threeD').getActors().some((a) => a.uid === uid), first.actor));
check('it is on the slices', (await page.locator('.vp[data-id=coronal] .guide-lines path').count()) === 1 && (await page.locator('.vp[data-id=sagittal] .guide-lines path').count()) === 1);
check('the safety line is there', /A dentist must check the guide on a printed model before surgery/.test(await sec.innerText()));
await page.screenshot({ path: path.join(outDir, 'guide-pc.png') });
await sec.locator('.chip', { hasText: 'Save guide as STL' }).scrollIntoViewIfNeeded();
await page.screenshot({ path: path.join(outDir, 'guide-pc2.png') });

// The file, in the mouth scan's own coordinates.
let sent = null;
page.on('request', (r) => { if (r.url().includes('mesh_')) sent = r.postDataBuffer(); });
await chip(sec, 'Save guide as STL').click();
check('the STL is handed to the app', await until(page, async () => logs.some((l) => l.includes('"type":"mesh"') && l.includes('Surgical guide'))));
const file = Object.entries(server.puts).find(([k]) => k.includes('mesh_'));
check('the file holds every triangle', !!file && file[1] === 84 + 50 * first.triangles, JSON.stringify(file));
if (sent && sent.length > 84) {
  let near = Infinity;
  for (let t = 0; t < first.triangles; t++) for (let v = 0; v < 3; v++) { const at = 84 + t * 50 + 12 + v * 12; near = Math.min(near, Math.hypot(sent.readFloatLE(at) - gx, sent.readFloatLE(at + 4) - gy)); }
  check('in the scan file the hole is over the gap', Math.abs(near - 2.05) < 0.03, `${near}`);
} else console.log('   (the STL body was not seen by the test)');

await chip(sec, 'Hide').click();
await page.waitForTimeout(300);
check('hide takes it off the slices', (await page.locator('.guide-lines path').count()) === 0);
await sec.locator('.chip', { hasText: /^Show$/ }).click();

// A window, then the plan has changed.
await page.evaluate(([x, y]) => window.__cbct.core.crosshair.setToolCenter([x, y, 8]), [spot(4)[0] - gx, spot(4)[1] - gy]);
await chip(sec, 'Add at crosshair').click();
check('a changed setting marks the guide as old and stops saving', (await debug(page)).stale && /The plan changed/.test(await sec.innerText()) && (await chip(sec, 'Save guide as STL').isDisabled()));
await chip(sec, 'Build guide').click();
await until(page, async () => { const d = await debug(page); return !d.building && !d.stale; });
const second = await debug(page);
check('the window is cut out', second.stats && second.stats.volume < first.stats.volume - 5 && !second.notes.some((n) => /window/i.test(n.text)), JSON.stringify(second.notes));
await chip(sec, 'Build guide').click();
await chip(sec, 'Stop').click();
check('stop stops', !(await debug(page)).building && (await chip(sec, 'Build guide').isVisible()));
await page.evaluate(() => window.CbctViewer.prepareClose());
const saved = await page.evaluate(() => JSON.parse(JSON.stringify(window.__cbct.state.plan)));
check('settings are in the saved plan', saved.guide && saved.guide.windows.length === 1 && saved.implants[0].sleeve.height === 5);

// Without its mouth scan there is no guide, and the scan does not come back.
await page.locator('.psec', { hasText: 'Mouth scan' }).first().locator('.chip', { hasText: 'Remove scan' }).click();
await page.waitForTimeout(900);
check('removing the scan removes it for good', await page.evaluate(() => !window.__cbct.state.plan.mouthScan && !window.__cbct.guideDebug().triangles) && /Join a mouth scan first/.test(await sec.innerText()));

save(saved);
const phone = await open({ width: 390, height: 844 }, '&device=phone');
await giveScan(phone.page);
await phone.page.evaluate(() => window.__cbct.set({ panelOpen: true }));
await until(phone.page, () => chip(phone.sec, 'Build guide').isVisible());
check('phone: saved sizes and window come back', (await phone.sec.getByLabel('Hole width in mm').inputValue()) === '4' && /1 window/.test(await phone.sec.innerText()));
await chip(phone.sec, 'Build guide').click();
await until(phone.page, async () => (await debug(phone.page)).triangles > 0);
const small = await debug(phone.page);
check('phone: the guide is built within its limit', small.stats && small.stats.nodes <= 2.5e6, JSON.stringify(small));
await phone.sec.scrollIntoViewIfNeeded();
await phone.page.waitForTimeout(300);
const wide = await phone.sec.evaluate((el) => el.scrollWidth - el.clientWidth);
check('phone: nothing is cut off sideways', wide <= 0, `${wide}px`);
await phone.page.screenshot({ path: path.join(outDir, 'guide-phone.png') });

const ro = await open({ width: 1440, height: 913 }, '&ro=1');
await giveScan(ro.page);
await ro.page.waitForTimeout(1200);
check('read-only: no guide panel', !(await ro.sec.isVisible()));
check('no page errors', !errors.length, errors.join(' | '));
await browser.close();
await server.close?.();
console.log(failed ? 'SOME FAILED' : 'ALL PASS');
process.exit(failed ? 1 : 0);
