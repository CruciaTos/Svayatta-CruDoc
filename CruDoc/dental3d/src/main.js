import './ui/styles.css';
import manifest from '../scene_manifest.json';
import { createStore } from './state/store.js';
import { createOutline } from './engine/outline.js';
import { createStage } from './engine/stage.js';
import { setupLighting } from './engine/lighting.js';
import { createQuality, defaultQuality } from './engine/quality.js';
import { loadModel } from './engine/loader.js';
import { createRegistry } from './engine/registry.js';
import { createGums } from './engine/gums.js';
import { createAppearance } from './engine/modes.js';
import { createMouth } from './engine/mouth.js';
import { createExplode } from './engine/explode.js';
import { applyShape } from './engine/shape.js';
import { createVisuals } from './treatments/visuals.js';
import { createFitPanel } from './ui/fitPanel.js';
import { createPlayer } from './treatments/player.js';
import { createTimeline } from './treatments/timeline.js';
import { createCameraRig } from './engine/camera.js';
import { createPicking } from './engine/picking.js';
import { createActions } from './engine/actions.js';
import { createBridge } from './bridge.js';
import { createStudio } from './ui/studio.js';
import { createMatchPanel } from './ui/matchPanel.js';
import { PRESETS } from './data/presets.js';
import { createMarkers } from './ui/markers.js';
import { h } from './ui/dom.js';

const app = document.getElementById('app');
const urlParams = new URLSearchParams(window.location.search);
const isCompact = urlParams.get('compact') === '1', inApp = urlParams.get('app') === '1';
if (urlParams.get('theme') === 'dark') document.documentElement.classList.add('dark');
const stageEl = h('main', { id: 'stage' });
const bar = h('i');
const msg = h('div', { class: 'msg' }, 'Loading 3D model');
const overlay = h('div', { class: 'overlay', role: 'status' }, h('div', { class: 'spinner' }), h('div', { class: 'bar' }, bar), msg);
stageEl.append(overlay);
app.append(stageEl);

function fail(err) {
  console.error(err);
  overlay.classList.add('error');
  overlay.classList.remove('gone');
  msg.textContent = `The 3D model could not be loaded. ${err && err.message ? err.message : ''}`.trim();
}

async function boot() {
  const store = createStore();
  store.set({ quality: defaultQuality() });
  const stage = createStage(stageEl);
  setupLighting(stage);
  const quality = createQuality(stage);

  const { root, placeholder } = await loadModel(manifest, (f) => { bar.style.width = `${Math.round(f * 100)}%`; });
  stage.scene.add(root);
  const registry = createRegistry(root, manifest);
  const missing = manifest.parts.filter((p) => p.source === 'glb' && !registry.map.has(p.nodeId)).map((p) => p.nodeId);
  if (missing.length) console.warn('Parts missing from the model:', missing.join(', '));

  const gums = createGums(registry, store, () => stage.invalidate());
  gums.rebuildAll();
  const appearance = createAppearance(registry, store, stage, gums);
  createOutline(stage, registry, store);
  const explode = createExplode(registry, store, stage);
  applyShape(registry, store, explode, gums);
  const visuals = createVisuals(registry, store, stage, gums);
  visuals.rebuild();
  explode.onMove = () => visuals.follow();
  const mouth = createMouth({ stage, registry, store, gums });
  const cameraRig = createCameraRig(stage, registry, store);
  const actions = createActions({ store, registry, cameraRig });
  createPicking(stage, registry, { select: (id) => studio.tap(id), hover: (id) => actions.hover(id), fly: (id) => { if (studio.mode === 'chart' && !store.get().mouth.on) actions.flyTo(id); },
    // a tap (not a drag) on a tooth tells the host to open that tooth's form
    tap: (id) => {
      const part = id && registry.parts.get(id);
      if (part && part.fdi && !store.get().mouth.on) window.App3DBridge?.emit('TOOTH_TAPPED', { fdi: part.fdi });
    } }, () => mouth.targets());

  const player = createPlayer({ store, registry, stage, cameraRig, gums, visuals, appearance });
  let studio = null;
  actions.playExplainer = (id) => studio.play(id);
  actions.closeExplainer = () => studio.leave();

  const timeline = createTimeline({ store, actions, registry, stage, gums, explode, visuals, applyShape });

  store.subscribe((s, changed, changedTeeth) => {
    // one frame of teeth moving in the explainer: move things, rebuild nothing
    const moving = changed.has('preview') && !!s.preview?.quick;
    if (changed.has('teeth') || changed.has('profile') || changed.has('treatments') || changed.has('preview') || (changed.has('currentVisit') && !timeline.isAnimating)) {
      applyShape(registry, store, explode, gums, changed.has('teeth') && !changed.has('profile') && !changed.has('treatments') && !changed.has('currentVisit') && !changed.has('preview') ? changedTeeth : null, moving);
    }
    if (moving) visuals.follow();
    else if (changed.has('treatments') || (changed.has('currentVisit') && !timeline.isAnimating) || changed.has('teeth') || changed.has('profile') || changed.has('preview')) {
      visuals.rebuild();
    }
    if (changed.has('quality')) quality.apply(s.quality);
    appearance.refresh();
    stage.invalidate();
  });

  const { bridge, markReady } = createBridge({ store, actions, registry, onFrame: (f) => { studio.frame(f); appearance.refresh(); } });
  const fitPanel = createFitPanel({ store, bridge, host: app });
  const markers = createMarkers({ stage, registry, store, actions, player });
  stageEl.append(markers.el);
  studio = createStudio({
    el: stageEl, store, actions, registry, stage, cameraRig, player, timeline, match: createMatchPanel({ store, actions, registry }), emit: bridge.emit,
    mini: isCompact, inApp, openFit: () => fitPanel.open(), fitChip: fitPanel.chip, examples: Object.keys(PRESETS),
  });
  stage.resize();

  window.__dental3d = {
    fitPanel,
    stats: () => stage.stats(),
    store, registry, stage, gums, explode, cameraRig, actions, quality, appearance,
    placeholder,
    visuals,
    mouth,
    timeline,
    player,
    markers,
    studio,
    snap: () => { explode.snap(); },
    flyDone: () => !cameraRig.flying,
  };

  quality.apply(store.get().quality);
  appearance.refresh();
  cameraRig.presetNow('front');
  stage.invalidate();
  await new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r)));
  overlay.classList.add('gone');
  markReady();
  if (!isCompact) setTimeout(mouth.warm, 1200);
}

boot().catch(fail);
