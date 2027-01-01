// Mouth scan registration UI and 3D / slice display:
// Lets the dentist pick one of the patient's STL, PLY or OBJ scans, click 3 to 6
// matching points on the scan and on the CBCT teeth, move/undo/clear points,
// compute a rigid fit (join.js), and inspect the aligned scan in 3D and on slices.
import '@kitware/vtk.js/Rendering/Profiles/Geometry.js';
import { Enums } from '@cornerstonejs/core';
import vtkGenericRenderWindow from '@kitware/vtk.js/Rendering/Misc/GenericRenderWindow.js';
import vtkActor from '@kitware/vtk.js/Rendering/Core/Actor.js';
import vtkMapper from '@kitware/vtk.js/Rendering/Core/Mapper.js';
import vtkPolyData from '@kitware/vtk.js/Common/DataModel/PolyData.js';
import vtkDataArray from '@kitware/vtk.js/Common/Core/DataArray.js';
import ParseWorker from './mesh/parse.worker.js?worker&inline';
import { cellArray } from './mesh/view.js';
import { core, vp, MPR, sub, add, mul, dot, cross, norm } from './core.js';
import { state, set, subscribe, bus, readOnly } from './state.js';
import { h, svgEl, section, row, slider } from './chrome.js';
import { scanKind } from './presets3d.js';
import { applyCut, is3dHidden } from './view3d.js';
import { sampler } from './assist.js';
import { addExtraActor, removeExtraActor } from './surface.js';
import {
  MIN_POINTS,
  MAX_POINTS,
  boundsUnitHint,
  rigidFit,
  facing,
  surfaceShare,
  UPSIDE_DOWN,
  toVtkMatrix,
  pickMeshRay,
  sliceMeshPlane,
} from './join.js';

const SCAN_COLOR = [0.25, 0.78, 0.76];
const SCAN_LINE = '#3FBEC4';
const POINT_COLORS = ['#6FB7FF', '#E9AE45', '#3FBEC4', '#F48FB1', '#A193FF', '#C5E1A5'];

const LOOKS = {
  front: { dir: [0, -1, 0], up: [0, 0, 1] },
  top: { dir: [0, 0, 1], up: [0, -1, 0] },
  side: { dir: [1, 0, 0], up: [0, 0, 1] },
};

let ui = null;
let panel = null;
const render = () => panel && panel.render(); // for what runs outside the panel
const sliceGroups = {};
let group3d = null;
let drawQueued = false;

// Loaded mesh + BVH for the current fileId (kept off the plan JSON).
let loaded = null; // { fileId, name, mesh, cells, bvh, parseMs }
let loadingId = '';
let loadSeq = 0;
let loadError = '';
let requestedId = '';
let worker = null;

// CBCT 3D actor for the aligned mouth scan.
let actor3d = null; // { uid, actor }
let actorCounter = 0;

// Panel 3D preview (lazy vtkGenericRenderWindow created only while a scan is loaded).
let preview = null;
let previewHost = null;
let previewSvg = null;
let previewBig = false;

// Local editing state.
let moveIdx = -1; // -1 = add next open point; 0..5 = move that pair
let undoStack = [];
let fitResult = null;
let roVisible = null; // local show/hide override in read-only mode
let roOpacity = null;

const isDental = () => !!core.meta && scanKind(core.meta) === 'dental';
const ms = () => state.plan.mouthScan || null;
const clonePoints = (pts) => (pts || []).map((p) => ({
  scan: p.scan ? [...p.scan] : null,
  cbct: p.cbct ? [...p.cbct] : null,
}));
const pointColor = (i) => POINT_COLORS[i % POINT_COLORS.length];

export function joinDebug() {
  const cur = ms();
  return {
    loaded: loaded ? { fileId: loaded.fileId, name: loaded.name, triangles: loaded.mesh.triangles, points: loaded.mesh.points, parseMs: loaded.parseMs } : null,
    loadError,
    fitResult,
    moveIdx,
    actorVisible: !!(actor3d && actor3d.actor.getVisibility()),
    points: cur ? cur.points : [],
    transform: cur ? cur.transform : null,
  };
}

function updateMouthScan(patch) {
  if (readOnly) return;
  const cur = ms() || { fileId: '', fileName: '', points: [], transform: null, visible: true, opacity: 70 };
  const next = { ...cur, ...patch };
  if (!next.fileId) {
    set({ plan: { mouthScan: undefined } }); // set() merges: a key left out would stay
    return;
  }
  set({ plan: { ...state.plan, mouthScan: next } });
}

function clearMouthScan() {
  if (readOnly) return;
  loadSeq++;
  loadingId = '';
  requestedId = '';
  loadError = '';
  moveIdx = -1;
  undoStack = [];
  fitResult = null;
  dropLoadedMesh();
  set({ plan: { mouthScan: undefined }, tool: state.tool === 'join' ? 'crosshair' : state.tool });
}

// ───────────────────────── Worker parsing + BVH ─────────────────────────

function parseInWorker(buffer, name) {
  return new Promise((resolve, reject) => {
    if (worker) worker.terminate();
    const w = (worker = new ParseWorker());
    w.onmessage = (e) => {
      if (worker === w) worker = null;
      w.terminate();
      if (e.data.error) reject(new Error(e.data.error));
      else resolve(e.data);
    };
    w.onerror = () => {
      if (worker === w) worker = null;
      w.terminate();
      reject(new Error('Could not read this mouth scan.'));
    };
    w.postMessage({ id: 1, buffer, name, withBvh: true }, [buffer]);
  });
}

async function openScanUrl(fileId, name, url) {
  const seq = ++loadSeq;
  loadingId = fileId;
  loadError = '';
  render();
  try {
    const res = await fetch(url);
    if (!res.ok) throw new Error('This mouth scan file could not be read.');
    const buffer = await res.arrayBuffer();
    if (seq !== loadSeq) return;
    const mesh = await parseInWorker(buffer, name);
    if (seq !== loadSeq) return;
    const cells = cellArray(mesh.indices, mesh.triangles);
    loaded = { fileId, name: name || mesh.format, mesh, cells, bvh: mesh.bvh, parseMs: mesh.parseMs };
    loadingId = '';
    loadError = '';
    syncFitFromPoints(false);
    render();
    if (!readOnly) {
      mountPreviewMesh();
      requestAnimationFrame(() => {
        if (!preview || !previewHost) return;
        preview.win.resize();
        if (previewSvg) {
          previewSvg.setAttribute('viewBox', `0 0 ${previewHost.clientWidth || 1} ${previewHost.clientHeight || 1}`);
        }
        lookPreview('front');
      });
    }
    rebuildActor3d();
    redraw();
  } catch (err) {
    if (seq !== loadSeq) return;
    loadingId = '';
    requestedId = ''; // choosing it again tries again
    loadError = err && err.message ? err.message : 'Could not open this mouth scan.';
    dropLoadedMesh();
    render();
    redraw();
  }
}

function requestFile(fileId) {
  if (!fileId || loadingId === fileId || (loaded && loaded.fileId === fileId) || requestedId === fileId) return;
  requestedId = fileId;
  loadingId = fileId;
  loadError = '';
  render();
  bus.emit('post', { type: 'mouth-scan-open', fileId });
}

function dropLoadedMesh() {
  if (worker) {
    worker.terminate();
    worker = null;
  }
  loaded = null;
  destroyPreview();
  dropActor3d();
}

// ───────────────────────── Rigid fit computation ─────────────────────────

// The rigid fit, refused as well when the scan's surface does not sit on the teeth.
function fitPairs(points) {
  const res = rigidFit(points);
  if (!res.ok || !loaded || !core.voxels || !core.geo) return res;
  if (loaded.side === undefined) loaded.side = facing(loaded.mesh);
  const L = core.meta.landmarks;
  const share = surfaceShare(loaded.mesh, loaded.side, res.transform, points.filter((p) => p.scan && p.cbct).map((p) => p.scan), sampler(core.voxels, core.geo), 0.15 * (L.bone - L.soft));
  return share != null && share < 0.5 ? { ok: false, reason: 'upside', message: UPSIDE_DOWN } : { ...res, share };
}

// Where the scan is placed, or null. A saved place is not shown when its points are refused.
const placed = () => {
  const cur = ms();
  return (cur && cur.transform && !(fitResult && !fitResult.ok) && cur.transform) || null;
};

function syncFitFromPoints(writePlan = true) {
  const cur = ms();
  if (!cur) {
    fitResult = null;
    return;
  }
  const complete = (cur.points || []).filter((p) => p.scan && p.cbct);
  if (complete.length === 0) {
    fitResult = null;
    if (writePlan && cur.transform && !readOnly) updateMouthScan({ transform: null });
    return;
  }
  const res = fitPairs(cur.points);
  fitResult = res;
  if (!writePlan || readOnly) return;
  if (res.ok) {
    updateMouthScan({ transform: res.transform });
  } else if (cur.transform) {
    updateMouthScan({ transform: null });
  }
}

function pushUndo() {
  const cur = ms();
  if (!cur) return;
  undoStack.push(clonePoints(cur.points));
  if (undoStack.length > 40) undoStack.shift();
}

function setPointsAndFit(nextPoints) {
  if (readOnly) return;
  const cur = ms();
  if (!cur) return;
  const complete = nextPoints.filter((p) => p.scan && p.cbct);
  const res = complete.length ? fitPairs(nextPoints) : null;
  fitResult = res;
  updateMouthScan({
    points: nextPoints,
    transform: res && res.ok ? res.transform : null,
  });
}

function placePoint(kind, worldPos) {
  if (readOnly || !ms()) return;
  const pts = clonePoints(ms().points);
  let target = -1;
  if (moveIdx >= 0 && moveIdx < pts.length) {
    target = moveIdx;
  } else {
    target = pts.findIndex((p) => !p[kind]);
    if (target < 0) {
      if (pts.length >= MAX_POINTS) return;
      target = pts.length;
      pts.push({ scan: null, cbct: null });
    }
  }
  pushUndo();
  pts[target][kind] = [...worldPos];
  if (moveIdx >= 0) moveIdx = -1;
  setPointsAndFit(pts);
}

function undoPoint() {
  if (readOnly || !undoStack.length || !ms()) return;
  const prev = undoStack.pop();
  moveIdx = -1;
  setPointsAndFit(prev);
}

function clearPoints() {
  if (readOnly || !ms() || !ms().points.length) return;
  pushUndo();
  moveIdx = -1;
  setPointsAndFit([]);
}

// For the surgical guide (guideui.js): the scan only once it is loaded and placed.
export function mouthScanForGuide() {
  const cur = ms();
  const transform = placed();
  if (!transform || !loaded || loaded.fileId !== cur.fileId) return null;
  const maxGap = fitResult && Number.isFinite(fitResult.maxGap) ? fitResult.maxGap : null;
  return { fileId: loaded.fileId, name: loaded.name, mesh: loaded.mesh, transform, maxGap };
}

// ───────────────────────── Preview 3D viewport (panel) ─────────────────────────

function cameraBasis(renderer, w, hPx) {
  const cam = renderer.getActiveCamera();
  const fp = cam.getFocalPoint();
  const pos = cam.getPosition();
  const up = cam.getViewUp();
  const fwd = norm(sub(fp, pos));
  const right = norm(cross(fwd, up));
  const trueUp = cross(right, fwd);
  const halfH = cam.getParallelScale();
  const halfW = halfH * (w / (hPx || 1));
  return { fp, fwd, right, trueUp, halfW, halfH };
}

function previewWorldToCanvas(pt) {
  if (!preview || !previewHost) return null;
  const w = previewHost.clientWidth;
  const hPx = previewHost.clientHeight;
  if (w < 4 || hPx < 4) return null;
  const b = cameraBasis(preview.renderer, w, hPx);
  const d = sub(pt, b.fp);
  const nx = dot(d, b.right) / (b.halfW || 1);
  const ny = dot(d, b.trueUp) / (b.halfH || 1);
  return [(nx + 1) * 0.5 * w, (1 - ny) * 0.5 * hPx];
}

function previewPick(offsetX, offsetY) {
  if (!preview || !previewHost || !loaded || !loaded.bvh) return null;
  const w = previewHost.clientWidth;
  const hPx = previewHost.clientHeight;
  if (w < 4 || hPx < 4) return null;
  const b = cameraBasis(preview.renderer, w, hPx);
  const nx = (offsetX / w) * 2 - 1;
  const ny = 1 - (offsetY / hPx) * 2;
  const bounds = loaded.mesh.bounds;
  const diag = Math.hypot(bounds[1] - bounds[0], bounds[3] - bounds[2], bounds[5] - bounds[4]) || 100;
  const onFocal = add(b.fp, add(mul(b.right, nx * b.halfW), mul(b.trueUp, ny * b.halfH)));
  const origin = sub(onFocal, mul(b.fwd, diag));
  const hit = pickMeshRay(loaded.mesh, loaded.bvh, origin, b.fwd);
  return hit ? hit.point : null;
}

function lookPreview(name) {
  if (!preview || !loaded) return;
  const { dir, up } = LOOKS[name] || LOOKS.front;
  const b = loaded.mesh.bounds;
  const c = [(b[0] + b[1]) / 2, (b[2] + b[3]) / 2, (b[4] + b[5]) / 2];
  const cam = preview.renderer.getActiveCamera();
  cam.setParallelProjection(true);
  cam.setFocalPoint(...c);
  cam.setPosition(c[0] - dir[0], c[1] - dir[1], c[2] - dir[2]);
  cam.setViewUp(...up);
  cam.orthogonalizeViewUp();
  preview.renderer.resetCamera();
  cam.elevation(-12);
  cam.azimuth(12);
  cam.orthogonalizeViewUp();
  cam.zoom(1.3);
  preview.renderer.resetCameraClippingRange();
  preview.renderWindow.render();
  drawPreviewMarkers();
}

function drawPreviewMarkers() {
  if (!previewSvg) return;
  previewSvg.replaceChildren();
  const cur = ms();
  if (!preview || !cur || !loaded) return;
  const w = previewHost.clientWidth;
  const hPx = previewHost.clientHeight;
  if (w < 4 || hPx < 4) return;
  const b = cameraBasis(preview.renderer, w, hPx);
  const bounds = loaded.mesh.bounds;
  const diag = Math.hypot(bounds[1] - bounds[0], bounds[3] - bounds[2], bounds[5] - bounds[4]) || 100;
  const pts = cur.points || [];
  pts.forEach((pair, i) => {
    if (!pair.scan) return;
    const xy = previewWorldToCanvas(pair.scan);
    if (!xy) return;
    let occluded = false;
    if (loaded.bvh) {
      const origin = sub(pair.scan, mul(b.fwd, diag));
      const hit = pickMeshRay(loaded.mesh, loaded.bvh, origin, b.fwd);
      if (hit && hit.dist < diag - 0.6) occluded = true;
    }
    const op = occluded ? 0.42 : 1;
    const col = pointColor(i);
    const active = moveIdx === i;
    previewSvg.append(svgEl('circle', {
      cx: xy[0],
      cy: xy[1],
      r: active ? 6 : 4.5,
      fill: col,
      stroke: active ? '#FFFFFF' : '#0B0E14',
      'stroke-width': active ? 2 : 1.5,
      opacity: op,
    }));
    const lbl = svgEl('text', {
      x: xy[0] + 7,
      y: xy[1] + 4,
      'font-size': 11,
      'font-weight': 600,
      fill: col,
      stroke: '#0B0E14',
      'stroke-width': 3,
      'paint-order': 'stroke',
      opacity: op,
      'font-family': 'Geist, system-ui, sans-serif',
    });
    lbl.textContent = String(i + 1);
    previewSvg.append(lbl);
  });
}

function hitPreviewPoint(offsetX, offsetY, isTouch) {
  const cur = ms();
  if (!cur || !preview) return -1;
  const tol = isTouch ? 15 : 9;
  let best = -1;
  let bestD = tol;
  (cur.points || []).forEach((pair, i) => {
    if (!pair.scan) return;
    const xy = previewWorldToCanvas(pair.scan);
    if (!xy) return;
    const d = Math.hypot(xy[0] - offsetX, xy[1] - offsetY);
    if (d <= bestD) {
      bestD = d;
      best = i;
    }
  });
  return best;
}

function ensurePreview() {
  if (preview || !previewHost) return;
  const win = vtkGenericRenderWindow.newInstance({ background: [0, 0, 0, 0], listenWindowResize: false });
  win.setContainer(previewHost);
  const renderer = win.getRenderer();
  const renderWindow = win.getRenderWindow();
  const cam = renderer.getActiveCamera();
  cam.setParallelProjection(true);
  const subCam = cam.onModified(() => drawPreviewMarkers());
  const ro = new ResizeObserver(() => {
    win.resize();
    if (previewSvg && previewHost) {
      previewSvg.setAttribute('viewBox', `0 0 ${previewHost.clientWidth || 1} ${previewHost.clientHeight || 1}`);
    }
    drawPreviewMarkers();
  });
  ro.observe(previewHost);
  preview = { win, renderer, renderWindow, actor: null, mapper: null, subCam, ro };
}

function mountPreviewMesh() {
  if (!loaded || !previewHost) return;
  ensurePreview();
  if (preview.actor) {
    preview.renderer.removeActor(preview.actor);
    preview.actor.delete();
    preview.mapper.delete();
    preview.actor = null;
    preview.mapper = null;
  }
  const pd = vtkPolyData.newInstance();
  pd.getPoints().setData(loaded.mesh.positions, 3);
  pd.getPolys().setData(loaded.cells);
  if (loaded.mesh.normals) {
    pd.getPointData().setNormals(vtkDataArray.newInstance({ name: 'Normals', numberOfComponents: 3, values: loaded.mesh.normals }));
  }
  if (loaded.mesh.colors) {
    pd.getPointData().setScalars(vtkDataArray.newInstance({ name: 'Colours', numberOfComponents: 3, values: loaded.mesh.colors }));
  }
  const mapper = vtkMapper.newInstance();
  mapper.setInputData(pd);
  mapper.setScalarVisibility(!!loaded.mesh.colors);
  if (loaded.mesh.colors) {
    mapper.setScalarModeToUsePointData();
    mapper.setColorModeToDirectScalars();
  }
  const actor = vtkActor.newInstance();
  actor.setMapper(mapper);
  const p = actor.getProperty();
  p.setColor(0.925, 0.882, 0.788);
  p.setInterpolationToPhong();
  p.setAmbient(0.22);
  p.setDiffuse(0.86);
  p.setSpecular(0.22);
  p.setSpecularPower(24);
  preview.renderer.addActor(actor);
  preview.actor = actor;
  preview.mapper = mapper;
  lookPreview('front');
}

function destroyPreview() {
  if (!preview) return;
  try {
    preview.ro.disconnect();
    preview.subCam.unsubscribe();
    if (preview.actor) {
      preview.renderer.removeActor(preview.actor);
      preview.actor.delete();
      preview.mapper.delete();
    }
    preview.win.delete();
  } catch {
    /* already torn down */
  }
  preview = null;
  if (previewSvg) previewSvg.replaceChildren();
}

// ───────────────────────── CBCT 3D actor ─────────────────────────

function effectiveVisible() {
  const cur = ms();
  if (!cur) return false;
  if (readOnly && roVisible !== null) return roVisible;
  return cur.visible !== false;
}

function effectiveOpacity() {
  const cur = ms();
  if (!cur) return 70;
  if (readOnly && roOpacity !== null) return roOpacity;
  return Number.isFinite(cur.opacity) ? cur.opacity : 70;
}

function dropActor3d() {
  if (!actor3d) return;
  const v = vp('threeD');
  if (v && v.getActor(actor3d.uid)) v.removeActors([actor3d.uid]);
  removeExtraActor(actor3d.actor);
  const m = actor3d.actor.getMapper();
  actor3d.actor.delete();
  if (m) m.delete();
  actor3d = null;
  if (v && !is3dHidden()) v.render();
}

function rebuildActor3d() {
  dropActor3d();
  const cur = ms();
  const v = vp('threeD');
  if (!v || !loaded || !placed() || !isDental()) return;
  const pd = vtkPolyData.newInstance();
  pd.getPoints().setData(loaded.mesh.positions, 3);
  pd.getPolys().setData(loaded.cells);
  if (loaded.mesh.normals) {
    pd.getPointData().setNormals(vtkDataArray.newInstance({ name: 'Normals', numberOfComponents: 3, values: loaded.mesh.normals }));
  }
  const mapper = vtkMapper.newInstance({ scalarVisibility: false });
  mapper.setInputData(pd);
  const actor = vtkActor.newInstance();
  actor.setMapper(mapper);
  const op = effectiveOpacity() / 100;
  const prop = actor.getProperty();
  prop.setColor(...SCAN_COLOR);
  prop.setOpacity(op);
  prop.setBackfaceCulling(op < 1);
  prop.setAmbient(0.2);
  prop.setDiffuse(0.84);
  prop.setSpecular(0.22);
  prop.setSpecularPower(22);
  actor.setUserMatrix(toVtkMatrix(cur.transform));
  actor.setVisibility(effectiveVisible());
  const uid = `cbctMouthScan${++actorCounter}`;
  actor3d = { uid, actor };
  addExtraActor(actor);
  v.addActor(actor3d);
  applyCut(false);
  if (!is3dHidden()) v.render();
}

function syncActor3d() {
  const cur = ms();
  const v = vp('threeD');
  if (!v || !isDental() || !loaded || !placed()) {
    if (actor3d) dropActor3d();
    return;
  }
  if (!actor3d) {
    rebuildActor3d();
    return;
  }
  if (!v.getActor(actor3d.uid)) {
    v.addActor(actor3d);
    applyCut(false);
  }
  const op = effectiveOpacity() / 100;
  actor3d.actor.setUserMatrix(toVtkMatrix(cur.transform));
  actor3d.actor.setVisibility(effectiveVisible());
  actor3d.actor.getProperty().setOpacity(op);
  actor3d.actor.getProperty().setBackfaceCulling(op < 1);
  if (!is3dHidden()) v.render();
}

// ───────────────────────── Slice & 3D overlays ─────────────────────────

function drawSlice(id) {
  if (!sliceGroups[id]) {
    sliceGroups[id] = svgEl('g', { class: 'mouthscan' });
    ui.frames[id].svg.prepend(sliceGroups[id]);
  }
  const g = sliceGroups[id];
  g.replaceChildren();
  const v = vp(id);
  const cur = ms();
  if (!v || !core.geo || !isDental() || !cur) return;

  const cam = v.getCamera();
  const n = cam.viewPlaneNormal;
  const o = cam.focalPoint;

  if (loaded && loaded.bvh && placed() && effectiveVisible()) {
    const segs = sliceMeshPlane(loaded.mesh, loaded.bvh, o, n, cur.transform);
    if (segs.length >= 6) {
      const dParts = [];
      for (let i = 0; i < segs.length; i += 6) {
        const a = v.worldToCanvas([segs[i], segs[i + 1], segs[i + 2]]);
        const b = v.worldToCanvas([segs[i + 3], segs[i + 4], segs[i + 5]]);
        if (Math.hypot(b[0] - a[0], b[1] - a[1]) < 0.4) continue;
        dParts.push('M', a[0].toFixed(1), ' ', a[1].toFixed(1), 'L', b[0].toFixed(1), ' ', b[1].toFixed(1));
      }
      if (dParts.length) {
        g.append(svgEl('path', {
          d: dParts.join(''),
          fill: 'none',
          stroke: SCAN_LINE,
          'stroke-width': 1.6,
          'stroke-linecap': 'round',
          opacity: 0.92,
        }));
      }
    }
  }

  const onSlice = Math.max(1.2, Math.max(...core.geo.spacing) * 0.9);
  (cur.points || []).forEach((pair, i) => {
    if (!pair.cbct) return;
    const distMm = Math.abs(dot(sub(pair.cbct, o), n));
    const near = distMm <= onSlice;
    const q = v.worldToCanvas(pair.cbct);
    const col = pointColor(i);
    const active = moveIdx === i;
    const op = near ? 1 : 0.3;
    g.append(svgEl('circle', {
      cx: q[0],
      cy: q[1],
      r: active ? 6 : near ? 5 : 3.5,
      fill: col,
      stroke: active ? '#FFFFFF' : '#0B0E14',
      'stroke-width': active ? 2 : 1.5,
      opacity: op,
    }));
    const lbl = svgEl('text', {
      x: q[0] + 7,
      y: q[1] + 4,
      'font-size': 11,
      'font-weight': 600,
      fill: col,
      stroke: '#0B0E14',
      'stroke-width': 3,
      'paint-order': 'stroke',
      opacity: op,
      'font-family': 'Geist, system-ui, sans-serif',
    });
    lbl.textContent = String(i + 1);
    g.append(lbl);
  });
}

function draw3dOverlay() {
  const frame = ui && ui.frames && ui.frames.threeD;
  const v = vp('threeD');
  if (!frame || !v) return;
  if (!group3d) {
    group3d = svgEl('g', { class: 'mouthscan-3d' });
    frame.svg.append(group3d);
  }
  group3d.replaceChildren();
  const cur = ms();
  if (!cur || !isDental() || is3dHidden()) return;
  (cur.points || []).forEach((pair, i) => {
    if (!pair.cbct) return;
    const q = v.worldToCanvas(pair.cbct);
    const col = pointColor(i);
    const active = moveIdx === i;
    group3d.append(svgEl('circle', {
      cx: q[0],
      cy: q[1],
      r: active ? 6 : 4.5,
      fill: col,
      stroke: active ? '#FFFFFF' : '#0B0E14',
      'stroke-width': active ? 2 : 1.5,
    }));
    const lbl = svgEl('text', {
      x: q[0] + 7,
      y: q[1] + 4,
      'font-size': 11,
      'font-weight': 600,
      fill: col,
      stroke: '#0B0E14',
      'stroke-width': 3,
      'paint-order': 'stroke',
      'font-family': 'Geist, system-ui, sans-serif',
    });
    lbl.textContent = String(i + 1);
    group3d.append(lbl);
  });
}

function redraw(with3d = false) {
  if (!ui) return;
  if (with3d) redraw.need3d = true;
  if (drawQueued) return;
  drawQueued = true;
  requestAnimationFrame(() => {
    drawQueued = false;
    try {
      for (const id of MPR) drawSlice(id);
      draw3dOverlay();
      drawPreviewMarkers();
      if (redraw.need3d) {
        redraw.need3d = false;
        syncActor3d();
      } else if (actor3d) {
        const v = vp('threeD');
        if (v && !v.getActor(actor3d.uid)) {
          v.addActor(actor3d);
          applyCut(false);
        }
      }
    } catch (err) {
      console.warn('CBCT viewer: mouth scan overlay', err);
    }
  });
}

// ───────────────────────── Panel UI ─────────────────────────

function buildPanel() {
  const filePick = h('select', {
    class: 'libpick',
    'aria-label': 'Patient mouth scan',
    onchange: () => {
      if (readOnly) return;
      const id = filePick.value;
      if (!id) {
        clearMouthScan();
        return;
      }
      if (id === '__gone__') return;
      const files = (state.mouthScans && state.mouthScans.files) || [];
      const found = files.find((f) => f.id === id);
      if (!found) return;
      const sameFile = ms() && ms().fileId === id;
      if (!sameFile) {
        loadSeq++;
        loadingId = '';
        requestedId = '';
        loadError = '';
        moveIdx = -1;
        undoStack = [];
        fitResult = null;
        dropLoadedMesh();
        updateMouthScan({
          fileId: found.id,
          fileName: found.name,
          points: [],
          transform: null,
          visible: true,
          opacity: 70,
        });
      }
      requestFile(found.id);
    },
  });

  const stage = h('div', { class: 'scanstage' });
  const ov = svgEl('svg', { class: 'scanov' });
  previewHost = stage;
  previewSvg = ov;

  const lookBtns = [['front', 'Front'], ['top', 'Top'], ['side', 'Side']].map(([k, label]) =>
    h('button', { class: 'scanbtn', type: 'button', text: label, onclick: () => lookPreview(k) }),
  );
  const expandBtn = h('button', {
    class: 'scanbtn',
    type: 'button',
    text: 'Larger',
    onclick: () => {
      previewBig = !previewBig;
      scanBox.classList.toggle('big', previewBig);
      expandBtn.textContent = previewBig ? 'Smaller' : 'Larger';
      if (preview) {
        requestAnimationFrame(() => {
          preview.win.resize();
          if (previewSvg && previewHost) {
            previewSvg.setAttribute('viewBox', `0 0 ${previewHost.clientWidth || 1} ${previewHost.clientHeight || 1}`);
          }
          drawPreviewMarkers();
        });
      }
    },
  });
  const scanBar = h('div', { class: 'scanbar' }, ...lookBtns, h('span', { class: 'spacer' }), expandBtn);
  const scanBox = h('div', { class: 'scanbox' }, stage, ov, scanBar);

  // Direct drag-to-move or click-to-place on the mouth scan preview.
  let scanDown = null;
  let scanDrag = null;
  stage.addEventListener('pointerdown', (e) => {
    if (readOnly || e.button !== 0 || !e.isPrimary || !loaded || !ms()) return;
    const r = stage.getBoundingClientRect();
    const ox = e.clientX - r.left;
    const oy = e.clientY - r.top;
    const hitIdx = hitPreviewPoint(ox, oy, e.pointerType === 'touch');
    if (hitIdx >= 0) {
      e.stopImmediatePropagation();
      stage.setPointerCapture(e.pointerId);
      scanDrag = { idx: hitIdx, before: clonePoints(ms().points), moved: false };
      return;
    }
    scanDown = { x: e.clientX, y: e.clientY };
  }, true);

  stage.addEventListener('pointermove', (e) => {
    if (!scanDrag) return;
    e.stopImmediatePropagation();
    const r = stage.getBoundingClientRect();
    const pt = previewPick(e.clientX - r.left, e.clientY - r.top);
    if (!pt) return;
    scanDrag.moved = true;
    const pts = clonePoints(ms().points);
    if (pts[scanDrag.idx]) {
      pts[scanDrag.idx].scan = pt;
      setPointsAndFit(pts);
    }
  }, true);

  stage.addEventListener('pointerup', (e) => {
    if (scanDrag) {
      e.stopImmediatePropagation();
      if (scanDrag.moved) {
        undoStack.push(scanDrag.before);
        render();
      }
      scanDrag = null;
      return;
    }
    if (!scanDown) return;
    const moved = Math.hypot(e.clientX - scanDown.x, e.clientY - scanDown.y) > (e.pointerType === 'touch' ? 9 : 4);
    scanDown = null;
    if (moved || readOnly || !loaded || !ms()) return;
    const needPoints = (ms().points || []).filter((p) => p.scan && p.cbct).length < MIN_POINTS;
    if (state.tool !== 'join' && moveIdx < 0 && !needPoints) return;
    const r = stage.getBoundingClientRect();
    const pt = previewPick(e.clientX - r.left, e.clientY - r.top);
    if (!pt) return;
    if (state.tool !== 'join') set({ tool: 'join' });
    placePoint('scan', pt);
  }, true);

  const pickBtn = h('button', {
    class: 'chip',
    type: 'button',
    text: 'Pick points',
    title: 'Click matching spots on the mouth scan and CBCT teeth',
    onclick: () => set({ tool: state.tool === 'join' ? 'crosshair' : 'join' }),
  });
  const undoBtn = h('button', { class: 'chip', type: 'button', text: 'Undo', onclick: undoPoint });
  const clearBtn = h('button', { class: 'chip', type: 'button', text: 'Clear points', onclick: clearPoints });
  const removeBtn = h('button', { class: 'chip', type: 'button', text: 'Remove scan', onclick: clearMouthScan });
  const editTools = h('div', { class: 'chips' }, pickBtn, undoBtn, clearBtn, removeBtn);

  const pairRow = h('div', { class: 'chips joinpairs' });
  const showBtn = h('button', {
    class: 'chip',
    type: 'button',
    text: 'Show scan',
    onclick: () => {
      if (readOnly) {
        roVisible = !effectiveVisible();
        render();
        redraw(true);
      } else {
        updateMouthScan({ visible: !effectiveVisible() });
      }
    },
  });
  const opVal = h('span', { class: 'val' });
  const opSlider = slider(15, 100, 1, (v) => {
    if (readOnly) {
      roOpacity = v;
      render();
      redraw(true);
    } else {
      updateMouthScan({ opacity: v });
    }
  });
  const viewRow = h('div', { class: 'joinview' }, h('div', { class: 'chips' }, showBtn), row('Opacity', opSlider.el, opVal));

  const statusNote = h('p', { class: 'pnote', role: 'status' });
  const gapNote = h('p', { class: 'pnote' });
  const gapHint = h('p', { class: 'pnote' });
  const fileNote = h('p', { class: 'pnote' });

  const el = section(
    'Mouth scan',
    filePick,
    fileNote,
    scanBox,
    editTools,
    pairRow,
    viewRow,
    statusNote,
    gapNote,
    gapHint,
  );

  function render() {
    const info = state.mouthScans;
    const dental = isDental();
    const cur = ms();
    const hiddenBySpecialty = info && info.available === false;
    const hiddenInRo = readOnly && !cur;
    el.style.display = dental && !hiddenBySpecialty && !hiddenInRo ? '' : 'none';
    if (!dental || hiddenBySpecialty || hiddenInRo) return;

    const linked = !info || info.linked !== false;
    const files = (info && Array.isArray(info.files) && info.files) || [];

    filePick.style.display = !readOnly && linked && (files.length || (cur && cur.fileId)) ? '' : 'none';
    filePick.replaceChildren(
      h('option', { value: '', text: 'Choose mouth scan…' }),
      ...files.map((f) => h('option', { value: f.id, text: f.name })),
      ...(cur && cur.fileId && !files.some((f) => f.id === cur.fileId)
        ? [h('option', { value: '__gone__', text: cur.fileName || 'Saved mouth scan' })]
        : []),
    );
    filePick.value = cur && cur.fileId
      ? (files.some((f) => f.id === cur.fileId) ? cur.fileId : '__gone__')
      : '';

    if (!linked) {
      fileNote.textContent = 'Link this scan to a patient to open their mouth scan.';
      fileNote.className = 'pnote';
      fileNote.style.display = '';
    } else if (info && !files.length && !(cur && cur.fileId)) {
      fileNote.textContent = 'No STL, PLY or OBJ file found for this patient.';
      fileNote.className = 'pnote';
      fileNote.style.display = '';
    } else if (loadError) {
      fileNote.textContent = loadError;
      fileNote.className = 'pnote bad';
      fileNote.style.display = '';
    } else if (loadingId) {
      fileNote.textContent = 'Opening mouth scan…';
      fileNote.className = 'pnote';
      fileNote.style.display = '';
    } else if (readOnly && cur) {
      fileNote.textContent = cur.fileName || 'Mouth scan attached';
      fileNote.className = 'pnote';
      fileNote.style.display = '';
    } else {
      fileNote.textContent = '';
      fileNote.style.display = 'none';
    }

    const hasMesh = !!(loaded && cur && loaded.fileId === cur.fileId);
    const hasScan = !!(cur && cur.fileId);
    if ((!hasMesh || readOnly) && previewBig) {
      previewBig = false;
      scanBox.classList.remove('big');
      expandBtn.textContent = 'Larger';
    }
    scanBox.style.display = hasMesh && !readOnly ? '' : 'none';
    editTools.style.display = hasScan && !readOnly ? '' : 'none';
    pickBtn.classList.toggle('on', state.tool === 'join');
    pickBtn.disabled = !hasMesh;
    undoBtn.disabled = !undoStack.length;
    clearBtn.disabled = !(cur && cur.points && cur.points.length);

    const pts = (cur && cur.points) || [];
    pairRow.style.display = hasScan && pts.length && !readOnly ? '' : 'none';
    pairRow.replaceChildren(
      ...pts.map((p, i) => {
        const ready = !!(p.scan && p.cbct);
        const tag = ready ? `${i + 1}` : p.scan ? `${i + 1}·scan` : `${i + 1}·CBCT`;
        const b = h('button', {
          class: `chip${moveIdx === i ? ' on' : ''}`,
          type: 'button',
          title: 'Click to move this point',
          onclick: () => {
            moveIdx = moveIdx === i ? -1 : i;
            if (moveIdx === i) {
              if (p.cbct && core.crosshair) core.crosshair.setToolCenter([...p.cbct]);
              if (state.tool !== 'join') set({ tool: 'join' });
            }
            render();
            redraw();
          },
        }, h('i', { class: 'jdot', style: `background:${pointColor(i)}` }), tag);
        return b;
      }),
    );

    const aligned = !!placed();
    viewRow.style.display = aligned && hasMesh ? '' : 'none';
    showBtn.classList.toggle('on', effectiveVisible());
    showBtn.textContent = effectiveVisible() ? 'Showing scan' : 'Scan hidden';
    const op = Math.round(effectiveOpacity());
    opSlider.set(op);
    opVal.textContent = `${op}%`;

    // Status, unit check, refusal reason, and neutral gap readout.
    const unitHint = hasMesh ? boundsUnitHint(loaded.mesh.bounds) : null;
    const completeCount = pts.filter((p) => p.scan && p.cbct).length;
    let status = '';
    let bad = false;

    if (!hasScan) {
      status = '';
    } else if (unitHint) {
      status = unitHint;
      bad = true;
    } else if (fitResult && !fitResult.ok && (completeCount >= MIN_POINTS || fitResult.reason === 'units')) {
      status = fitResult.message;
      bad = true;
    } else if (!readOnly) {
      if (moveIdx >= 0) {
        status = `Click on the mouth scan or CBCT to move point ${moveIdx + 1}.`;
      } else {
        const needScan = pts.findIndex((p) => !p.scan);
        const needCbct = pts.findIndex((p) => !p.cbct);
        if (needScan >= 0) {
          status = `Click point ${needScan + 1} on the mouth scan.`;
        } else if (needCbct >= 0) {
          status = `Click point ${needCbct + 1} on the CBCT teeth (slice or 3D).`;
        } else if (completeCount < MIN_POINTS) {
          status = `Click point ${pts.length + 1} on the mouth scan and CBCT teeth (need ${MIN_POINTS} to ${MAX_POINTS}).`;
        } else if (completeCount < MAX_POINTS) {
          status = `${completeCount} pairs matched. Click another spot (up to ${MAX_POINTS}) or drag a point to adjust.`;
        } else {
          status = `${MAX_POINTS} pairs matched. Click a point number or drag on a slice to adjust.`;
        }
      }
    }

    statusNote.textContent = status;
    statusNote.className = `pnote${bad ? ' bad' : ''}`;
    statusNote.style.display = status ? '' : 'none';

    if (aligned && fitResult && fitResult.ok) {
      gapNote.textContent = `Average gap: ${fitResult.meanGap.toFixed(1)} mm · Largest: ${fitResult.maxGap.toFixed(1)} mm`;
      gapNote.style.display = '';
      gapHint.textContent = 'Only shows how well your points agree. Check on the slices that the line follows the teeth.';
      gapHint.style.display = '';
    } else {
      gapNote.textContent = '';
      gapNote.style.display = 'none';
      gapHint.textContent = '';
      gapHint.style.display = 'none';
    }
  }

  return { el, render };
}

// ───────────────────────── Wiring ─────────────────────────

function findSliceHit(id, clientX, clientY, isTouch) {
  const cur = ms();
  const v = vp(id);
  const host = core.hosts[id];
  if (!cur || !v || !core.geo || !host) return -1;
  const r = host.getBoundingClientRect();
  const sx = clientX - r.left;
  const sy = clientY - r.top;
  const cam = v.getCamera();
  const onSlice = Math.max(1.2, Math.max(...core.geo.spacing) * 0.9);
  const tol = isTouch ? 16 : 10;
  let best = -1;
  let bestD = tol;
  (cur.points || []).forEach((pair, i) => {
    if (!pair.cbct) return;
    if (Math.abs(dot(sub(pair.cbct, cam.focalPoint), cam.viewPlaneNormal)) > onSlice) return;
    const q = v.worldToCanvas(pair.cbct);
    const d = Math.hypot(q[0] - sx, q[1] - sy);
    if (d <= bestD) {
      bestD = d;
      best = i;
    }
  });
  return best;
}

export function initJoin(userInterface) {
  ui = userInterface;
  panel = buildPanel();
  const pin = document.querySelector('.panel .pin');
  if (pin) pin.append(panel.el);
  panel.render();

  Object.assign(window.CbctViewer, {
    setMouthScans: (info) => set({ mouthScans: info || { available: false, files: [] } }),
    setMouthScanFile: (data) => {
      if (!data) return;
      const cur = ms();
      if (!cur || (data.fileId && data.fileId !== cur.fileId)) return;
      if (data.error) {
        loadSeq++;
        loadingId = '';
        requestedId = '';
        loadError = data.error;
        dropLoadedMesh();
        panel.render();
        redraw(true);
        return;
      }
      if (data.url) openScanUrl(data.fileId, data.name || cur.fileName || '', data.url);
    },
  });

  bus.emit('post', { type: 'mouth-scans' });

  // Slice views: click to place CBCT point, or drag an existing CBCT point to move it.
  for (const id of MPR) {
    const host = core.hosts[id];
    host.addEventListener(Enums.Events.CAMERA_MODIFIED, () => redraw());
    let down = null;
    let dragging = null;

    host.addEventListener('pointerdown', (e) => {
      if (readOnly || e.button !== 0 || !e.isPrimary || state.tool !== 'join' || !core.volumeId || !ms()) return;
      const hitIdx = findSliceHit(id, e.clientX, e.clientY, e.pointerType === 'touch');
      if (hitIdx >= 0) {
        e.stopImmediatePropagation();
        host.setPointerCapture(e.pointerId);
        dragging = { idx: hitIdx, before: clonePoints(ms().points), moved: false };
        return;
      }
      down = { x: e.clientX, y: e.clientY };
    }, true);

    host.addEventListener('pointermove', (e) => {
      if (!dragging) return;
      e.stopImmediatePropagation();
      const r = host.getBoundingClientRect();
      const p = vp(id).canvasToWorld([e.clientX - r.left, e.clientY - r.top]);
      dragging.moved = true;
      const pts = clonePoints(ms().points);
      if (pts[dragging.idx]) {
        pts[dragging.idx].cbct = [...p];
        setPointsAndFit(pts);
      }
    }, true);

    host.addEventListener('pointerup', (e) => {
      if (dragging) {
        e.stopImmediatePropagation();
        if (dragging.moved) {
          undoStack.push(dragging.before);
          panel.render();
        }
        dragging = null;
        return;
      }
      if (!down || state.tool !== 'join' || !core.volumeId) return;
      const moved = Math.hypot(e.clientX - down.x, e.clientY - down.y) > (e.pointerType === 'touch' ? 9 : 4);
      down = null;
      if (moved) return;
      const r = host.getBoundingClientRect();
      const p = vp(id).canvasToWorld([e.clientX - r.left, e.clientY - r.top]);
      placePoint('cbct', p);
    }, true);
  }

  core.hosts.threeD.addEventListener(Enums.Events.CAMERA_MODIFIED, () => redraw());
  bus.on('cbct-3d-pick', (p) => {
    if (state.tool === 'join' && !readOnly && ms()) placePoint('cbct', p);
  });

  window.addEventListener('resize', () => redraw());
  window.addEventListener('keydown', (e) => {
    if (state.tool !== 'join' || e.target instanceof HTMLInputElement || e.target instanceof HTMLTextAreaElement) return;
    if (e.key === 'Backspace' || e.key === 'Delete') {
      e.preventDefault();
      undoPoint();
    }
  });

  subscribe((s, changed) => {
    if (changed.has('phase') && s.phase === 'empty') {
      loadSeq++;
      loadingId = '';
      requestedId = '';
      loadError = '';
      moveIdx = -1;
      undoStack = [];
      fitResult = null;
      roVisible = null;
      roOpacity = null;
      dropLoadedMesh();
    }
    if (changed.has('phase') && s.phase === 'full') {
      const cur = ms();
      if (cur && cur.fileId) {
        syncFitFromPoints(false);
        requestFile(cur.fileId);
      }
      if (isDental()) bus.emit('post', { type: 'mouth-scans' });
    }
    if (['plan', 'tool', 'phase', 'mouthScans', 'meta'].some((k) => changed.has(k))) {
      const cur = ms();
      if (cur && cur.fileId && s.phase === 'full' && (!loaded || loaded.fileId !== cur.fileId) && !loadError) {
        requestFile(cur.fileId);
      }
      panel.render();
    }
    if (changed.has('plan') || changed.has('phase')) redraw(true);
    else if (['layout', 'focus', 'panelOpen'].some((k) => changed.has(k))) redraw();
  });
}
