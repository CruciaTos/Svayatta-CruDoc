/* Puts the camera trial page together in care_web/trial_dist. See docs/camera_trial.md.
     node care_web/build_trial.mjs
   It fetches Google's body-point finder once and checks it is the very file we chose. The page serves it
   itself, so a phone never asks another site for anything.

   The version is fixed on purpose: 1.5.0 reports usage to Google. */
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {execSync} from 'node:child_process';
import {createHash} from 'node:crypto';
import {fileURLToPath} from 'node:url';
const here = path.dirname(fileURLToPath(import.meta.url)), out = path.join(here, 'trial_dist'), kept = path.join(os.tmpdir(), 'crudoc-pose');
const VERSION = '0.10.21';
const MODEL = 'https://storage.googleapis.com/mediapipe-models/pose_landmarker/pose_landmarker_lite/float16/1/pose_landmarker_lite.task';
const SHA = '59929e1d1ee95287735ddd833b19cf4ac46d29bc7afddbbf6753c459690d574a';
fs.mkdirSync(kept, {recursive: true});

const model = path.join(kept, 'pose.task'), sha = (f) => createHash('sha256').update(fs.readFileSync(f)).digest('hex');
if (process.env.POSE_MODEL) fs.copyFileSync(process.env.POSE_MODEL, model);
if (!fs.existsSync(model)) {
  const r = await fetch(MODEL); if (!r.ok) throw Error(`The model did not download: ${r.status}`);
  fs.writeFileSync(model, Buffer.from(await r.arrayBuffer()));
}
if (sha(model) !== SHA) { fs.rmSync(model); throw Error('The model is not the file we chose. Nothing was built.'); }

const lib = path.join(kept, VERSION);
if (!fs.existsSync(path.join(lib, 'package/vision_bundle.mjs'))) {
  fs.mkdirSync(lib, {recursive: true});
  execSync(`npm pack @mediapipe/tasks-vision@${VERSION} --silent`, {cwd: lib});
  execSync(`tar xzf ${fs.readdirSync(lib).find((f) => f.endsWith('.tgz'))}`, {cwd: lib});
}
const from = (f) => path.join(lib, 'package', f);
if (/googleapis\.com\/v1\/log/.test(fs.readFileSync(from('vision_bundle.mjs'), 'utf8'))) throw Error('This version reports usage to Google. Do not use it.');

fs.mkdirSync(out, {recursive: true});
for (const e of fs.readdirSync(out)) if (e !== '.vercel') fs.rmSync(path.join(out, e), {recursive: true, force: true});
const put = (f, to = path.basename(f)) => fs.copyFileSync(f, path.join(out, to));
put(from('vision_bundle.mjs')); put(model, 'pose.task');
for (const f of ['vision_wasm_internal.js', 'vision_wasm_internal.wasm', 'vision_wasm_nosimd_internal.js', 'vision_wasm_nosimd_internal.wasm']) put(from(`wasm/${f}`));
for (const f of ['motion/motion.mjs', 'motion/camera.mjs', 'trial/trial.js', 'trial/trial.css']) put(path.join(here, f));
const csp = "default-src 'none'; script-src 'self' 'wasm-unsafe-eval'; style-src 'self'; img-src 'self' data: blob:; media-src 'self' blob:; connect-src 'self'; base-uri 'none'; form-action 'none'";
fs.writeFileSync(path.join(out, 'index.html'), fs.readFileSync(path.join(here, 'trial/index.html'), 'utf8').replace(/\r\n/g, '\n').replace('<!--csp-->', `<meta http-equiv="Content-Security-Policy" content="${csp}">`));
const set = (o) => Object.entries(o).map(([key, value]) => ({key, value}));
fs.writeFileSync(path.join(out, 'vercel.json'), JSON.stringify({headers: [{source: '/(.*)', headers: set({'X-Content-Type-Options': 'nosniff', 'Referrer-Policy': 'no-referrer', 'X-Robots-Tag': 'noindex', 'Permissions-Policy': 'camera=(self), microphone=()'})}]}, null, 1));
console.log('trial_dist', (fs.readdirSync(out).reduce((n, f) => n + fs.statSync(path.join(out, f)).size, 0) / 1e6).toFixed(1), 'MB');
