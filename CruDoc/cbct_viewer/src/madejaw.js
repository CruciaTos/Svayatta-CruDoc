// A made-up mouth scan for tests (guide.test.js, tests/guide.mjs). Not in the app.
//
// A made-up lower jaw in world mm (+x patient's left, +y back, +z up): a low ridge
// of gum along an arch, with steep crowns on it. Heights only, so that what lies
// under a guide point is known exactly.
const A = 24, B = 34; // half width and length of the arch
const arch = (t) => [A * Math.sin(t), -B * Math.cos(t) + 10];
const path = Array.from({ length: 721 }, (_, i) => arch(((i - 360) / 360) * 1.75));
const lengths = path.reduce((l, p, i) => [...l, i ? l[i - 1] + Math.hypot(p[0] - path[i - 1][0], p[1] - path[i - 1][1]) : 0], []);
const LONG = lengths[lengths.length - 1];
const onPath = (x, y) => {
  let best = Infinity, at = 0;
  for (let i = 0; i < path.length; i++) {
    const d = (path[i][0] - x) ** 2 + (path[i][1] - y) ** 2;
    if (d < best) { best = d; at = i; }
  }
  return { s: lengths[at], t: Math.sqrt(best) };
};
const TOOTH = 8;
export const teethCount = Math.floor((LONG - 12) / TOOTH);
// Where tooth `i` is, counted from the patient's right.
const toothAt = (i) => 6 + (i + 0.5) * TOOTH;
export const spot = (i) => path[lengths.findIndex((l) => l >= toothAt(i))];
const heightAt = (missing) => (x, y) => {
  const { s, t } = onPath(x, y);
  if (t > 9) return -Infinity;
  const gum = -((t / 9) ** 2) * 3;
  const i = Math.round((s - 6) / TOOTH - 0.5);
  if (i < 0 || i >= teethCount || missing.includes(i)) return gum;
  const r = (((s - toothAt(i)) / 3.9) ** 4 + (t / 4) ** 4) ** 0.25; // 1 at the crown's outline
  return Math.max(gum, r >= 1.12 ? gum : r > 1 ? 7 * (1.12 - r) / 0.12 : 7 + 0.6 * Math.cos(r * 5));
};

export function scan(missing, place = (p) => p) {
  const h = heightAt(missing);
  const step = 0.5;
  const nx = 140, ny = 130, x0 = -35, y0 = -35;
  const z = [];
  for (let j = 0; j < ny; j++) for (let i = 0; i < nx; i++) z.push(h(x0 + i * step, y0 + j * step));
  const positions = new Float32Array(z.length * 3);
  z.forEach((v, n) => positions.set(place([x0 + (n % nx) * step, y0 + Math.floor(n / nx) * step, Number.isFinite(v) ? v : 0]), n * 3));
  const tris = [];
  for (let j = 0; j + 1 < ny; j++) {
    for (let i = 0; i + 1 < nx; i++) {
      const a = j * nx + i;
      for (const t of [[a, a + 1, a + nx], [a + 1, a + nx + 1, a + nx]]) if (t.every((n) => Number.isFinite(z[n]))) tris.push(...t);
    }
  }
  // The height of the triangles themselves, not of the formula they were made from.
  const surface = (x, y) => {
    const u = (x - x0) / step, v = (y - y0) / step;
    const i = Math.floor(u), j = Math.floor(v), a = u - i, b = v - j;
    const at = (p, q) => z[(j + q) * nx + i + p];
    const c = a + b <= 1 ? at(0, 0) + a * (at(1, 0) - at(0, 0)) + b * (at(0, 1) - at(0, 0)) : at(1, 1) + (1 - a) * (at(0, 1) - at(1, 1)) + (1 - b) * (at(1, 0) - at(1, 1));
    return Number.isFinite(c) ? c : -Infinity;
  };
  return { mesh: { positions, indices: new Uint32Array(tris), triangles: tris.length / 3 }, surface };
}
