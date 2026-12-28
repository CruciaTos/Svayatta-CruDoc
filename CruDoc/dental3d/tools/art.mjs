// The small pictures of every treatment (public/art), taken from the 3D teeth themselves.
// Run again after a treatment changes, with the dev server on (npx vite):   node tools/art.mjs [id ...]
import puppeteer from 'puppeteer-core';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const out = path.join(path.dirname(fileURLToPath(import.meta.url)), '../public/art');
// [step, how far into it, how close, tooth]: the moment that says most about the treatment
const AT = {
  filling: ['drill_cavity', 0.5, 0.8], bonding: ['show_defect', 1, 0.5], sealant: ['apply_sealant', 0.9, 0.8], rct: ['clean_canals', 0.9, 0.55], crown: ['seat_crown', 0.45, 0.6, 46],
  extraction: ['lift_tooth', 0.4, 0.5], implant: ['place_abutment', 1, 0.5], bridge: ['seat_bridge', 0.4, 0.62, 36], scaling: ['clean_above', 0.5, 0.52], deepClean: ['clean_below', 0.5, 0.52],
  gumGraft: ['place_graft', 0.8, 0.7], flapSurgery: ['flap_clean', 0.4, 0.55], gumDisease: ['gum_bone', 1, 0.5], braces: ['add_ties', 1, 0.62], aligners: ['place_aligner', 0.55, 0.68], whitening: ['whiten', 1, 0.62], veneer: ['seat_veneer', 0.4, 0.6],
  ulcerCare: ['m_gel', 0.72, 0.62], biopsy: ['m_punch', 0.45, 0.8], lesionRemoval: ['m_cutOut', 0.36, 0.85], tongueClean: ['m_scrape', 0.5, 0.9], tongueTie: ['m_release', 0.5, 0.9], lipTie: ['m_lipRelease', 0.5, 1],
  stoneRemoval: ['m_openDuct', 0.5, 0.8], mouthOpening: ['m_wider', 1, 1], nightGuard: ['m_guardOn', 0.5, 0.8],
};
const only = process.argv.slice(2), ids = Object.keys(AT).filter((id) => !only.length || only.includes(id)), N = 3;
fs.mkdirSync(out, { recursive: true });
await Promise.all(Array.from({ length: N }, async (_, w) => {
  const b = await puppeteer.launch({ channel: 'chrome', headless: true, args: ['--use-angle=d3d11', '--ignore-gpu-blocklist'] }), p = await b.newPage();
  p.on('pageerror', (e) => console.log('page', e.message));
  await p.setViewport({ width: 264, height: 264 });
  await p.goto('http://127.0.0.1:5174/?compact=1&q=high');
  await p.waitForFunction('window.App3DBridge && window.__dental3d', { timeout: 60000 });
  await p.evaluate('window.App3DBridge.ready');
  await p.addStyleTag({ content: '#stage>:not(canvas),#stage:after{display:none!important}#stage{background:linear-gradient(#f1f5f9,#e3e9f2)!important}' });
  for (const id of ids.filter((_, i) => i % N === w)) {
    await p.evaluate(async ([id, [visual, at, near, tooth]]) => {
      const { player, studio, cameraRig, stage } = window.__dental3d, { TREATMENTS, GUIDES } = await import('/src/data/treatments.js');
      studio.setMode('treat', { id, tooth });
      const steps = [...TREATMENTS, ...GUIDES].find((t) => t.id === id).steps.filter((s) => !s.only || s.only === player.kind);
      player.go(steps.findIndex((s) => s.visual === visual));
      player.toggle();
      const { LENGTH } = await import('/src/treatments/animations.js');
      if (at < 1) player.clock.t = LENGTH[visual] * at; else { player.clock.t = LENGTH[visual] + 50; }
      stage.invalidate();
      await new Promise((r) => setTimeout(r, 1500));
      if (near) { cameraRig.zoomBy(near); await new Promise((r) => setTimeout(r, 300)); }
    }, [id, AT[id]]);
    await p.screenshot({ path: path.join(out, `${id}.webp`), type: 'webp', quality: 72 });
  }
  await b.close();
}));
const f = fs.readdirSync(out);
console.log(f.length, 'pictures', Math.round(f.reduce((a, x) => a + fs.statSync(path.join(out, x)).size, 0) / 1024), 'KB');
