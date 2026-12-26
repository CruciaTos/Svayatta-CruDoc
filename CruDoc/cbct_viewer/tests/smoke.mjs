// One-shot smoke test of the full CBCT viewer in installed Edge or Chromium,
// against the synthetic phantom (pack format v2).
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { chromium } from '@playwright/test';
import { createServer } from './serve.mjs';

const viewerRoot = fileURLToPath(new URL('..', import.meta.url));
const ROOT = path.resolve(viewerRoot, '../assets/cbct_viewer');
const PHANTOM = path.resolve(viewerRoot, 'dev/phantom');
const outDir = path.resolve(viewerRoot, 'tests/out');
fs.mkdirSync(outDir, { recursive: true });

const staticServer = createServer({ root: ROOT, phantom: PHANTOM });
const puts = staticServer.puts;

const results = [];
const check = (name, ok, detail = '') => results.push({ name, ok: !!ok, detail });

// Implant list, implant warnings and the airway, on a copy of the phantom with
// an air tube of known size in it (radius 3.5 mm, 2 mm between z = 1 and 4).
async function implantsAndAirway(browser) {
  const dir = path.join(outDir, 'phantom_air');
  fs.mkdirSync(dir, { recursive: true });
  for (const f of fs.readdirSync(PHANTOM)) fs.copyFileSync(path.join(PHANTOM, f), path.join(dir, f));
  fs.rmSync(path.join(dir, 'state.json'), { force: true }); // a plan saved by the last run
  const meta = JSON.parse(fs.readFileSync(path.join(dir, 'meta.json'), 'utf8'));
  for (const v of [meta.volumes.full, meta.volumes.preview]) {
    const [nx, ny, nz] = v.dims || meta.geometry.dims;
    const sp = v.spacing || meta.geometry.spacing;
    const o = v.origin || meta.geometry.origin;
    const file = path.join(dir, v.file);
    const b = fs.readFileSync(file);
    const d = new Int16Array(b.buffer, b.byteOffset, b.length / 2);
    for (let k = 0; k < nz; k++) for (let j = 0; j < ny; j++) for (let i = 0; i < nx; i++) {
      const [x, y, z] = [o[0] + i * sp[0], o[1] + j * sp[1], o[2] + k * sp[2]];
      if (Math.abs(z) < 11 && Math.hypot(x, y - 7.5) < (z > 1 && z < 4 ? 2 : 3.5)) d[i + nx * (j + ny * k)] = -1000;
    }
    fs.writeFileSync(file, b);
  }
  const server = createServer({ root: ROOT, phantom: dir });
  const { base } = await server.start();
  const open = async (size, extra = '') => {
    const ctx = await browser.newContext({ viewport: size });
    const page = await ctx.newPage();
    const logs = [], errors = [];
    page.on('console', (m) => (m.type() === 'error' ? errors : logs).push(m.text()));
    page.on('pageerror', (e) => errors.push('pageerror: ' + e.message));
    await page.goto(base + 'index.html?debug=1&base=/phantom/' + extra);
    for (let i = 0; i < 400 && !logs.some((l) => l.includes('"type":"full"')); i++) await page.waitForTimeout(250);
    await page.waitForTimeout(1000);
    return { ctx, page, logs, errors };
  };
  const { ctx, page, logs, errors } = await open({ width: 1440, height: 913 });
  const panel = () => page.locator('.panel').innerText();
  const until = async (test) => {
    for (let i = 0; i < 100; i++) {
      if (await test()) return true;
      await page.waitForTimeout(150);
    }
    return false;
  };
  const centreAt = (p) => page.evaluate((p) => window.__cbct.core.crosshair.setToolCenter(p), p);
  const clickWorld = async (id, p) => {
    const xy = await page.evaluate(([id, p]) => {
      const r = window.__cbct.core.hosts[id].getBoundingClientRect();
      const c = window.__cbct.core.engine.getViewport(id).worldToCanvas(p);
      return [r.left + c[0], r.top + c[1]];
    }, [id, p]);
    await page.mouse.click(...xy);
  };
  const press = (name) => page.locator('.chip', { hasText: new RegExp(`^${name}$`) }).first().click();

  // Implants and the clinic's list
  await centreAt([3.5, -10.5, -1]);
  await press('Add at crosshair');
  check('unknown nerve reads as not checked', await until(async () => (await panel()).includes('To the nerve canal: not checked')));
  check('roots read as not checked', await until(async () => (await panel()).includes('To neighbouring roots: not checked')));
  check('list asked from the app', logs.some((l) => l.includes('"type":"implant-library"')));
  await page.evaluate(() => window.CbctViewer.setLibrary([{ maker: 'Test maker', name: 'Test implant', diameters: [3.5, 4.2], lengths: [8, 11] }]));
  await page.locator('.libpick').selectOption({ label: 'Test maker Test implant' });
  const sizes = await page.evaluate(() => window.__cbct.state.plan.implants[0]);
  check('picking from the list sets name and a listed size', sizes.name === 'Test implant' && sizes.diameter === 4.2 && sizes.length === 11, JSON.stringify(sizes));
  await page.locator('.mylist summary').click();
  await page.locator('.field[aria-label="Maker"]').fill('Other');
  await page.locator('.field[aria-label="Implant name"]').fill('Second');
  await page.locator('.field[aria-label="Diameters in mm"]').fill('3.3, 4.1');
  await page.locator('.field[aria-label="Lengths in mm"]').fill('10, 12');
  await press('Add to list');
  check('adding to the list is sent to the app', await until(async () => logs.some((l) => l.includes('implant-library-save') && l.includes('Second'))));

  // Upper implant next to it: sinus and spacing
  await centreAt([-1, -10.5, 2]);
  await press('Add at crosshair');
  await page.locator('.seg button:text-is("Upper jaw")').click();
  check('spacing between implants is checked', await until(async () => /To implant 1: -?[\d.]+ mm/.test(await panel())));
  check('upper implant has a sinus line', (await panel()).includes('sinus or nose floor'));
  await press('Mark root');
  await clickWorld('axial', await page.evaluate(() => { const t = window.__cbct.state.plan.implants[1].top; const c = window.__cbct.core.crosshair.toolCenter; return [t[0] - 3, t[1], c[2]]; }));
  check('a marked root gives a distance', await until(async () => /To the root you marked: [\d.]+ mm/.test(await panel())));
  await press('Mark root');
  await page.locator('.psec', { hasText: 'Implant plan' }).screenshot({ path: path.join(outDir, 'implant-panel.png') });
  await page.screenshot({ path: path.join(outDir, 'implant-pc.png') });

  // Airway
  await centreAt([0, 7.5, 8]);
  await press('Set top');
  await centreAt([0, 7.5, -8]);
  await press('Set bottom');
  await centreAt([0, 7.5, -3]);
  await press('Click inside');
  await clickWorld('axial', [0, 7.5, -3]);
  check('airway measured', await until(async () => (await panel()).includes('Volume ')), (await panel()).slice(-300));
  const aw = await page.evaluate(() => { const r = window.__cbct.airwayResult(); return { v: r.volumeMm3, a: r.min.mm2, z: r.min.z }; });
  const trueV = Math.PI * (3.5 ** 2 * 13 + 4 * 3);
  check('airway volume and smallest area near the known tube', Math.abs(aw.v - trueV) / trueV < 0.08 && Math.abs(aw.a - 4 * Math.PI) / (4 * Math.PI) < 0.2 && aw.z > 1 && aw.z < 4, JSON.stringify(aw));
  await page.waitForTimeout(1200);
  check('airway drawn on the slices', (await page.locator('.vp[data-id=sagittal] .airway image').count()) === 1);
  await page.screenshot({ path: path.join(outDir, 'airway-pc.png') });
  await page.evaluate(() => navigator.clipboard && (navigator.clipboard.writeText = async (t) => { window.__copied = t; }));
  await press('Copy summary');
  const copied = await page.evaluate(() => window.__copied || document.querySelector('.sumbox').value);
  check('summary names the implant and the airway', copied.includes('Test maker Test implant') && copied.includes('Airway') && copied.includes('Smallest area') && copied.includes('To the root you marked'), copied);

  // Air outside the head: no number
  await press('Click inside');
  await centreAt([16, 0, -3]);
  await clickWorld('axial', [16, 0, -3]);
  check('a leak gives no number', await until(async () => (await panel()).includes('there is no number')));

  // Saved plan comes back
  await press('Click inside');
  await clickWorld('axial', [0, 7.5, -3]);
  await centreAt([0, 7.5, -3]);
  await clickWorld('axial', [0, 7.5, -3]);
  await page.evaluate(() => window.CbctViewer.prepareClose());
  check('plan saved', Object.keys(server.puts).some((k) => k.endsWith('state.json')));
  const saved = await page.evaluate(() => { const p = window.__cbct.state.plan; return { version: 1, plan: { nerves: p.nerves, implants: p.implants, roots: p.roots, airway: { ...p.airway, seed: [0, 7.5, -3] }, later: 'kept' } }; });
  check('no page errors', errors.filter((e) => !/Failed to load resource/.test(e)).length === 0, JSON.stringify(errors.slice(0, 3)));
  await ctx.close();
  fs.writeFileSync(path.join(dir, 'state.json'), JSON.stringify(saved));

  for (const [name, size, extra] of [['tablet', { width: 820, height: 1180 }, ''], ['phone', { width: 390, height: 844 }, ''], ['readonly', { width: 1440, height: 913 }, '&ro=1']]) {
    const v = await open(size, extra);
    for (let i = 0; i < 100 && !(await v.page.evaluate(() => window.__cbct.airwayResult())); i++) await v.page.waitForTimeout(150);
    check(`${name}: saved airway is measured again`, await v.page.evaluate(() => !!window.__cbct.airwayResult()));
    check(`${name}: saved names and unknown fields come back`, await v.page.evaluate(() => window.__cbct.state.plan.implants[0].name === 'Test implant' && window.__cbct.state.plan.later === 'kept'));
    if (!(await v.page.evaluate(() => window.__cbct.state.panelOpen))) await v.page.keyboard.press(']');
    await v.page.evaluate(() => window.__cbct.set({ plan: { selected: 0 } }));
    await v.page.waitForTimeout(600);
    if (name === 'readonly') {
      check('read-only hides editing', await v.page.evaluate(() => ['Add at crosshair', 'Trace', 'Delete', 'Set top', 'Mark root'].every((t) => ![...document.querySelectorAll('.chip')].some((b) => b.textContent === t && b.offsetParent))));
    }
    await v.page.locator('.psec', { hasText: 'Implant plan' }).scrollIntoViewIfNeeded();
    await v.page.screenshot({ path: path.join(outDir, `airway-${name}.png`) });
    await v.ctx.close();
  }
  await server.close();
}

(async () => {
  const { base } = await staticServer.start();

  // CBCT_SOFTWARE=1 draws without the graphics card (when it is busy).
  const args = process.env.CBCT_SOFTWARE ? ['--use-angle=swiftshader', '--enable-unsafe-swiftshader'] : [];
  let browser;
  let browserName = 'msedge';
  try {
    browser = await chromium.launch({ channel: 'msedge', headless: true, args });
  } catch (err) {
    browserName = 'chromium';
    browser = await chromium.launch({ headless: true, args });
  }
  console.log(`Smoke test running with: ${browserName}`);

  const ctx = await browser.newContext({ viewport: { width: 1440, height: 913 }, acceptDownloads: true });
  const page = await ctx.newPage();
  const logs = [], errors = [], notFound = [];
  page.on('response', (r) => { if (r.status() === 404) notFound.push(r.url()); });
  page.on('console', (m) => (m.type() === 'error' ? errors : logs).push(m.type() + ': ' + m.text()));
  page.on('pageerror', (e) => errors.push('pageerror: ' + (e.stack || e.message).split('\n').slice(0, 5).join(' | ')));
  await page.addInitScript(() => {
    window.__csp = [];
    document.addEventListener('securitypolicyviolation', (e) => window.__csp.push(e.violatedDirective + ' ' + e.blockedURI));
  });

  const t0 = Date.now();
  await page.goto(base + 'index.html?debug=1&base=/phantom/&first=1&badge=Anonymized&title=Test%20Phantom&chip=' + encodeURIComponent('CBCT · TEST PHANTOM · 09 Nov 2026 · 38 × 38 × 38 mm'));
  const waitFor = async (needle, ms = 60000) => {
    for (let i = 0; i < ms / 250; i++) {
      if (logs.some((l) => l.includes(needle))) return true;
      if (errors.some((e) => !/Failed to load resource/.test(e))) return false;
      await page.waitForTimeout(250);
    }
    return false;
  };

  const shown = await waitFor('"type":"shown"');
  const preview = await waitFor('"type":"preview"');
  const full = await waitFor('"type":"full"');
  check('messages shown, preview, full', shown && preview && full, `${Date.now() - t0} ms`);
  console.log('messages:', logs.filter((l) => l.includes('[cbct->flutter]')).map((l) => l.replace('log: [cbct->flutter] ', '')).join('  '));
  await page.waitForTimeout(1200); // solidify + fades
  await page.screenshot({ path: path.join(outDir, 'v2-1-open.png') });

  const $ = (sel) => page.locator(sel);
  const text = (sel) => page.locator(sel).first().innerText();
  const val = (sel) => page.locator(sel).first().inputValue();

  // Overlays
  const letters = await page.evaluate(() => ['top', 'bottom', 'left', 'right'].map((p) => document.querySelector('.vp[data-id=axial] .lt.' + p).textContent).join(','));
  check('axial letters A,P,R,L', letters === 'A,P,R,L', letters);
  const covOk = await page.evaluate(() => ['coronal', 'sagittal'].map((id) => ['top', 'bottom', 'left', 'right'].map((p) => document.querySelector(`.vp[data-id=${id}] .lt.${p}`).textContent).join(',')).join(' | '));
  check('coronal S,I,R,L | sagittal S,I,A,P', covOk === 'S,I,R,L | S,I,A,P', covOk);
  const info = await text('.vp[data-id=axial] .vpinfo');
  check('info overlay slice + W/L + zoom', /Slice \d+ \/ 96 · [\d.]+ mm/.test(info) && /W 3600\s+L 1200 · 1\.00×/.test(info), info.replace(/\n/g, ' / '));
  check('scale bar', /^\d+ mm$/.test(await text('.vp[data-id=axial] .scale .lbl')), await text('.vp[data-id=axial] .scale .lbl'));
  const gizmoN = await page.evaluate(() => document.querySelector('.gizmo').children.length);
  check('3D gizmo drawn', gizmoN >= 12, 'children=' + gizmoN);
  const planes = await page.evaluate(() => document.querySelector('.vp[data-id=threeD] .ov').querySelectorAll('polygon').length);
  check('3D plane outlines (3)', planes === 3, 'polygons=' + planes);
  check('posters faded out', await page.evaluate(() => [...document.querySelectorAll('.poster')].every((p) => getComputedStyle(p).display === 'none')));

  // Histogram painted
  const histPixels = await page.evaluate(() => { const c = document.querySelector('.histcv'); const d = c.getContext('2d').getImageData(0, 0, c.width, c.height).data; let n = 0; for (let i = 3; i < d.length; i += 4) if (d[i] > 0) n++; return n; });
  check('histogram drawn', histPixels > 500, 'pixels=' + histPixels);

  // Panel: level/width, presets, invert
  check('level/width boxes', (await val('.prow:has(label:text-is("Level")) input.num')) === '1200' && (await val('.prow:has(label:text-is("Width")) input.num')) === '3600');
  await $('.chip:has-text("Teeth")').first().click();
  check('Teeth preset', (await val('.prow:has(label:text-is("Width")) input.num')) === '4800', await val('.prow:has(label:text-is("Width")) input.num'));
  await $('.toggle').click();
  check('invert toggle', await $('.toggle').evaluate((b) => b.classList.contains('on')));
  await page.keyboard.press('r');
  await page.waitForTimeout(300);
  check('R resets window and invert', (await val('.prow:has(label:text-is("Width")) input.num')) === '3600' && !(await $('.toggle').evaluate((b) => b.classList.contains('on'))));

  // Slab
  await $('.seg button:text-is("MIP")').first().click();
  check('MIP sets 5 mm', (await val('.numwrap input')) === '5', await val('.numwrap input'));
  await $('.numwrap input').fill('0');
  await page.keyboard.press('Enter');
  check('0 mm forces Thin', await $('.seg button:text-is("Thin")').evaluate((b) => b.classList.contains('on')));

  // 3D controls
  await $('.chip:has-text("Skin + bone")').click();
  await page.locator('.seg button:text-is("Axial")').click();
  check('3D label', (await text('.vp[data-id=threeD] .pill small')).includes('cut axial'), await text('.vp[data-id=threeD] .pill small'));
  await page.screenshot({ path: path.join(outDir, 'v2-2-skin-cut.png') });
  await $('.chip:has-text("X-ray")').click();
  await page.waitForTimeout(300);
  await page.screenshot({ path: path.join(outDir, 'v2-3-xray.png') });
  await $('.chip:has-text("Bone")').nth(1).click(); // 3D bone (second Bone chip)
  await page.locator('.seg button:text-is("Off")').click();

  // A6: new look "Teeth in bone", Smooth slider, gizmo letter click
  const teethInBoneChip = await page.locator('.chips .chip').evaluateAll((chips) =>
    chips.some((c) => c.textContent.trim() === 'Teeth in bone'));
  check('3D chip row contains "Teeth in bone"', teethInBoneChip);
  await $('.chip:has-text("Teeth in bone")').first().click();
  await page.waitForTimeout(200);
  check('"Teeth in bone" chip sets 3D label', (await text('.vp[data-id=threeD] .pill small')).includes('Teeth in bone'), await text('.vp[data-id=threeD] .pill small'));

  const smoothRow = await page.locator('.prow:has(label:text-is("Smooth"))').count();
  check('Smooth slider row exists', smoothRow > 0);

  const implantPlanSec = await page.locator('.psec h3', { hasText: 'Implant plan' }).count();
  check('panel section "Implant plan" exists', implantPlanSec > 0);
  const foundAutoSec = await page.locator('.psec h3', { hasText: 'Found automatically' }).count();
  check('panel section "Found automatically" exists', foundAutoSec > 0);

  // Click a gizmo circle (force: true because it may be small / covered) and wait
  // up to 1500 ms for viewPlaneNormal to change.
  const vpnBefore = await page.evaluate(() => {
    const cam = window.__cbct.core.engine.getViewport('threeD').getCamera();
    return [...cam.viewPlaneNormal];
  });
  await page.locator('.gizmo circle').first().click({ force: true });
  let vpnChanged = false;
  for (let i = 0; i < 15; i++) {
    await page.waitForTimeout(100);
    const vpnAfter = await page.evaluate(() => {
      const cam = window.__cbct.core.engine.getViewport('threeD').getCamera();
      return [...cam.viewPlaneNormal];
    });
    if (vpnAfter.some((v, j) => Math.abs(v - vpnBefore[j]) > 0.01)) {
      vpnChanged = true;
      break;
    }
  }
  check('gizmo circle click changes viewPlaneNormal within 1.5 s', vpnChanged);

  // Status readout
  const ax = await page.locator('.vp[data-id=axial]').boundingBox();
  await page.mouse.move(ax.x + ax.width * 0.4, ax.y + ax.height * 0.45);
  await page.mouse.move(ax.x + ax.width * 0.5, ax.y + ax.height * 0.5);
  await page.waitForTimeout(300);
  const readout = await text('.readout');
  check('status readout', /Axial\s+x [\d.]+\s+y [\d.]+\s+z [\d.]+ mm\s+·\s+value -?\d+/.test(readout), readout);

  // Tools
  await page.keyboard.press('l');
  check('L selects Length', await $('.tbtn[title^="Length"]').evaluate((b) => b.classList.contains('on')));
  await page.mouse.move(ax.x + 200, ax.y + 200);
  await page.mouse.down(); await page.mouse.move(ax.x + 320, ax.y + 260, { steps: 6 }); await page.mouse.up();
  await page.waitForTimeout(300);
  await page.mouse.move(ax.x + 330, ax.y + 270);
  await page.evaluate(() => window.__cbct.core.engine.renderViewports(['axial']));
  await page.waitForTimeout(500);
  const measured = await page.evaluate(() => /mm/.test(document.querySelector('.vp[data-id=axial] .svg-layer')?.textContent || ''));
  check('length measurement drawn', measured, await page.evaluate(() => { const l = document.querySelector('.vp[data-id=axial] .svg-layer'); return l ? 'svg-layer html ' + l.innerHTML.length + ' text=' + l.textContent.slice(0, 60) : 'no svg-layer'; }));
  await page.keyboard.press('c');

  // Scroll: wheel, arrows, shift+wheel
  const idxOf = async () => /Slice (\d+)/.exec(await text('.vp[data-id=axial] .vpinfo'))[1];
  await page.waitForTimeout(400);
  const before = Number(await idxOf());
  await page.mouse.move(ax.x + ax.width / 2, ax.y + ax.height / 2);
  await page.keyboard.press('ArrowUp'); await page.waitForTimeout(250);
  const afterArrow = Number(await idxOf());
  await page.keyboard.press('PageDown'); await page.waitForTimeout(250);
  const afterPage = Number(await idxOf());
  check('arrows and PageDown scroll', afterArrow === before + 1 && afterPage === afterArrow - 10, `${before} -> ${afterArrow} -> ${afterPage}`);

  // Click-to-place on 3D
  const v3 = await page.locator('.vp[data-id=threeD]').boundingBox();
  const centreBefore = await text('.vp[data-id=coronal] .vpinfo');
  await page.mouse.click(v3.x + v3.width * 0.5, v3.y + v3.height * 0.5);
  await page.waitForTimeout(400);
  console.log('coronal info before/after 3D click:', centreBefore.replace(/\n/g, ' / '), '=>', (await text('.vp[data-id=coronal] .vpinfo')).replace(/\n/g, ' / '));

  // Layouts, help, overlays
  await page.locator('.tbtn[title^="One large"]').click();
  await page.waitForTimeout(300);
  const sizes = await page.evaluate(() => [...document.querySelectorAll('.vp')].map((v) => v.dataset.id + ':' + Math.round(v.getBoundingClientRect().width)).join(' '));
  check('1+3 layout', /axial:\d{3,4}/.test(sizes) && sizes.includes('threeD:'), sizes);
  await page.keyboard.press('?');
  check('help opens', await page.evaluate(() => document.querySelector('.help').classList.contains('open')));
  await page.keyboard.press('Escape'); await page.keyboard.press('Escape');
  await page.keyboard.press('h');
  check('H hides overlays', await page.evaluate(() => document.getElementById('app').classList.contains('no-overlay')));
  await page.keyboard.press('h');
  await page.keyboard.press(']');
  await page.waitForTimeout(300);
  check('] closes the panel', (await page.evaluate(() => document.querySelector('.main').dataset.panel)) === 'closed');
  await page.keyboard.press(']');
  await page.screenshot({ path: path.join(outDir, 'v2-4-final.png') });

  // Snapshot goes to the loopback server
  await page.keyboard.press('s');
  // The server writes a PUT down once all of it is in; wait for that.
  const putsUntil = async (done) => {
    for (let i = 0; i < 150 && !done(Object.keys(puts)); i++) await page.waitForTimeout(100);
  };
  await putsUntil((keys) => keys.some((k) => /snap_\d+\.png$/.test(k)));
  check('snapshot PUT', Object.keys(puts).some((k) => /snap_\d+\.png$/.test(k)), JSON.stringify(puts));

  // Close: posters + state saved
  await page.locator('.back').click();
  await putsUntil((keys) => keys.filter((k) => /poster_|state\.json/.test(k)).length >= 5);
  for (let i = 0; i < 150 && !logs.some((l) => l.includes('"type":"close"')); i++) await page.waitForTimeout(100);
  check('close saved state + 4 posters', Object.keys(puts).filter((k) => /poster_|state\.json/.test(k)).length >= 5, Object.keys(puts).join(' '));
  check('close message posted', logs.some((l) => l.includes('"type":"close"')));

  const csp = await page.evaluate(() => window.__csp);
  check('no CSP violations', csp.length === 0, JSON.stringify(csp));
  check('no console errors (missing state.json and parts.json aside)', errors.filter((e) => !/Failed to load resource/.test(e)).length === 0 && notFound.every((u) => /(state|parts)\.json$/.test(u)), JSON.stringify({ errors: errors.slice(0, 5), notFound }));

  await implantsAndAirway(browser);

  for (const r of results) console.log((r.ok ? 'PASS ' : 'FAIL ') + r.name + (r.detail && !r.ok ? '  -> ' + r.detail : r.ok && r.detail ? '  (' + r.detail + ')' : ''));
  const allPassed = results.every((r) => r.ok);
  console.log(allPassed ? 'ALL PASS' : 'SOME FAILED');

  await browser.close();
  await staticServer.close();
  process.exit(allPassed ? 0 : 1);
})().catch(async (e) => {
  console.error('SCRIPT ERROR', e);
  await staticServer.close().catch(() => {});
  process.exit(2);
});

