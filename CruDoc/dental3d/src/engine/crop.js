import * as THREE from 'three';

// Cuts a tooth mesh in the tooth's OWN space, so the result is right for both jaws and however the
// tooth stands. (Material clipping planes work in world space: they cut a lower crown at its tip.)
//   planes: [[nx, ny, nz, c], ...]  keeps the side where n·p + c >= 0
//   grow:   mm the surface is pushed out along its normals (a shell over the tooth)
//   close:  rounds off the open end left by the first plane (a cap seen from below)
export function cropGeometry(geo, planes, { grow = 0, close = false } = {}) {
  const P = geo.attributes.position, N = geo.attributes.normal, index = geo.index;
  const pos = [], nor = [], rim = [];
  const read = (i) => [P.getX(i), P.getY(i), P.getZ(i), N.getX(i), N.getY(i), N.getZ(i)];
  const count = index ? index.count : P.count;
  for (let t = 0; t < count; t += 3) {
    let poly = [0, 1, 2].map((k) => read(index ? index.getX(t + k) : t + k));
    for (let pi = 0; pi < planes.length && poly.length; pi++) {
      const [a, b, c, d] = planes[pi];
      const side = poly.map((v) => a * v[0] + b * v[1] + c * v[2] + d);
      if (side.every((s) => s >= 0)) continue;
      const out = [], cut = [];
      for (let i = 0; i < poly.length; i++) {
        const j = (i + 1) % poly.length;
        if (side[i] >= 0) out.push(poly[i]);
        if ((side[i] >= 0) !== (side[j] >= 0)) {
          const k = side[i] / (side[i] - side[j]);
          const v = poly[i].map((x, n) => x + (poly[j][n] - x) * k);
          out.push(v); cut.push(v);
        }
      }
      if (pi === 0 && cut.length === 2) rim.push(cut);
      poly = out;
    }
    for (let i = 1; i + 1 < poly.length; i++) {
      for (const v of [poly[0], poly[i], poly[i + 1]]) {
        const l = Math.hypot(v[3], v[4], v[5]) || 1;
        pos.push(v[0] + v[3] / l * grow, v[1] + v[4] / l * grow, v[2] + v[5] / l * grow);
        nor.push(v[3] / l, v[4] / l, v[5] / l);
      }
    }
  }
  if (close && rim.length) {
    const n = new THREE.Vector3(...planes[0].slice(0, 3)).negate(), mid = new THREE.Vector3();
    for (const [a, b] of rim) { mid.x += a[0] + b[0]; mid.y += a[1] + b[1]; mid.z += a[2] + b[2]; }
    mid.divideScalar(rim.length * 2).addScaledVector(n, 0.7);
    const A = new THREE.Vector3(), B = new THREE.Vector3(), F = new THREE.Vector3();
    for (const [a, b] of rim) {
      A.set(a[0], a[1], a[2]); B.set(b[0], b[1], b[2]);
      F.copy(A).sub(mid).cross(new THREE.Vector3().copy(B).sub(mid));
      const tri = F.dot(n) >= 0 ? [mid, A, B] : [mid, B, A];
      for (const v of tri) { pos.push(v.x, v.y, v.z); nor.push(n.x, n.y, n.z); }
    }
  }
  const g = new THREE.BufferGeometry();
  g.setAttribute('position', new THREE.Float32BufferAttribute(pos, 3));
  g.setAttribute('normal', new THREE.Float32BufferAttribute(nor, 3));
  return g;
}
