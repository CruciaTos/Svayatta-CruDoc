// Side panel check with the scrollbar showing, as on Windows (the test browser hides it unless
// told otherwise): nothing in the panel may sit under the scrollbar, and an implant's sizes
// stay on one line. Pictures land in tests/out/panel-*.png.
//
//   node tests/panel.mjs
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
const options = { headless: true, ignoreDefaultArgs: ['--hide-scrollbars'] };
let browser;
try {
  browser = await chromium.launch({ channel: 'msedge', ...options });
} catch {
  browser = await chromium.launch(options);
}
let failures = 0;
const check = (name, ok, extra = '') => {
  if (!ok) failures++;
  console.log(`${ok ? 'PASS' : 'FAIL'} ${name}${extra ? `  (${extra})` : ''}`);
};
const page = await browser.newPage({ viewport: { width: 1440, height: 913 } });
const logs = [];
page.on('console', (m) => logs.push(m.text()));
await page.goto(`${base}index.html?debug=1&base=/phantom/&title=Panel`);
for (let i = 0; i < 80 && !logs.some((l) => l.includes('"type":"full"')); i++) await page.waitForTimeout(250);

for (const [width, height] of [[1440, 913], [1266, 682], [820, 1180]]) {
  await page.setViewportSize({ width, height });
  await page.evaluate(() => {
    const { state, set } = window.__cbct;
    const im = { top: [9, -2, 9.5], diameter: 4.5, length: 10, jaw: 'upper', tiltAP: -15, tiltLR: -15 };
    set({ plan: { ...state.plan, implants: [im], selected: 0 } });
    if (document.querySelector('.main').dataset.panel === 'closed') set({ panel: true });
  });
  await page.waitForTimeout(500);
  const r = await page.evaluate(() => {
    const panel = document.querySelector('.panel');
    const right = panel.getBoundingClientRect().left + panel.clientLeft + panel.clientWidth;
    const shown = [...panel.querySelectorAll('.pin *')].filter((e) => e.getClientRects().length);
    const text = (e) => (e.getAttribute('aria-label') || e.textContent || e.className || e.tagName).trim().slice(0, 24);
    const vals = [...panel.querySelectorAll('.plan-implant .val')];
    return {
      bar: panel.offsetWidth - panel.clientWidth - panel.clientLeft,
      under: shown.filter((e) => e.getBoundingClientRect().right > right + 0.5).map(text),
      vals: vals.map((v) => v.textContent),
      wrapped: vals.filter((v) => { const n = document.createRange(); n.selectNodeContents(v); return new Set([...n.getClientRects()].map((q) => Math.round(q.top))).size > 1; }).map(text),
      spill: vals.filter((v) => v.scrollWidth > v.clientWidth + 0.5).map(text),
    };
  });
  const at = `${width} x ${height}`;
  check(`${at}: the scrollbar shows`, r.bar > 0, `${r.bar} px`);
  check(`${at}: nothing under the scrollbar`, r.under.length === 0, [...new Set(r.under)].slice(0, 6).join(' | '));
  check(`${at}: implant sizes on one line`, r.vals.length === 4 && !r.wrapped.length && !r.spill.length, r.vals.join(', '));
  await page.evaluate(() => document.querySelector('.plan-implant').scrollIntoView({ block: 'center' }));
  await page.waitForTimeout(200);
  await page.screenshot({ path: path.join(out, `panel-${width}.png`) });
}
console.log(failures ? `PANEL: ${failures} FAILED` : 'PANEL: ALL PASS');
await browser.close();
await server.close();
process.exit(failures ? 1 : 0);
