// Patient fit: invented mouths with known tooth positions, measured sloppily, must come back right.
//   node tests/fit.mjs        (needs the dev server on 5174)
import puppeteer from 'puppeteer-core';
const launch = () => puppeteer.launch({ executablePath: 'C:/Program Files/Google/Chrome/Application/chrome.exe', headless: 'new', protocolTimeout: 110000, args: ['--use-angle=d3d11', '--ignore-gpu-blocklist', '--enable-webgl'] });
let pass = 0, fail = 0;
const check = (name, ok, detail = '') => { ok ? pass++ : fail++; console.log(`  ${ok ? 'ok  ' : 'FAIL'} ${name}  ${detail}`); };
const run = async (browser, seed) => {
  const page = await browser.newPage();
  await page.goto('http://127.0.0.1:5174/?app=1&q=low');
  await page.waitForFunction('window.__dental3d && window.App3DBridge', { timeout: 30000 });
  await page.evaluate('window.App3DBridge.ready');
  const r = await page.evaluate(async (seed) => {
    const THREE = await import('/node_modules/.vite/deps/three.js').catch(() => import('/node_modules/three/build/three.module.js'));
    const F = await import('/src/fit/solve.js'), X = await import('/src/fit/surface.js');
    const { registry: R } = window.__dental3d, B = window.App3DBridge;
    let s = seed * 7919; const rnd = () => { s = (s * 16807) % 2147483647; return s / 2147483647; }, pm = (a) => (rnd() * 2 - 1) * a;
    const model = F.readModel(R), fdis = Object.keys(model).map(Number);
    const gone = seed % 3 === 0 ? [36, 14] : [];
    const teeth = {}; for (const f of fdis) { const w = 1 + pm(0.1); teeth[f] = { present: !gone.includes(f), shift: { md: pm(0.8), bl: pm(2.2), v: pm(0.8) }, rotate: { tip: pm(9), torque: pm(9), spin: pm(28) }, scale: { w, h: w * (1 + pm(0.06)) } }; }
    B.loadPreset('healthy'); B.applyStateSnapshot({ profile: { archWidth: 1 + pm(0.1), archDepth: 1 + pm(0.1) }, teeth });
    const stand = (f, v) => { const o = R.teeth.get(f); return v.clone().multiply(o.scale).applyQuaternion(o.userData.rest.q).add(o.userData.rest.p); };
    const probe = (f) => { const p = model[f].pts, V = (a) => new THREE.Vector3(...a); return { crown: [p.m, p.d, p.edge].map((a) => stand(f, V(a))), apex: stand(f, V(p.apex)), w: R.teeth.get(f).scale.x }; };
    const truth = {}; for (const f of fdis) truth[f] = probe(f);
    // the patient's own frame: anywhere, any way up
    const q0 = new THREE.Quaternion(pm(1), pm(1), pm(1), pm(1)).normalize(), t0 = new THREE.Vector3(pm(80), pm(80), pm(80)), out = (v) => v.clone().applyQuaternion(q0).add(t0);
    const tap = (v, e) => out(v).add(new THREE.Vector3(pm(e), pm(e), pm(e))).toArray();
    const have = fdis.filter((f) => !gone.includes(f)), marks = {}, crownMarks = {}, oneTap = {}, twoTap = {}, fourTap = {};
    for (const f of have) { const [m, d, edge] = truth[f].crown; marks[f] = { m: tap(m, 0.5), d: tap(d, 0.5), apex: tap(truth[f].apex, 0.8) }; crownMarks[f] = { m: tap(m, 0.7), d: tap(d, 0.7), edge: tap(edge, 0.7) }; oneTap[f] = { edge: tap(edge, 0.9) }; twoTap[f] = { edge: tap(edge, 0.9), apex: tap(truth[f].apex, 0.8) }; }
    for (const f of have) { const [m, d] = truth[f].crown; fourTap[f] = { ...twoTap[f], m: tap(m, 0.5), d: tap(d, 0.5) }; }
    // a scan: what shows above the gum, and the gum
    const tri = { upper: [], lower: [] };
    for (const f of have) for (const m of R.teeth.get(f).userData.meshes) { const g = m.geometry, p = g.attributes.position, n = g.index ? g.index.count : p.count, v = new THREE.Vector3(); for (let i = 0; i < n; i += 3) { const id = [0, 1, 2].map((k) => (g.index ? g.index.getX(i + k) : i + k)); if (id.some((k) => p.getY(k) < 1)) continue; for (const k of id) tri[model[f].arch].push(...out(stand(f, v.fromBufferAttribute(p, k))).toArray()); } }
    for (const arch of ['upper', 'lower']) { const g = R.map.get('gum_' + arch).geometry, p = g.attributes.position, v = new THREE.Vector3(); for (let i = 0; i < g.index.count; i++) tri[arch].push(...out(v.fromBufferAttribute(p, g.index.getX(i))).toArray()); }
    const photo = (list) => { const o = {}, a = pm(3), k = 9 + rnd() * 8; for (const f of list) { o[f] = {}; ['m', 'd'].forEach((key, i) => { const v = truth[f].crown[i]; o[f][key] = [(-v.x * Math.cos(a) - v.z * Math.sin(a)) * k + 700 + pm(4), (-v.x * Math.sin(a) + v.z * Math.cos(a)) * k + 500 + pm(4)]; }); } return o; };
    const front = {}; for (const f of have) if (f % 10 <= 3) { front[f] = {}; ['m', 'd'].forEach((key, i) => { const v = truth[f].crown[i]; front[f][key] = [v.x * 20 + 600 + pm(4), -v.y * 20 + 400 + pm(4)]; }); }
    // put a result in the viewer and see how far the teeth are from the truth (after laying the mouths over each other)
    const score = (res) => {
      if (res.error) return { error: res.error };
      B.loadPreset('healthy'); B.applyStateSnapshot(res.snapshot);
      const a = [], b = [], fs = []; for (const f of have) { const p = probe(f); p.crown.forEach((v, i) => { a.push(v); b.push(truth[f].crown[i]); fs.push(f); }); }
      const T = F.align(a, b), e = a.map((v, i) => F.move(T, v).distanceTo(b[i])).sort((x, y) => x - y);
      const root = have.map((f) => F.move(T, probe(f).apex).distanceTo(truth[f].apex)), size = have.map((f) => Math.abs(probe(f).w - truth[f].w) / truth[f].w);
      const mean = (l) => l.reduce((x, y) => x + y, 0) / l.length;
      return { crown: mean(e), worst: e[Math.floor(e.length * 0.95)], root: mean(root), size: mean(size) * 100, gone: gone.every((f) => !R.teeth.get(f).visible), nan: [...R.teeth.values()].some((o) => !Number.isFinite(o.position.x + o.quaternion.x + o.scale.x)) };
    };
    const res = {}, t1 = performance.now();
    res.before = score({ snapshot: { teeth: Object.fromEntries(gone.map((f) => [f, { present: false }])) } });
    res.cbct = score(F.fitMarks(model, marks, gone));
    const t2 = performance.now(); const fitted = await X.fitSurface(R, model, crownMarks, { upper: X.readScan(tri.upper), lower: X.readScan(tri.lower) }, gone); res.ms = performance.now() - t2;
    res.scan = score(fitted); res.loose = Object.values(fitted.quality || {}).filter((v) => v === null).length;
    const t3 = performance.now(), one = await X.fitSurface(R, model, oneTap, { upper: X.readScan(tri.upper), lower: X.readScan(tri.lower) }, gone);
    res.one = score(one); res.oneMs = performance.now() - t3; res.oneLoose = Object.values(one.quality || {}).filter((v) => v === null).length;
    res.four = score(F.fitMarks(model, fourTap, gone));
    res.two = score(F.fitMarks(model, twoTap, gone));
    res.photos = score(F.fitPhotos(model, { biteUpper: photo(have.filter((f) => f < 30)), biteLower: photo(have.filter((f) => f > 30)), front, known: { fdi: 11, mm: truth[11].crown[0].distanceTo(truth[11].crown[1]) } }, gone));
    return res;
  }, seed).catch((e) => ({ crash: e.message.slice(0, 400) }));
  await page.close(); return r;
};
const seeds = Array.from({ length: 12 }, (_, i) => i + 1), all = [];
// three browsers side by side, one mouth at a time in each
const t0 = Date.now();
await Promise.all([0, 1, 2].map(async (k) => { const b = await launch(); for (const s of seeds.filter((x) => x % 3 === k)) all.push(await run(b, s)); await b.close(); }));
const bad = all.find((r) => r.crash); if (bad) { console.log(bad.crash); process.exit(1); }
const avg = (k, f) => all.reduce((s, r) => s + (r[k][f] ?? NaN), 0) / all.length, line = (k) => `crown ${avg(k, 'crown').toFixed(2)} mm (95%: ${avg(k, 'worst').toFixed(2)}), root end ${avg(k, 'root').toFixed(2)} mm, size ${avg(k, 'size').toFixed(1)}%`;
console.log('  before fitting:', line('before'));
check('CBCT points put crowns within 0.8 mm and root ends within 1.5 mm', avg('cbct', 'crown') < 0.8 && avg('cbct', 'root') < 1.5, line('cbct'));
check('an STL/PLY scan puts crowns within 0.3 mm', avg('scan', 'crown') < 0.3, `${line('scan')}, teeth not settled: ${all.reduce((s, r) => s + r.loose, 0)}, ${Math.round(all.reduce((s, r) => s + r.ms, 0) / all.length)} ms`);
check('one tap per tooth on a scan is enough: within 0.4 mm', avg('one', 'crown') < 0.4, `${line('one')}, teeth not settled: ${all.reduce((s, r) => s + r.oneLoose, 0)}, ${Math.round(all.reduce((s, r) => s + r.oneMs, 0) / all.length)} ms`);
check('two taps per tooth on a CBCT: within 1.5 mm', avg('two', 'crown') < 1.5, line('two'));
check('four taps per tooth on a CBCT (sides too): within 0.8 mm', avg('four', 'crown') < 0.8, line('four'));
check('photos put crowns within 1.5 mm', avg('photos', 'crown') < 1.5, line('photos'));
check('missing teeth stay missing, no broken numbers', all.every((r) => ['cbct', 'scan', 'one', 'two', 'four', 'photos'].every((k) => r[k].gone && !r[k].nan)));
console.log(`\n${pass} passed, ${fail} failed, ${Math.round((Date.now() - t0) / 1000)} s`); process.exit(fail ? 1 : 0);
