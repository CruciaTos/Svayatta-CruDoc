// Closing the viewer keeps the last change to the plan, however slow the computer is:
// pictures that take long, a slow disk, and an older save still on its way.
//
//   node tests/close.mjs
import { chromium } from '@playwright/test';
import { createServer } from './serve.mjs';

const server = createServer();
const { base } = await server.start();
let browser;
try {
  browser = await chromium.launch({ channel: 'msedge', headless: true });
} catch {
  browser = await chromium.launch();
}
let failures = 0;
const check = (name, ok, extra = '') => {
  if (!ok) failures++;
  console.log(`${ok ? 'PASS' : 'FAIL'} ${name}${extra ? `  (${extra})` : ''}`);
};
const page = await browser.newPage({ viewport: { width: 1440, height: 913 } });
const logs = [];
page.on('console', (m) => logs.push(m.text()));

// Every state.json that arrived in full, in order. `slow` holds the next ones back.
const arrived = [];
let slow = [];
await page.route('**/phantom/state.json', async (route) => {
  if (route.request().method() !== 'PUT') return route.fulfill({ status: 404 });
  const length = JSON.parse(route.request().postData()).plan.implants[0]?.length;
  await new Promise((r) => setTimeout(r, slow.shift() || 0));
  arrived.push(length);
  return route.fulfill({ status: 204 });
});
await page.goto(`${base}index.html?debug=1&base=/phantom/`);
for (let i = 0; i < 100 && !logs.some((l) => l.includes('"type":"full"')); i++) await page.waitForTimeout(200);

const setLength = (length) => page.evaluate((mm) => {
  const { state, set } = window.__cbct;
  set({ plan: { ...state.plan, implants: [{ top: [3.5, -10.5, -1], diameter: 4.2, length: mm, jaw: 'lower', tiltAP: 0, tiltLR: 0 }], selected: 0 } });
}, length);
const close = async () => {
  const t = Date.now();
  await page.evaluate(() => window.CbctViewer.prepareClose());
  return { last: arrived.at(-1), ms: Date.now() - t };
};
const settle = async () => { await page.waitForTimeout(1500); arrived.length = 0; };

await setLength(8);
let r = await close();
check('the plan is saved on close', r.last === 8, `${r.last} mm, ${r.ms} ms`);
await settle();

await page.evaluate(() => {
  const real = HTMLCanvasElement.prototype.toBlob;
  HTMLCanvasElement.prototype.toBlob = function (done, ...rest) { setTimeout(() => real.call(this, done, ...rest), 1000); };
});
await setLength(9);
r = await close();
check('slow pictures do not hold the plan back', r.last === 9 && r.ms < 900, `${r.last} mm, ${r.ms} ms`);
await settle();

slow = [900];
await setLength(10);
r = await close();
check('a slow disk is waited for', r.last === 10, `${r.last} mm, ${r.ms} ms`);
await settle();

slow = [600]; // the autosave, 2 s after the change
await setLength(11);
await page.waitForTimeout(2200);
await setLength(12);
r = await close();
check('an older save does not end up on top', r.last === 12 && arrived.indexOf(11) < arrived.indexOf(12), arrived.join(', '));
await settle();

slow = [60000];
await setLength(13);
r = await close();
check('a save that never answers does not keep the viewer open', r.ms < 2000, `${r.ms} ms`);

console.log(failures ? `CLOSE: ${failures} FAILED` : 'CLOSE: ALL PASS');
await browser.close();
await server.close();
process.exit(failures ? 1 : 0);
