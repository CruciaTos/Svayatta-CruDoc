// Sinus warning check, on the sample scan with an upper jaw (npm run phantom-sinus): 10.5 mm of
// bone under a sinus that is open on the left and full of fluid on the right. The colour must be
// the same in the slices, the panoramic and the panel, and the summary must say the same.
// Pictures land in tests/out/sinus-*.png.
//
//   node tests/sinus.mjs
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { chromium } from '@playwright/test';
import { createServer } from './serve.mjs';

const viewerRoot = fileURLToPath(new URL('..', import.meta.url));
const out = path.resolve(viewerRoot, 'tests/out');
fs.mkdirSync(out, { recursive: true });
const server = createServer({ phantom: path.resolve(viewerRoot, 'dev/phantom_sinus') });
const { base } = await server.start();
let browser;
try {
  browser = await chromium.launch({ channel: 'msedge', headless: true });
} catch {
  browser = await chromium.launch({ headless: true });
}
const context = await browser.newContext({ viewport: { width: 1440, height: 913 } });
await context.grantPermissions(['clipboard-read', 'clipboard-write']).catch(() => {});
const page = await context.newPage();
const logs = [];
page.on('console', (m) => logs.push(`${m.type()}: ${m.text()}`));
page.on('pageerror', (e) => logs.push(`PAGEERROR: ${e.message}`));
let failures = 0;
const check = (name, ok, extra = '') => {
  if (!ok) failures++;
  console.log(`${ok ? 'PASS' : 'FAIL'} ${name}${extra ? `  (${extra})` : ''}`);
};
const GREEN = '#4FB47E';
const AMBER = '#E8A33D';
const RED = '#E8674F';
const GREY = '#9AA4B2';
const NERVE = [[-9, -10, -4], [0, -11, -4], [9, -10, -4]];
const click = (text) => page.evaluate((t) => [...document.querySelectorAll('.panel button')].find((b) => b.textContent === t).click(), text);
const note = () => page.evaluate(() => [...document.querySelectorAll('.plan-implant .pnote')].map((p) => p.textContent).join(' | '));
// A root is marked 4 mm beside the implant: green needs every check to be made.
const put = async (im) => {
  await page.evaluate(([i, right]) => {
    const { state, core } = window.__cbct;
    const list = [{ top: [9, -2, 9.5], diameter: 4, length: 8, jaw: 'upper', tiltAP: 0, tiltLR: 0, ...i }];
    core.crosshair.setToolCenter(list[0].top);
    window.__cbct.set({ plan: { ...state.plan, nerves: { right, left: [] }, roots: [[15, -2, 14]], implants: list, selected: 0 } });
  }, [im, NERVE]);
  await page.waitForTimeout(400);
};
// The colours the implant is drawn in: slices, then the panoramic and its cross-section.
const colours = () => page.evaluate(() => [...new Set([...document.querySelectorAll('svg g.plan text, .pano svg text')].map((t) => t.getAttribute('fill')).filter(Boolean))]);
const colours3d = () => page.evaluate(() => {
  const { core } = window.__cbct;
  const hex = (c) => `#${c.map((x) => Math.round(x * 255).toString(16).padStart(2, '0')).join('')}`.toUpperCase();
  return core.engine.getViewport("threeD").getActors().filter((a) => a.uid.startsWith('cbctPlan')).map((a) => hex(a.actor.getProperty().getColor()));
});

await page.goto(`${base}index.html?debug=1&base=/phantom/&title=Sinus`);
for (let i = 0; i < 80 && !logs.some((l) => l.includes('"type":"full"')); i++) await page.waitForTimeout(250);
await page.waitForTimeout(1500);

const cases = [
  ['room to spare', { length: 8 }, GREEN, /To the sinus or nose floor: 2\.\d mm · keeps the 1 mm gap/],
  ['close', { length: 10 }, AMBER, /To the sinus or nose floor: 0\.\d mm · close: keep 1 mm/],
  ['into the sinus', { length: 13 }, RED, /To the sinus or nose floor: -2\.\d mm · goes into the sinus or nose/],
  ['a sinus full of fluid', { top: [-9, -2, 9.5], length: 13 }, GREY, /To the sinus or nose floor: not checked, no floor found/],
];
for (const [name, im, colour, words] of cases) {
  await put(im);
  const text = await note();
  check(`${name}: words`, words.test(text), text);
  const c = await colours();
  check(`${name}: one colour in the slices`, c.length === 1 && c[0] === colour, c.join());
  const d = await colours3d();
  check(`${name}: same in 3D`, d.includes(colour) && d.filter((x) => [GREEN, AMBER, RED, GREY].includes(x)).length === 1, d.join());
  await page.screenshot({ path: path.join(out, `sinus-${name.replace(/ /g, '-')}.png`) });
}

// Suggest size keeps 1 mm.
await put({ length: 13 });
await click('Suggest size');
await page.waitForTimeout(300);
const text = await note();
check('Suggest size leaves at least 1 mm', /To the sinus or nose floor: [1-9]\.\d mm · keeps the 1 mm gap/.test(text), text);

// Copy summary, with both implants.
await page.evaluate(() => {
  const { state, set } = window.__cbct;
  const im = { diameter: 4, length: 13, jaw: 'upper', tiltAP: 0, tiltLR: 0 };
  set({ plan: { ...state.plan, implants: [{ ...im, top: [9, -2, 9.5] }, { ...im, top: [-9, -2, 9.5] }], selected: 0 } });
});
await click('Copy summary');
await page.waitForTimeout(300);
const copied = await page.evaluate(async () => {
  const box = document.querySelector('.sumbox');
  return box.style.display === 'none' ? navigator.clipboard.readText() : box.value;
});
console.log(copied.replace(/^/gm, '    '));
check('summary says too close and not checked', /sinus or nose floor -2\.\d mm \(goes into the sinus or nose\)/.test(copied) && /sinus or nose floor: not checked, no floor found/.test(copied));

// The panoramic picture, when this scan has an arch.
const st = await page.evaluate(() => window.__cbct.panoState().status);
if (st === 'ready') {
  await page.locator('.vp[data-id=coronal] .vpbtns button[aria-label="Panoramic view"]').click();
  await page.waitForTimeout(600);
  const c = await page.evaluate(() => [...document.querySelectorAll('.pano svg text')].map((t) => t.getAttribute('fill')));
  check('panoramic: red and grey', c.includes(RED) && c.includes(GREY) && !c.includes(GREEN), c.join());
  await page.screenshot({ path: path.join(out, 'sinus-pano.png') });
} else check('panoramic built on this scan', false, st);

const bad = logs.filter((l) => /PAGEERROR|^error:|warning: CBCT/.test(l) && !l.includes('state.json') && !l.includes('404'));
console.log(bad.length ? `console problems:\n${bad.join('\n')}` : 'no console problems');
if (bad.length) failures++;
console.log(failures ? `SINUS: ${failures} FAILED` : 'SINUS: ALL PASS');
await browser.close();
await server.close();
process.exit(failures ? 1 : 0);
