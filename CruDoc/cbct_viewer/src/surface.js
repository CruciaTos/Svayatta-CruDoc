// Surface meshes for the 3D view: the normal looks draw surfaces (like a game,
// each pixel is touched about once) instead of casting rays through the volume.
// One mesh per tissue, each its own actor, so a tissue can be shown or hidden.
// The meshes are built in a worker (mesher.js) from the volume the slice views
// hold, sampled down to at most GRID voxels per axis.
import vtkActor from '@kitware/vtk.js/Rendering/Core/Actor.js';
import vtkMapper from '@kitware/vtk.js/Rendering/Core/Mapper.js';
import vtkPolyData from '@kitware/vtk.js/Common/DataModel/PolyData.js';
import vtkDataArray from '@kitware/vtk.js/Common/Core/DataArray.js';
import MesherWorker from './mesher.worker.js?worker&inline';
import { core, vp } from './core.js';
import { state } from './state.js';

const GRID = { pc: 384, tablet: 224 }; // voxels per axis of the grid a mesh is built from

let worker = null;
let lastId = 0;
let meshRequest = 1e9; // ids of meshGrid, apart from the surface builds
const waiting = new Map();
const sourceIds = new WeakMap();
let sourceCount = 0;
let meshCount = 0;
let shown = null; // { key, entries: [{ uid, actor }] } on the 3D view

// For the test scripts (with ?debug).
export const meshStats = { ms: 0, triangles: 0, grid: null };

function getWorker() {
  if (worker) return worker;
  worker = new MesherWorker();
  worker.onmessage = (e) => {
    const w = waiting.get(e.data.id);
    if (!w) return;
    waiting.delete(e.data.id);
    if (e.data.error) w.reject(new Error(e.data.error));
    else w.resolve(e.data);
  };
  worker.onerror = (e) => {
    for (const w of waiting.values()) w.reject(new Error(e.message || 'mesh worker failed'));
    waiting.clear();
    worker = null;
  };
  return worker;
}

const gridLimit = () => GRID[state.deviceClass] || GRID.pc;

function sourceId() {
  const v = core.voxels;
  if (!v) return 0;
  if (!sourceIds.has(v)) sourceIds.set(v, ++sourceCount);
  return sourceIds.get(v);
}

// Which meshes a look wants: rebuilt only when this changes.
export const surfaceKey = (specs, passes) => `${sourceId()}|${gridLimit()}|${passes}|${specs.map((s) => Math.round(s.iso)).join(',')}`;
export const shownKey = () => (shown ? shown.key : '');

// The slice views' volume, brought down to the grid (a Float32Array the worker
// may own). Each value is the mean of the voxels it stands for, not one of them:
// less noise on the surface and no steps.
function sample() {
  const src = core.voxels;
  const g = core.geo;
  const s = Math.max(1, Math.ceil(Math.max(...g.dims) / gridLimit()));
  const [nx, ny] = g.dims;
  const dims = g.dims.map((n) => Math.max(1, Math.floor(n / s)));
  const grid = new Float32Array(dims[0] * dims[1] * dims[2]);
  const share = 1 / (s * s * s);
  for (let k = 0; k < dims[2] * s; k++) {
    for (let j = 0; j < dims[1] * s; j++) {
      const row = (k * ny + j) * nx;
      const to = (((k / s) | 0) * dims[1] + ((j / s) | 0)) * dims[0];
      if (s === 1) for (let i = 0; i < dims[0]; i++) grid[to + i] = src[row + i];
      else for (let i = 0, p = row; i < dims[0]; i++) {
        let sum = 0;
        for (let a = 0; a < s; a++) sum += src[p++];
        grid[to + i] += sum * share;
      }
    }
  }
  // The middle of the first block of voxels.
  const d = g.direction;
  const half = g.spacing.map((x) => ((s - 1) / 2) * x);
  const origin = g.origin.map((o, a) => o + half[0] * d[a] + half[1] * d[3 + a] + half[2] * d[6 + a]);
  return { grid, dims, geo: { spacing: g.spacing.map((x) => x * s), origin, direction: [...d] } };
}

// How a surface is lit. `open` (shade.js) comes in as the red of the point's
// colour. A warm key light over the left shoulder, a cool one from the right
// and below, a soft sheen, and darkness in the gaps. A see-through surface is
// clear where you look straight at it and fills in toward its edge, like glass,
// so its shape stays readable with the parts inside it in full view.
const LIGHT = `
  float open = vertexColorVSOutput.r;
  vec3 n = normalVCVSOutput;
  vec3 base = pow(diffuseColorUniform, vec3(2.2));
  float key = max(0.0, dot(n, normalize(vec3(-0.45, 0.6, 0.75))));
  float fill = max(0.0, dot(n, normalize(vec3(0.75, -0.15, 0.5))));
  float sky = 0.5 + 0.5 * n.y;
  float facing = clamp(n.z, 0.0, 1.0);
  float edge = pow(1.0 - facing, 3.0);
  vec3 lit = base * (vec3(1.0, 0.965, 0.91) * key * 1.25 * mix(open, 1.0, 0.25)
    + vec3(0.62, 0.74, 1.0) * fill * 0.16 * open
    + mix(vec3(0.08, 0.075, 0.08), vec3(0.17, 0.19, 0.22), sky) * open * open);
  float shine = pow(max(0.0, dot(n, normalize(vec3(-0.225, 0.3, 0.875)))), specularPowerUniform);
  lit += vec3(1.0, 0.98, 0.95) * shine * specular * open;
  lit += vec3(0.55, 0.7, 1.0) * edge * 0.1 * open;
  lit = lit * (1.0 + lit * 0.25) / (1.0 + lit * 0.4);
  float solid = opacity >= 0.999 ? 1.0 : clamp(opacity * (0.5 + 3.4 * pow(1.0 - facing, 1.8)), 0.0, 1.0);
  gl_FragData[0] = vec4(pow(lit, vec3(1.0 / 2.2)), solid);
  //VTK::Light::Impl`;

function makeActor(m) {
  const pd = vtkPolyData.newInstance();
  pd.getPoints().setData(m.points, 3);
  pd.getPolys().setData(m.polys);
  pd.getPointData().setNormals(vtkDataArray.newInstance({ numberOfComponents: 3, values: m.normals, name: 'Normals' }));
  const open = m.open || new Uint8Array(m.points.length / 3).fill(255);
  const shade = new Uint8Array(open.length * 3);
  for (let i = 0; i < open.length; i++) shade.fill(open[i], i * 3, i * 3 + 3);
  pd.getPointData().setScalars(vtkDataArray.newInstance({ numberOfComponents: 3, values: shade, name: 'open' }));
  const mapper = vtkMapper.newInstance({ scalarVisibility: true });
  mapper.setColorModeToDirectScalars();
  mapper.setInputData(pd);
  mapper.getViewSpecificProperties().OpenGL = {
    ShaderReplacements: [{ shaderType: 'Fragment', originalValue: '//VTK::Light::Impl', replaceFirst: false, replacementValue: LIGHT, replaceAll: false }],
  };
  const actor = vtkActor.newInstance();
  actor.setMapper(mapper);
  actor.setVisibility(false);
  return { uid: `cbctMesh${++meshCount}`, actor, points: m.points, polys: m.polys };
}

// Builds the meshes for `specs` ([{ iso (real units), color, opacity }]) with
// `passes` rounds of smoothing. Resolves to { key, entries } (hidden actors),
// or null when a newer build was asked for meanwhile.
export async function buildSurfaces(specs, passes) {
  if (!core.voxels || !core.geo) return null;
  const key = surfaceKey(specs, passes);
  const { grid, dims, geo } = sample();
  const id = ++lastId;
  const isos = specs.map((s) => s.iso - core.valueOffset);
  const res = await new Promise((resolve, reject) => {
    waiting.set(id, { resolve, reject });
    getWorker().postMessage({ id, grid, dims, geo, isos, passes }, [grid.buffer]);
  });
  if (id !== lastId) return null;
  meshStats.ms = res.ms;
  meshStats.grid = dims;
  meshStats.triangles = res.meshes.reduce((n, m) => n + m.polys.length / 4, 0);
  return { key, step: Math.max(...geo.spacing), entries: res.meshes.map(makeActor) };
}

// One smoothed surface of any grid, built in the same worker (the airway).
export async function meshGrid({ grid, dims, geo }, iso, passes) {
  const id = ++meshRequest;
  const res = await new Promise((resolve, reject) => {
    waiting.set(id, { resolve, reject });
    getWorker().postMessage({ id, grid, dims, geo, isos: [iso], passes }, [grid.buffer]);
  });
  return res.meshes[0];
}

// One part from its STL file, read in the same worker.
export async function readPart(buffer, name) {
  const id = ++meshRequest;
  const res = await new Promise((resolve, reject) => {
    waiting.set(id, { resolve, reject });
    getWorker().postMessage({ id, buffer, name }, [buffer]);
  });
  return res.meshes[0];
}

// The surfaces on the view, for saving: [{ points, polys, step (mm) }].
export const surfaceMeshes = () => (shown ? shown.entries.map((e) => ({ points: e.points, polys: e.polys, step: shown.step })) : []);

// ───────────────────────── Separate parts (parts.js) ─────────────────────────

let parts = []; // [{ id, uid, actor }]

export function setParts(list) {
  const v = vp('threeD');
  if (v && parts.length) v.removeActors(parts.map((e) => e.uid).filter((uid) => v.getActor(uid)));
  dispose(parts);
  parts = list.map((m) => {
    const e = { id: m.id, ...makeActor(m) };
    e.actor.setVisibility(true);
    light(e.actor.getProperty(), m.color, 1, m.shine);
    return e;
  });
}
export function placeParts(viewport) {
  for (const e of parts) if (!viewport.getActor(e.uid)) viewport.addActor(e);
}
// How solid one part is, 0..1; at 0 it is not drawn at all.
export function setPartOpacity(id, opacity) {
  for (const e of parts) {
    if (e.id !== id) continue;
    e.actor.getProperty().setOpacity(opacity);
    // While see-through only the near side is drawn, or the far side shows and
    // the part jumps as it turns solid.
    e.actor.getProperty().setBackfaceCulling(opacity < 1);
    e.actor.setVisibility(opacity > 0.003);
  }
}
export const partStates = () => parts.map((e) => ({ id: e.id, visible: e.actor.getVisibility(), opacity: e.actor.getProperty().getOpacity() }));

function dispose(entries) {
  for (const { actor } of entries) {
    const m = actor.getMapper();
    actor.delete();
    if (m) m.delete();
  }
}

// Puts freshly built meshes on the view in place of the old ones.
export function placeSurfaces(viewport, built) {
  if (shown) {
    viewport.removeActors(shown.entries.map((e) => e.uid).filter((uid) => viewport.getActor(uid)));
    dispose(shown.entries);
  }
  shown = built;
  for (const e of built.entries) viewport.addActor(e);
}

// Meshes built for a look that is no longer wanted.
export const discardSurfaces = (built) => built && dispose(built.entries);

// The scan closes: free the meshes and forget any build still running.
export function dropSurfaces(viewport) {
  lastId++;
  if (!shown) return;
  if (viewport) viewport.removeActors(shown.entries.map((e) => e.uid).filter((uid) => viewport.getActor(uid)));
  dispose(shown.entries);
  shown = null;
}

// A new volume on the 3D view removes every actor: put the meshes back.
export function keepPlaced(viewport) {
  if (!shown) return;
  for (const e of shown.entries) if (!viewport.getActor(e.uid)) viewport.addActor(e);
}

const extraActors = new Set();
export function addExtraActor(actor) { if (actor) extraActors.add(actor); }
export function removeExtraActor(actor) { extraActors.delete(actor); }

export const surfaceActors = () => [
  ...[...(shown ? shown.entries : []), ...parts].map((e) => e.actor),
  ...extraActors,
];

// Colour, opacity and lighting; `visible` false hides every mesh.
export function styleSurfaces(specs, visible) {
  if (!shown) return;
  shown.entries.forEach(({ actor }, i) => {
    const s = specs[i];
    const on = !!(visible && s && s.opacity > 0.003);
    actor.setVisibility(on);
    if (!s) return;
    light(actor.getProperty(), s.color, Math.min(1, s.opacity));
  });
}

function light(p, color, opacity, shine = 0.12) {
  p.setColor(...color);
  p.setOpacity(opacity);
  p.setSpecular(shine);
  p.setSpecularPower(shine > 0.2 ? 60 : 24); // enamel is glossier than bone
  p.setInterpolationToPhong();
}
