/* Modern medical illustration of the tissue slice under the applicator.
 * Static tissue textures (skin, fat lobules, muscle bundles/cross-stripes, tendon, bone honeycomb)
 * are rendered once into off-screen canvases per size/layer set and deformed smoothly per frame. */
const cl = (x, a, b) => Math.max(a, Math.min(b, x));
const TAU = Math.PI * 2;
const rnd = i => {
  const s = Math.sin(i * 127.1 + 311.7) * 43758.5453;
  return s - Math.floor(s);
};
const hash2 = (x, y) => {
  const s = Math.sin(x * 127.1 + y * 311.7) * 43758.5453;
  return s - Math.floor(s);
};

let st0 = 400;
const font = (c, s, w = 540) => { c.font = `${w} ${s}px Geist,system-ui,sans-serif`; };

export function draw(cv, st) {
  const r = cv.getBoundingClientRect();
  const dp = Math.min(2, devicePixelRatio || 1);
  const W = r.width, H = r.height;
  if (W < 20 || H < 20) return;
  st0 = W;
  if (cv.width !== (W * dp | 0) || cv.height !== (H * dp | 0)) {
    cv.width = W * dp | 0;
    cv.height = H * dp | 0;
  }
  const c = cv.getContext('2d');
  c.setTransform(dp, 0, 0, dp, 0, 0);
  c.clearRect(0, 0, W, H);
  c.lineCap = 'round';
  c.lineJoin = 'round';
  (st.kind === 'joint' ? joint : st.kind === 'disc' ? disc : layers)(c, W, H, st);
}

function vals(st) {
  return {
    knot: 0, pain: 0, touch: 0, flow: 1, press: 0, slide: 0, stretch: 0, work: 0,
    twitch: 0, pulse: 0, arc: 0, cross: 0, trace: 0, wave: 0, heat: 0, shock: 0,
    light: 0, field: 0, vessel: 0, swell: 0, lift: 0, gap: 0, glide: 0, fluid: 0, deep: 0,
    ...(st.v || {})
  };
}

/* ---------- off-screen texture cache ---------- */
const CACHE = new Map();
function cacheGet(key, build) {
  let hit = CACHE.get(key);
  if (hit) {
    CACHE.delete(key);
    CACHE.set(key, hit);
    return hit;
  }
  hit = build();
  CACHE.set(key, hit);
  if (CACHE.size > 16) {
    const first = CACHE.keys().next().value;
    CACHE.delete(first);
  }
  return hit;
}

function mkCanvas(w, h, dp) {
  const cv = document.createElement('canvas');
  cv.width = Math.max(1, Math.ceil(w * dp));
  cv.height = Math.max(1, Math.ceil(h * dp));
  const ctx = cv.getContext('2d');
  ctx.setTransform(dp, 0, 0, dp, 0, 0);
  ctx.lineCap = 'round';
  ctx.lineJoin = 'round';
  return { cv, ctx, w, h, q: dp };
}

/* ---------- organic Voronoi / relaxed cells helper ---------- */
function relaxedCells(w, h, cellSz, seed, relax = 3) {
  const cols = Math.max(3, Math.round(w / cellSz));
  const rows = Math.max(2, Math.round(h / (cellSz * 0.85)));
  const dx = w / cols, dy = h / rows;
  const pts = [];
  for (let r = -1; r <= rows; r++) {
    for (let q = -1; q <= cols; q++) {
      const idx = (r + 5) * 97 + (q + 5) * 31 + seed * 7;
      const off = (r & 1) ? 0.5 : 0;
      pts.push({
        x: (q + off + 0.18 + rnd(idx) * 0.64) * dx,
        y: (r + 0.18 + rnd(idx + 19) * 0.64) * dy,
        s: 0.72 + rnd(idx + 41) * 0.56,
        id: idx
      });
    }
  }
  for (let it = 0; it < relax; it++) {
    for (let i = 0; i < pts.length; i++) {
      let fx = 0, fy = 0;
      for (let j = 0; j < pts.length; j++) {
        if (i === j) continue;
        const rx = pts[i].x - pts[j].x, ry = pts[i].y - pts[j].y;
        const d2 = rx * rx + ry * ry;
        const minD = cellSz * 0.92;
        if (d2 > 0.1 && d2 < minD * minD) {
          const f = (minD / Math.sqrt(d2) - 1) * 0.16;
          fx += rx * f; fy += ry * f;
        }
      }
      pts[i].x += fx;
      pts[i].y += fy;
    }
  }
  return { pts, cols, rows, dx, dy };
}

/* Clip a polygon against half-plane (p - m) . n <= 0 */
function clipPoly(poly, mx, my, nx, ny) {
  const out = [];
  for (let i = 0; i < poly.length; i++) {
    const a = poly[i], b = poly[(i + 1) % poly.length];
    const da = (a[0] - mx) * nx + (a[1] - my) * ny;
    const db = (b[0] - mx) * nx + (b[1] - my) * ny;
    if (da <= 0) {
      out.push(a);
      if (db > 0) {
        const t = da / (da - db);
        out.push([a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t]);
      }
    } else if (db <= 0) {
      const t = da / (da - db);
      out.push([a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t]);
    }
  }
  return out;
}

function voronoiCells(w, h, cellSz, seed) {
  const { pts } = relaxedCells(w, h, cellSz, seed, 2);
  const out = [];
  const rad = cellSz * 1.9;
  for (let i = 0; i < pts.length; i++) {
    const p = pts[i];
    if (p.x < -cellSz || p.x > w + cellSz || p.y < -cellSz || p.y > h + cellSz) continue;
    let poly = [
      [p.x - rad, p.y - rad], [p.x + rad, p.y - rad],
      [p.x + rad, p.y + rad], [p.x - rad, p.y + rad]
    ];
    for (let j = 0; j < pts.length; j++) {
      if (i === j) continue;
      const q = pts[j];
      const vx = q.x - p.x, vy = q.y - p.y;
      const d2 = vx * vx + vy * vy;
      if (d2 > rad * rad * 4 || d2 < 0.01) continue;
      const bias = 0.5 + (p.s - q.s) * 0.08;
      poly = clipPoly(poly, p.x + vx * bias, p.y + vy * bias, vx, vy);
      if (poly.length < 3) break;
    }
    if (poly.length >= 3) out.push({ poly, cx: p.x, cy: p.y, id: p.id });
  }
  return out;
}

function traceRoundedPoly(c, poly, shrink = 0.88, roundness = 0.28) {
  if (poly.length < 3) return;
  let cx = 0, cy = 0;
  for (const pt of poly) { cx += pt[0]; cy += pt[1]; }
  cx /= poly.length; cy /= poly.length;
  const pts = poly.map(([x, y]) => [cx + (x - cx) * shrink, cy + (y - cy) * shrink]);
  const n = pts.length;
  c.beginPath();
  for (let i = 0; i < n; i++) {
    const prev = pts[(i - 1 + n) % n];
    const curr = pts[i];
    const next = pts[(i + 1) % n];
    const p1x = curr[0] + (prev[0] - curr[0]) * roundness;
    const p1y = curr[1] + (prev[1] - curr[1]) * roundness;
    const p2x = curr[0] + (next[0] - curr[0]) * roundness;
    const p2y = curr[1] + (next[1] - curr[1]) * roundness;
    if (i === 0) c.moveTo(p1x, p1y);
    else c.lineTo(p1x, p1y);
    c.quadraticCurveTo(curr[0], curr[1], p2x, p2y);
  }
  c.closePath();
}

/* ---------- static tissue texture builders ---------- */
function buildSkinTex(w, h, dp) {
  const tex = mkCanvas(w, h, dp);
  const c = tex.ctx;
  const epi = cl(h * 0.23, 3.2, 7.5);
  // Dermis base with soft top-left light
  const dg = c.createLinearGradient(0, 0, w * 0.4, h);
  dg.addColorStop(0, '#f0cbb1');
  dg.addColorStop(0.5, '#e8b99b');
  dg.addColorStop(1, '#dc9e7d');
  c.fillStyle = dg;
  c.fillRect(0, 0, w, h);

  // Subtle collagen micro-texture in dermis
  for (let j = 0; j < 110; j++) {
    const x = rnd(j + 13) * w, y = epi + 1 + rnd(j + 71) * Math.max(2, h - epi - 2);
    c.fillStyle = j % 2 ? 'rgba(255,245,236,0.22)' : 'rgba(175,112,82,0.12)';
    c.beginPath();
    c.ellipse(x, y, 1.5 + rnd(j) * 3, 0.7, (rnd(j + 5) - 0.5) * 0.4, 0, TAU);
    c.fill();
  }

  // Wavy dermal-epidermal junction
  const waveY = x => epi + Math.sin(x * 0.34) * 1.45 + Math.sin(x * 0.78 + 1.2) * 0.65;
  c.beginPath();
  c.moveTo(0, 0);
  c.lineTo(w, 0);
  for (let x = w; x >= 0; x -= 2) c.lineTo(x, waveY(x));
  c.closePath();
  const eg = c.createLinearGradient(0, 0, 0, epi + 2);
  eg.addColorStop(0, '#c37f60');
  eg.addColorStop(0.65, '#d49576');
  eg.addColorStop(1, '#cc896a');
  c.fillStyle = eg;
  c.fill();

  // Soft top-left highlight & crisp epidermal edge
  c.strokeStyle = 'rgba(255,242,232,0.55)';
  c.lineWidth = 1.2;
  c.beginPath();
  c.moveTo(0, 0.8);
  c.lineTo(w * 0.72, 0.8);
  c.stroke();

  c.strokeStyle = 'rgba(140,78,52,0.45)';
  c.lineWidth = 0.9;
  c.beginPath();
  for (let x = 0; x <= w; x += 2) {
    const y = waveY(x);
    if (x === 0) c.moveTo(x, y); else c.lineTo(x, y);
  }
  c.stroke();

  // Tiny dermal capillary loops rising into papillae
  if (h > 8) {
    const subY = Math.min(h - 2, epi + Math.max(4, (h - epi) * 0.58));
    c.strokeStyle = 'rgba(195,62,72,0.28)';
    c.lineWidth = 1.1;
    c.beginPath();
    c.moveTo(0, subY);
    for (let x = 0; x <= w; x += 8) c.lineTo(x, subY + Math.sin(x * 0.15) * 0.9);
    c.stroke();

    const step = 18;
    for (let x = 14; x < w - 12; x += step) {
      const py = waveY(x) + 1.1;
      // Ascending red arteriole
      c.strokeStyle = 'rgba(208,52,58,0.65)';
      c.lineWidth = 1.05;
      c.beginPath();
      c.moveTo(x - 1.8, subY);
      c.quadraticCurveTo(x - 2.1, (subY + py) * 0.5, x - 0.8, py);
      c.stroke();
      // Descending blue-violet venule
      c.strokeStyle = 'rgba(88,100,178,0.62)';
      c.beginPath();
      c.moveTo(x - 0.8, py);
      c.quadraticCurveTo(x + 2.1, (subY + py) * 0.5, x + 1.8, subY);
      c.stroke();
    }
  }
  return tex;
}

function buildFatTex(w, h, dp) {
  const tex = mkCanvas(w, h, dp);
  const c = tex.ctx;
  c.fillStyle = '#f2dfb0';
  c.fillRect(0, 0, w, h);

  const cellSz = cl(Math.min(h * 0.42, w * 0.085), 8.5, 19);
  const cells = voronoiCells(w, h, cellSz, 17);

  for (const cell of cells) {
    const { poly, cx, cy, id } = cell;
    const shade = (rnd(id + 3) - 0.5) * 14;
    traceRoundedPoly(c, poly, 0.9, 0.3);
    const g = c.createRadialGradient(
      cx - cellSz * 0.22, cy - cellSz * 0.22, cellSz * 0.08,
      cx + cellSz * 0.08, cy + cellSz * 0.08, cellSz * 0.85
    );
    g.addColorStop(0, `rgb(${252 + shade * 0.2 | 0},${234 + shade * 0.4 | 0},${168 + shade | 0})`);
    g.addColorStop(0.55, `rgb(${242 + shade * 0.3 | 0},${209 + shade * 0.5 | 0},${122 + shade | 0})`);
    g.addColorStop(1, `rgb(${224 + shade * 0.3 | 0},${178 + shade * 0.5 | 0},${84 + shade | 0})`);
    c.fillStyle = g;
    c.fill();

    // Thin pale fibrous septa border
    c.strokeStyle = 'rgba(255,250,238,0.82)';
    c.lineWidth = 1.15;
    c.stroke();

    // Subtle soft top-left specular crescent inside lobule
    c.fillStyle = 'rgba(255,254,244,0.44)';
    c.beginPath();
    c.ellipse(cx - cellSz * 0.16, cy - cellSz * 0.17, cellSz * 0.18, cellSz * 0.1, -0.5, 0, TAU);
    c.fill();
  }

  // Small delicate vessel winding between fat lobules
  if (h > 10) {
    const vy = h * 0.52;
    const path = x => vy + Math.sin(x * 0.055 + 0.8) * Math.min(3.5, h * 0.18) + Math.cos(x * 0.11) * 1.4;
    c.strokeStyle = 'rgba(182,58,68,0.52)';
    c.lineWidth = 1.7;
    c.beginPath();
    for (let x = 0; x <= w; x += 4) {
      if (x === 0) c.moveTo(x, path(x)); else c.lineTo(x, path(x));
    }
    c.stroke();
    // Fine branching twigs
    c.lineWidth = 0.95;
    for (let x = w * 0.18; x < w * 0.86; x += w * 0.24) {
      const y0 = path(x);
      const dir = ((x | 0) % 2) ? 1 : -1;
      c.beginPath();
      c.moveTo(x, y0);
      c.quadraticCurveTo(x + 8, y0 + dir * 4, x + 15, y0 + dir * Math.min(8, h * 0.28));
      c.stroke();
    }
  }
  return tex;
}

function buildMuscleTex(w, h, dp, idx, isTarget) {
  const tex = mkCanvas(w, h, dp);
  const c = tex.ctx;
  const palettes = [
    { top: '#cc5d4f', mid: '#ba4b3f', bot: '#983129', hi: '#e37e70', sh: 'rgba(92,16,14,0.42)' },
    { top: '#d47667', mid: '#c46354', bot: '#a24438', hi: '#e89587', sh: 'rgba(104,28,22,0.34)' },
    { top: '#c2584f', mid: '#ae4740', bot: '#8c2c27', hi: '#dc7a6e', sh: 'rgba(84,18,16,0.38)' }
  ];
  const pal = isTarget
    ? { top: '#c6493c', mid: '#b53a2e', bot: '#8f221b', hi: '#df6b5c', sh: 'rgba(84,10,10,0.46)' }
    : palettes[(idx + 1) % palettes.length];

  // Overall depth shading
  const bg = c.createLinearGradient(0, 0, 0, h);
  bg.addColorStop(0, pal.top);
  bg.addColorStop(0.55, pal.mid);
  bg.addColorStop(1, pal.bot);
  c.fillStyle = bg;
  c.fillRect(0, 0, w, h);

  // Subtle fibre angle per muscle
  const ang = ((idx % 3) - 1) * 0.055 + (idx % 2 ? 0.025 : -0.02);
  const tanA = Math.tan(ang);

  // Long fusiform bundles with rounded ends, gentle wave, and pale perimysium lines
  const bundleH = cl(h / Math.max(2, Math.round(h / 12)), 6.5, 13.5);
  const rows = Math.max(2, Math.ceil(h / bundleH) + 1);

  for (let r = -1; r <= rows; r++) {
    const yBase = (r + 0.5) * bundleH;
    const segs = 2 + (r & 1);
    const segW = w / segs * 1.18;
    const offset = ((r * 0.43 + idx * 0.27) % 1) * segW * 0.5;

    for (let s = -1; s <= segs; s++) {
      const x0 = s * (w / segs) - offset;
      const x1 = x0 + segW;
      const xm = (x0 + x1) * 0.5;
      const bh = bundleH * (0.44 + rnd(r * 17 + s * 7 + idx) * 0.08);
      const yAt = x => yBase + (x - w * 0.5) * tanA + Math.sin(x * 0.032 + r * 1.4 + idx) * 1.4;

      c.beginPath();
      const steps = 16;
      for (let k = 0; k <= steps; k++) {
        const u = k / steps;
        const x = x0 + (x1 - x0) * u;
        const taper = Math.sqrt(Math.sin(cl(u, 0, 1) * Math.PI));
        const y = yAt(x) - bh * taper;
        if (k === 0) c.moveTo(x, y); else c.lineTo(x, y);
      }
      for (let k = steps; k >= 0; k--) {
        const u = k / steps;
        const x = x0 + (x1 - x0) * u;
        const taper = Math.sqrt(Math.sin(cl(u, 0, 1) * Math.PI));
        c.lineTo(x, yAt(x) + bh * taper);
      }
      c.closePath();

      const ym = yAt(xm);
      const fg = c.createLinearGradient(xm - 4, ym - bh, xm + 4, ym + bh);
      fg.addColorStop(0, pal.hi);
      fg.addColorStop(0.32, pal.top);
      fg.addColorStop(0.74, pal.mid);
      fg.addColorStop(1, pal.bot);
      c.fillStyle = fg;
      c.fill();

      // Soft bottom shadow rim
      c.strokeStyle = pal.sh;
      c.lineWidth = 0.85;
      c.stroke();

      // Subtle pale perimysium sheen on upper-left edge of bundle
      c.strokeStyle = 'rgba(255,236,226,0.42)';
      c.lineWidth = 0.9;
      c.beginPath();
      for (let k = 2; k <= steps - 2; k++) {
        const u = k / steps;
        const x = x0 + (x1 - x0) * u;
        const taper = Math.sqrt(Math.sin(u * Math.PI));
        const y = yAt(x) - bh * taper + 0.5;
        if (k === 2) c.moveTo(x, y); else c.lineTo(x, y);
      }
      c.stroke();
    }
  }

  // Very fine sarcomere cross-stripes perpendicular to fibre angle
  const stripeSp = w < 230 ? 2.4 : 2.9;
  c.lineWidth = 0.9;
  c.strokeStyle = isTarget ? 'rgba(255,222,210,0.22)' : 'rgba(255,224,212,0.14)';
  c.beginPath();
  for (let x = -h * Math.abs(tanA) - 6; x < w + h * Math.abs(tanA) + 6; x += stripeSp) {
    c.moveTo(x, 0);
    c.lineTo(x - h * tanA, h);
  }
  c.stroke();

  c.strokeStyle = isTarget ? 'rgba(80,10,12,0.18)' : 'rgba(90,20,18,0.11)';
  c.beginPath();
  for (let x = -h * Math.abs(tanA) - 6 + stripeSp * 0.5; x < w + h * Math.abs(tanA) + 6; x += stripeSp) {
    c.moveTo(x, 0);
    c.lineTo(x - h * tanA, h);
  }
  c.stroke();

  return tex;
}

function buildTendonTex(w, h, dp) {
  const tex = mkCanvas(w, h, dp);
  const c = tex.ctx;
  const bg = c.createLinearGradient(0, 0, 0, h);
  bg.addColorStop(0, '#f8f4ea');
  bg.addColorStop(0.5, '#ede4d2');
  bg.addColorStop(1, '#dfd2bc');
  c.fillStyle = bg;
  c.fillRect(0, 0, w, h);

  const step = cl(h / Math.max(3, Math.round(h / 4)), 2.2, 4.5);
  for (let y = step * 0.5; y < h; y += step) {
    const ph = y * 0.35;
    // Soft taupe shadow groove
    c.strokeStyle = 'rgba(154,132,98,0.42)';
    c.lineWidth = 1.25;
    c.beginPath();
    for (let x = 0; x <= w; x += 3) {
      const yy = y + Math.sin(x * 0.17 + ph) * 1.15;
      if (x === 0) c.moveTo(x, yy + 0.7); else c.lineTo(x, yy + 0.7);
    }
    c.stroke();

    // Glossy pearlescent highlight strand
    c.strokeStyle = 'rgba(255,255,252,0.82)';
    c.lineWidth = 1.15;
    c.beginPath();
    for (let x = 0; x <= w; x += 3) {
      const yy = y + Math.sin(x * 0.17 + ph) * 1.15;
      if (x === 0) c.moveTo(x, yy); else c.lineTo(x, yy);
    }
    c.stroke();
  }
  return tex;
}

function buildBoneTex(w, h, dp) {
  const tex = mkCanvas(w, h, dp);
  const c = tex.ctx;
  const peri = cl(h * 0.08, 2.2, 3.6);
  const cort = cl(h * 0.24, 7.5, 16);

  // Marrow cavity inside
  const mg = c.createLinearGradient(0, peri + cort, 0, h);
  mg.addColorStop(0, '#c68a74');
  mg.addColorStop(0.5, '#ba7964');
  mg.addColorStop(1, '#a36450');
  c.fillStyle = mg;
  c.fillRect(0, peri + cort - 1, w, h - peri - cort + 2);

  // Open honeycomb trabecular network inside cancellous bone
  const cellSz = cl(w * 0.048, 7.5, 13);
  const cells = voronoiCells(w, Math.max(12, h - peri - cort + 8), cellSz, 73);
  c.save();
  c.beginPath();
  c.rect(0, peri + cort - 1, w, h - peri - cort + 2);
  c.clip();
  for (const cell of cells) {
    const sh = cell.poly.map(([x, y]) => [x, y + peri + cort - 3]);
    // Deep marrow pocket shading
    traceRoundedPoly(c, sh, 0.82, 0.34);
    const cg = c.createRadialGradient(
      cell.cx - 1.5, cell.cy + peri + cort - 4.5, 1,
      cell.cx, cell.cy + peri + cort - 3, cellSz * 0.65
    );
    cg.addColorStop(0, 'rgba(136,72,58,0.65)');
    cg.addColorStop(1, 'rgba(178,108,88,0.18)');
    c.fillStyle = cg;
    c.fill();

    // Creamy-ivory trabecular bone struts forming open honeycomb
    traceRoundedPoly(c, sh, 0.96, 0.25);
    c.strokeStyle = '#eadcc2';
    c.lineWidth = 2.3;
    c.stroke();
    c.strokeStyle = 'rgba(255,252,244,0.6)';
    c.lineWidth = 0.85;
    c.stroke();
  }
  c.restore();

  // Hard outer cortical bone layer
  const cg = c.createLinearGradient(0, peri, 0, peri + cort);
  cg.addColorStop(0, '#f3ebd8');
  cg.addColorStop(0.5, '#e8dcc1');
  cg.addColorStop(1, '#dccba7');
  c.fillStyle = cg;
  c.fillRect(0, peri, w, cort);

  // Tiny cortical channels (Volkmann & Haversian canals)
  c.strokeStyle = 'rgba(145,118,82,0.42)';
  c.lineWidth = 0.85;
  for (let j = 0; j < 26; j++) {
    const x = rnd(j + 11) * w;
    const y = peri + 1.5 + rnd(j + 37) * Math.max(2, cort - 3);
    c.beginPath();
    c.moveTo(x, y);
    c.lineTo(x + 4 + rnd(j + 53) * 8, y + (rnd(j + 61) - 0.5) * 2);
    c.stroke();
    if (j % 2 === 0) {
      c.fillStyle = 'rgba(136,110,76,0.38)';
      c.beginPath();
      c.arc(x, y, 0.9, 0, TAU);
      c.fill();
    }
  }
  c.strokeStyle = 'rgba(165,138,100,0.48)';
  c.lineWidth = 1;
  c.beginPath();
  c.moveTo(0, peri + cort);
  c.lineTo(w, peri + cort);
  c.stroke();

  // Periosteum: pale skin on the surface
  c.fillStyle = '#faf6ee';
  c.fillRect(0, 0, w, peri);
  c.strokeStyle = 'rgba(182,158,120,0.75)';
  c.lineWidth = 1;
  c.beginPath();
  c.moveTo(0, 0.5); c.lineTo(w, 0.5);
  c.moveTo(0, peri); c.lineTo(w, peri);
  c.stroke();

  return tex;
}

/* ---------- warp-blit cached layer texture along deformed P(x, y) ---------- */
function blitLayer(c, tex, P, xMin, xMax, y0, y1, slices = 24, extra = null) {
  const tw = tex.w, th = tex.h;
  c.save();
  c.beginPath();
  for (let i = 0; i <= slices; i++) {
    const x = xMin + (xMax - xMin) * (i / slices);
    const p = P(x, y0, extra);
    if (i === 0) c.moveTo(p[0], p[1]); else c.lineTo(p[0], p[1]);
  }
  for (let i = slices; i >= 0; i--) {
    const x = xMin + (xMax - xMin) * (i / slices);
    const p = P(x, y1, extra);
    c.lineTo(p[0], p[1]);
  }
  c.closePath();
  c.clip();

  // rows as well as columns, so bent tissue stays in one piece
  const rows = Math.max(1, Math.min(7, Math.round(th / 26)));
  for (let r = 0; r < rows; r++) {
    const sy = th * r / rows, sh = th / rows, ya = y0 + (y1 - y0) * r / rows, yb = y0 + (y1 - y0) * (r + 1) / rows;
    let pTL = P(xMin, ya, extra), pBL = P(xMin, yb, extra);
    for (let i = 0; i < slices; i++) {
      const u0 = i / slices, u1 = (i + 1) / slices, x1 = xMin + (xMax - xMin) * u1, pTR = P(x1, ya, extra), pBR = P(x1, yb, extra);
      const sx = u0 * tw, sw = (u1 - u0) * tw;
      const ux = (pTR[0] - pTL[0]) / sw, uy = ((pTR[1] - pTL[1]) + (pBR[1] - pBL[1])) / 2 / sw;
      const vx = ((pBL[0] - pTL[0]) + (pBR[0] - pTR[0])) / 2 / sh, vy = ((pBL[1] - pTL[1]) + (pBR[1] - pTR[1])) / 2 / sh;
      const ox = pTL[0], oy = (pTL[1] + pTR[1]) / 2 - uy * sw / 2;
      c.save();
      c.transform(ux, uy, vx, vy, ox - ux * sx - vx * sy, oy - uy * sx - vy * sy);
      const eh = Math.min(th - sy, sh + 0.9), ew = Math.min(tw - sx, sw + 0.9);
      c.drawImage(tex.cv, sx * tex.q, sy * tex.q, ew * tex.q, eh * tex.q, sx, sy, ew, eh);
      c.restore();
      pTL = pTR; pBL = pBR;
    }
  }
  c.restore();
}

/* ---------- shared anatomical drawing blocks ---------- */
function drawNerve(c, pts, v, t, widthScale = 1) {
  const path = () => {
    c.beginPath();
    c.moveTo(pts[0][0], pts[0][1]);
    if (pts.length === 4) {
      c.bezierCurveTo(pts[1][0], pts[1][1], pts[2][0], pts[2][1], pts[3][0], pts[3][1]);
    } else {
      c.quadraticCurveTo(pts[1][0], pts[1][1], pts[2][0], pts[2][1]);
    }
  };
  const evalAt = u => {
    const w = 1 - u;
    if (pts.length === 4) {
      return [
        w * w * w * pts[0][0] + 3 * w * w * u * pts[1][0] + 3 * w * u * u * pts[2][0] + u * u * u * pts[3][0],
        w * w * w * pts[0][1] + 3 * w * w * u * pts[1][1] + 3 * w * u * u * pts[2][1] + u * u * u * pts[3][1]
      ];
    }
    return [
      w * w * pts[0][0] + 2 * w * u * pts[1][0] + u * u * pts[2][0],
      w * w * pts[0][1] + 2 * w * u * pts[1][1] + u * u * pts[2][1]
    ];
  };

  const wOuter = 8.4 * widthScale;
  // Soft epineurium sheath
  path();
  c.strokeStyle = 'rgba(138,108,28,0.85)';
  c.lineWidth = wOuter + 2;
  c.stroke();

  path();
  c.strokeStyle = '#f8e382';
  c.lineWidth = wOuter;
  c.stroke();

  // 3-4 internal pale-yellow/cream fascicle strands inside the sheath
  const offsets = [-2.2, -0.75, 0.75, 2.2];
  for (let s = 0; s < offsets.length; s++) {
    const off = offsets[s] * widthScale;
    c.beginPath();
    const N = 20;
    for (let i = 0; i <= N; i++) {
      const u = i / N;
      const p = evalAt(u), q = evalAt(Math.min(1, u + 0.02)), r = evalAt(Math.max(0, u - 0.02));
      const tx = q[0] - r[0], ty = q[1] - r[1];
      const len = Math.hypot(tx, ty) || 1;
      const nx = -ty / len, ny = tx / len;
      const px = p[0] + nx * off, py = p[1] + ny * off;
      if (i === 0) c.moveTo(px, py); else c.lineTo(px, py);
    }
    c.strokeStyle = s % 2 ? 'rgba(255,250,214,0.85)' : 'rgba(182,146,42,0.45)';
    c.lineWidth = 1.05 * widthScale;
    c.stroke();
  }

  // Travelling soft light signal along the nerve (cold slows signal, TENS fades pain signal)
  const coldSlow = 1 - 0.65 * Math.max(0, -v.heat);
  const painFade = cl(v.pain * (1 - 0.65 * v.touch), 0, 1);

  const drawGlowPulse = (u, rad, rgb, alpha) => {
    if (alpha < 0.03) return;
    const p = evalAt(u);
    const q = evalAt(cl(u + 0.04, 0, 1));
    const tx = q[0] - p[0], ty = q[1] - p[1];
    const ang = Math.atan2(ty, tx);
    c.save();
    c.translate(p[0], p[1]);
    c.rotate(ang);
    const g = c.createRadialGradient(0, 0, 0.5, 0, 0, rad * 1.9);
    g.addColorStop(0, `rgba(255,255,250,${alpha})`);
    g.addColorStop(0.35, `rgba(${rgb},${alpha * 0.85})`);
    g.addColorStop(1, `rgba(${rgb},0)`);
    c.fillStyle = g;
    c.beginPath();
    c.ellipse(0, 0, rad * 2.1, rad * 0.95, 0, 0, TAU);
    c.fill();
    c.restore();
  };

  if (painFade > 0.04) {
    for (let j = 0; j < 4; j++) {
      const u = (j / 4 + t * 0.24 * coldSlow) % 1;
      // Pain fades progressively along the nerve when TENS/touch gate is closing
      const fadeAlong = v.touch > 0.15 ? cl(1 - u * v.touch * 1.15, 0.08, 1) : 1;
      const env = Math.sin(u * Math.PI);
      drawGlowPulse(u, 6.5 * widthScale, '235,62,38', painFade * fadeAlong * env * 0.88);
    }
  }
  if (v.touch > 0.05) {
    for (let j = 0; j < 4; j++) {
      const u = (j / 4 + t * 0.46 * coldSlow) % 1;
      const env = Math.sin(u * Math.PI);
      drawGlowPulse(u, 5.8 * widthScale, '24,174,182', v.touch * env * 0.82);
    }
  }
  return evalAt;
}

/* ---------- label layout in one tidy right-edge column with leader lines ---------- */
function shortLabel(name, narrow) {
  let s = name.replace(/\s*\([^)]*\)/g, '');
  if (!narrow && s.length <= 22) return s.trim();
  s = s
    .replace(/,\s*(medial|lateral|long|short|ascending|descending|middle|lower|upper)\s+(head|part)/i, '')
    .replace(/Posterior layer of thoracolumbar fascia/i, narrow ? 'Thoracolumb. f.' : 'Thoracolumbar fascia')
    .replace(/Levatores longi costarum/i, 'Lev. costarum')
    .replace(/Iliocostalis lumborum/i, narrow ? 'Iliocostalis' : 'Iliocostalis lumb.')
    .replace(/Extensor digiti minimi/i, 'Ext. digiti min.')
    .replace(/\bAnterior\b/gi, 'Ant.')
    .replace(/\bPosterior\b/gi, 'Post.')
    .replace(/\bSuperior\b/gi, 'Sup.')
    .replace(/\bInferior\b/gi, 'Inf.')
    .replace(/\bSuperficial\b/gi, 'Supf.')
    .replace(/\bExtensor\b/gi, 'Ext.')
    .replace(/\bFlexor\b/gi, 'Flex.')
    .replace(/\bAbductor\b/gi, 'Abd.')
    .replace(/\bAdductor\b/gi, 'Add.')
    .replace(/\bPollicis\b/gi, 'poll.')
    .replace(/\bRadialis\b/gi, 'rad.')
    .replace(/\bLumborum\b/gi, 'lumb.')
    .replace(/\bBrevis\b/gi, 'br.')
    .replace(/\bLongus\b/gi, 'long.')
    .replace(/\bMajor\b/gi, 'maj.')
    .replace(/\bMinor\b/gi, 'min.')
    .replace(/\bUpper\b/gi, 'Up.')
    .replace(/\bMiddle\b/gi, 'Mid.')
    .replace(/\bLower\b/gi, 'Low.')
    .replace(/\bMuscle\b/gi, 'm.')
    .replace(/\bLigament\b/gi, 'lig.')
    .replace(/\bTendon\b/gi, 't.')
    .replace(/\bAponeurosis\b/gi, 'apon.')
    .replace(/\bJoint capsule\b/gi, 'Capsule')
    .replace(/\bJoint fluid\b/gi, 'Fluid');
  return s.trim();
}

function drawRightColumnLabels(c, W, H, top, items, maxY, minLeftX) {
  const narrow = W < 245;
  const fs = narrow ? 9.5 : 11;
  const hPill = narrow ? 16 : 19;
  const padX = narrow ? 5 : 6;
  const rightEdge = W - 6;
  const maxAllowedW = Math.max(44, Math.min(narrow ? W * 0.43 : W * 0.42, rightEdge - minLeftX));

  // Sort top-to-bottom and resolve vertical spacing cleanly
  const sorted = [...items].sort((a, b) => a.y - b.y);
  const gap = hPill + 3;
  let ly = top + 8;
  for (const it of sorted) {
    it.py = cl(it.y, ly, maxY);
    ly = it.py + gap;
  }
  // Push upward from bottom if overflowed
  let over = sorted.length ? sorted[sorted.length - 1].py - maxY : 0;
  if (over > 0) {
    let cap = maxY;
    for (let i = sorted.length - 1; i >= 0; i--) {
      sorted[i].py = Math.min(sorted[i].py, cap);
      cap = sorted[i].py - gap;
    }
  }

  for (const it of sorted) {
    if (it.py < top + 4 || it.py > maxY + 2) continue;
    const on = !!it.on;
    font(c, fs, on ? 620 : 540);
    let txt = shortLabel(it.text, narrow || maxAllowedW < 118);
    while (txt.length > 4 && c.measureText(txt).width + padX * 2 > maxAllowedW) {
      txt = txt.slice(0, -2).trimEnd() + '…';
    }
    const w = c.measureText(txt).width + padX * 2;
    const X = rightEdge - w;
    const Y = it.py;

    // Leader line from tissue anchor to label left edge (never crossing center/needle)
    const ax = Math.min(it.ax ?? (X - (narrow ? 12 : 22)), X - 4);
    const ay = cl(it.ay ?? it.y, top + 4, maxY + 4);
    if (X - ax > 3) {
      const mx = ax + (X - ax) * 0.42;
      c.strokeStyle = on ? 'rgba(12,127,134,0.85)' : 'rgba(42,31,27,0.42)';
      c.lineWidth = on ? 1.2 : 0.95;
      c.beginPath();
      c.moveTo(ax, ay);
      c.lineTo(mx, Y);
      c.lineTo(X - 1, Y);
      c.stroke();

      c.fillStyle = on ? '#0c7f86' : 'rgba(42,31,27,0.55)';
      c.beginPath();
      c.arc(ax, ay, 2, 0, TAU);
      c.fill();
    }

    // Pill
    c.fillStyle = on ? '#0c7f86' : 'rgba(255,253,250,0.92)';
    c.beginPath();
    c.roundRect(X, Y - hPill / 2, w, hPill, 6);
    c.fill();
    if (!on) {
      c.strokeStyle = 'rgba(42,31,27,0.14)';
      c.lineWidth = 0.8;
      c.stroke();
    }
    c.fillStyle = on ? '#fff' : '#2a1f1b';
    c.textBaseline = 'middle';
    c.fillText(txt, X + padX, Y + 0.5);
  }
}

/* ---------- main tissue layers view ---------- */
function layers(c, W, H, st) {
  const v = vals(st), t = st.t, L = st.layers, T = L[st.ti] || L[L.length - 1];
  const top = Math.min(76, H * 0.205);
  const D = cl(T.d1 + Math.max(5, T.d1 * 0.16), 16, 110);
  const K = (H - top) / D;
  const cx = W * 0.5, hw = W * 0.5 / K;
  const tm = (T.d0 + T.d1) * 0.5, go = st.go;
  const dp = Math.min(2, devicePixelRatio || 1);

  const mx = go === 'stroke' ? Math.sin(t * 1.6) * hw * 0.42
    : go === 'cross' ? Math.sin(t * 7) * hw * 0.07
    : go === 'circle' ? Math.sin(t * 2.2) * hw * 0.2 : 0;
  const pw = cl(hw * 0.3, 4, 14);
  const tw = v.twitch > 0.05 ? v.twitch * Math.max(0, Math.sin(t * 2.6)) ** 6 * Math.sin(t * 46) : 0;
  const beat = v.pulse * Math.max(0, Math.sin(t * 9)) ** 5;

  // Needle tissue dimpling around shaft & tip
  const hasNeedle = /needle/.test(st.tool) && st.nd > 0.02;
  const needleOffsets = st.tool === 'needle2' ? [-W * 0.11 / K, W * 0.11 / K] : [0];

  const P = (x, y, onTarget = false) => {
    let dx = 0, dy = 0;
    const g = Math.exp(-(((x - mx) / pw) ** 2));
    const f = Math.exp(-y / (D * 0.55));
    dy += v.press * Math.min(9, D * 0.17) * g * f;
    dy -= v.lift * Math.min(9, D * 0.2) * Math.exp(-((x / (hw * 0.48)) ** 4)) * Math.exp(-y / (D * 0.35));

    // Tape lifts skin in gentle small waves with extra room underneath
    if (st.tool === 'tape' && v.lift > 0.01) {
      const twv = Math.exp(-((x / (hw * 0.72)) ** 4)) * Math.exp(-y / (D * 0.16));
      dy -= v.lift * Math.min(3.5, D * 0.08) * (0.5 + 0.5 * Math.sin(x / hw * 14)) * twv;
    }

    // Ultrasound small vibration
    if (v.wave) {
      dy += v.wave * D * 0.013 * Math.sin(y * TAU / (D * 0.075) - t * 13) * Math.exp(-(((x - mx) / (pw * 0.8)) ** 4)) * Math.exp(-y / (D * 0.7));
    }

    // Shockwave radial pulse wave
    if (v.shock) {
      const q = (t * 1.7 % 1) * D * 1.2, d = Math.hypot(x * 0.8, y);
      dy += v.shock * D * 0.045 * Math.exp(-(((d - q) / (D * 0.06)) ** 2)) * (1 - q / (D * 1.3));
    }

    // Myofascial release / massage shear & slight thickening
    if (v.slide) {
      const shear = cl(1 - y / Math.max(2, T.d0), 0, 1);
      dx += v.slide * hw * 0.2 * Math.sin(t * 1.3) * shear;
      dy += v.slide * Math.min(1.6, D * 0.03) * Math.abs(Math.sin(t * 1.3)) * shear;
    }
    if (go === 'stroke' && v.press) dx += v.press * 2.1 * Math.cos(t * 1.6) * g * f;

    // Gentle tissue dimpling around inserted needle
    if (hasNeedle) {
      const ndep = st.nd * tm;
      for (const nx of needleOffsets) {
        const dist = Math.abs(x - nx);
        if (y <= ndep + 2) {
          dy += 0.9 * st.nd * Math.exp(-((dist / (hw * 0.09)) ** 2)) * Math.exp(-y / (D * 0.45));
        }
      }
    }

    // Target muscle responses: twitch ripple, knot contraction, NMES shorten+thicken, stretch
    const inTarget = onTarget || (y > T.d0 && y < T.d1);
    if (inTarget && T.k === 'muscle') {
      const act = v.work + beat * 0.6;
      const th = Math.max(1, T.d1 - T.d0);
      const u = (y - tm) / (th * 0.5); // -1 at top, +1 at bottom
      // Shorten horizontally, thicken vertically
      dx -= x * 0.16 * act;
      dy += u * th * 0.15 * act;
      // Stretch lengthens horizontally
      dx += x * 0.1 * v.stretch;
      // Knot pulls bundles inward locally; smooths out as v.knot drops
      if (v.knot > 0.05) {
        const kw = Math.exp(-((x / (hw * 0.22)) ** 2));
        dx -= x * 0.26 * v.knot * kw;
        dy -= u * th * 0.16 * v.knot * kw;
      }
      // Quick local twitch ripple radiating outward along the hit bundle
      if (Math.abs(tw) > 0.005) {
        const ripple = Math.exp(-Math.abs(x) / (hw * 0.6)) * Math.cos(Math.abs(x) * 0.42 - t * 28);
        dx += tw * 1.6 * ripple;
        dy += tw * 0.85 * ripple * (u >= 0 ? 1 : -1);
      }
    }
    return [cx + (x + dx) * K, top + (y + dy) * K];
  };

  // Cache static off-screen textures for this size/layer set
  const sig = `${W | 0}x${H | 0}x${dp}|${L.map(l => `${l.k}:${l.d0.toFixed(1)}-${l.d1.toFixed(1)}`).join(',')}|${st.ti}`;
  const texSet = cacheGet(sig, () => {
    const texW = W * 1.12;
    return L.map((l, i) => {
      const b = Math.min(l.d1, D * 1.3);
      if (l.d0 > D) return null;
      const lh = Math.max(6, (b - l.d0) * K);
      if (l.k === 'skin') return buildSkinTex(texW, lh, dp);
      if (l.k === 'fat') return buildFatTex(texW, lh, dp);
      if (l.k === 'bone') return buildBoneTex(texW, Math.max(18, (D * 1.3 - l.d0) * K), dp);
      if (l.k === 'tendon') return buildTendonTex(texW, lh, dp);
      return buildMuscleTex(texW, lh, dp, i, l === T);
    });
  });

  const n = 36;
  const xs = [...Array(n + 1)].map((_, i) => (-1.12 + i / n * 2.24) * hw);
  const line = (y, rev, onTarget = false) => {
    for (let i = 0; i <= n; i++) {
      const p = P(xs[rev ? n - i : i], y, onTarget);
      c.lineTo(p[0], p[1]);
    }
  };
  const band = (a, b, f) => { c.beginPath(); line(a); line(b, true); c.closePath(); c.fillStyle = f; c.fill(); };

  // Background tissue fill underneath
  band(0, D * 1.3, '#96392f');

  const xMin = -hw * 1.12, xMax = hw * 1.12, SN = Math.max(28, Math.min(90, Math.round(W / 4)));
  // spaces between the named layers: loose fatty tissue; below the last one: deeper muscle
  const fill = cacheGet('fill|' + sig, () => {
    const o = [], E = D * 1.3; let y = 0;
    for (const l of L) { if (l.d0 - y > 0.6 && y < E) o.push([y, Math.min(l.d0, E), 1]); y = Math.max(y, l.k === 'bone' ? 1e9 : l.d1); }
    if (y < E - 0.6) o.push([y, E, 0]);
    return o.map(([a, b, f]) => [a, b, (f ? buildFatTex : buildMuscleTex)(W * 1.12, Math.max(6, (b - a) * K), dp, 3, false)]);
  });
  for (const [a, b, tex] of fill) blitLayer(c, tex, P, xMin, xMax, a, b, SN, false);
  L.forEach((l, i) => {
    const tex = texSet[i];
    if (!tex) return;
    const b = l.k === 'bone' ? D * 1.3 : Math.min(l.d1, D * 1.3);
    const isT = l === T;
    blitLayer(c, tex, P, xMin * (isT ? 1.25 : 1), xMax * (isT ? 1.25 : 1), l.d0, b, SN, isT);
  });

  // One hair with its root (follicle in lower dermis/subcutis, shaft emerging cleanly)
  const hairX = -hw * 0.44;
  const sk = L.find(l => l.k === 'skin');
  if (sk) {
    const pTop = P(hairX, 0);
    const pRoot = P(hairX + hw * 0.045, Math.min(D * 0.3, sk.d1 + 1.3));
    const pMid = P(hairX + hw * 0.015, sk.d1 * 0.65);
    // Sebaceous gland & follicle sheath
    c.fillStyle = 'rgba(248,224,168,0.92)';
    c.beginPath();
    c.ellipse(pMid[0] - 4.2, pMid[1] + 0.5, 2.2, 1.5, -0.35, 0, TAU);
    c.fill();
    c.strokeStyle = 'rgba(130,86,62,0.55)';
    c.lineWidth = 3.0;
    c.beginPath();
    c.moveTo(pTop[0], pTop[1]);
    c.quadraticCurveTo(pMid[0], pMid[1], pRoot[0], pRoot[1]);
    c.stroke();
    c.fillStyle = '#5a3b2c';
    c.beginPath();
    c.ellipse(pRoot[0], pRoot[1], 2.1, 2.7, -0.25, 0, TAU);
    c.fill();
    // Hair shaft above skin
    c.strokeStyle = '#3a271d';
    c.lineWidth = 1.45;
    c.beginPath();
    c.moveTo(pRoot[0], pRoot[1]);
    c.quadraticCurveTo(pMid[0], pMid[1], pTop[0], pTop[1]);
    c.quadraticCurveTo(pTop[0] - 4, pTop[1] - 8, pTop[0] - 8, pTop[1] - 15);
    c.stroke();
  }

  // Fascia: thin glistening pale sheet between fat and muscle, and between two muscles
  L.forEach((l, i) => {
    if (i === 0 || l.d0 > D) return;
    const prev = L[i - 1];
    const isFascia = (prev.k === 'fat' && (l.k === 'muscle' || l.k === 'tendon')) ||
      (prev.k === 'muscle' && l.k === 'muscle');
    if (!isFascia) return;
    const isT = l === T;
    c.save();
    // Soft shadow under fascia
    c.beginPath();
    for (let j = 0; j <= n; j++) {
      const p = P(xs[j], l.d0, isT);
      if (j === 0) c.moveTo(p[0], p[1] + 1.2); else c.lineTo(p[0], p[1] + 1.2);
    }
    c.strokeStyle = 'rgba(72,22,18,0.28)';
    c.lineWidth = 3.6;
    c.stroke();

    // Pale glistening collagen sheet
    c.beginPath();
    for (let j = 0; j <= n; j++) {
      const p = P(xs[j], l.d0, isT);
      if (j === 0) c.moveTo(p[0], p[1]); else c.lineTo(p[0], p[1]);
    }
    c.strokeStyle = '#f2eadc';
    c.lineWidth = 2.8;
    c.stroke();

    // Specular sheen highlight
    c.strokeStyle = 'rgba(255,255,255,0.85)';
    c.lineWidth = 1.1;
    c.stroke();
    c.restore();
  });

  // Trigger point / knot blush on target muscle (smooths out as knot drops)
  if (T.k === 'muscle' && v.knot > 0.1) {
    const p = P(0, tm, true);
    const R = hw * K * 0.17 * (0.68 + 0.32 * v.knot);
    const q = c.createRadialGradient(p[0], p[1], 1, p[0], p[1], R);
    q.addColorStop(0, `rgba(98,10,20,${0.62 * v.knot})`);
    q.addColorStop(0.55, `rgba(128,22,28,${0.28 * v.knot})`);
    q.addColorStop(1, 'rgba(98,10,20,0)');
    c.fillStyle = q;
    c.beginPath();
    c.ellipse(p[0], p[1], R, Math.min(R * 0.56, (T.d1 - T.d0) * K * 0.4), 0, 0, TAU);
    c.fill();
  }

  // Artery (thicker wall, red) and vein (blue-violet) side by side with round red cells moving
  const vy = T.k === 'muscle' ? T.d0 + (T.d1 - T.d0) * 0.22 : Math.max((L[1]?.d0 || 2) + 0.7, T.d0 - 1.1);
  const vScale = cl(1 + v.vessel * 0.45, 0.55, 1.55);
  const arR = cl(3.4 * vScale, 1.8, 6.2);
  const vnR = cl(3.8 * vScale, 2.0, 6.8);
  const sep = (arR + vnR + 2.8) / K;
  const vWave = x => Math.sin(x / hw * 2.3) * Math.min(1.1, D * 0.025);
  const artPath = x => P(x, vy - sep * 0.5 + vWave(x));
  const veinPath = x => P(x, vy + sep * 0.5 + vWave(x));

  // Vein (blue-violet, thinner wall)
  c.beginPath();
  xs.forEach((x, idx) => { const p = veinPath(x); if (idx === 0) c.moveTo(p[0], p[1]); else c.lineTo(p[0], p[1]); });
  c.strokeStyle = '#333b72';
  c.lineWidth = vnR * 2 + 1.8;
  c.stroke();
  c.strokeStyle = '#5f70c6';
  c.lineWidth = vnR * 2;
  c.stroke();
  c.strokeStyle = 'rgba(182,196,255,0.38)';
  c.lineWidth = Math.max(0.8, vnR * 0.55);
  c.stroke();

  // Vein red cells (returning)
  const cells = 8;
  for (let j = 0; j < cells; j++) {
    const u = ((j / cells - (st.flow || 0) * 0.075) % 1 + 1) % 1;
    const x = (u * 2.2 - 1.1) * hw;
    const p = veinPath(x);
    const cyOff = Math.sin(j * 7.3) * vnR * 0.25;
    c.fillStyle = '#7d1b2d';
    c.beginPath();
    c.arc(p[0], p[1] + cyOff, cl(vnR * 0.54, 1.5, 2.9), 0, TAU);
    c.fill();
    c.fillStyle = 'rgba(168,58,76,0.65)';
    c.beginPath();
    c.arc(p[0] - 0.5, p[1] + cyOff - 0.5, cl(vnR * 0.22, 0.6, 1.2), 0, TAU);
    c.fill();
  }

  // Artery (red, thicker muscular wall)
  c.beginPath();
  xs.forEach((x, idx) => { const p = artPath(x); if (idx === 0) c.moveTo(p[0], p[1]); else c.lineTo(p[0], p[1]); });
  c.strokeStyle = '#7d1622';
  c.lineWidth = arR * 2 + 3.2;
  c.stroke();
  c.strokeStyle = '#c4333f';
  c.lineWidth = arR * 2 + 1.4;
  c.stroke();
  c.strokeStyle = '#eb5c64';
  c.lineWidth = arR * 2;
  c.stroke();
  c.strokeStyle = 'rgba(255,204,200,0.42)';
  c.lineWidth = Math.max(0.8, arR * 0.5);
  c.stroke();

  // Artery red cells (moving forward)
  for (let j = 0; j < cells; j++) {
    const u = ((j / cells + (st.flow || 0) * 0.095) % 1 + 1) % 1;
    const x = (u * 2.2 - 1.1) * hw;
    const p = artPath(x);
    const cyOff = Math.sin(j * 9.1) * arR * 0.24;
    c.fillStyle = '#9e1120';
    c.beginPath();
    c.arc(p[0], p[1] + cyOff, cl(arR * 0.56, 1.5, 2.8), 0, TAU);
    c.fill();
    c.fillStyle = 'rgba(248,142,148,0.65)';
    c.beginPath();
    c.arc(p[0] - 0.5, p[1] + cyOff - 0.5, cl(arR * 0.22, 0.6, 1.2), 0, TAU);
    c.fill();
  }

  // Swelling interstitial fluid droplets
  if (v.swell > 0.03) {
    for (let j = 0; j < 40; j++) {
      if (rnd(j + 3) > v.swell) continue;
      const x = (((rnd(j) + (st.drift || 0) * 0.05 * (1 + rnd(j + 5))) % 1) * 2 - 1) * hw;
      const p = P(x, 2.4 + rnd(j + 50) * Math.max(3, Math.min(T.d1, D) - 3));
      c.fillStyle = 'rgba(130,204,238,0.62)';
      c.beginPath();
      c.arc(p[0], p[1], 1.8 + rnd(j + 8) * 2.2, 0, TAU);
      c.fill();
    }
  }

  // Heat (warm glow moving deeper) & Cold (pale blue from top)
  if (Math.abs(v.heat) > 0.02) {
    const h = v.heat > 0, a = Math.abs(v.heat);
    if (h) {
      const cyGlow = v.deep ? top + tm * K : top + a * Math.min(tm, D * 0.55) * K;
      const g = c.createRadialGradient(cx, cyGlow, 4, cx, cyGlow, v.deep ? H * 0.45 : H * (0.38 + 0.28 * a));
      g.addColorStop(0, `rgba(255,130,30,${0.48 * a})`);
      g.addColorStop(0.55, `rgba(255,112,24,${0.22 * a})`);
      g.addColorStop(1, 'rgba(255,112,24,0)');
      c.fillStyle = g;
      c.fillRect(0, top - 2, W, H - top + 2);
    } else {
      const depthPx = (H - top) * (0.3 + 0.48 * a);
      const g = c.createLinearGradient(0, top - 2, 0, top + depthPx);
      g.addColorStop(0, `rgba(148,212,255,${0.62 * a})`);
      g.addColorStop(0.5, `rgba(110,186,248,${0.28 * a})`);
      g.addColorStop(1, 'rgba(110,186,248,0)');
      c.fillStyle = g;
      c.fillRect(0, top - 2, W, depthPx + 4);
    }
  }

  // Laser beam
  if (v.light > 0.02) {
    const g = c.createLinearGradient(0, top, 0, H);
    g.addColorStop(0, `rgba(255,28,40,${0.7 * v.light})`);
    g.addColorStop(0.35, `rgba(255,28,40,${0.24 * v.light})`);
    g.addColorStop(1, 'rgba(255,28,40,0)');
    c.fillStyle = g;
    c.beginPath();
    c.moveTo(cx - 6, top);
    c.lineTo(cx + 6, top);
    c.lineTo(cx + W * 0.16, H);
    c.lineTo(cx - W * 0.16, H);
    c.fill();
  }

  // Ultrasound fine waves going down
  if (v.wave > 0.02) {
    const bw = pw * 0.78 * K, mxp = cx + mx * K;
    for (let j = 0; j < 7; j++) {
      const q = ((j / 7 + t * 0.55) % 1), y = q * D;
      const al = v.wave * 0.8 * Math.exp(-q * 1.55) * Math.min(1, (1 - q) * 5);
      c.strokeStyle = `rgba(20,152,172,${al})`;
      c.lineWidth = 2.0;
      c.beginPath();
      c.moveTo(mxp - bw, top + y * K);
      c.quadraticCurveTo(mxp, top + y * K + 4.5, mxp + bw, top + y * K);
      c.stroke();
    }
  }

  // Shockwave expanding pressure ring
  if (v.shock > 0.02) {
    for (let j = 0; j < 3; j++) {
      const q = ((j / 3 + t * 1.7 / 3) % 1) * 1.25;
      if (q > 1.15) continue;
      const rPx = q * D * K;
      const al = v.shock * 0.88 * (1 - q / 1.15);
      c.strokeStyle = `rgba(22,126,196,${al})`;
      c.lineWidth = 2.6;
      c.beginPath();
      c.arc(cx, top, rPx, 0.3, Math.PI - 0.3);
      c.stroke();
      c.strokeStyle = `rgba(220,246,255,${al * 0.55})`;
      c.lineWidth = 1.1;
      c.beginPath();
      c.arc(cx, top, Math.max(1, rPx - 2.2), 0.35, Math.PI - 0.35);
      c.stroke();
    }
  }

  // TENS / IFT / NMES electrical current between pads
  if (v.arc > 0.02) {
    const px = W * 0.3;
    const go2 = (a, b, dep, col) => {
      for (let j = 0; j < 4; j++) {
        const d = dep * (0.42 + j * 0.26) * K;
        c.strokeStyle = `rgba(${col},${v.arc * 0.65})`;
        c.lineWidth = 1.8;
        c.setLineDash([8, 8]);
        c.lineDashOffset = -t * 42 * (j % 2 ? 1 : 1.15);
        c.beginPath();
        c.moveTo(cx + a, top + 2);
        c.bezierCurveTo(cx + a, top + d * 1.15, cx + b, top + d * 1.15, cx + b, top + 2);
        c.stroke();
      }
      c.setLineDash([]);
    };
    if (v.cross) {
      go2(-px, px * 0.55, tm, '18,144,154');
      go2(px, -px * 0.55, tm, '148,72,172');
      const g = c.createRadialGradient(cx, top + tm * K, 2, cx, top + tm * K, 30);
      g.addColorStop(0, `rgba(240,255,255,${v.cross * (0.5 + 0.3 * Math.sin(t * 7))})`);
      g.addColorStop(1, 'rgba(240,255,255,0)');
      c.fillStyle = g;
      c.beginPath();
      c.arc(cx, top + tm * K, 30, 0, TAU);
      c.fill();
    } else {
      go2(-px, px, Math.min(tm, D * 0.6), '18,144,154');
    }
  }

  // Pulsed magnetic field lines
  if (v.field > 0.02) {
    for (let j = -3; j <= 3; j++) {
      const x = cx + j * W * 0.12 + Math.sin(t * 1.4 + j) * 2.5;
      c.strokeStyle = `rgba(56,112,204,${v.field * 0.45})`;
      c.lineWidth = 1.6;
      c.setLineDash([4, 9]);
      c.lineDashOffset = Math.sin(t * 3) * 18;
      c.beginPath();
      c.moveTo(x, top - 8);
      c.quadraticCurveTo(x + j * 8, (top + H) * 0.5, x, H);
      c.stroke();
      c.setLineDash([]);
    }
  }

  // Nerve: pale yellow cable with sheath & 3-4 strands on left-center (clear of needles, target & right labels)
  const n0 = P(-hw * 0.30, tm, T.k === 'muscle');
  const n1 = P(-hw * 0.50, Math.max(2, T.d0 * 0.72));
  const n2 = P(-hw * 0.58, Math.max(1.8, (sk ? sk.d1 : 2) + 1.5));
  const n3 = P(-hw * 0.88, Math.max(1.5, (sk ? sk.d1 : 2) + 0.8));
  drawNerve(c, [n0, n1, n2, n3], v, t, W < 240 ? 0.78 : 0.92);

  // Applicator tool + needle target glow
  tool(c, W, H, top, cx + mx * K, K, st, v, P, tm, T);

  // EMG Biofeedback smooth monitor
  if (v.trace) {
    const bx = 12, bw = W - 24, by = H - 64, bh = 52;
    c.fillStyle = 'rgba(16,34,42,0.9)';
    c.beginPath();
    c.roundRect(bx, by, bw, bh, 10);
    c.fill();
    c.strokeStyle = '#43d0d2';
    c.lineWidth = 1.6;
    c.beginPath();
    for (let i = 0; i <= bw - 16; i += 2) {
      const idx = Math.floor(i / (bw - 16) * 59);
      const a = 1.5 + 17 * (st.hist?.[idx] ?? v.work);
      const wave = Math.sin(i * 0.38 - t * 9) * 0.55 + Math.sin(i * 0.83 + t * 14) * 0.45;
      const py = by + bh * 0.54 + wave * a;
      if (i === 0) c.moveTo(bx + 8 + i, py); else c.lineTo(bx + 8 + i, py);
    }
    c.stroke();
    c.strokeStyle = '#ffb15a';
    c.setLineDash([5, 5]);
    c.beginPath();
    c.moveTo(bx + 8, by + 13);
    c.lineTo(bx + bw - 8, by + 13);
    c.stroke();
    c.setLineDash([]);
  }

  // Depth ruler at the left edge, with 'mm' once at the top
  const narrow = W < 245;
  font(c, narrow ? 9.5 : 10.5, 580);
  c.textBaseline = 'middle';
  // Vertical ruler rail
  c.strokeStyle = 'rgba(42,31,27,0.38)';
  c.lineWidth = 1;
  c.beginPath();
  c.moveTo(1.5, top);
  c.lineTo(1.5, H - 8);
  c.stroke();

  c.fillStyle = 'rgba(42,31,27,0.75)';
  c.fillText('mm', 4, Math.max(10, top - 9));

  const step = D > 60 ? 20 : D > 26 ? 10 : 5;
  const sub = step / 2;
  for (let y = 0; y <= D; y += sub) {
    const Y = top + y * K;
    if (Y > H - 8) break;
    const major = Math.abs(y % step) < 0.01;
    c.strokeStyle = major ? 'rgba(42,31,27,0.75)' : 'rgba(42,31,27,0.38)';
    c.lineWidth = major ? 1.3 : 0.9;
    c.beginPath();
    c.moveTo(1, Y);
    c.lineTo(major ? 7 : 4, Y);
    c.stroke();
    if (major && y > 0) {
      const txt = `${y}`;
      const tw = c.measureText(txt).width;
      c.fillStyle = 'rgba(255,253,250,0.78)';
      c.beginPath();
      c.roundRect(8, Y - 6.5, tw + 5, 13, 3.5);
      c.fill();
      c.fillStyle = '#2a1f1b';
      c.fillText(txt, 10.5, Y + 0.5);
    }
  }

  // Labels in one tidy column at the right edge with thin leader lines
  const minLeftX = cx + (st.tool === 'needle2' ? W * 0.135 : 12);
  const maxLabelY = v.trace ? H - 76 : H - 12;
  const anchorMm = st.tool === 'needle2' ? W * 0.15 / K : 15 / K;
  const items = [];
  L.forEach(l => {
    const a = l.d0 * K + top;
    const b = Math.min(H, Math.min(l.d1, D * 1.3) * K + top);
    if (a > maxLabelY) return;
    const on = l === T;
    if (!on && b - a < 10) return;
    const midY = cl((a + b) * 0.5, top + 9, maxLabelY);
    const midMm = (l.d0 + Math.min(l.d1, D)) * 0.5;
    const defP = P(anchorMm, midMm, on);
    items.push({
      text: l.name,
      y: midY,
      ax: defP[0],
      ay: cl(defP[1], top + 6, maxLabelY),
      on
    });
  });
  drawRightColumnLabels(c, W, H, top, items, maxLabelY, minLeftX);
}

/* ---------- applicator tools in matching medical-illustration style ---------- */
function tool(c, W, H, top, x, K, st, v, P, tm, T) {
  const up = st.up, f = P((x - W * 0.5) / K, 0), y = f[1] - up * 44;
  c.save();
  c.globalAlpha = cl(1.4 - up * 1.2, 0, 1);

  const metalGrad = (x0, y0, x1, y1) => {
    const g = c.createLinearGradient(x0, y0, x1, y1);
    g.addColorStop(0, '#eef2f5');
    g.addColorStop(0.32, '#cfd6dc');
    g.addColorStop(0.75, '#96a0a8');
    g.addColorStop(1, '#6f7982');
    return g;
  };
  const bodyGrad = (x0, y0, x1, y1, c0 = '#53616c', c1 = '#29323a') => {
    const g = c.createLinearGradient(x0, y0, x1, y1);
    g.addColorStop(0, c0);
    g.addColorStop(0.5, c0 === '#53616c' ? '#3b4650' : '#e3e8eb');
    g.addColorStop(1, c1);
    return g;
  };

  switch (st.tool) {
    case 'us': {
      const pw = pwpx(K);
      // Translucent coupling gel meniscus
      c.fillStyle = 'rgba(135,212,240,0.68)';
      c.beginPath();
      c.roundRect(x - pw - 3, y - 3, pw * 2 + 6, 5, 2.5);
      c.fill();
      // Metal transducer face
      c.fillStyle = metalGrad(x - pw, y, x + pw, y);
      c.beginPath();
      c.roundRect(x - pw, y - 14, pw * 2, 12, 3.5);
      c.fill();
      c.strokeStyle = 'rgba(42,50,58,0.3)';
      c.lineWidth = 0.8;
      c.stroke();
      // Neck & contoured handle
      c.fillStyle = bodyGrad(x - 12, y - 76, x + 12, y - 13, '#fbfcfc', '#aeb8bf');
      c.beginPath();
      c.moveTo(x - pw * 0.86, y - 14);
      c.bezierCurveTo(x - pw * 0.8, y - 25, x - 8, y - 26, x - 8, y - 38);
      c.bezierCurveTo(x - 8, y - 50, x - 11, y - 56, x - 11, y - 76);
      c.lineTo(x + 11, y - 76);
      c.bezierCurveTo(x + 11, y - 56, x + 8, y - 50, x + 8, y - 38);
      c.bezierCurveTo(x + 8, y - 26, x + pw * 0.8, y - 25, x + pw * 0.86, y - 14);
      c.closePath();
      c.fill();
      c.fillStyle = '#0c7f86';
      c.fillRect(x - 8.4, y - 40, 16.8, 3.4);
      break;
    }
    case 'gun': {
      c.fillStyle = metalGrad(x - 12, y, x + 12, y);
      c.beginPath();
      c.roundRect(x - 12, y - 16, 24, 16, 5);
      c.fill();
      c.fillStyle = bodyGrad(x - 18, y - 74, x + 18, y - 15, '#fbfcfc', '#aeb8bf');
      c.beginPath();
      c.roundRect(x - 17, y - 72, 34, 58, 9);
      c.fill();
      c.fillStyle = '#0c7f86';
      c.fillRect(x - 17, y - 28, 34, 4);
      break;
    }
    case 'laser': {
      c.fillStyle = metalGrad(x - 6, y, x + 6, y);
      c.beginPath();
      c.roundRect(x - 6, y - 14, 12, 14, 3);
      c.fill();
      c.fillStyle = bodyGrad(x - 9, y - 72, x + 9, y - 14, '#eff1f2', '#bcc2c7');
      c.beginPath();
      c.roundRect(x - 9, y - 72, 18, 59, 7);
      c.fill();
      c.fillStyle = '#e04235';
      c.fillRect(x - 9, y - 34, 18, 5);
      break;
    }
    case 'needle':
    case 'needle2': {
      const offs = st.tool === 'needle2' ? [-W * 0.11, W * 0.11] : [0];
      for (const o of offs) {
        const X = W * 0.5 + o;
        const d = st.nd * tm;
        const e = P(o / K, Math.max(d, 0));
        const tipX = e[0];
        const tipY = st.nd > 0 ? e[1] : P(o / K, 0)[1] - 10 - up * 18;
        const skinY = P(o / K, 0)[1];
        const shaftTopY = Math.min(skinY - 22, tipY - Math.max(tm * K + 24, 50));

        // Soft glowing target spot around needle tip
        if (st.nd > 0.18) {
          const glowA = cl((st.nd - 0.18) / 0.6, 0, 1);
          const rad = 12 + (v.twitch > 0.05 ? Math.sin(st.t * 16) * 2.5 : Math.sin(st.t * 3.5) * 1.4);
          const tg = c.createRadialGradient(tipX, tipY, 0.5, tipX, tipY, rad);
          tg.addColorStop(0, `rgba(255,255,255,${0.9 * glowA})`);
          tg.addColorStop(0.38, `rgba(38,196,204,${0.62 * glowA})`);
          tg.addColorStop(1, 'rgba(12,127,134,0)');
          c.fillStyle = tg;
          c.beginPath();
          c.arc(tipX, tipY, rad, 0, TAU);
          c.fill();
        }

        // Thin steel shaft with dark shadow side & crisp specular highlight
        c.strokeStyle = '#58646e';
        c.lineWidth = 2.1;
        c.beginPath();
        c.moveTo(X, shaftTopY);
        c.lineTo(tipX, tipY);
        c.stroke();

        c.strokeStyle = '#f4f8fb';
        c.lineWidth = 0.9;
        c.beginPath();
        c.moveTo(X - 0.45, shaftTopY);
        c.lineTo(tipX - 0.45, tipY - 1);
        c.stroke();

        // Wound metal handle (coiled copper-gold wire ridges)
        const hLen = 24, hTop = shaftTopY - hLen, hw_ = 3.2;
        const hg = c.createLinearGradient(X - hw_, hTop, X + hw_, hTop);
        hg.addColorStop(0, '#f3ca7a');
        hg.addColorStop(0.38, '#d5993e');
        hg.addColorStop(0.85, '#9d661a');
        hg.addColorStop(1, '#7a4d10');
        c.fillStyle = hg;
        c.beginPath();
        c.roundRect(X - hw_, hTop, hw_ * 2, hLen + 2, 2);
        c.fill();
        // Coil rings on wound metal handle
        c.strokeStyle = 'rgba(92,54,10,0.48)';
        c.lineWidth = 0.75;
        c.beginPath();
        for (let wy = hTop + 2.5; wy < hTop + hLen; wy += 2.4) {
          c.moveTo(X - hw_ + 0.5, wy);
          c.lineTo(X + hw_ - 0.5, wy + 0.8);
        }
        c.stroke();
        // Top highlight on wound handle
        c.strokeStyle = 'rgba(255,248,220,0.65)';
        c.lineWidth = 0.8;
        c.beginPath();
        c.moveTo(X - hw_ * 0.45, hTop + 2);
        c.lineTo(X - hw_ * 0.45, hTop + hLen - 1);
        c.stroke();

        // Clip & lead wire for electro-needling
        if (st.tool === 'needle2' && v.touch > 0.1) {
          c.strokeStyle = o < 0 ? '#c0392b' : '#262e35';
          c.lineWidth = 2.0;
          c.beginPath();
          c.moveTo(X, hTop + 8);
          c.quadraticCurveTo(X + o * 0.4, hTop - 10, X + o * 0.25, 0);
          c.stroke();
        }
      }
      break;
    }
    case 'pads2':
    case 'pads4': {
      const pw = W < 220 ? 17 : 22;
      const list = st.tool === 'pads4'
        ? [[-W * 0.34, '#0c7f86'], [-W * 0.21, '#7d4ca0'], [W * 0.21, '#0c7f86'], [W * 0.34, '#7d4ca0']]
        : [[-W * 0.29, '#0c7f86'], [W * 0.29, '#3a4650']];
      const padW = st.tool === 'pads4' ? pw * 0.72 : pw;
      for (const [o, wireCol] of list) {
        const p = P(o / K, 0);
        c.fillStyle = 'rgba(180,224,232,0.75)';
        c.beginPath();
        c.roundRect(p[0] - padW - 1, p[1] - 3, (padW + 1) * 2, 3.5, 1.5);
        c.fill();
        c.fillStyle = bodyGrad(p[0] - padW, p[1] - 9, p[0] + padW, p[1] - 2);
        c.beginPath();
        c.roundRect(p[0] - padW, p[1] - 9, padW * 2, 7, 3);
        c.fill();
        c.fillStyle = metalGrad(p[0] - 3.5, p[1] - 13, p[0] + 3.5, p[1] - 9);
        c.beginPath();
        c.roundRect(p[0] - 3.5, p[1] - 13, 7, 5, 2);
        c.fill();
        c.strokeStyle = wireCol;
        c.lineWidth = 1.6;
        c.beginPath();
        c.moveTo(p[0], p[1] - 13);
        c.quadraticCurveTo(p[0] + (o < 0 ? -7 : 7), p[1] - 26, p[0] + (o < 0 ? -15 : 15), 2);
        c.stroke();
      }
      break;
    }
    case 'hot':
    case 'cold': {
      const hot = st.tool === 'hot';
      // Soft folded towel layer
      c.fillStyle = hot ? '#f1e7d6' : '#e6f0f7';
      c.beginPath();
      c.roundRect(W * 0.13, y - 9, W * 0.74, 9, 4);
      c.fill();
      c.strokeStyle = 'rgba(42,31,27,0.14)';
      c.lineWidth = 0.8;
      c.stroke();
      // Contoured thermal pack with top-left highlight
      const pg = c.createLinearGradient(W * 0.15, y - 26, W * 0.85, y - 5);
      pg.addColorStop(0, hot ? '#ea8f48' : '#73bce9');
      pg.addColorStop(0.55, hot ? '#d46f2b' : '#4a98d1');
      pg.addColorStop(1, hot ? '#ae521a' : '#2f76ad');
      c.fillStyle = pg;
      c.beginPath();
      c.roundRect(W * 0.15, y - 26, W * 0.7, 20, 8);
      c.fill();
      c.fillStyle = 'rgba(255,255,255,0.28)';
      c.beginPath();
      c.roundRect(W * 0.19, y - 23, W * 0.42, 4, 2);
      c.fill();
      break;
    }
    case 'baths': {
      const wg = c.createLinearGradient(0, 0, 0, Math.max(2, f[1]));
      wg.addColorStop(0, v.heat >= 0 ? 'rgba(255,168,98,0.22)' : 'rgba(92,172,244,0.24)');
      wg.addColorStop(1, v.heat >= 0 ? 'rgba(255,140,68,0.45)' : 'rgba(72,154,238,0.46)');
      c.fillStyle = wg;
      c.fillRect(0, 0, W, Math.max(0, f[1] - 1));
      c.strokeStyle = v.heat >= 0 ? 'rgba(255,220,180,0.8)' : 'rgba(210,238,255,0.8)';
      c.lineWidth = 1.4;
      c.beginPath();
      c.moveTo(0, f[1] - 1);
      c.lineTo(W, f[1] - 1);
      c.stroke();
      break;
    }
    case 'lamp': {
      for (let j = 0; j < 6; j++) {
        c.strokeStyle = `rgba(255,96,28,${0.55 * Math.max(v.heat, 0.18)})`;
        c.lineWidth = 2.4;
        c.beginPath();
        for (let q = 0; q <= 20; q++) {
          c.lineTo(W * (0.2 + j * 0.12) + Math.sin(q * 0.8 + st.t * 5) * 2.5, 6 + q / 20 * (top - 14));
        }
        c.stroke();
      }
      break;
    }
    case 'drums': {
      for (const o of [-0.24, 0.24]) {
        const bx = W * 0.5 + o * W - 36;
        c.fillStyle = bodyGrad(bx, top - 44, bx + 72, top - 24);
        c.beginPath();
        c.roundRect(bx, top - 44, 72, 18, 8);
        c.fill();
      }
      break;
    }
    case 'ring': {
      c.fillStyle = metalGrad(0, top - 40, 0, top - 28);
      c.beginPath();
      c.roundRect(6, top - 38, W - 12, 11, 5.5);
      c.fill();
      break;
    }
    case 'cup': {
      const r = W * 0.25;
      const bL = P(-r / K, 0)[1], bR = P(r / K, 0)[1], b = (bL + bR) * 0.5;
      const cupH = Math.min(64, top * 0.92);
      // Warm hyperemic flush inside cupped skin
      if (v.lift > 0.05) {
        const fg = c.createRadialGradient(W * 0.5, b - 4, 2, W * 0.5, b + 8, r * 1.1);
        fg.addColorStop(0, `rgba(210,72,76,${0.26 * v.lift})`);
        fg.addColorStop(1, 'rgba(210,72,76,0)');
        c.fillStyle = fg;
        c.beginPath();
        c.ellipse(W * 0.5, b, r * 0.95, 18, 0, 0, TAU);
        c.fill();
      }
      // Glass dome fill
      const dg = c.createLinearGradient(W * 0.5 - r, b - cupH, W * 0.5 + r, b);
      dg.addColorStop(0, 'rgba(235,248,252,0.52)');
      dg.addColorStop(0.55, 'rgba(182,224,238,0.22)');
      dg.addColorStop(1, 'rgba(128,182,204,0.34)');
      c.fillStyle = dg;
      c.beginPath();
      c.moveTo(W * 0.5 - r, bL);
      c.bezierCurveTo(W * 0.5 - r, b - cupH, W * 0.5 + r, b - cupH, W * 0.5 + r, bR);
      c.closePath();
      c.fill();
      // Glass rim
      c.strokeStyle = 'rgba(116,174,196,0.92)';
      c.lineWidth = 4.2;
      c.beginPath();
      c.moveTo(W * 0.5 - r, bL);
      c.bezierCurveTo(W * 0.5 - r, b - cupH, W * 0.5 + r, b - cupH, W * 0.5 + r, bR);
      c.stroke();
      // Specular glass highlight arc
      c.strokeStyle = 'rgba(255,255,255,0.75)';
      c.lineWidth = 2;
      c.beginPath();
      c.moveTo(W * 0.5 - r * 0.72, b - cupH * 0.32);
      c.quadraticCurveTo(W * 0.5 - r * 0.52, b - cupH * 0.68, W * 0.5 - r * 0.14, b - cupH * 0.74);
      c.stroke();
      // Steel vacuum valve stem
      c.fillStyle = metalGrad(W * 0.5 - 5, b - cupH * 0.78 - 10, W * 0.5 + 5, b - cupH * 0.78);
      c.beginPath();
      c.roundRect(W * 0.5 - 5, b - cupH * 0.76 - 9, 10, 9, 2.5);
      c.fill();
      break;
    }
    case 'tape': {
      c.strokeStyle = '#0c7f86';
      c.lineWidth = 5.5;
      c.beginPath();
      for (let q = -1; q <= 1; q += 0.06) {
        const p = P(q * W * 0.38 / K, 0);
        if (q === -1) c.moveTo(p[0], p[1] - 3);
        else c.lineTo(p[0], p[1] - 3);
      }
      c.stroke();
      c.strokeStyle = 'rgba(130,234,238,0.65)';
      c.lineWidth = 1.4;
      c.stroke();
      break;
    }
    case 'bandage': {
      c.lineWidth = 9;
      for (let q = -8; q < 8; q++) {
        const a = P(q / 8 * W * 0.5 / K, 0), b = P((q + 1.2) / 8 * W * 0.5 / K, 0);
        c.strokeStyle = q % 2 ? '#ead8bc' : '#dcc39e';
        c.beginPath();
        c.moveTo(a[0], a[1] - 5);
        c.lineTo(b[0], b[1] - 5);
        c.stroke();
      }
      break;
    }
    case 'blade': {
      c.strokeStyle = metalGrad(x, y - 54, x + 44, y);
      c.lineWidth = 7.5;
      c.beginPath();
      c.moveTo(x, y - 3);
      c.lineTo(x + 42, y - 50);
      c.stroke();
      c.strokeStyle = 'rgba(255,255,255,0.7)';
      c.lineWidth = 1.6;
      c.beginPath();
      c.moveTo(x + 1, y - 5);
      c.lineTo(x + 39, y - 48);
      c.stroke();
      break;
    }
    case 'thumb':
    case 'finger': {
      const w = st.tool === 'thumb' ? 17 : 12.5;
      const g = c.createLinearGradient(x - w, 0, x + w, 0);
      g.addColorStop(0, '#f0bd9c');
      g.addColorStop(0.45, '#dd9f7c');
      g.addColorStop(1, '#b87757');
      c.fillStyle = g;
      c.strokeStyle = 'rgba(112,60,38,0.55)';
      c.lineWidth = 1.1;
      c.beginPath();
      c.moveTo(x - w * 0.86, y - 100);
      c.bezierCurveTo(x - w * 0.84, y - 70, x - w * 1.02, y - 62, x - w * 0.96, y - 46);
      c.bezierCurveTo(x - w * 1.06, y - 22, x - w * 0.9, y, x, y);
      c.bezierCurveTo(x + w * 0.86, y, x + w * 0.98, y - 20, x + w * 0.9, y - 44);
      c.bezierCurveTo(x + w * 0.98, y - 60, x + w * 0.82, y - 74, x + w * 0.84, y - 100);
      c.closePath();
      c.fill();
      c.stroke();
      // nail seen from the side, and the creases of the last joint
      c.fillStyle = '#f8dccb';
      c.beginPath();
      c.moveTo(x + w * 0.96, y - 34);
      c.bezierCurveTo(x + w * 1.14, y - 26, x + w * 1.04, y - 10, x + w * 0.76, y - 5);
      c.bezierCurveTo(x + w * 0.84, y - 14, x + w * 0.82, y - 26, x + w * 0.96, y - 34);
      c.fill();
      c.stroke();
      c.strokeStyle = 'rgba(112,60,38,0.4)';
      for (const q of [-49, -45]) {
        c.beginPath();
        c.moveTo(x - w * 0.9, y + q);
        c.quadraticCurveTo(x - w * 0.5, y + q + 2, x - w * 0.25, y + q);
        c.stroke();
      }
      break;
    }
    case 'palm':
    case 'web': {
      // a hand lying on the skin, seen from the thumb side
      const s_ = W * 0.0036, X = q => x + q * s_ * 0.92, Y = q => y - q * s_;
      const g = c.createLinearGradient(0, Y(46), 0, Y(0));
      g.addColorStop(0, '#e2a582');
      g.addColorStop(0.5, '#d69874');
      g.addColorStop(1, '#a8694c');
      c.fillStyle = g;
      c.strokeStyle = 'rgba(112,60,38,0.55)';
      c.lineWidth = 1.1;
      c.lineJoin = 'round';
      c.beginPath();
      c.moveTo(X(-72), Y(5));
      c.bezierCurveTo(X(-73), Y(12), X(-64), Y(15), X(-54), Y(16));
      c.bezierCurveTo(X(-36), Y(18), X(-22), Y(23), X(-8), Y(30));
      c.bezierCurveTo(X(12), Y(37), X(26), Y(38), X(44), Y(52));
      c.lineTo(X(66), Y(78));
      c.lineTo(X(88), Y(60));
      c.bezierCurveTo(X(70), Y(38), X(60), Y(22), X(54), Y(9));
      c.bezierCurveTo(X(50), Y(0), X(38), Y(-1), X(26), Y(1));
      c.bezierCurveTo(X(10), Y(4), X(-6), Y(1), X(-22), Y(0));
      c.bezierCurveTo(X(-44), Y(-1), X(-68), Y(-3), X(-72), Y(5));
      c.closePath();
      c.fill();
      c.stroke();
      // thumb along the near side
      const h = c.createLinearGradient(0, Y(26), 0, Y(4));
      h.addColorStop(0, '#edb592');
      h.addColorStop(1, '#bd7c5b');
      c.fillStyle = h;
      c.beginPath();
      c.moveTo(X(40), Y(30));
      c.bezierCurveTo(X(22), Y(30), X(8), Y(24), X(-10), Y(17));
      c.bezierCurveTo(X(-22), Y(13), X(-24), Y(4), X(-14), Y(3));
      c.bezierCurveTo(X(4), Y(4), X(20), Y(7), X(40), Y(10));
      c.fill();
      c.beginPath();
      c.moveTo(X(34), Y(30));
      c.bezierCurveTo(X(18), Y(29), X(6), Y(23), X(-10), Y(17));
      c.bezierCurveTo(X(-22), Y(13), X(-24), Y(4), X(-14), Y(3));
      c.bezierCurveTo(X(4), Y(4), X(16), Y(6), X(30), Y(8));
      c.stroke();
      c.fillStyle = '#f8dccb';
      c.beginPath();
      c.ellipse(X(-13), Y(13), 6.5 * s_, 2.6 * s_, 0.42, 0, TAU);
      c.fill();
      // sleeve
      c.fillStyle = '#176a72';
      c.beginPath();
      c.moveTo(X(58), Y(80));
      c.lineTo(X(94), Y(52));
      c.lineTo(X(150), Y(120));
      c.lineTo(X(112), Y(150));
      c.closePath();
      c.fill();
      break;
    }
  }
  c.restore();
}

const pwpx = K => cl(12 * K, 20, 56);

/* ---------- joint view (same medical-illustration quality + cached bone trabeculae) ---------- */
function joint(c, W, H, st) {
  const v = vals(st), t = st.t, cx = W * 0.47, cy = H * 0.5;
  const osc = Math.sin(t * (st.go === 'glide' ? 6 : 1.6));
  const gx = v.glide * osc * W * 0.055;
  const gap = 8 + v.gap * (10 + 4 * Math.sin(t * 4));
  const R = Math.min(W * 0.25, H * 0.22);
  const dp = Math.min(2, devicePixelRatio || 1);

  const tex = cacheGet(`joint|${W | 0}x${H | 0}x${dp}`, () => {
    const bg = mkCanvas(W, H, dp);
    const bc = bg.ctx;
    bc.fillStyle = 'rgba(216,142,124,0.34)';
    bc.beginPath();
    bc.roundRect(6, 14, W - 12, H - 22, 20);
    bc.fill();
    // Subtle soft tissue muscle streaks behind capsule
    bc.strokeStyle = 'rgba(176,84,72,0.16)';
    bc.lineWidth = 2;
    for (let y = 28; y < H - 24; y += 9) {
      bc.beginPath();
      bc.moveTo(14, y);
      bc.quadraticCurveTo(W * 0.5, y + 4, W - 14, y);
      bc.stroke();
    }

    // Upper & lower bone epiphyseal canvases with cortical channels + trabecular honeycomb + cartilage
    const up = mkCanvas(W, H, dp);
    const uc = up.ctx;
    const drawBoneWithHoneycomb = (ctx, traceFn, isUpper) => {
      ctx.save();
      traceFn();
      const mg = ctx.createLinearGradient(cx - R, cy - R, cx + R, cy + R);
      mg.addColorStop(0, '#c88c76');
      mg.addColorStop(1, '#ae6d59');
      ctx.fillStyle = mg;
      ctx.fill();
      ctx.clip();

      // Honeycomb trabeculae
      const cells = voronoiCells(W, H, cl(R * 0.19, 6.5, 11), isUpper ? 31 : 59);
      for (const cell of cells) {
        if (cell.cy < (isUpper ? -10 : cy) || cell.cy > (isUpper ? cy + 8 : H + 10)) continue;
        traceRoundedPoly(ctx, cell.poly, 0.84, 0.32);
        ctx.fillStyle = 'rgba(136,70,56,0.52)';
        ctx.fill();
        traceRoundedPoly(ctx, cell.poly, 0.96, 0.24);
        ctx.strokeStyle = '#efe2c8';
        ctx.lineWidth = 1.55;
        ctx.stroke();
      }
      ctx.restore();

      // Hard outer cortical rim + tiny channels + periosteum skin
      traceFn();
      ctx.strokeStyle = '#e7d8b9';
      ctx.lineWidth = 7.2;
      ctx.stroke();
      traceFn();
      ctx.strokeStyle = 'rgba(148,120,84,0.38)';
      ctx.lineWidth = 1.0;
      ctx.setLineDash([3, 7]);
      ctx.stroke();
      ctx.setLineDash([]);
      traceFn();
      ctx.strokeStyle = '#faf6ed';
      ctx.lineWidth = 2.0;
      ctx.stroke();
      traceFn();
      ctx.strokeStyle = '#bfa882';
      ctx.lineWidth = 1.0;
      ctx.stroke();
    };

    drawBoneWithHoneycomb(uc, () => {
      uc.beginPath();
      uc.moveTo(cx - R * 0.62, -16);
      uc.lineTo(cx - R * 0.62, cy - R * 1.02);
      uc.bezierCurveTo(cx - R * 1.18, cy - R * 0.68, cx - R * 1.02, cy - 2, cx, cy - 2);
      uc.bezierCurveTo(cx + R * 1.02, cy - 2, cx + R * 1.18, cy - R * 0.68, cx + R * 0.62, cy - R * 1.02);
      uc.lineTo(cx + R * 0.62, -16);
    }, true);

    // Upper articular cartilage with glossy highlight
    uc.strokeStyle = '#8cc5de';
    uc.lineWidth = 8.5;
    uc.beginPath();
    uc.moveTo(cx - R * 0.94, cy - R * 0.42);
    uc.bezierCurveTo(cx - R * 0.78, cy - 4, cx - R * 0.3, cy - 5, cx, cy - 5);
    uc.bezierCurveTo(cx + R * 0.3, cy - 5, cx + R * 0.78, cy - 4, cx + R * 0.94, cy - R * 0.42);
    uc.stroke();
    uc.strokeStyle = 'rgba(235,250,255,0.75)';
    uc.lineWidth = 2.2;
    uc.stroke();

    const lo = mkCanvas(W, H, dp);
    const lc = lo.ctx;
    drawBoneWithHoneycomb(lc, () => {
      lc.beginPath();
      lc.moveTo(cx - R, cy + 8);
      lc.quadraticCurveTo(cx, cy + R * 0.16, cx + R, cy + 8);
      lc.bezierCurveTo(cx + R * 1.04, cy + R * 0.6, cx + R * 0.6, cy + R * 0.7, cx + R * 0.58, H + 16);
      lc.lineTo(cx - R * 0.58, H + 16);
      lc.bezierCurveTo(cx - R * 0.6, cy + R * 0.7, cx - R * 1.04, cy + R * 0.6, cx - R, cy + 8);
    }, false);

    lc.strokeStyle = '#8cc5de';
    lc.lineWidth = 8.5;
    lc.beginPath();
    lc.moveTo(cx - R * 0.94, cy + 10);
    lc.quadraticCurveTo(cx, cy + R * 0.17, cx + R * 0.94, cy + 10);
    lc.stroke();
    lc.strokeStyle = 'rgba(235,250,255,0.75)';
    lc.lineWidth = 2.2;
    lc.stroke();

    return { bg, up, lo };
  });

  c.drawImage(tex.bg.cv, 0, 0, W, H);

  // Synovial cavity fluid glow
  const g = c.createRadialGradient(cx, cy, 4, cx, cy, R * 1.38);
  g.addColorStop(0, `rgba(250,228,130,${0.28 + 0.52 * v.fluid})`);
  g.addColorStop(1, `rgba(250,228,130,${0.08 + 0.18 * v.fluid})`);
  c.fillStyle = g;
  c.beginPath();
  c.ellipse(cx, cy + 4, R * 1.32, R * 0.7, 0, 0, TAU);
  c.fill();

  // Fibrous capsule walls (outer collagen + inner synovial lining)
  for (const s of [-1, 1]) {
    c.beginPath();
    c.moveTo(cx + s * R * 0.94 + gx, cy - R * 0.92 - gap * 0.5);
    c.bezierCurveTo(cx + s * R * 1.48 + gx, cy - R * 0.2, cx + s * R * 1.42, cy + R * 0.3, cx + s * R * 1.0, cy + R * 0.62 + gap * 0.5);
    c.strokeStyle = '#e8dcc3';
    c.lineWidth = 8.5;
    c.stroke();
    c.strokeStyle = 'rgba(255,252,244,0.75)';
    c.lineWidth = 2.2;
    c.stroke();
    c.strokeStyle = 'rgba(150,120,82,0.5)';
    c.lineWidth = 1.1;
    c.stroke();
  }

  // Moving upper & lower bones
  c.save(); c.translate(gx, -gap * 0.5); c.drawImage(tex.up.cv, 0, 0, W, H); c.restore();
  c.save(); c.translate(0, gap * 0.5); c.drawImage(tex.lo.cv, 0, 0, W, H); c.restore();

  // Synovial fluid shimmer particles
  for (let j = 0; j < 16; j++) {
    if (rnd(j) > v.fluid) continue;
    const a = t * (0.4 + v.glide * 1.2) * (j % 2 ? 1 : -1) + j;
    const x = cx + Math.cos(a + rnd(j) * 6) * R * (0.2 + rnd(j + 4));
    const y = cy + 4 + Math.sin(a * 1.3) * gap * 0.45;
    c.fillStyle = 'rgba(255,248,200,0.92)';
    c.beginPath();
    c.arc(x, y, 2.3, 0, TAU);
    c.fill();
  }

  if (v.heat > 0.02) {
    const q = c.createRadialGradient(cx, cy, 5, cx, cy, W * 0.58);
    q.addColorStop(0, `rgba(255,124,24,${0.38 * v.heat})`);
    q.addColorStop(1, 'rgba(255,124,24,0)');
    c.fillStyle = q;
    c.fillRect(0, 0, W, H);
  }

  for (const s of [-1, 1]) {
    const p = v.pain;
    if (p > 0.05) {
      const px = cx + s * R * 1.28 + gx * 0.5;
      const q = c.createRadialGradient(px, cy, 1, px, cy, 10 + p * 8);
      q.addColorStop(0, `rgba(224,34,15,${p * (0.52 + 0.22 * Math.sin(t * 4))})`);
      q.addColorStop(1, 'rgba(224,34,15,0)');
      c.fillStyle = q;
      c.beginPath();
      c.arc(px, cy, 10 + p * 8, 0, TAU);
      c.fill();
    }
  }

  if (st.go === 'glide' && v.glide > 0.05) {
    c.strokeStyle = '#0c7f86';
    c.fillStyle = '#0c7f86';
    c.lineWidth = 3.5;
    const y = cy - R * 0.98;
    c.beginPath();
    c.moveTo(cx - 28, y);
    c.lineTo(cx + 28, y);
    c.stroke();
    for (const s of [-1, 1]) {
      c.beginPath();
      c.moveTo(cx + s * 38, y);
      c.lineTo(cx + s * 24, y - 7.5);
      c.lineTo(cx + s * 24, y + 7.5);
      c.fill();
    }
  }

  drawRightColumnLabels(c, W, H, 12, [
    { text: 'Bone', y: H * 0.16, ax: cx + R * 0.36 + gx, ay: H * 0.16 },
    { text: 'Cartilage', y: cy - R * 0.34, ax: cx + R * 0.58 + gx, ay: cy - 5 - gap * 0.5, on: true },
    { text: 'Joint fluid', y: cy + 6, ax: cx + R * 0.35, ay: cy + 4 },
    { text: 'Joint capsule', y: cy + R * 0.56, ax: cx + R * 1.18, ay: cy + R * 0.42 }
  ], H - 14, cx + R * 0.68);
}

/* ---------- intervertebral disc view (same quality + honeycomb vertebrae + multi-strand nerve) ---------- */
function disc(c, W, H, st) {
  const v = vals(st), t = st.t, cx = W * 0.35;
  const gap = v.gap * (12 + 2.8 * Math.sin(t * 2));
  const bw = W * 0.38, bh = H * 0.26, cy = H * 0.52, dh = H * 0.088;
  const bulge = (1 - v.gap) * 12;
  const dp = Math.min(2, devicePixelRatio || 1);

  const tex = cacheGet(`disc|${W | 0}x${H | 0}x${dp}`, () => {
    const bg = mkCanvas(W, H, dp);
    bg.ctx.fillStyle = 'rgba(216,142,124,0.28)';
    bg.ctx.beginPath();
    bg.ctx.roundRect(6, 12, W - 12, H - 20, 20);
    bg.ctx.fill();

    const makeVert = (s) => {
      const cv = mkCanvas(W, H, dp);
      const vc = cv.ctx;
      const y = cy;
      const trace = () => {
        vc.beginPath();
        vc.moveTo(cx - bw * 0.5, y);
        vc.quadraticCurveTo(cx, y + 6 * s, cx + bw * 0.5, y);
        vc.quadraticCurveTo(cx + bw * 0.5 - 8, y - s * bh * 0.5, cx + bw * 0.5, y - s * bh);
        vc.lineTo(cx - bw * 0.5, y - s * bh);
        vc.quadraticCurveTo(cx - bw * 0.5 + 8, y - s * bh * 0.5, cx - bw * 0.5, y);
        vc.closePath();
      };
      vc.save();
      trace();
      vc.fillStyle = '#c48873';
      vc.fill();
      vc.clip();
      const cells = voronoiCells(W, H, cl(bw * 0.14, 6, 10), s > 0 ? 41 : 83);
      for (const cell of cells) {
        if (cell.cx < cx - bw * 0.6 || cell.cx > cx + bw * 0.6) continue;
        traceRoundedPoly(vc, cell.poly, 0.84, 0.3);
        vc.fillStyle = 'rgba(136,70,56,0.5)';
        vc.fill();
        traceRoundedPoly(vc, cell.poly, 0.96, 0.22);
        vc.strokeStyle = '#efe2c8';
        vc.lineWidth = 1.45;
        vc.stroke();
      }
      vc.restore();

      trace();
      vc.strokeStyle = '#e7d8b9';
      vc.lineWidth = 5.6;
      vc.stroke();
      trace();
      vc.strokeStyle = '#faf6ed';
      vc.lineWidth = 1.7;
      vc.stroke();
      trace();
      vc.strokeStyle = '#bfa882';
      vc.lineWidth = 1;
      vc.stroke();

      // Posterior lamina & spinous process
      const x = cx + bw * 0.5;
      vc.fillStyle = '#ebe0ca';
      vc.strokeStyle = '#c5ae86';
      vc.lineWidth = 1.8;
      vc.beginPath();
      vc.moveTo(x - 2, y - s * bh * 0.62);
      vc.lineTo(x + W * 0.11, y - s * bh * 0.68);
      vc.lineTo(x + W * 0.19, y - s * bh * (s > 0 ? 0.46 : 0.98));
      vc.quadraticCurveTo(x + W * 0.23, y - s * bh * (s > 0 ? 0.78 : 0.74), x + W * 0.14, y - s * bh * 0.94);
      vc.lineTo(x - 2, y - s * bh * 0.9);
      vc.closePath();
      vc.fill();
      vc.stroke();
      return cv;
    };

    return { bg, up: makeVert(1), lo: makeVert(-1) };
  });

  c.drawImage(tex.bg.cv, 0, 0, W, H);

  const y0 = cy - dh * 0.5 - gap, y1 = cy + dh * 0.5;
  const x = cx + bw * 0.5;

  // Intervertebral disc (annulus fibrosus + nucleus pulposus)
  const dg = c.createLinearGradient(cx - bw * 0.5, y0, x + bulge, y1);
  dg.addColorStop(0, '#96c2d6');
  dg.addColorStop(0.55, '#b2d6e6');
  dg.addColorStop(1, '#7eb0c8');
  c.fillStyle = dg;
  c.beginPath();
  c.moveTo(cx - bw * 0.5 + 3, y0);
  c.lineTo(x - 3, y0);
  c.bezierCurveTo(x + bulge * 1.5, y0 + 3, x + bulge * 1.5, y1 - 3, x - 3, y1);
  c.lineTo(cx - bw * 0.5 + 3, y1);
  c.quadraticCurveTo(cx - bw * 0.5 - 5, (y0 + y1) * 0.5, cx - bw * 0.5 + 3, y0);
  c.fill();
  c.strokeStyle = '#5a8fa6';
  c.lineWidth = 1.8;
  c.stroke();

  // Concentric annulus lamellae lines
  c.strokeStyle = 'rgba(255,255,255,0.42)';
  c.lineWidth = 1;
  c.beginPath();
  c.ellipse(cx + 2, (y0 + y1) * 0.5, bw * 0.36, (y1 - y0) * 0.38, 0, 0, TAU);
  c.stroke();

  // Hydrated nucleus pulposus
  c.fillStyle = '#e5f5fa';
  c.beginPath();
  c.ellipse(cx + 3, (y0 + y1) * 0.5, bw * 0.22, (y1 - y0) * 0.26, 0, 0, TAU);
  c.fill();

  // Draw vertebrae
  c.save(); c.translate(0, -dh * 0.5 - gap); c.drawImage(tex.up.cv, 0, 0, W, H); c.restore();
  c.save(); c.translate(0, dh * 0.5); c.drawImage(tex.lo.cv, 0, 0, W, H); c.restore();

  // Multi-strand spinal nerve root with soft travelling pain signal
  const ny = (y0 + y1) * 0.5 + 2;
  drawNerve(c, [
    [x + W * 0.055, y0 - bh * 0.5],
    [x + W * 0.04, ny],
    [x + W * 0.18, ny + bh * 0.65]
  ], { ...v, pain: cl(v.pain * (1 - v.gap * 0.55), 0, 1) }, t, W < 240 ? 0.8 : 0.95);

  // Traction decompression arrows
  if (v.gap > 0.04) {
    for (const s of [-1, 1]) {
      const X = cx - bw * 0.14, Y = s < 0 ? H * 0.13 : H * 0.89;
      c.strokeStyle = c.fillStyle = '#0c7f86';
      c.lineWidth = 5;
      c.beginPath();
      c.moveTo(X, Y - s * 24);
      c.lineTo(X, Y);
      c.stroke();
      c.beginPath();
      c.moveTo(X, Y + s * 11);
      c.lineTo(X - 9, Y - s * 3);
      c.lineTo(X + 9, Y - s * 3);
      c.fill();
    }
  }

  drawRightColumnLabels(c, W, H, 12, [
    { text: 'Bone', y: y0 - bh * 0.72, ax: x + W * 0.14, ay: y0 - bh * 0.78 },
    { text: 'Disc', y: (y0 + y1) * 0.5, ax: x + bulge * 0.5 - 4, ay: (y0 + y1) * 0.5, on: true },
    { text: 'Nerve', y: ny + bh * 0.48, ax: x + W * 0.13, ay: ny + bh * 0.38 }
  ], H - 14, x + W * 0.21);
}
