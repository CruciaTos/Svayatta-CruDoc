// Reads a mesh file off the main thread: a full-arch scan is tens of
// megabytes, and welding its corners would otherwise freeze the page for
// seconds. The arrays are handed over, not copied.
import { parseMesh, MeshError } from './parse.js';
import { buildBvh } from '../join.js';

self.onmessage = (e) => {
  const { id, buffer, name, withBvh } = e.data;
  try {
    const t0 = performance.now();
    const mesh = parseMesh(buffer, name);
    const bvh = withBvh ? buildBvh(mesh.positions, mesh.indices, mesh.triangles) : null;
    const parseMs = Math.round(performance.now() - t0);
    const payload = {
      id,
      format: mesh.format,
      positions: mesh.positions,
      indices: mesh.indices,
      normals: mesh.normals,
      colors: mesh.colors,
      points: mesh.points,
      triangles: mesh.triangles,
      bounds: mesh.bounds,
      welded: mesh.welded,
      bvh,
      parseMs,
    };
    const handOver = [
      mesh.positions,
      mesh.normals,
      mesh.indices,
      mesh.colors,
      bvh && bvh.bounds,
      bvh && bvh.meta,
      bvh && bvh.order,
    ]
      .filter(Boolean)
      .map((a) => a.buffer);
    self.postMessage(payload, handOver);
  } catch (err) {
    self.postMessage({
      id,
      error: err instanceof MeshError ? err.message : 'CruDoc could not read this 3D file.',
    });
  }
};
