// 3D models panel: save the surface as STL, "Split into parts" with a faked
// app side, and the separate parts when the scan has a parts.json (here a
// made-up one, written to a copy of the scan).
//
//   node tests/parts.mjs [--scan dev/phantom]
// Drawn in software, so the graphics card is left alone.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { chromium } from '@playwright/test';
import { createServer } from './serve.mjs';
import { stlOf } from '../src/stl.js';

const i = process.argv.indexOf('--scan');
const root = fileURLToPath(new URL('..', import.meta.url));
const scan = path.resolve(root, i > 0 ? process.argv[i + 1] : 'dev/phantom');
const out = path.resolve(root, 'tests/out');
fs.mkdirSync(out, { recursive: true });
const copy = fs.mkdtempSync(path.join(os.tmpdir(), 'cbct-parts-'));
fs.cpSync(scan, copy, { recursive: true });
fs.rmSync(path.join(copy, 'state.json'), { force: true });

let failures = 0;
const check = (name, ok, extra = '') => {
  if (!ok) failures++;
  console.log(`${ok ? 'PASS' : 'FAIL'} ${name}${extra ? `  (${extra})` : ''}`);
};
const server = createServer({ phantom: copy });
const { base } = await server.start();
const browser = await chromium.launch({ channel: 'msedge', headless: true, args: ['--use-angle=swiftshader', '--enable-unsafe-swiftshader'] });
const context = await browser.newContext({ viewport: { width: 1440, height: 913 } });
const page = await context.newPage();
// The app's side of the bridge: it only writes down what the page sends.
await page.addInitScript(() => {
  window.__sent = [];
  window.flutter_inappwebview = { callHandler: (name, msg) => window.__sent.push(msg) };
});
const logs = [];
page.on('console', (m) => logs.push(m.text()));
page.on('pageerror', (e) => logs.push(`PAGEERROR ${e.message}`));
const open = async (query = '') => {
  logs.length = 0;
  await page.goto(`${base}index.html?debug=1&base=/phantom/&title=Parts${query}`);
  for (let k = 0; k < 600 && !logs.some((l) => l.includes('"type":"full"')); k++) await page.waitForTimeout(200);
  await page.waitForTimeout(2500);
  await page.evaluate(() => [...document.querySelectorAll('.panel h3')].find((x) => x.textContent === '3D models').closest('section').scrollIntoView({ block: 'center' }));
};
const section = () => page.evaluate(() => [...document.querySelectorAll('.panel .psec')].find((s) => s.querySelector('h3').textContent === '3D models').innerText);
const click = (text) => page.evaluate((t) => [...document.querySelectorAll('.panel button')].find((b) => b.textContent === t).click(), text);
// The "Split into parts" button: null when it is not on screen.
const splitButton = () => page.evaluate(() => {
  const b = document.querySelector('.aibtn');
  return b && b.offsetParent ? { disabled: b.disabled, color: getComputedStyle(b).color } : null;
});
const tell = (s) => page.evaluate((x) => window.CbctViewer.partsState(x), s);
const shot = (name) => page.screenshot({ path: path.join(out, `${name}.png`) });
const debug = () => page.evaluate(() => ({ ...window.__cbct.partsDebug(), opacity: window.__cbct.state.view3d.opacity }));
// Frames the 3D view draws in `ms`.
const framesIn = (ms) => page.evaluate(async (t) => {
  let n = 0;
  const count = () => n++;
  const el = window.__cbct.core.hosts.threeD;
  el.addEventListener('CORNERSTONE_IMAGE_RENDERED', count);
  await new Promise((r) => setTimeout(r, t));
  el.removeEventListener('CORNERSTONE_IMAGE_RENDERED', count);
  return n;
}, ms);

// Made-up boxes, placed around the middle of the scan.
const g = JSON.parse(fs.readFileSync(path.join(copy, 'meta.json'))).geometry;
const mid = [0, 1, 2].map((k) => g.origin[k] + (g.dims[k] * g.spacing[k]) / 2);
const box = (dx, dy, dz, s) => {
  const points = [];
  for (const z of [-s, s]) for (const y of [-s, s]) for (const x of [-s, s]) points.push(mid[0] + dx + x, mid[1] + dy + y, mid[2] + dz + z);
  const quads = [[0, 2, 3, 1], [4, 5, 7, 6], [0, 1, 5, 4], [2, 6, 7, 3], [0, 4, 6, 2], [1, 3, 7, 5]];
  return stlOf([{ points, polys: quads.flatMap(([a, b, c, d]) => [3, a, b, c, 3, a, c, d]) }]);
};
const made = [['t36', 'Tooth 36', 'tooth', -9], ['t46', 'Tooth 46', 'tooth', 9], ['nerve', 'Left nerve canal', 'nerve', 0]];
const writeParts = () => {
  for (const [id, , , x] of made) fs.writeFileSync(path.join(copy, `part_${id}.stl`), Buffer.from(box(x, -6, id === 'nerve' ? -8 : 2, 3.5)));
  fs.writeFileSync(path.join(copy, 'parts.json'), JSON.stringify({ parts: made.map(([id, n, group]) => ({ id, name: n, group, file: `part_${id}.stl` })), missing: ['Upper teeth', 'Nerve canals'] }));
};
const removeParts = () => fs.rmSync(path.join(copy, 'parts.json'), { force: true });

try {
  await open();
  check('says the AI is not connected', (await section()).includes('not connected yet'));
  check('no button without the 3D AI', (await splitButton()) === null);
  await shot('parts-none');
  await click('Save bone as STL');
  await page.waitForTimeout(1500);
  const [name, size] = Object.entries(server.puts).find(([k]) => k.includes('mesh_')) || [];
  const triangles = await page.evaluate(() => window.__cbct.meshStats.triangles);
  check('the surface is written whole', size === 84 + 50 * triangles, `${name} ${size}`);
  check('the app is told', logs.some((l) => l.includes('"type":"mesh"') && l.includes('"what":"Bone"')));

  await open('&ai3d=off');
  check('says where to switch the 3D AI on', (await section()).includes('Turn it on in Settings') && (await splitButton()) === null);

  await open('&ai3d=ready');
  const button = await splitButton();
  check('a violet button when the 3D AI is ready', button && !button.disabled && button.color === 'rgb(185, 140, 234)', JSON.stringify(button));
  await shot('parts-ready');
  await click('Split into parts');
  check('the app is asked', await page.evaluate(() => window.__sent.some((m) => m.type === 'split-parts')));
  check('the button waits for the answer', (await splitButton()).disabled);
  await tell({ state: 'idle' });
  check('a closed question brings the button back', !(await splitButton()).disabled);
  await tell({ state: 'sending' });
  check('sending, with no made-up number', (await section()).includes('Sending the scan…') && !(await section()).includes('%') && (await splitButton()) === null);
  await tell({ state: 'sending', progress: 0.4 });
  await page.waitForTimeout(400);
  check('sending shows what has really gone', (await section()).includes('40%'));
  await shot('parts-sending');
  await tell({ state: 'splitting' });
  await page.waitForTimeout(500);
  check('splitting, with no number', (await section()).includes('Splitting the scan…') && !(await section()).includes('%'));
  await shot('parts-splitting');
  await tell({ state: 'failed', text: 'The AI could not split this scan.' });
  check('a failure in words, with the button back', (await section()).includes('could not split this scan') && !(await splitButton()).disabled && !(await section()).includes('Splitting'));
  await shot('parts-failed');

  await click('Split into parts');
  await tell({ state: 'splitting' });
  check('opacity starts where it was', (await debug()).opacity === 100);
  writeParts();
  // Watch the fade frame by frame from inside the page.
  await page.evaluate(() => {
    window.__seen = [];
    const t0 = performance.now();
    const look = () => {
      const d = window.__cbct.partsDebug();
      if (d.parts.length) window.__seen.push({ o: d.parts.map((p) => p.opacity), s: window.__cbct.state.view3d.opacity });
      if (performance.now() - t0 < 30000 && (d.fading || !d.parts.length)) requestAnimationFrame(look);
    };
    window.CbctViewer.loadParts();
    requestAnimationFrame(look);
  });
  for (let k = 0; k < 150; k++) {
    await page.waitForTimeout(200);
    const d = await debug();
    if (d.parts.length && !d.fading) break;
  }
  const seen = await page.evaluate(() => window.__seen);
  check('parts start unseen', seen.length && seen[0].o.every((o) => o < 0.6), JSON.stringify(seen[0]));
  check('each part follows the one before', seen.every((f) => f.o.every((o, n) => n === 0 || o <= f.o[n - 1] + 1e-6)), `${seen.length} frames`);
  const end = await debug();
  check('they end solid', end.parts.length === 3 && end.parts.every((p) => p.visible && p.opacity === 1), JSON.stringify(end.parts));
  check('the surface ends see-through, and the slider says so', end.opacity === 25 && (await page.evaluate(() => document.querySelector('.panel').innerText.includes('25%'))));
  check('what was not found is said', (await section()).includes('Upper teeth: not found.') && (await section()).includes('Nerve canals: not found. Mark them by hand.'));
  check('the parts are listed', (await section()).includes('Tooth 36') && (await section()).includes('Split by AI') && (await splitButton()) === null && !(await section()).includes('Opening'));
  await page.waitForTimeout(1500);
  check('nothing is drawn at rest', (await framesIn(1000)) === 0);
  await shot('parts-appeared');

  await click('Tooth 46');
  for (let k = 0; k < 50 && (await debug()).fading; k++) await page.waitForTimeout(100);
  check('a part fades out', (await debug()).parts.find((p) => p.id === 't46').visible === false);
  await shot('parts-hidden');
  await click('Tooth 46');
  for (let k = 0; k < 50 && (await debug()).fading; k++) await page.waitForTimeout(100);
  check('and back', (await debug()).parts.find((p) => p.id === 't46').opacity === 1 && (await debug()).parts.find((p) => p.id === 't46').visible);
  await click('Tooth 46');
  await page.waitForTimeout(800);
  for (const k of Object.keys(server.puts)) delete server.puts[k];
  await click('Save as STL');
  await page.waitForTimeout(800);
  check('only the parts shown are saved', Object.entries(server.puts).some(([k, n]) => k.includes('mesh_') && n === 84 + 50 * 12), JSON.stringify(server.puts));
  await click('X-ray');
  await page.waitForTimeout(1800);
  check('no surface to save in the X-ray look', (await section()).includes('Pick a solid look'));
  await shot('parts-xray');

  await open('&ai3d=ready');
  const again = await debug();
  check('parts already there just show, with no animation, the scan surface see-through around them', again.parts.length === 3 && !again.fading && again.parts.every((p) => p.opacity === 1) && again.opacity === 25);
  check('no button when there are parts', (await splitButton()) === null);

  removeParts();
  await open('&ai3d=ready&reduced=1');
  writeParts();
  await page.evaluate(() => window.CbctViewer.loadParts());
  for (let k = 0; k < 100 && !(await debug()).parts.length; k++) await page.waitForTimeout(100);
  const still = await debug();
  check('reduced motion goes straight to the end', !still.fading && still.parts.every((p) => p.opacity === 1) && still.opacity === 25, JSON.stringify(still));
  check('no page errors', !logs.some((l) => l.startsWith('PAGEERROR') || l.includes('CBCT viewer: part')), logs.filter((l) => l.includes('ERROR')).join('; '));
} finally {
  await browser.close();
  await server.close();
  fs.rmSync(copy, { recursive: true, force: true });
}
process.exit(failures ? 1 : 0);
