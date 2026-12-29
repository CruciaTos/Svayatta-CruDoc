// The "Bite and jaw width" panel in a real browser: place, show, undo, swapped
// sides, saving, read-only and a phone.   node tests/bite.mjs
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { chromium } from '@playwright/test';
import { createServer } from './serve.mjs';

const root = fileURLToPath(new URL('..', import.meta.url));
const outDir = path.join(root, 'tests/out');
const dir = path.join(outDir, 'phantom_bite');
fs.mkdirSync(dir, { recursive: true });
for (const f of fs.readdirSync(path.join(root, 'dev/phantom'))) fs.copyFileSync(path.join(root, 'dev/phantom', f), path.join(dir, f));
fs.rmSync(path.join(dir, 'state.json'), { force: true });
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
  await page.waitForTimeout(800);
  return { page, logs, sec: page.locator('.psec.bite') };
};
const debug = (page) => page.evaluate(() => window.__cbct.biteDebug());

const { page, sec, logs } = await open({ width: 1440, height: 913 });
await sec.scrollIntoViewIfNeeded();
const place = async (name, at) => {
  await page.evaluate((p) => window.__cbct.core.crosshair.setToolCenter(p), at);
  await sec.getByRole('button', { name: new RegExp(`^(Place|Move) ${name} at the crosshair$`) }).click();
};
// The bar on every slice is as long as it says.
const bars = await page.evaluate(() => ['axial', 'coronal', 'sagittal'].map((id) => {
  const cell = document.querySelector(`.vp[data-id=${id}]`);
  const v = window.__cbct.core.engine.getViewport(id);
  const at = (p) => v.worldToCanvas(p);
  const c = v.getCamera();
  const up = c.viewUp.map((n, i) => c.focalPoint[i] + n * 10);
  const [a, b] = [at(c.focalPoint), at(up)];
  const px = Math.hypot(a[0] - b[0], a[1] - b[1]) / 10;
  return [cell.querySelector('.scale .bar').getBoundingClientRect().width / px, parseFloat(cell.querySelector('.scale').innerText)];
}));
check('scale bars are the length they say', bars.every(([mm, says]) => Math.abs(mm - says) < 0.15), JSON.stringify(bars));
check('nothing measured at first', /Overjet[\s\S]*Not measured/.test(await sec.innerText()));
await sec.locator('.seg button', { hasText: 'Width' }).click();
await place('Upper jaw right', [-12, 0, 4]);
await place('Upper jaw left', [13, 0, 4]);
check('upper width is shown', /Upper jaw width\s*25\.0 mm/.test(await sec.innerText()), await sec.innerText());
check('lower width says what it needs', /Needs lower jaw right, lower jaw left/i.test(await sec.innerText()));
await page.waitForTimeout(400);
check('points are drawn on the slices', (await page.locator('.vp[data-id=axial] .bite-marks circle').count()) === 2);
await page.screenshot({ path: path.join(outDir, 'bite-pc.png') });
await place('Upper jaw right', [14, 0, 4]);
check('swapped sides warn and give no number', /look swapped/.test(await sec.innerText()) && !/25\.0 mm/.test(await sec.innerText()));
await sec.locator('.chip', { hasText: 'Undo' }).click();
check('undo brings the number back', /25\.0 mm/.test(await sec.innerText()));
await page.evaluate(() => window.__cbct.core.crosshair.setToolCenter([0, 0, 0]));
await sec.getByRole('button', { name: /^Upper jaw left/ }).click();
check('a placed name goes to its spot', Math.abs((await page.evaluate(() => window.__cbct.core.crosshair.toolCenter[0])) - 13) < 0.01);
await sec.getByRole('button', { name: 'Clear Upper jaw left' }).click();
check('clear takes a point away', Object.keys((await debug(page)).points).join() === 'MxR');
await sec.locator('.chip', { hasText: 'Undo' }).click();
await sec.locator('.seg button', { hasText: 'Midline' }).click();
await place('Upper midline', [0, -8, 1]);
await place('Lower midline', [1.5, -8, -1]);
check('midline names the side', /1\.5 mm to the patient's left/.test(await sec.innerText()), await sec.innerText());
await page.evaluate(() => window.CbctViewer.prepareClose());
// Six slices of a marked tooth, then into the report.
const slices = page.locator('.psec', { hasText: 'Slices of a tooth' });
check('slices: hidden until a tooth is marked', !(await slices.isVisible()));
await page.evaluate(() => window.__cbct.set({ teeth: { marks: { 46: { edge: [-8, 2, 8], apex: [-8, 2, -8], m: [-8, -2, 6], d: [-8, 6, 6] } } } }));
await slices.locator('.chip', { hasText: '46' }).click();
await page.waitForTimeout(1500);
check('slices: six pictures', (await slices.locator('canvas').count()) === 6, await slices.innerText());
await slices.locator('.chip', { hasText: 'Add to report' }).click();
await page.waitForTimeout(600);
check('slices: handed to the app', logs.some((l) => l.includes('"type":"snapshot"') && l.includes('"view":"tooth-46"')));
await slices.scrollIntoViewIfNeeded();
await page.screenshot({ path: path.join(outDir, 'slices-pc.png') });
check('the plan is saved', Object.keys(server.puts).some((k) => k.endsWith('state.json')));
fs.writeFileSync(path.join(dir, 'state.json'), JSON.stringify(await page.evaluate(() => ({ version: 1, plan: window.__cbct.state.plan }))));

for (const [name, size, extra] of [['phone', { width: 390, height: 844 }, ''], ['readonly', { width: 1440, height: 913 }, '&ro=1']]) {
  const v = await open(size, extra);
  const d = await debug(v.page);
  check(`${name}: saved points come back`, Object.keys(d.points).length === 4 && Math.abs(d.results.find((r) => r.key === 'upperWidth').value - 25) < 0.01, JSON.stringify(d.points));
  if (name === 'phone') await v.page.evaluate(() => window.__cbct.set({ panelOpen: true }));
  await v.page.waitForTimeout(500);
  await v.sec.scrollIntoViewIfNeeded();
  await v.sec.locator('.seg button', { hasText: 'Width' }).click();
  if (name === 'readonly') check('readonly: nothing can be changed', (await v.sec.locator('.chip:visible').count()) === 0);
  const wide = await v.sec.evaluate((el) => el.scrollWidth - el.clientWidth);
  check(`${name}: nothing is cut off sideways`, wide <= 0, `${wide}px`);
  await v.page.screenshot({ path: path.join(outDir, `bite-${name}.png`) });
}
const none = await open({ width: 1200, height: 800 }, '&ortho=0');
check('hidden where ortho is off', !(await none.sec.isVisible()));
check('no page errors', !errors.length, errors.join(' | '));
await browser.close();
await server.close?.();
console.log(failed ? 'SOME FAILED' : 'ALL PASS');
process.exit(failed ? 1 : 0);
