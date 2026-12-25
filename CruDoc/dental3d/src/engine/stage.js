import * as THREE from 'three';
import { OrbitControls } from 'three/examples/jsm/controls/OrbitControls.js';

export const BG = '#F4F5F7';

// Renderer, scene, camera, controls and an on-demand render loop. Anything that
// animates registers a ticker; the loop only keeps running while a ticker (or
// the damped controls) reports that it is still moving.
export function createStage(container) {
  const canvas = document.createElement('canvas');
  canvas.className = 'stage-canvas';
  container.appendChild(canvas);

  const renderer = new THREE.WebGLRenderer({
    canvas, antialias: true, alpha: true, premultipliedAlpha: true, powerPreference: 'high-performance',
  });
  renderer.outputColorSpace = THREE.SRGBColorSpace;
  renderer.toneMapping = THREE.NeutralToneMapping;
  renderer.toneMappingExposure = 0.95;
  renderer.localClippingEnabled = true;
  renderer.setClearColor(0x000000, 0);

  const scene = new THREE.Scene();
  scene.background = null; // the page's CSS gradient shows through

  const camera = new THREE.PerspectiveCamera(30, 1, 1, 2000);
  camera.position.set(0, 6, 190);
  scene.add(camera);

  const controls = new OrbitControls(camera, canvas);
  controls.enableDamping = true;
  controls.dampingFactor = 0.09;
  controls.screenSpacePanning = true;
  controls.minDistance = 18;
  controls.maxDistance = 420;
  controls.rotateSpeed = 0.8;
  controls.zoomSpeed = 0.9;
  controls.panSpeed = 0.9;
  controls.target.set(0, 0, -4);
  controls.update();

  const tickers = new Set();
  const frameTimes = []; // interval between rendered frames (ms)
  const cpuTimes = [];   // time spent inside render() (ms)
  let raf = 0;
  let last = 0;
  let renderFn = () => renderer.render(scene, camera);
  let renderedFrames = 0;
  if (typeof window !== 'undefined') window.__frames = 0;

  const stage = {
    canvas, renderer, scene, camera, controls, container,
    flags: { ghost: false },
    setRenderFn(fn) { renderFn = fn; invalidate(); },
    addTicker(fn) { tickers.add(fn); return () => tickers.delete(fn); },
    removeTicker(fn) { tickers.delete(fn); },
    onResize: new Set(),
    beforeRender: new Set(),
    afterRender: new Set(),
    pixelRatioCap: 3,
    // px covered by panels on each side: as drawn now, and where the picture is gliding to
    pads: { l: 0, t: 0, r: 0, b: 0 },
    goal: { l: 0, t: 0, r: 0, b: 0 },
    size: { w: 1, h: 1 },
  };

  function invalidate() {
    if (!raf) raf = requestAnimationFrame(frame);
  }

  function frame(now) {
    raf = 0;
    const dt = last ? Math.min(0.1, (now - last) / 1000) : 1 / 60;
    if (last) { frameTimes.push(now - last); if (frameTimes.length > 240) frameTimes.shift(); }
    last = now;
    let busy = false;
    for (const t of tickers) if (t(dt)) busy = true;
    if (controls.update(dt)) busy = true;
    for (const fn of stage.beforeRender) fn();
    const t0 = performance.now();
    renderFn();
    for (const fn of stage.afterRender) fn();
    cpuTimes.push(performance.now() - t0);
    if (cpuTimes.length > 240) cpuTimes.shift();
    renderedFrames++;
    if (typeof window !== 'undefined') window.__frames = renderedFrames;
    if (busy) invalidate(); else last = 0;
  }

  controls.addEventListener('change', invalidate);
  // Phones drop the GL context when the app is backgrounded or memory is tight; three.js rebuilds
  // its state on restore, but the on-demand loop must be told to draw again (and when the page
  // comes back to the front).
  canvas.addEventListener('webglcontextrestored', () => invalidate());
  document.addEventListener('visibilitychange', () => { if (!document.hidden) invalidate(); });

  // Centres the model in the part of the picture that nothing covers.
  function reframe() {
    const { w, h } = stage.size;
    const x = (stage.pads.r - stage.pads.l) / 2, y = (stage.pads.b - stage.pads.t) / 2;
    if (x || y) camera.setViewOffset(w, h, x, y, w, h); else camera.clearViewOffset();
    camera.updateProjectionMatrix();
    invalidate();
  }
  stage.reframe = reframe;

  // The panels changed: the model glides into the middle of what is left. True when it is really different.
  let glide = null;
  stage.setPads = (to, ms = 340) => {
    if ('ltrb'.split('').every((k) => Math.abs(to[k] - stage.goal[k]) < 1)) return false;
    stage.goal = { ...to };
    glide = ms ? { from: { ...stage.pads }, t: 0, ms } : null;
    if (!ms) { stage.pads = { ...to }; reframe(); }
    invalidate();
    return true;
  };
  stage.addTicker((dt) => {
    if (!glide) return false;
    glide.t += dt * 1000;
    const k = Math.min(1, glide.t / glide.ms), e = 1 - (1 - k) ** 3;
    for (const c of 'ltrb') stage.pads[c] = glide.from[c] + (stage.goal[c] - glide.from[c]) * e;
    if (k >= 1) glide = null;
    reframe();
    return !!glide;
  });

  function resize() {
    const w = Math.max(1, container.clientWidth);
    const h = Math.max(1, container.clientHeight);
    const pr = Math.min(window.devicePixelRatio || 1, stage.pixelRatioCap);
    renderer.setPixelRatio(pr);
    renderer.setSize(w, h, false);
    camera.aspect = w / h;
    stage.size = { w, h };
    reframe();
    for (const fn of stage.onResize) fn(w, h, pr);
    invalidate();
  }
  new ResizeObserver(resize).observe(container);
  stage.resize = resize;
  stage.invalidate = invalidate;

  const pct = (arr, p) => {
    if (!arr.length) return 0;
    const s = [...arr].sort((a, b) => a - b);
    return s[Math.min(s.length - 1, Math.floor(p * s.length))];
  };
  const avg = (arr) => (arr.length ? arr.reduce((a, b) => a + b, 0) / arr.length : 0);

  stage.stats = () => {
    const gl = renderer.getContext();
    const ext = gl.getExtension('WEBGL_debug_renderer_info');
    const gpu = ext ? gl.getParameter(ext.UNMASKED_RENDERER_WEBGL) : 'unknown';
    return {
      renderedFrames,
      sampleSize: frameTimes.length,
      frameIntervalAvgMs: +avg(frameTimes).toFixed(2),
      frameIntervalP95Ms: +pct(frameTimes, 0.95).toFixed(2),
      cpuRenderAvgMs: +avg(cpuTimes).toFixed(2),
      cpuRenderMaxMs: +Math.max(0, ...cpuTimes).toFixed(2),
      recentFrameMs: frameTimes.slice(-30).map((v) => +v.toFixed(1)),
      gpu,
      softwareRendered: /swiftshader|llvmpipe|software|basic render/i.test(gpu),
      calls: renderer.info.render.calls,
      triangles: renderer.info.render.triangles,
      pixelRatio: renderer.getPixelRatio(),
    };
  };
  return stage;
}
