// Builds the surgical guide off the main thread (guide.js), with the tree the
// slice views cut it by.
import { buildGuide } from './guide.js';
import { buildBvh } from './join.js';

self.onmessage = (e) => {
  const { id, input } = e.data;
  try {
    const result = buildGuide(input);
    const transfer = [];
    if (result.ok) {
      const { points, normals, polys } = result.mesh;
      const indices = new Uint32Array((polys.length / 4) * 3);
      for (let q = 0, i = 0; q < polys.length; q += 4) for (let k = 1; k < 4; k++) indices[i++] = polys[q + k];
      const bvh = buildBvh(points, indices, indices.length / 3);
      result.mesh.indices = indices;
      result.bvh = bvh;
      transfer.push(points.buffer, normals.buffer, polys.buffer, indices.buffer, bvh.bounds.buffer, bvh.meta.buffer, bvh.order.buffer);
    }
    self.postMessage({ id, result }, [...new Set(transfer)]);
  } catch (err) {
    self.postMessage({ id, error: String((err && err.message) || err) });
  }
};
