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
  await page.getByLabel('Implant from your list').selectOption({ label: 'Test maker Test implant' });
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
  check('airway shown in 3D', await until(() => page.evaluate(() => window.__cbct.core.engine.getViewport('threeD').getActors().some((a) => a.uid.startsWith('cbctAirway')))));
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
  check('leak drops 3D airway mesh', await until(() => page.evaluate(() => !window.__cbct.core.engine.getViewport('threeD').getActors().some((a) => a.uid.startsWith('cbctAirway')))));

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
    check(`${name}: no page errors`, v.errors.filter((e) => !/Failed to load resource/.test(e)).length === 0, JSON.stringify(v.errors.slice(0, 3)));
    await v.page.locator('.psec', { hasText: 'Implant plan' }).scrollIntoViewIfNeeded();
    await v.page.screenshot({ path: path.join(outDir, `airway-${name}.png`) });
    await v.ctx.close();
  }
  await server.close();
}

// Mouth scan join: open a patient STL, place 4 matching points on the scan and
// CBCT, verify rigid fit, 3D actor, slice contours, show/hide, undo/clear,
// persistence, read-only, and missing-file handling.
async function mouthScanJoin(browser) {
  const dir = path.join(outDir, 'phantom_join');
  fs.mkdirSync(dir, { recursive: true });
  for (const f of fs.readdirSync(PHANTOM)) fs.copyFileSync(path.join(PHANTOM, f), path.join(dir, f));
  fs.rmSync(path.join(dir, 'state.json'), { force: true });

  // Write a synthetic binary STL arch (dimensions in mm around origin).
  const nu = 48, nv = 12;
  const pts = [], faces = [];
  for (let i = 0; i < nu; i++) {
    const t = -1.1 + (i / (nu - 1)) * 2.2;
    const cx = 14 * Math.sin(t), cy = -11 * Math.cos(t);
    const dx = 14 * Math.cos(t), dy = 11 * Math.sin(t);
    const dl = Math.hypot(dx, dy);
    const sx = -dy / dl, sy = dx / dl;
    for (let j = 0; j < nv; j++) {
      const a = (j / nv) * Math.PI * 2;
      pts.push([cx + sx * Math.cos(a) * 3, cy + sy * Math.cos(a) * 3, Math.sin(a) * 3]);
    }
  }
  for (let i = 0; i < nu - 1; i++) {
    for (let j = 0; j < nv; j++) {
      const j2 = (j + 1) % nv;
      const a = i * nv + j, b = i * nv + j2, c = (i + 1) * nv + j2, d = (i + 1) * nv + j;
      faces.push([a, b, c], [a, c, d]);
    }
  }
  const stl = Buffer.alloc(84 + faces.length * 50);
  stl.write('CruDoc smoke mouth scan', 0, 'ascii');
  stl.writeUInt32LE(faces.length, 80);
  let off = 84;
  for (const f of faces) {
    off += 12;
    for (const v of f) {
      for (let k = 0; k < 3; k++) {
        stl.writeFloatLE(pts[v][k], off);
        off += 4;
      }
    }
    off += 2;
  }
  fs.writeFileSync(path.join(dir, 'mouth.stl'), stl);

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
    await page.waitForTimeout(800);
    return { ctx, page, logs, errors };
  };
  const until = async (test) => {
    for (let i = 0; i < 100; i++) {
      if (await test()) return true;
      await page.waitForTimeout(150);
    }
    return false;
  };

  const { ctx, page, logs, errors } = await open({ width: 1440, height: 913 });
  const joinSec = page.locator('.psec:not(.guide)', { hasText: 'Mouth scan' });
  await joinSec.scrollIntoViewIfNeeded();
  check('mouth scan section exists', (await joinSec.count()) === 1);
  check('mouth-scans requested on init', logs.some((l) => l.includes('"type":"mouth-scans"')));

  await page.evaluate((sz) => window.CbctViewer.setMouthScans({
    available: true,
    linked: true,
    files: [{ id: 'ms_1', name: 'mouth.stl', sizeBytes: sz }],
  }), stl.length);
  await joinSec.locator('select.libpick').selectOption('ms_1');
  check('mouth-scan-open requested', await until(async () => logs.some((l) => l.includes('"type":"mouth-scan-open"') && l.includes('ms_1'))));

  await page.evaluate(() => window.CbctViewer.setMouthScanFile({
    fileId: 'ms_1',
    name: 'mouth.stl',
    url: '/phantom/mouth.stl',
  }));
  check('mouth scan parsed in worker', await until(() => page.evaluate(() => !!window.__cbct.joinDebug().loaded)));

  // Click Top look on the preview, then click 4 spread points on the arch.
  await joinSec.locator('.scanbtn', { hasText: 'Top' }).click();
  await page.waitForTimeout(250);
  const sb = await joinSec.locator('.scanstage').boundingBox();
  // Down each column until a click lands on the arch. The first three stay well
  // spread when the last is undone below.
  const picked = () => page.evaluate(() => window.__cbct.joinDebug().points.length);
  for (const fx of [0.15, 0.85, 0.5, 0.7]) {
    const had = await picked();
    for (let fy = 0.3; fy < 0.85 && (await picked()) === had; fy += 0.02) {
      await page.mouse.click(sb.x + sb.width * fx, sb.y + sb.height * fy);
      await page.waitForTimeout(100);
    }
  }
  const scanPts = await page.evaluate(() => window.__cbct.joinDebug().points.map((p) => p.scan));
  check('4 scan points clicked on preview', scanPts.length === 4 && scanPts.every(Boolean), JSON.stringify(scanPts));

  // Place 4 matching CBCT points (known 20-deg Z rotation + [0, -6, 0] translation) on the axial slice.
  const ang = 0.35;
  const c = Math.cos(ang), s = Math.sin(ang);
  const cbctTargets = scanPts.map((p) => [c * p[0] - s * p[1], s * p[0] + c * p[1] - 6, p[2]]);
  for (const pt of cbctTargets) {
    await page.evaluate((p) => window.__cbct.core.crosshair.setToolCenter(p), pt);
    await page.waitForTimeout(80);
    const xy = await page.evaluate((p) => {
      const r = window.__cbct.core.hosts.axial.getBoundingClientRect();
      const q = window.__cbct.core.engine.getViewport('axial').worldToCanvas(p);
      return [r.left + q[0], r.top + q[1]];
    }, pt);
    await page.mouse.click(...xy);
    await page.waitForTimeout(100);
  }

  check('rigid fit computed with gap readout', await until(async () => /Average gap: [\d.]+ mm · Largest: [\d.]+ mm/.test(await joinSec.innerText())));
  const jDbg = await page.evaluate(() => window.__cbct.joinDebug());
  check('rigid fit gap near zero', jDbg.fitResult && jDbg.fitResult.ok && jDbg.fitResult.maxGap < 0.5, JSON.stringify(jDbg.fitResult));
  check('mouth scan 3D actor added', await until(() => page.evaluate(() => window.__cbct.core.engine.getViewport('threeD').getActors().some((a) => a.uid.startsWith('cbctMouthScan')))));
  check('mouth scan slice contour drawn', await until(async () => (await page.locator('.vp[data-id=axial] .mouthscan path').count()) === 1));

  // Show/hide toggle
  await joinSec.locator('.chip', { hasText: 'Showing scan' }).click();
  await page.waitForTimeout(200);
  check('hide hides 3D actor and slice contour', await page.evaluate(() => !window.__cbct.joinDebug().actorVisible) && (await page.locator('.vp[data-id=axial] .mouthscan path').count()) === 0);
  await joinSec.locator('.chip', { hasText: 'Scan hidden' }).click();
  await page.waitForTimeout(200);
  check('show restores 3D actor and slice contour', await page.evaluate(() => window.__cbct.joinDebug().actorVisible) && (await page.locator('.vp[data-id=axial] .mouthscan path').count()) === 1);

  await page.screenshot({ path: path.join(outDir, 'join-pc.png') });

  // Undo last point, then redo by clicking again, and verify saved state.
  await joinSec.locator('.chip', { hasText: 'Undo' }).click();
  await page.waitForTimeout(150);
  check('undo removes last point', (await page.evaluate(() => window.__cbct.joinDebug().points.filter((p) => p.cbct).length)) === 3);

  await page.evaluate(() => window.CbctViewer.prepareClose());
  check('join plan saved to state.json', Object.keys(server.puts).some((k) => k.endsWith('state.json')));
  const savedState = await page.evaluate(() => {
    const { side, selected, follow, ...p } = window.__cbct.state.plan;
    return { version: 1, plan: p };
  });
  check('no join page errors', errors.filter((e) => !/Failed to load resource/.test(e)).length === 0, JSON.stringify(errors.slice(0, 3)));
  await ctx.close();

  fs.writeFileSync(path.join(dir, 'state.json'), JSON.stringify(savedState));
  for (const [name, size, extra] of [['tablet', { width: 820, height: 1180 }, ''], ['phone', { width: 390, height: 844 }, ''], ['readonly', { width: 1440, height: 913 }, '&ro=1']]) {
    const v = await open(size, extra);
    await v.page.evaluate(() => window.CbctViewer.setMouthScans({
      available: true,
      linked: true,
      files: [{ id: 'ms_1', name: 'mouth.stl', sizeBytes: 100 }],
    }));
    await v.page.evaluate(() => window.CbctViewer.setMouthScanFile({
      fileId: 'ms_1',
      name: 'mouth.stl',
      url: '/phantom/mouth.stl',
    }));
    for (let i = 0; i < 80 && !(await v.page.evaluate(() => !!window.__cbct.joinDebug().loaded)); i++) await v.page.waitForTimeout(150);
    await v.page.waitForTimeout(400);
    check(`${name}: saved mouth scan reloads in 3D`, await v.page.evaluate(() => window.__cbct.core.engine.getViewport('threeD').getActors().some((a) => a.uid.startsWith('cbctMouthScan'))));
    if (name === 'readonly') {
      check('readonly hides mouth scan editing', await v.page.evaluate(() => ['Pick points', 'Clear points', 'Remove scan'].every((t) => ![...document.querySelectorAll('.chip')].some((b) => b.textContent === t && b.offsetParent))));
      await v.page.evaluate(() => window.CbctViewer.setMouthScanFile({ fileId: 'ms_1', error: 'This mouth scan file is missing.' }));
      await v.page.waitForTimeout(150);
      check('missing mouth scan file shows plain message', (await v.page.locator('.psec:not(.guide)', { hasText: 'Mouth scan' }).innerText()).includes('missing'));
    }
    if (!(await v.page.evaluate(() => window.__cbct.state.panelOpen))) await v.page.keyboard.press(']');
    await v.page.locator('.psec:not(.guide)', { hasText: 'Mouth scan' }).scrollIntoViewIfNeeded();
    await v.page.waitForTimeout(300);
    await v.page.screenshot({ path: path.join(outDir, `join-${name}.png`) });
    check(`${name}: no join page errors`, v.errors.filter((e) => !/Failed to load resource/.test(e)).length === 0, JSON.stringify(v.errors.slice(0, 3)));
    await v.ctx.close();
  }
  await server.close();
}

// Ortho pictures (side & front leveled projections) and Jaw joints (TMJ) side-by-side
// reslicing, coverage note, read-only guards, and persistence.
async function orthoAndTmj(browser) {
  const dir = path.join(outDir, 'phantom_ortho');
  fs.mkdirSync(dir, { recursive: true });
  for (const f of fs.readdirSync(PHANTOM)) fs.copyFileSync(path.join(PHANTOM, f), path.join(dir, f));
  fs.rmSync(path.join(dir, 'state.json'), { force: true });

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
    await page.waitForTimeout(800);
    return { ctx, page, logs, errors };
  };
  const until = async (test) => {
    for (let i = 0; i < 100; i++) {
      if (await test()) return true;
      await page.waitForTimeout(150);
    }
    return false;
  };
  const clickWorld = async (page, id, p) => {
    const xy = await page.evaluate(([id, p]) => {
      const r = window.__cbct.core.hosts[id].getBoundingClientRect();
      const c = window.__cbct.core.engine.getViewport(id).worldToCanvas(p);
      return [r.left + c[0], r.top + c[1]];
    }, [id, p]);
    await page.mouse.click(...xy);
  };

  const { ctx, page, logs, errors } = await open({ width: 1440, height: 913 });
  const orthoSec = page.locator('.psec', { hasText: 'Ortho pictures' });
  const tmjSec = page.locator('.psec', { hasText: 'Jaw joints (TMJ)' });
  check('ortho section exists', (await orthoSec.count()) === 1);
  check('tmj section exists', (await tmjSec.count()) === 1);

  await orthoSec.scrollIntoViewIfNeeded();
  check('ortho live previews and partial-scan warning appear', await until(async () =>
    page.evaluate(() => {
      const d = window.__cbct.orthoDebug();
      return d && d.allowed && d.previews.side && d.previews.front && d.coverage && d.coverage.partial;
    })));

  await page.evaluate(() => window.__cbct.set({ plan: { ortho: { roll: 5, pitch: -3, yaw: 4 } } }));
  await page.waitForTimeout(200);
  check('ortho leveling updates state', await page.evaluate(() => {
    const l = window.__cbct.orthoDebug().level;
    return l.roll === 5 && l.pitch === -3 && l.yaw === 4;
  }));

  await orthoSec.locator('.chip', { hasText: 'Open side ceph' }).click();
  check('open side ceph puts PNG and posts ortho-ceph', await until(async () =>
    logs.some((l) => l.includes('"type":"ortho-ceph"') && l.includes('"viewKind":"side"'))));
  await page.waitForTimeout(100);
  await orthoSec.locator('.chip', { hasText: 'Open front ceph' }).click();
  check('open front ceph posts ortho-ceph', await until(async () =>
    logs.some((l) => l.includes('"type":"ortho-ceph"') && l.includes('"viewKind":"front"'))));
  check('ortho ceph PUTs written to loopback server', Object.keys(server.puts).some((k) => /snap_\d+\.png$/.test(k)));

  // Jaw joints (TMJ): pick right & left condyles, open side-by-side, save snapshot.
  await tmjSec.scrollIntoViewIfNeeded();
  await tmjSec.locator('.chip', { hasText: 'Pick right' }).click();
  await clickWorld(page, 'axial', [-8, 2, 0]);
  if (!(await tmjSec.locator('.chip', { hasText: 'Pick left' }).evaluate((b) => b.classList.contains('on')))) {
    await tmjSec.locator('.chip', { hasText: 'Pick left' }).click();
  }
  await clickWorld(page, 'axial', [8, 2, 0]);
  check('right & left condyles picked', await until(async () =>
    page.evaluate(() => {
      const t = window.__cbct.tmjDebug().tmj;
      return Array.isArray(t.right) && Array.isArray(t.left);
    })));
  await tmjSec.locator('.chip', { hasText: 'Side by side' }).click();
  check('tmj side by side overlay opens with 4 slices', await until(async () =>
    page.evaluate(() => {
      const v = document.querySelector('.tmj-view');
      const cvs = [...document.querySelectorAll('.tmj-cv')];
      return v && getComputedStyle(v).display !== 'none' && cvs.length === 4 && cvs.every((c) => c.width > 0);
    })));
  check('tmj 10 mm bar is 10 mm long on the picture', await page.evaluate(() =>
    [...document.querySelectorAll('.tmj-cell')].every((c) => {
      const cv = c.querySelector('.tmj-cv').getBoundingClientRect();
      const bar = c.querySelector('.scale .bar').getBoundingClientRect();
      return Math.abs(bar.width - (Math.min(cv.width, cv.height) * 10) / 36) < 1.5;
    })));
  await page.locator('.tmj-view .chip', { hasText: 'Save picture' }).click();
  check('tmj save picture posts tmj snapshot', await until(async () =>
    logs.some((l) => l.includes('"type":"snapshot"') && l.includes('"view":"tmj"'))));
  await page.screenshot({ path: path.join(outDir, 'ortho-tmj-pc.png') });
  await page.locator('.tmj-view .chip', { hasText: 'Close' }).click();

  await page.evaluate(() => window.CbctViewer.prepareClose());
  const savedState = await page.evaluate(() => ({
    version: 1,
    plan: { ...window.__cbct.state.plan, customOrtho: 'kept' },
  }));
  check('no ortho/tmj page errors', errors.filter((e) => !/Failed to load resource/.test(e)).length === 0, JSON.stringify(errors.slice(0, 3)));
  await ctx.close();

  fs.writeFileSync(path.join(dir, 'state.json'), JSON.stringify(savedState));
  const ro = await open({ width: 1440, height: 913 }, '&ro=1');
  check('saved ortho & tmj restore in read-only with unknown keys', await ro.page.evaluate(() => {
    const o = window.__cbct.orthoDebug().level;
    const t = window.__cbct.tmjDebug().tmj;
    return o.roll === 5 && !!t.right && !!t.left && window.__cbct.state.plan.customOrtho === 'kept';
  }));
  check('read-only hides ortho & tmj edits but keeps TMJ side by side', await ro.page.evaluate(() => {
    const hiddenBtns = ['Open side ceph', 'Open front ceph', 'Pick right', 'Pick left', 'Clear']
      .every((txt) => ![...document.querySelectorAll('.chip')].some((b) => b.textContent === txt && b.offsetParent));
    const hasSideBySide = [...document.querySelectorAll('.chip')].some((b) => b.textContent === 'Side by side' && b.offsetParent);
    return hiddenBtns && hasSideBySide;
  }));
  await ro.ctx.close();

  const nonDental = await open({ width: 1440, height: 913 }, '&ortho=0');
  check('ortho=0 hides ortho and tmj sections', await nonDental.page.evaluate(() =>
    !window.__cbct.orthoDebug().allowed && !window.__cbct.tmjDebug().allowed));
  await nonDental.ctx.close();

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
  await mouthScanJoin(browser);
  await orthoAndTmj(browser);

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

