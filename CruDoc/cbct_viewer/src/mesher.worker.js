// Builds the 3D view's surface meshes off the main thread (see mesher.js).
import { buildMeshes } from './mesher.js';
import { openness } from './shade.js';
import { parseMesh } from './mesh/parse.js';

// A part's STL file as one mesh, corners joined whatever its size.
function readPart({ buffer, name }) {
  const m = parseMesh(buffer, name, Infinity);
  const n = m.indices.length / 3;
  const polys = new Uint32Array(n * 4);
  for (let i = 0; i < n; i++) {
    polys[i * 4] = 3;
    polys[i * 4 + 1] = m.indices[i * 3];
    polys[i * 4 + 2] = m.indices[i * 3 + 1];
    polys[i * 4 + 3] = m.indices[i * 3 + 2];
  }
  return { points: m.positions, normals: m.normals, polys };
}

self.onmessage = (e) => {
  const { id } = e.data;
  try {
    const t0 = performance.now();
    const meshes = e.data.buffer ? [readPart(e.data)] : buildMeshes(e.data);
    for (const m of meshes) m.open = openness(m.points, m.normals);
    const ms = Math.round(performance.now() - t0);
    const transfer = [];
    for (const m of meshes) transfer.push(m.points.buffer, m.normals.buffer, m.polys.buffer, m.open.buffer);
    self.postMessage({ id, meshes, ms }, transfer);
  } catch (err) {
    self.postMessage({ id, error: String((err && err.message) || err) });
  }
};
