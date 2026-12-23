// "Fit to patient" used by hand: a made-up patient's STL, PLY and photos are picked and tapped like a dentist would.
//   node tests/fitpanel.mjs [folder for pictures]      (needs the dev server on 5174)
import puppeteer from 'puppeteer-core';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
const shots = process.argv[2], tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'fitpanel-'));
let pass = 0, fail = 0;
const check = (name, ok, detail = '') => { ok ? pass++ : fail++; console.log(`  ${ok ? 'ok  ' : 'FAIL'} ${name}  ${detail}`); };
const TEETH = { 12: { shift: { bl: -1.8, md: 1 }, rotate: { spin: 22 } }, 22: { shift: { bl: -1.4, md: 1 }, rotate: { spin: -20 } }, 13: { shift: { bl: 1.5 } }, 41: { shift: { bl: 1.2 }, rotate: { spin: -18 } }, 31: { shift: { bl: -1 }, rotate: { spin: 20 } }, 24: { present: false }, 16: { scale: { w: 1.08, h: 1 } } };
const run = async (mode, width, height) => {
  const browser = await puppeteer.launch({ executablePath: 'C:/Program Files/Google/Chrome/Application/chrome.exe', headless: 'new', protocolTimeout: 100000, args: ['--use-angle=d3d11', '--ignore-gpu-blocklist', '--enable-webgl'] });
  const page = await browser.newPage(), errors = []; page.on('pageerror', (e) => errors.push(e.message)); page.on('console', (m) => m.type() === 'error' && errors.push(m.text()));
  const touch = width < 600; await page.setViewport({ width, height, hasTouch: touch, isMobile: touch });
  await page.goto('http://127.0.0.1:5174/?app=1&q=low'); await page.waitForFunction('window.__dental3d && window.App3DBridge', { timeout: 40000 }); await page.evaluate('window.App3DBridge.ready');
  // the patient: scan files or photos, made from a mouth we know
  const made = await page.evaluate(async (TEETH, mode) => {
    const THREE = await import('/node_modules/.vite/deps/three.js').catch(() => import('/node_modules/three/build/three.module.js')), F = await import('/src/fit/solve.js');
    const R = window.__dental3d.registry, B = window.App3DBridge, model = F.readModel(R); B.applyStateSnapshot({ teeth: TEETH });
    const q0 = new THREE.Quaternion(0.3, -0.5, 0.2, 0.8).normalize(), t0 = new THREE.Vector3(40, -15, 60), out = (v) => v.applyQuaternion(q0).add(t0);
    const tri = { upper: [], lower: [] }, pts = {}, truth = {}, v = new THREE.Vector3();
    for (const [f, o] of R.teeth) {
      truth[f] = o.userData.rest.p.toArray(); if (!o.visible) continue;
      const st = (a) => v.clone().fromArray(a).multiply(o.scale).applyQuaternion(o.userData.rest.q).add(o.userData.rest.p), P = model[f].pts; pts[f] = { m: st(P.m).toArray(), d: st(P.d).toArray(), edge: out(st(P.edge)).toArray() };
      for (const m of o.userData.meshes) { const g = m.geometry, p = g.attributes.position; for (let i = 0; i < g.index.count; i += 3) { const id = [0, 1, 2].map((k) => g.index.getX(i + k)); if (id.some((k) => p.getY(k) < 0.5)) continue; for (const k of id) tri[model[f].arch].push(...out(st([p.getX(k), p.getY(k), p.getZ(k)])).toArray()); } }
    }
    for (const arch of ['upper', 'lower']) { const g = R.map.get('gum_' + arch).geometry, p = g.attributes.position; for (let i = 0; i < g.index.count; i++) tri[arch].push(...out(v.clone().fromBufferAttribute(p, g.index.getX(i))).toArray()); }
    B.clearFit(); B.applyStateSnapshot({ teeth: { 24: { present: true } } });
    return { tri: mode === 'scan' ? tri : null, pts, truth };
  }, TEETH, mode);
  const files = {};
  if (mode === 'scan') {
    const up = Buffer.alloc(84 + (made.tri.upper.length / 9) * 50); up.writeUInt32LE(made.tri.upper.length / 9, 80);
    for (let i = 0; i < made.tri.upper.length / 9; i++) for (let k = 0; k < 9; k++) up.writeFloatLE(made.tri.upper[i * 9 + k], 84 + i * 50 + 12 + k * 4);
    const n = made.tri.lower.length / 3, head = Buffer.from(`ply\nformat binary_little_endian 1.0\nelement vertex ${n}\nproperty float x\nproperty float y\nproperty float z\nelement face ${n / 3}\nproperty list uchar int vertex_indices\nend_header\n`), vb = Buffer.alloc(n * 12), fb = Buffer.alloc((n / 3) * 13);
    made.tri.lower.forEach((x, i) => vb.writeFloatLE(x, i * 4)); for (let i = 0; i < n / 3; i++) { fb[i * 13] = 3; for (let k = 0; k < 3; k++) fb.writeInt32LE(i * 3 + k, i * 13 + 1 + k * 4); }
    files.upper = path.join(tmp, 'upper.stl'); files.lower = path.join(tmp, 'lower.ply'); fs.writeFileSync(files.upper, up); fs.writeFileSync(files.lower, Buffer.concat([head, vb, fb]));
  } else {
    const shotPage = await browser.newPage(); // plain drawings stand in for the photos; the taps carry the test
    for (const [id, pick] of [['biteUpper', (f) => f < 30], ['biteLower', (f) => f > 30], ['front', (f) => f % 10 <= 3]]) {
      const at = (q) => (id === 'front' ? [600 + q[0] * 22, 400 - q[1] * 22] : id === 'biteUpper' ? [600 + q[0] * 13, 600 - q[2] * 13] : [600 + q[0] * 13, 400 + q[2] * 13]);
      const url = await shotPage.evaluate((pts) => { const c = document.createElement('canvas'); c.width = 1200; c.height = 900; const g = c.getContext('2d'); g.fillStyle = '#a4474d'; g.fillRect(0, 0, 1200, 900); g.strokeStyle = '#efe6d2'; g.lineWidth = 42; g.lineCap = 'butt'; for (const [a, b] of pts) { g.beginPath(); g.moveTo(...a); g.lineTo(...b); g.stroke(); } return c.toDataURL('image/png'); }, Object.entries(made.pts).filter(([f]) => pick(+f)).map(([, q]) => [at(q.m), at(q.d)]));
      files[id] = path.join(tmp, id + '.png'); fs.writeFileSync(files[id], Buffer.from(url.split(',')[1], 'base64')); files[id + 'At'] = at;
    }
    await shotPage.close(); await page.bringToFront();
  }
  const tag = `${mode} ${width}px`, snap = async (n) => { if (shots) await page.screenshot({ path: path.join(shots, `panel_${mode}_${width}_${n}.png`) }); };
  const click = (s) => page.$eval(s, (b) => b.click()), text = () => page.$eval('.fit-say', (e) => e.textContent);
  const press = async (x, y) => (touch ? page.touchscreen.tap(x, y) : page.mouse.click(x, y));
  await click('[data-fit]'); await snap('1choose');
  await click(`[data-kind="${mode}"]`);
  let tapped = 0, missed = [];
  for (const id of mode === 'scan' ? ['upper', 'lower'] : ['biteUpper', 'biteLower', 'front']) {
    await click(`[data-tab="${id}"]`);
    const [chooser] = await Promise.all([page.waitForFileChooser(), click('.fit-choose .fit-go')]); await chooser.accept([files[id]]);
    await page.waitForSelector('.fit-canvas canvas', { timeout: 20000 }); await new Promise((r) => setTimeout(r, 500));
    if (id === 'upper' || id === 'biteUpper') await snap('2loaded');
    for (let guard = 0; guard < 40; guard++) {
      const f = await page.$eval('.fit-tooth.now', (b) => +b.dataset.fdi).catch(() => null); if (!f) break;
      if (!made.pts[f]) { await page.evaluate(() => [...document.querySelectorAll('.fit-btns button')].find((b) => b.textContent === 'Not there').click()); continue; }
      if (mode === 'scan') {
        const at = await page.evaluate((p) => window.__dental3d.fitPanel.where(p), made.pts[f].edge); if (!at) { missed.push(f); await page.evaluate((x) => { const l = [...document.querySelectorAll('.fit-tooth')], i = l.findIndex((b) => +b.dataset.fdi === x); l[i + 1]?.click(); }, f); continue; }
        await press(at.x, at.y); tapped++;
      } else for (const q of [made.pts[f].d, made.pts[f].m]) { const at = await page.evaluate((p) => window.__dental3d.fitPanel.where(p), files[id + 'At'](q)); await press(at.x, at.y); tapped++; }
    }
    if (id === 'lower' || id === 'front' || id === 'biteLower') await snap('3' + id);
    if (id === 'upper') { await page.evaluate(() => [...document.querySelectorAll('.fit-btns button')].find((b) => b.textContent === 'Undo').click()); const back = await text(); check(`${tag}: Undo asks for the last tooth again`, /27/.test(back), back); const at = await page.evaluate((p) => window.__dental3d.fitPanel.where(p), made.pts[27].edge); if (at) await press(at.x, at.y); }
  }
  check(`${tag}: every tooth could be tapped`, !missed.length, `${tapped} taps, out of reach: ${missed.join(' ') || 'none'}`);
  const t = Date.now(); await click('.fit-btns .fit-go'); await page.waitForFunction(() => document.querySelector('.fit-panel').hidden || document.querySelector('.fit-bad'), { timeout: 60000 }); const ms = Date.now() - t;
  const closed = await page.$eval('.fit-panel', (e) => e.hidden); check(`${tag}: Fit finishes without warnings`, closed, `${ms} ms  ${closed ? '' : await text()}`);
  if (!closed) { await snap('4problem'); await click('.fit-head .tb-btn'); }
  const res = await page.evaluate((truth, out) => {
    const R = window.__dental3d.registry, B = window.App3DBridge, off = (only) => { const l = [...R.teeth].filter(([f, o]) => o.visible && f % 10 !== 8 && (!only || only.includes(+f))).map(([f, o]) => Math.hypot(...['x', 'y', 'z'].map((k, i) => o.userData.rest.p[k] - truth[f][i]))); return l.reduce((a, b) => a + b, 0) / l.length; };
    const fit = off(), fitOut = off(out), each = [...R.teeth].map(([f, o]) => [f, ...['x', 'y', 'z'].map((k, i) => +(o.userData.rest.p[k] - truth[f][i]).toFixed(1))]), gone = !R.teeth.get(24).visible, chip = document.querySelector('.fit-chip'), shown = !chip.hidden && chip.textContent;
    // closing and opening the app again, with the chart sending its own news
    const saved = JSON.parse(JSON.stringify(B.getPersist())); B.clearFit(); const reset = chip.hidden, plain = off(), plainOut = off(out); B.applyStateSnapshot({ saved, teeth: { 11: { stain: 0.2 } } });
    return { each, fitOut, plainOut, fit, plain, again: off(), gone, shown, reset };
  }, made.truth, [12, 22, 13, 41, 31]);
  if (process.env.EACH) console.log(tag, res.each.map((e) => e.join(' ')).join(' | '));
  check(`${tag}: teeth land on the patient's`, res.fit < (mode === 'scan' ? 0.4 : 0.6) && res.fitOut < res.plainOut * 0.6, `${res.fit.toFixed(2)} mm off; the crooked ones ${res.fitOut.toFixed(2)} mm (unfitted ${res.plainOut.toFixed(2)} mm)`);
  check(`${tag}: missing tooth, label, reset and reopening`, res.gone && /explaining only/.test(res.shown) && res.reset && Math.abs(res.again - res.fit) < 0.01, res.shown);
  await new Promise((r) => setTimeout(r, 600)); await snap('5done');
  check(`${tag}: no errors`, !errors.length, errors.slice(0, 2).join(' | ').slice(0, 200));
  await browser.close();
};
const only = process.env.ONLY, jobs = [['scan', 1280, 800], ['photos', 390, 780], ['scan', 390, 780]].filter(([m]) => !only || m === only).map((j) => run(...j));
for (const r of await Promise.allSettled(jobs)) if (r.status === 'rejected') check('ran to the end', false, String(r.reason?.stack || r.reason).slice(0, 400));
fs.rmSync(tmp, { recursive: true, force: true });
console.log(`\n${pass} passed, ${fail} failed`); process.exit(fail ? 1 : 0);
