// How open each point of a surface is to the light, worked out once when the
// surface is made. Gaps between teeth, sockets and folds then stay darker from
// every side, for no cost while the picture turns, on any graphics chip.
// No DOM and no vtk, so it runs in a worker and in node tests.

const STEPS_MM = [1.2, 2.5, 5]; // how far out from the surface to look
const WEIGHTS = [0.4, 0.35, 0.25];
const DARKEST = 0.25;
const MAX_CELLS = 24e6;

// The surface as a coarse grid: how much of it runs through each cell, blurred
// so that a cell also knows its neighbours.
function shell(points, cell, lo, dims) {
  const [nx, ny, nz] = dims;
  let grid = new Float32Array(nx * ny * nz);
  for (let i = 0; i < points.length; i += 3) {
    const x = Math.floor((points[i] - lo[0]) / cell);
    const y = Math.floor((points[i + 1] - lo[1]) / cell);
    const z = Math.floor((points[i + 2] - lo[2]) / cell);
    grid[(z * ny + y) * nx + x] += 1;
  }
  const strides = [1, nx, nx * ny];
  for (let axis = 0; axis < 3; axis++) {
    const st = strides[axis];
    const out = new Float32Array(grid.length);
    for (let i = st; i < grid.length - st; i++) out[i] = (grid[i - st] + 2 * grid[i] + grid[i + st]) / 4;
    grid = out;
  }
  return grid;
}

// One value a point, 0..255: 255 is fully open. `points` and `normals` as in a
// mesh, in mm, normals pointing out.
export function openness(points, normals) {
  const n = points.length / 3;
  const out = new Uint8Array(n).fill(255);
  if (!n) return out;
  const lo = [Infinity, Infinity, Infinity];
  const hi = [-Infinity, -Infinity, -Infinity];
  for (let i = 0; i < points.length; i++) {
    const a = i % 3;
    if (points[i] < lo[a]) lo[a] = points[i];
    if (points[i] > hi[a]) hi[a] = points[i];
  }
  const shut = new Float32Array(n);
  STEPS_MM.forEach((reach, s) => {
    let cell = reach * 0.7;
    const need = (c) => [0, 1, 2].map((a) => Math.ceil((hi[a] - lo[a]) / c) + 5);
    while (need(cell).reduce((p, q) => p * q) > MAX_CELLS) cell *= 1.25;
    const dims = need(cell);
    const from = lo.map((v) => v - 2 * cell);
    const grid = shell(points, cell, from, dims);
    const [nx, ny, nz] = dims;
    const at = (x, y, z) => {
      const i = Math.floor(x);
      const j = Math.floor(y);
      const k = Math.floor(z);
      if (i < 0 || j < 0 || k < 0 || i >= nx - 1 || j >= ny - 1 || k >= nz - 1) return 0;
      const fx = x - i;
      const fy = y - j;
      const fz = z - k;
      const p = (k * ny + j) * nx + i;
      const q = p + nx * ny;
      const near = (grid[p] * (1 - fx) + grid[p + 1] * fx) * (1 - fy) + (grid[p + nx] * (1 - fx) + grid[p + nx + 1] * fx) * fy;
      const far = (grid[q] * (1 - fx) + grid[q + 1] * fx) * (1 - fy) + (grid[q + nx] * (1 - fx) + grid[q + nx + 1] * fx) * fy;
      return near * (1 - fz) + far * fz;
    };
    // How crowded it is out there, against how crowded the surface itself is.
    // Measured on the point's own cell, so a mesh with fine or coarse triangles
    // gives the same answer.
    for (let i = 0; i < n; i++) {
      const p = i * 3;
      const x = (points[p] - from[0]) / cell - 0.5;
      const y = (points[p + 1] - from[1]) / cell - 0.5;
      const z = (points[p + 2] - from[2]) / cell - 0.5;
      const d = (reach * 2.2) / cell; // past what the blur smears of this surface itself
      const here = at(x, y, z) || 1;
      const there = at(x + normals[p] * d, y + normals[p + 1] * d, z + normals[p + 2] * d);
      shut[i] += WEIGHTS[s] * Math.min(1, there / here);
    }
  });
  for (let i = 0; i < n; i++) out[i] = Math.round(255 * (1 - (1 - DARKEST) * Math.min(1, shut[i] * 1.25)));
  return out;
}
