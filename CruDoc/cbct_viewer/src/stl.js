// Surface meshes to a binary STL file (millimetres), for a 3D printer or
// another program. A mesh is { points: xyz..., polys: 3,a,b,c... }.
export function stlOf(meshes) {
  const count = meshes.reduce((n, m) => n + m.polys.length / 4, 0);
  const buffer = new ArrayBuffer(84 + count * 50);
  const view = new DataView(buffer);
  view.setUint32(80, count, true);
  let at = 84;
  for (const { points: p, polys } of meshes) {
    for (let q = 0; q < polys.length; q += 4) {
      const [a, b, c] = [polys[q + 1] * 3, polys[q + 2] * 3, polys[q + 3] * 3];
      const ux = p[b] - p[a], uy = p[b + 1] - p[a + 1], uz = p[b + 2] - p[a + 2];
      const vx = p[c] - p[a], vy = p[c + 1] - p[a + 1], vz = p[c + 2] - p[a + 2];
      const nx = uy * vz - uz * vy, ny = uz * vx - ux * vz, nz = ux * vy - uy * vx;
      const l = Math.hypot(nx, ny, nz) || 1;
      view.setFloat32(at, nx / l, true);
      view.setFloat32(at + 4, ny / l, true);
      view.setFloat32(at + 8, nz / l, true);
      at += 12;
      for (const i of [a, b, c]) {
        for (let k = 0; k < 3; k++, at += 4) view.setFloat32(at, p[i + k], true);
      }
      at += 2;
    }
  }
  return buffer;
}
