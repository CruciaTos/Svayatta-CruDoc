// Mistakes a dentist can make in "Fit to patient" must be caught, not turned into a wrong mouth.
//   node tests/fitwrong.mjs      (needs the dev server on 5174)
import puppeteer from 'puppeteer-core';
const browser = await puppeteer.launch({ executablePath: 'C:/Program Files/Google/Chrome/Application/chrome.exe', headless: 'new', args: ['--use-angle=d3d11', '--ignore-gpu-blocklist', '--enable-webgl'] });
const page = await browser.newPage(); await page.goto('http://127.0.0.1:5174/?app=1&q=low'); await page.waitForFunction('window.__dental3d && window.App3DBridge', { timeout: 40000 }); await page.evaluate('window.App3DBridge.ready');
const r = await page.evaluate(async () => {
  const THREE = await import('/node_modules/.vite/deps/three.js').catch(() => import('/node_modules/three/build/three.module.js')), F = await import('/src/fit/solve.js');
  const R = window.__dental3d.registry, B = window.App3DBridge, model = F.readModel(R), v = new THREE.Vector3();
  const make = (place) => { // marks and scans, each jaw placed by place(arch, point)
    const marks = {}, tri = { upper: [], lower: [] };
    for (const [f, o] of R.teeth) { const a = model[f].arch, st = (p) => place(a, v.clone().fromArray(p).applyQuaternion(o.userData.rest.q).add(o.userData.rest.p)).toArray(); if (f % 10 < 8) marks[f] = { edge: st(model[f].pts.edge) }; for (const m of o.userData.meshes) { const g = m.geometry, p = g.attributes.position; for (let i = 0; i < g.index.count; i += 3) { const id = [0, 1, 2].map((k) => g.index.getX(i + k)); if (id.some((k) => p.getY(k) < 0.5)) continue; for (const k of id) tri[a].push(...st([p.getX(k), p.getY(k), p.getZ(k)])); } } }
    return { marks, scan: { upper: { positions: new Float32Array(tri.upper) }, lower: { positions: new Float32Array(tri.lower) } } };
  };
  const same = make((a, p) => p), rename = (m, fn) => Object.fromEntries(Object.entries(m).map(([f, g]) => [fn(+f), g]));
  const lr = (f) => ({ 1: 2, 2: 1, 3: 4, 4: 3 }[Math.floor(f / 10)] * 10 + (f % 10)), ul = (f) => ({ 1: 4, 4: 1, 2: 3, 3: 2 }[Math.floor(f / 10)] * 10 + (f % 10));
  const out = {}; let clean = ''; const before = () => JSON.stringify(B.getPersist());
  const t = async (name, from) => { B.clearFit(); clean = before(); const res = await B.fitPatient({ source: 'scan', ...from }); out[name] = { ok: res.ok, error: res.error, check: (res.warnings || []).map((w) => w.fdi), untouched: before() === clean }; const off = [...R.teeth].filter(([f]) => f % 10 < 8).map(([f, o]) => o.userData.rest.p.distanceTo(model[f].p)); out[name].off = Math.max(...off); B.clearFit(); B.applyStateSnapshot(JSON.parse(clean)); };
  await t('right', same);
  await t('leftright', { marks: rename(same.marks, lr), scan: same.scan });
  await t('upperlower', { marks: rename(same.marks, ul), scan: { upper: same.scan.lower, lower: same.scan.upper } });
  const cm = make((a, p) => p.multiplyScalar(0.1)); await t('centimetres', cm);
  const q = new THREE.Quaternion(0.5, 0.2, -0.4, 0.7).normalize(); await t('apart', make((a, p) => (a === 'upper' ? p : p.applyQuaternion(q).add(new THREE.Vector3(90, 20, -40)))));
  const slip = { ...same.marks, 13: same.marks[25], 25: same.marks[13] }; await t('twoswapped', { marks: slip, scan: same.scan });
  await t('neighbours', { marks: { ...same.marks, 13: same.marks[12], 12: same.marks[13] }, scan: same.scan });
  await t('few', { marks: { 11: same.marks[11] }, scan: same.scan });
  // the same on a CBCT: biting edge and root end of every tooth
  const scan = (fn = (f, g) => [f, g]) => Object.fromEntries([...R.teeth].filter(([f]) => f % 10 < 8).map(([f]) => { const st = (p) => v.clone().fromArray(p).applyQuaternion(model[f].q).add(model[f].p).toArray(); return fn(+f, { edge: st(model[f].pts.edge), apex: st(model[f].pts.apex) }); }));
  const c = async (name, marks) => t(name, { source: 'cbct', marks });
  await c('ctright', scan()); await c('ctleftright', scan((f, g) => [lr(f), g])); await c('ctupperlower', scan((f, g) => [ul(f), g]));
  await c('ctends', scan((f, g) => [f, { edge: g.apex, apex: g.edge }])); await c('ctoneend', scan((f, g) => [f, f === 23 ? { edge: g.apex, apex: g.edge } : g]));
  const upperOnly = Object.fromEntries(Object.entries(scan()).filter(([f]) => f < 30)); B.clearFit(); B.applyStateSnapshot({ teeth: { 41: { shift: { bl: 4 } } } }); const one = await B.fitPatient({ source: 'cbct', marks: upperOnly }); out.onejaw = { ok: one.ok, off: R.teeth.get(41).userData.rest.p.distanceTo(model[41].p) };
  return out;
}).catch((e) => ({ crash: e.message }));
let fail = 0; const check = (n, ok, d) => { if (!ok) fail++; console.log(`  ${ok ? 'ok  ' : 'FAIL'} ${n}  ${d}`); };
if (r.crash) check('ran', false, r.crash); else {
  const d = (x) => JSON.stringify({ ...x, off: +x.off.toFixed(2) });
  check('correct marks fit', r.right.ok && r.right.off < 0.1, d(r.right));
  for (const k of ['leftright', 'upperlower', 'centimetres', 'few']) check(`${k}: refused, mouth untouched`, !r[k].ok && r[k].untouched, d(r[k]));
  check('jaws saved apart still fit', r.apart.ok && r.apart.off < 0.6, d(r.apart));
  check('two neighbours swapped: refused or named', !r.neighbours.ok || [12, 13].every((f) => r.neighbours.check.includes(f)), d(r.neighbours));
  check('two numbers swapped: refused or named', !r.twoswapped.ok || [13, 25].every((f) => r.twoswapped.check.includes(f)), d(r.twoswapped));
}
if (!r.crash) {
  const d = (x) => JSON.stringify({ ...x, off: +x.off.toFixed(2) });
  check('CBCT: correct marks fit', r.ctright.ok && r.ctright.off < 0.1 && !r.ctright.check.length, d(r.ctright));
  for (const k of ['ctleftright', 'ctupperlower', 'ctends']) check(`CBCT ${k}: refused or named`, (!r[k].ok && r[k].untouched) || r[k].check.length >= 8, d(r[k]));
  check('CBCT: one tooth marked the wrong way round is named', r.ctoneend.ok && r.ctoneend.check.includes(23) && r.ctoneend.check.length < 4, d(r.ctoneend));
  check('CBCT: one jaw only, the other goes back to average', r.onejaw.ok && r.onejaw.off < 0.1, d(r.onejaw));
}
await browser.close(); process.exit(fail ? 1 : 0);
