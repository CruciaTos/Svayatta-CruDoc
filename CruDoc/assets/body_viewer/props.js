/* Equipment. Each entry: kind:(opts)=>({g:Group, up?(rig,opts,pose,THREE)}). Colours are sRGB 0-255. */
import * as THREE from 'three';

const V = (x = 0, y = 0, z = 0) => new THREE.Vector3(x, y, z);
const D = Math.PI / 180;
const clamp = (x, a, b) => Math.max(a, Math.min(b, x));
const smoothstep = (e0, e1, x) => { const t = clamp((x - e0) / (e1 - e0), 0, 1); return t * t * (3 - 2 * t); };

export const ENV = { focus: { value: 0 } };
const lin = c => new THREE.Vector3(...c.map(v => Math.pow(v / 255, 2.2)));

export const COL = {
  wood: [204, 164, 118],
  dark: [52, 56, 62],
  steel: [186, 192, 198],
  teal: [30, 108, 114],
  coral: [222, 96, 72],
  blue: [62, 112, 186],
  sand: [222, 208, 186],
  white: [240, 238, 232],
  green: [92, 160, 104],
  yellow: [236, 190, 72],
  grey: [150, 154, 158],
  vinyl: [70, 110, 124]
};

/* ---------- procedural canvas textures (cached) ---------- */
const texCache = new Map();
function mkCanvas(w, h, draw) {
  const c = document.createElement('canvas');
  c.width = w; c.height = h;
  draw(c.getContext('2d'), w, h);
  const t = new THREE.CanvasTexture(c);
  t.wrapS = t.wrapT = THREE.RepeatWrapping;
  t.anisotropy = 4;
  return t;
}
const getTex = (key, w, h, draw) => {
  // the relief is kept in alpha; a canvas drops the colour where alpha is near 0, so lift it off zero
  if (!texCache.has(key)) texCache.set(key, mkCanvas(w, h, (g, ...r) => {
    const put = g.putImageData.bind(g);
    g.putImageData = (im, ...q) => { for (let i = 3; i < im.data.length; i += 4) im.data[i] = 96 + im.data[i] * 0.62; put(im, ...q); };
    draw(g, ...r);
  }));
  return texCache.get(key);
};
const hash2 = (x, y) => {
  const s = Math.sin(x * 127.1 + y * 311.7) * 43758.5453;
  return s - Math.floor(s);
};

/* straight-grained beech, seamless; the grain runs along the texture's v, or its u for flat tops */
function woodTex(flat = false) {
  return getTex(flat ? 'woodU' : 'wood', 512, 512, (g, w, h) => {
    const img = g.createImageData(w, h), d = img.data, T = Math.PI * 2;
    const vn = (x, p, s) => { const i = Math.floor(x), f = x - i, k = f * f * (3 - 2 * f), m = j => hash2(((i + j) % p + p) % p, s); return m(0) * (1 - k) + m(1) * k; };
    for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
      const a = (flat ? y : x) / w, l = (flat ? x : y) / h;
      const q = a + .010 * Math.sin(l * T + 1) + .004 * Math.sin(l * T * 2 + a * T);
      const broad = vn(q * 9, 9, 3), ring = vn(q * 34, 34, 7), fine = vn(q * 150, 150, 11);
      const fl = hash2(Math.floor(a * 256), Math.floor(l * 22 + hash2(Math.floor(a * 256), 5) * 9)), fleck = fl > .93 ? (fl - .93) * 2.2 : 0;
      const val = .90 + (broad - .5) * .13 + (ring - .5) * .12 + (fine - .5) * .06 - fleck;
      const i = (y * w + x) * 4;
      d[i] = 255 * clamp(val * 1.03, 0, 1); d[i + 1] = 255 * clamp(val * .985, 0, 1); d[i + 2] = 255 * clamp(val * .93, 0, 1); d[i + 3] = 255 * clamp(.6 + (fine - .5) * .25 - fleck, 0, 1);
    }
    g.putImageData(img, 0, 0);
  });
}

function knurlTex() {
  return getTex('knurl', 128, 128, (g, w, h) => {
    const img = g.createImageData(w, h), d = img.data;
    for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
      const u = x / w, v = y / h;
      const a = Math.abs(((u * 16 + v * 16) % 1) - 0.5) * 2;
      const b = Math.abs(((u * 16 - v * 16 + 16) % 1) - 0.5) * 2;
      const k = Math.min(a, b);
      const hgt = smoothstep(0.12, 0.68, k);
      const shade = 0.68 + 0.34 * hgt;
      const i = (y * w + x) * 4;
      d[i] = d[i + 1] = d[i + 2] = Math.round(shade * 255);
      d[i + 3] = Math.round(hgt * 255);
    }
    g.putImageData(img, 0, 0);
  });
}

function weightTex(kg) {
  const label = String(kg);
  return getTex('wt_' + label, 128, 128, (g, w, h) => {
    g.clearRect(0, 0, w, h);
    g.fillStyle = 'rgba(28,32,36,0.85)';
    g.beginPath(); g.arc(64, 64, 56, 0, Math.PI * 2); g.fill();
    g.strokeStyle = 'rgba(255,255,255,0.6)';
    g.lineWidth = 4;
    g.beginPath(); g.arc(64, 64, 52, 0, Math.PI * 2); g.stroke();
    g.fillStyle = 'rgba(255,255,255,0.96)';
    g.font = 'bold ' + (label.length > 2 ? 34 : 42) + 'px system-ui, sans-serif';
    g.textAlign = 'center'; g.textBaseline = 'middle';
    g.fillText(label, 64, 54);
    g.font = 'bold 16px system-ui, sans-serif';
    g.fillStyle = 'rgba(200,240,242,0.92)';
    g.fillText('KG', 64, 88);
  });
}

function rubberTex() {
  return getTex('rubber', 128, 128, (g, w, h) => {
    const img = g.createImageData(w, h), d = img.data;
    for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
      const n = hash2(x, y) * 0.6 + hash2(x >> 1, y >> 1) * 0.4;
      const v = Math.round((0.88 + n * 0.14) * 255);
      const i = (y * w + x) * 4;
      d[i] = d[i + 1] = d[i + 2] = clamp(v, 0, 255);
      d[i + 3] = Math.round(n * 255);
    }
    g.putImageData(img, 0, 0);
  });
}

function foamTex(grooved = false) {
  return getTex(grooved ? 'foam_g' : 'foam', 256, 256, (g, w, h) => {
    const img = g.createImageData(w, h), d = img.data;
    for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
      const u = x / w, v = y / h;
      const bead = hash2(Math.floor(x / 3), Math.floor(y / 3)) * 0.55 + hash2(x, y) * 0.45;
      let groove = 1.0;
      if (grooved) {
        const ring = Math.sin(v * Math.PI * 22);
        const grid = Math.sin(u * Math.PI * 16) * 0.5 + 0.5;
        const g1 = smoothstep(-0.35, 0.25, ring);
        const g2 = smoothstep(0.15, 0.45, Math.abs(((u * 8 + v * 8) % 1) - 0.5) * 2) * 0.35 + 0.65;
        groove = (0.55 + 0.45 * g1) * (0.88 + 0.12 * grid) * g2;
      }
      const shade = clamp((0.84 + bead * 0.18) * (0.72 + 0.28 * groove), 0, 1);
      const bmp = clamp(bead * 0.45 + groove * 0.55, 0, 1);
      const i = (y * w + x) * 4;
      d[i] = d[i + 1] = d[i + 2] = Math.round(shade * 255);
      d[i + 3] = Math.round(bmp * 255);
    }
    g.putImageData(img, 0, 0);
  });
}

function matTex() {
  return getTex('mat', 256, 256, (g, w, h) => {
    const img = g.createImageData(w, h), d = img.data;
    for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
      const u = x / w, v = y / h;
      const rib = Math.sin(v * Math.PI * 80) * 0.5 + 0.5;
      const cross = Math.sin(u * Math.PI * 48) * 0.5 + 0.5;
      const weave = rib * 0.65 + cross * 0.35;
      const grain = hash2(x, y) * 0.14;
      const shade = 0.86 + weave * 0.12 + grain * 0.06;
      const i = (y * w + x) * 4;
      d[i] = d[i + 1] = d[i + 2] = Math.round(clamp(shade, 0, 1) * 255);
      d[i + 3] = Math.round(clamp(weave * 0.75 + grain, 0, 1) * 255);
    }
    g.putImageData(img, 0, 0);
  });
}

function clothTex(hemmed = true) {
  return getTex(hemmed ? 'cloth_hem' : 'cloth', 256, 256, (g, w, h) => {
    const img = g.createImageData(w, h), d = img.data;
    for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
      const u = x / w, v = y / h;
      const lx = Math.sin(u * Math.PI * 72) * 0.5 + 0.5;
      const ly = Math.sin(v * Math.PI * 72) * 0.5 + 0.5;
      const loop = (lx * 0.5 + ly * 0.5) * 0.6 + hash2(x >> 1, y >> 1) * 0.4;
      let shade = 0.85 + loop * 0.17;
      let bmp = loop;
      if (hemmed) {
        const edgeU = Math.min(u, 1 - u), edgeV = Math.min(v, 1 - v);
        const edge = Math.min(edgeU, edgeV);
        if (edge < 0.06) {
          const seam = smoothstep(0.048, 0.056, edge);
          const stitch = (Math.sin((edgeU < edgeV ? v : u) * Math.PI * 110) > 0.25 && Math.abs(edge - 0.045) < 0.008) ? 0.82 : 1.0;
          shade *= (0.93 + 0.07 * seam) * stitch;
          bmp = bmp * 0.5 + 0.35;
        }
        if ((v > 0.08 && v < 0.14) || (v > 0.86 && v < 0.92)) {
          shade *= 0.82;
          bmp = 0.25 + lx * 0.4;
        }
      }
      const i = (y * w + x) * 4;
      d[i] = d[i + 1] = d[i + 2] = Math.round(clamp(shade, 0, 1) * 255);
      d[i + 3] = Math.round(clamp(bmp, 0, 1) * 255);
    }
    g.putImageData(img, 0, 0);
  });
}

function strapTex() {
  return getTex('strap', 128, 128, (g, w, h) => {
    const img = g.createImageData(w, h), d = img.data;
    for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
      const u = x / w, v = y / h;
      const rib = Math.sin(u * Math.PI * 36) * 0.5 + 0.5;
      const chev = Math.sin((v + Math.abs(u - 0.5) * 0.6) * Math.PI * 40) * 0.5 + 0.5;
      const edge = (u < 0.1 || u > 0.9) ? 0.82 : 1.0;
      const shade = (0.82 + 0.16 * (rib * 0.5 + chev * 0.5)) * edge;
      const i = (y * w + x) * 4;
      d[i] = d[i + 1] = d[i + 2] = Math.round(clamp(shade, 0, 1) * 255);
      d[i + 3] = Math.round(clamp(rib * 0.55 + chev * 0.45, 0, 1) * 255);
    }
    g.putImageData(img, 0, 0);
  });
}

function ropeTex() {
  return getTex('rope', 128, 128, (g, w, h) => {
    const img = g.createImageData(w, h), d = img.data;
    for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
      const u = x / w, v = y / h;
      const twist = Math.sin((v * 3 + u * 8) * Math.PI * 2);
      const fiber = Math.sin((v * 18 - u * 12) * Math.PI * 2) * 0.5 + 0.5;
      const hgt = smoothstep(-0.85, 0.85, twist) * 0.78 + fiber * 0.22;
      const shade = 0.72 + hgt * 0.30;
      const i = (y * w + x) * 4;
      d[i] = d[i + 1] = d[i + 2] = Math.round(clamp(shade, 0, 1) * 255);
      d[i + 3] = Math.round(clamp(hgt, 0, 1) * 255);
    }
    g.putImageData(img, 0, 0);
  });
}

function ballTex(withValve = true) {
  return getTex(withValve ? 'ball_v' : 'ball', 256, 256, (g, w, h) => {
    const img = g.createImageData(w, h), d = img.data;
    for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
      const u = x / w, v = y / h;
      // Fine latitudinal grip rings + subtle twin seam band
      const ring = Math.pow(Math.sin(v * Math.PI * 44) * 0.5 + 0.5, 6);
      const major = Math.abs(Math.sin(v * Math.PI * 6)) < 0.04 ? 0.86 : 1.0;
      let shade = (0.95 + 0.05 * ring) * major;
      let bmp = ring * 0.65;
      if (withValve) {
        // Valve plug at u=0.25, v=0.5
        const du = (u - 0.25) * 2.0, dv = v - 0.5;
        const r = Math.hypot(du, dv);
        if (r < 0.042) {
          const rim = smoothstep(0.028, 0.036, r);
          const core = smoothstep(0.012, 0.018, r);
          shade = 0.58 + 0.28 * rim * (1 - core * 0.35);
          bmp = 0.15 + 0.8 * rim * (1 - core * 0.5);
        }
      }
      const i = (y * w + x) * 4;
      d[i] = d[i + 1] = d[i + 2] = Math.round(clamp(shade, 0, 1) * 255);
      d[i + 3] = Math.round(clamp(bmp, 0, 1) * 255);
    }
    g.putImageData(img, 0, 0);
  });
}

function cushionTex() {
  return getTex('cushion', 256, 256, (g, w, h) => {
    const img = g.createImageData(w, h), d = img.data;
    for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
      const u = x / w, v = y / h;
      const nub = Math.max(0, Math.sin(u * Math.PI * 28) * Math.sin(v * Math.PI * 28));
      const hgt = smoothstep(0.15, 0.8, nub);
      const shade = 0.88 + hgt * 0.14;
      const i = (y * w + x) * 4;
      d[i] = d[i + 1] = d[i + 2] = Math.round(clamp(shade, 0, 1) * 255);
      d[i + 3] = Math.round(clamp(hgt, 0, 1) * 255);
    }
    g.putImageData(img, 0, 0);
  });
}

function tennisTex() {
  return getTex('tennis', 256, 256, (g, w, h) => {
    const img = g.createImageData(w, h), d = img.data;
    for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
      const u = x / w, v = y / h;
      const phi = u * Math.PI * 2, th = v * Math.PI;
      const sx = Math.sin(th) * Math.cos(phi), sy = Math.cos(th), sz = Math.sin(th) * Math.sin(phi);
      // Classic tennis ball saddle seam: x^2 - y^2 ≈ 0.38 * (1 - z^2) or similar spherical curve
      const seamFn = Math.abs(sy - 0.55 * Math.cos(2 * phi) * Math.sin(th));
      const isSeam = seamFn < 0.055;
      const fuzz = hash2(x, y) * 0.55 + hash2(x >> 1, y >> 1) * 0.45;
      let r = 235 * (0.86 + fuzz * 0.16), gr = 205 * (0.86 + fuzz * 0.16), b = 62 * (0.86 + fuzz * 0.16);
      let bmp = fuzz * 0.85;
      if (isSeam) {
        r = 242; gr = 242; b = 236; bmp = 0.22;
      }
      const i = (y * w + x) * 4;
      d[i] = clamp(Math.round(r), 0, 255);
      d[i + 1] = clamp(Math.round(gr), 0, 255);
      d[i + 2] = clamp(Math.round(b), 0, 255);
      d[i + 3] = clamp(Math.round(bmp * 255), 0, 255);
    }
    g.putImageData(img, 0, 0);
  });
}

function vinylTex() {
  return getTex('vinyl', 128, 128, (g, w, h) => {
    const img = g.createImageData(w, h), d = img.data;
    for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
      const n = hash2(x, y) * 0.5 + Math.sin(x * 0.9) * Math.cos(y * 0.9) * 0.25 + 0.25;
      const shade = 0.92 + n * 0.08;
      const i = (y * w + x) * 4;
      d[i] = d[i + 1] = d[i + 2] = Math.round(clamp(shade, 0, 1) * 255);
      d[i + 3] = Math.round(clamp(n, 0, 1) * 255);
    }
    g.putImageData(img, 0, 0);
  });
}

function spiroScaleTex() {
  return getTex('spiro_scale', 128, 256, (g, w, h) => {
    g.clearRect(0, 0, w, h);
    g.strokeStyle = 'rgba(24,132,140,0.92)';
    g.fillStyle = 'rgba(20,108,116,0.98)';
    g.lineWidth = 2.5;
    g.font = 'bold 15px system-ui, sans-serif';
    g.textAlign = 'center';
    const labels = ['1200', '900', '600'];
    for (let c = 0; c < 3; c++) {
      const cx = 22 + c * 42;
      for (let t = 0; t <= 6; t++) {
        const yy = 40 + t * 28;
        g.beginPath();
        g.moveTo(cx - (t % 2 === 0 ? 12 : 6), yy);
        g.lineTo(cx + (t % 2 === 0 ? 12 : 6), yy);
        g.stroke();
      }
      g.fillText(labels[c], cx, 224);
    }
  });
}

/* ---------- clinic shader material (preserves mat(c, gloss, alpha) signature) ---------- */
const mats = new Map();
const VS_STD = `precision highp float;
in vec3 position, normal;
in vec2 uv;
uniform mat4 modelViewMatrix, projectionMatrix;
uniform mat3 normalMatrix;
out vec3 n, v;
out vec2 vUv;
void main(){
  vec4 p = modelViewMatrix * vec4(position, 1.);
  n = normalMatrix * normal;
  v = -p.xyz;
  vUv = uv;
  gl_Position = projectionMatrix * p;
}`;

const FS_STD = `precision highp float;
in vec3 n, v;
in vec2 vUv;
uniform vec3 c;
uniform float gl, al, fo, hasTex, texAlpha, uvS, bumpS, metal, sheen, translu;
uniform sampler2D mapTex;
out vec4 o;
void main(){
  vec3 N = normalize(n), W = normalize(v);
  if (!gl_FrontFacing) N = -N;
  vec3 base = c;
  float outA = al;
  if (hasTex > 0.5) {
    vec4 ts = texture(mapTex, vUv * uvS);
    base *= pow(ts.rgb, vec3(2.2));
    if (texAlpha > 0.5) {
      outA *= ts.a;
      if (outA < 0.02) discard;
    } else if (bumpS > 0.0001) {
      vec3 px = dFdx(v), py = dFdy(v);
      vec3 r1 = cross(py, N), r2 = cross(N, px);
      float det = dot(px, r1);
      if (abs(det) > 1e-10) {
        vec3 g = sign(det) * (dFdx(ts.a) * r1 + dFdy(ts.a) * r2);
        N = normalize(abs(det) * N - g * bumpS);
      }
    }
  }
  vec3 K = normalize(vec3(-.55, .72, .62));
  vec3 K2 = normalize(vec3(.65, .35, -.55));
  float nd = dot(N, K);
  float d = clamp((nd + .3) / 1.3, 0., 1.);
  vec3 sky = mix(vec3(.36, .33, .31), vec3(.78, .77, .76), N.y * .5 + .5);
  vec3 li = vec3(d * d * 1.75) + sky * .72;
  if (translu > 0.0) {
    float back = pow(clamp(dot(-N, K) * 0.5 + 0.5, 0., 1.), 1.6) * translu;
    li += base * back * 0.85;
  }
  vec3 H = normalize(K + W);
  float h = pow(max(dot(N, H), 0.), mix(8., 140., gl)) * gl * mix(.55, 1.35, metal);
  float h2 = pow(max(dot(N, normalize(K2 + W)), 0.), mix(10., 90., gl)) * gl * mix(.12, .75, metal);
  float f = pow(1. - max(dot(N, W), 0.), 4.) * mix(.25, .65, max(metal, sheen));
  vec3 col = base * li * mix(1., .42, metal);
  vec3 spec = mix(vec3(1.), mix(vec3(1.), base, .65), metal) * (h + h2);
  vec3 q = (col + spec + f * mix(base, sky, metal * .6 + sheen * .4)) * mix(.92, .34, fo);
  q = (q * (2.51 * q + .03)) / (q * (2.43 * q + .59) + .14);
  o = vec4(pow(clamp(q, 0., 1.), vec3(1. / 2.2)), outA);
}`;

export function mat(c, gloss = .35, alpha = 1, opts = null) {
  const tex = opts?.tex || null;
  const texAlpha = opts?.texAlpha ? 1 : 0;
  const uvScale = opts?.uvScale ?? 1;
  const bump = opts?.bump ?? 0;
  const metal = opts?.metal ?? 0;
  const sheen = opts?.sheen ?? 0;
  const translu = opts?.translu ?? 0;
  const key = (opts?.unique ? Symbol() : `${c}|${gloss}|${alpha}|${tex?.uuid || ''}|${texAlpha}|${uvScale}|${bump}|${metal}|${sheen}|${translu}`);
  if (!opts?.unique && mats.has(key)) return mats.get(key);
  const m = new THREE.RawShaderMaterial({
    glslVersion: THREE.GLSL3,
    transparent: alpha < 1 || !!opts?.transparent,
    depthWrite: opts?.depthWrite ?? (alpha >= 1 && !texAlpha),
    side: THREE.DoubleSide,
    uniforms: {
      fo: ENV.focus,
      c: { value: lin(c) },
      gl: { value: gloss },
      al: { value: alpha },
      hasTex: { value: tex ? 1 : 0 },
      texAlpha: { value: texAlpha },
      uvS: { value: uvScale },
      bumpS: { value: bump },
      metal: { value: metal },
      sheen: { value: sheen },
      translu: { value: translu },
      mapTex: { value: tex || rubberTex() }
    },
    vertexShader: VS_STD,
    fragmentShader: FS_STD
  });
  if (!opts?.unique) mats.set(key, m);
  return m;
}

const M = (g, c, gl, opts) => new THREE.Mesh(g, mat(Array.isArray(c) ? c : COL[c], gl, opts?.alpha ?? 1, opts));
const at = (m, x = 0, y = 0, z = 0, rx = 0, ry = 0, rz = 0) => {
  m.position.set(x, y, z);
  m.rotation.set(rx * D, ry * D, rz * D);
  return m;
};

/* rounded box centred on its middle */
export function rbox(w, h, d, r = .015) {
  r = Math.min(r, w / 2 - .0005, h / 2 - .0005, d / 2 - .0005);
  const s = new THREE.Shape(), a = w / 2 - r, b = d / 2 - r;
  s.moveTo(-a, -b); s.lineTo(a, -b); s.lineTo(a, b); s.lineTo(-a, b); s.closePath();
  const g = new THREE.ExtrudeGeometry(s, { depth: h - 2 * r, bevelEnabled: true, bevelThickness: r, bevelSize: r, bevelSegments: 4, curveSegments: 4 });
  g.translate(0, 0, -(h - 2 * r) / 2);
  g.rotateX(-Math.PI / 2);
  return g;
}

const cyl = (r, h, n = 28, r2 = r) => new THREE.CylinderGeometry(r2, r, h, n);
const sph = (r, n = 36) => new THREE.SphereGeometry(r, n, Math.max(16, (n * .7) | 0));
const tor = (R, r, ns = 14, nt = 40) => new THREE.TorusGeometry(R, r, ns, nt);
const grp = (...m) => { const g = new THREE.Group(); m.forEach(x => g.add(x)); return g; };

/* rounded-edge cylinder (capped bevel) */
function rcyl(r, h, rBev = 0.004, n = 28) {
  rBev = Math.min(rBev, r * 0.45, h * 0.4);
  const pts = [];
  const hh = h / 2;
  pts.push(new THREE.Vector2(0, -hh));
  pts.push(new THREE.Vector2(r - rBev, -hh));
  for (let i = 0; i <= 4; i++) {
    const a = -Math.PI / 2 + (i / 4) * (Math.PI / 2);
    pts.push(new THREE.Vector2(r - rBev + Math.cos(a) * rBev, -hh + rBev + Math.sin(a) * rBev));
  }
  for (let i = 0; i <= 4; i++) {
    const a = (i / 4) * (Math.PI / 2);
    pts.push(new THREE.Vector2(r - rBev + Math.cos(a) * rBev, hh - rBev + Math.sin(a) * rBev));
  }
  pts.push(new THREE.Vector2(0, hh));
  return new THREE.LatheGeometry(pts, n);
}

/* rounded hex prism for dumbbell heads */
function hexHead(r, h, bev = 0.004) {
  const s = new THREE.Shape();
  const cr = r * 0.16;
  const pts = [];
  for (let i = 0; i < 6; i++) {
    const a = (i * Math.PI) / 3;
    pts.push([Math.cos(a) * (r - bev), Math.sin(a) * (r - bev)]);
  }
  for (let i = 0; i < 6; i++) {
    const p0 = pts[(i + 5) % 6], p1 = pts[i], p2 = pts[(i + 1) % 6];
    const d1x = p0[0] - p1[0], d1y = p0[1] - p1[1], l1 = Math.hypot(d1x, d1y);
    const d2x = p2[0] - p1[0], d2y = p2[1] - p1[1], l2 = Math.hypot(d2x, d2y);
    const ax = p1[0] + (d1x / l1) * cr, ay = p1[1] + (d1y / l1) * cr;
    const bx = p1[0] + (d2x / l2) * cr, by = p1[1] + (d2y / l2) * cr;
    if (i === 0) s.moveTo(ax, ay); else s.lineTo(ax, ay);
    s.quadraticCurveTo(p1[0], p1[1], bx, by);
  }
  s.closePath();
  const g = new THREE.ExtrudeGeometry(s, { depth: Math.max(0.002, h - 2 * bev), bevelEnabled: true, bevelThickness: bev, bevelSize: bev, bevelSegments: 3, curveSegments: 3 });
  g.translate(0, 0, -(h - 2 * bev) / 2);
  g.rotateX(-Math.PI / 2);
  return g;
}

/* ---------- rig & pose helpers ---------- */
/* a point on the body or a fixed one: [x,y,z] | 'handR' | 'footR' | 'ankleR' | 'kneeR' | 'thighR' | 'elbowR' | 'chest' | 'pelvis' | 'head' */
export function anchor(rig, a) {
  if (Array.isArray(a)) return V(...a);
  const s = a.slice(-1), k = a.slice(0, -1);
  if (k === 'hand') return rig.grip(s).p;
  if (k === 'foot') {
    const j = rig.J('hal1' + s).clone().lerp(rig.J('toe1' + s), .5);
    return rig.at('foot' + s, j.add(V(0, -.015, -.02)));
  }
  if (k === 'ankle') return rig.joint('tal' + s).add(rig.joint('tib' + s).sub(rig.joint('tal' + s)).multiplyScalar(.12));
  if (k === 'knee') return rig.joint('tib' + s);
  if (k === 'elbow') return rig.joint('ulna' + s);
  if (k === 'wrist') return rig.joint('hand' + s);
  if (k === 'thigh') return rig.joint('tib' + s).lerp(rig.joint('fem' + s), .18);
  if (k === 'upperarm') return rig.joint('ulna' + s).lerp(rig.joint('hum' + s), .3);
  if (a === 'head') return rig.at('head', rig.J('head').clone().add(V(0, .05, .03)));
  if (a === 'chest') return rig.at('chest', rig.J('T6').clone().add(V(0, 0, .12)));
  if (a === 'pelvis') return rig.joint('pelvis');
  return V();
}

function fingerCurl(pose, s) {
  const f = pose?.['fin' + s] ?? pose?.fin ?? 0.18;
  if (typeof f === 'number') return clamp(f, 0, 1);
  if (Array.isArray(f)) {
    let sum = 0, cnt = 0;
    for (const v of f) {
      if (typeof v === 'number') { sum += v; cnt++; }
      else if (Array.isArray(v)) { sum += ((v[0] || 0) / 85 + (v[1] || 0) / 102 + (v[2] || 0) / 60) / 3; cnt++; }
    }
    return cnt ? clamp(sum / cnt, 0, 1) : 0.18;
  }
  return 0.18;
}

function heldBasis(rig, s, pOut, xOut, yOut, zOut, nOut) {
  if (s === 'both') {
    const a = rig.grip('R'), b = rig.grip('L');
    pOut.copy(a.p).lerp(b.p, .5);
    xOut.copy(b.p).sub(a.p).normalize();
    nOut.copy(a.n).add(b.n).normalize();
  } else {
    const a = rig.grip(s);
    pOut.copy(a.p); xOut.copy(a.bar); nOut.copy(a.n);
  }
  yOut.crossVectors(nOut, xOut).normalize();
  zOut.crossVectors(xOut, yOut).normalize();
}

const held = (g, o, onUp) => {
  const p = V(), x = V(), y = V(), z = V(), n = V(), mat4 = new THREE.Matrix4();
  return {
    g,
    up(rig, opts, pose) {
      heldBasis(rig, o.hand || 'R', p, x, y, z, n);
      g.position.copy(p);
      g.quaternion.setFromRotationMatrix(mat4.makeBasis(x, y, z));
      onUp?.(rig, opts || o, pose || {}, p, x, y, z, n);
    }
  };
};

const fixed = (g, o) => ({
  g,
  up(rig, _, pose) {
    const q = o.name && pose?.obj && pose.obj[o.name], a = q || o.at || [0, 0, 0];
    g.position.set(a[0], a[1], a[2]);
    g.rotation.set((a[3] ?? o.rx ?? 0) * D, (a[4] ?? o.ry ?? 0) * D, (a[5] ?? o.rz ?? 0) * D);
  }
});

/* ---------- soft sphere deformer (volume-preserving flat contact + side bulge) ---------- */
function makeDeformSphere(r, color, gloss, texOpts, segW = 40, segH = 28) {
  const geo = new THREE.SphereGeometry(r, segW, segH);
  const posAttr = geo.getAttribute('position');
  const norAttr = geo.getAttribute('normal');
  const nVerts = posAttr.count;
  const restPos = new Float32Array(posAttr.array);
  const restNor = new Float32Array(norAttr.array);
  const mesh = M(geo, color, gloss, texOpts);

  // Build weld pairs along the UV seam (i_col=0 and i_col=segW) for smooth normals
  const stride = segW + 1;
  const seamPairs = [];
  for (let row = 0; row <= segH; row++) {
    seamPairs.push([row * stride, row * stride + segW]);
  }

  // Pre-allocated contact buffer (up to 6 contacts)
  const cDirs = Array.from({ length: 6 }, () => V());
  const cDepths = new Float32Array(6);
  const cSpreads = new Float32Array(6);

  return {
    mesh, geo, r,
    deform(contacts, count) {
      const pArr = posAttr.array;
      if (count === 0) {
        pArr.set(restPos);
        norAttr.array.set(restNor);
        posAttr.needsUpdate = true;
        norAttr.needsUpdate = true;
        return;
      }
      // Compute total volume lost across contact patches and distribute into radial bulge
      let totalBulge = 0;
      for (let k = 0; k < count; k++) {
        cDirs[k].copy(contacts[k].dir);
        const dp = clamp(contacts[k].depth, 0, r * 0.34);
        cDepths[k] = dp;
        cSpreads[k] = contacts[k].spread ?? 0.24;
        const hR = dp / r;
        totalBulge += 0.58 * hR * (1 + 0.6 * hR);
      }
      const invR = 1 / r;
      for (let i = 0; i < nVerts; i++) {
        const i3 = i * 3;
        const ux = restPos[i3] * invR, uy = restPos[i3 + 1] * invR, uz = restPos[i3 + 2] * invR;
        let rad = r;
        for (let k = 0; k < count; k++) {
          const dp = cDepths[k];
          if (dp <= 0.0002) continue;
          const dx = cDirs[k].x, dy = cDirs[k].y, dz = cDirs[k].z;
          const c = ux * dx + uy * dy + uz * dz;
          const cPlane = 1 - dp * invR;
          const m = cSpreads[k];
          if (c > cPlane - m) {
            const w = smoothstep(cPlane - m, cPlane + m * 0.35, c);
            const flatRad = r * (cPlane / Math.max(0.45, c));
            rad = rad * (1 - w) + Math.min(rad, flatRad) * w;
          }
          // Outward bulge around the equator perpendicular to the contact axis
          const eq = Math.max(0, 1 - c * c);
          const hR = dp * invR;
          rad += r * (0.48 * hR * (1 + 0.5 * hR)) * eq;
        }
        pArr[i3] = ux * rad;
        pArr[i3 + 1] = uy * rad;
        pArr[i3 + 2] = uz * rad;
      }
      posAttr.needsUpdate = true;
      geo.computeVertexNormals();
      // Average normals across UV seam so there is no crease
      const nArr = norAttr.array;
      for (let s = 0; s < seamPairs.length; s++) {
        const a = seamPairs[s][0] * 3, b = seamPairs[s][1] * 3;
        let nx = nArr[a] + nArr[b], ny = nArr[a + 1] + nArr[b + 1], nz = nArr[a + 2] + nArr[b + 2];
        const l = Math.hypot(nx, ny, nz) || 1;
        nArr[a] = nArr[b] = nx / l;
        nArr[a + 1] = nArr[b + 1] = ny / l;
        nArr[a + 2] = nArr[b + 2] = nz / l;
      }
      norAttr.needsUpdate = true;
    }
  };
}

/* ---------- shared rig contact collectors (zero allocations per frame) ---------- */
const _invQ = new THREE.Quaternion(), _tmpV = V(), _tmpV2 = V(), _tmpV3 = V();
const _contacts = Array.from({ length: 6 }, () => ({ dir: V(), depth: 0, spread: 0.24 }));

// Collects key body surface proxy positions in world space into a pre-allocated buffer
const _bodyProxies = Array.from({ length: 18 }, () => ({ p: V(), r: 0.05 }));
function gatherBodyProxies(rig, includeHands = true, includeLegs = true, includeTrunk = true) {
  let n = 0;
  const add = (vec, rad) => { _bodyProxies[n].p.copy(vec); _bodyProxies[n].r = rad; n++; };
  const addMid = (a, b, t, rad) => {
    _bodyProxies[n].p.copy(a).lerp(b, t);
    _bodyProxies[n].r = rad;
    n++;
  };
  if (includeHands) {
    add(rig.grip('R').palm, 0.032);
    add(rig.grip('L').palm, 0.032);
  }
  if (includeLegs) {
    for (const s of 'RL') {
      const tal = rig.joint('tal' + s), tib = rig.joint('tib' + s), fem = rig.joint('fem' + s);
      const sole = rig.sole(s);
      add(sole, 0.042);
      add(tal, 0.045);
      addMid(tal, tib, 0.45, 0.055);
      add(tib, 0.062);
      addMid(tib, fem, 0.45, 0.072);
    }
  }
  if (includeTrunk) {
    add(rig.joint('pelvis'), 0.115);
    add(rig.joint('L4'), 0.105);
    add(rig.joint('T10'), 0.110);
    add(rig.joint('T6'), 0.115);
    add(rig.at('head', rig.J('head')), 0.095);
  }
  return n;
}

/* ---------- soft pad / cushion / mat / pillow / bolster surface-dip helper ---------- */
function makeSurfaceDip(mesh, topThresholdY, floorY, maxDip, rimGain = 0.18, sigma = 0.11) {
  const geo = mesh.geometry;
  const posAttr = geo.getAttribute('position');
  const norAttr = geo.getAttribute('normal');
  const nVerts = posAttr.count;
  const restPos = new Float32Array(posAttr.array);
  const restNor = new Float32Array(norAttr.array);
  const pts = Array.from({ length: 16 }, () => ({ x: 0, z: 0, dip: 0, s2: sigma * sigma }));
  const invMat = new THREE.Matrix4();

  return {
    apply(group, rig, contactsWorld, nContacts, surfaceFn) {
      group.updateMatrixWorld();
      invMat.copy(group.matrixWorld).invert();
      let nPts = 0;
      let maxFound = 0;
      for (let i = 0; i < nContacts && nPts < 16; i++) {
        _tmpV.copy(contactsWorld[i].p).applyMatrix4(invMat);
        const surfY = surfaceFn(_tmpV.x, _tmpV.z);
        if (surfY === null) continue;
        const pen = surfY - (_tmpV.y - contactsWorld[i].r);
        if (pen > -0.008 && pen < maxDip + 0.09) {
          const dip = clamp(pen + 0.006, 0.004, maxDip);
          const sig = Math.max(0.055, contactsWorld[i].r * 1.45);
          pts[nPts].x = _tmpV.x;
          pts[nPts].z = _tmpV.z;
          pts[nPts].dip = dip;
          pts[nPts].s2 = sig * sig;
          if (dip > maxFound) maxFound = dip;
          nPts++;
        }
      }
      const pArr = posAttr.array;
      if (nPts === 0 || maxFound <= 0.0005) {
        pArr.set(restPos);
        norAttr.array.set(restNor);
        posAttr.needsUpdate = true;
        norAttr.needsUpdate = true;
        return;
      }
      for (let i = 0; i < nVerts; i++) {
        const i3 = i * 3;
        const rx = restPos[i3], ry = restPos[i3 + 1], rz = restPos[i3 + 2];
        if (ry < topThresholdY) {
          pArr[i3] = rx; pArr[i3 + 1] = ry; pArr[i3 + 2] = rz;
          continue;
        }
        let maxD = 0, rim = 0;
        for (let k = 0; k < nPts; k++) {
          const dx = rx - pts[k].x, dz = rz - pts[k].z;
          const r2 = dx * dx + dz * dz;
          if (r2 > pts[k].s2 * 14) continue;
          const g = Math.exp(-r2 / (2 * pts[k].s2));
          const d = pts[k].dip * g;
          if (d > maxD) maxD = d;
          if (rimGain > 0) {
            const rRing = Math.sqrt(r2 / pts[k].s2) - 1.65;
            rim += pts[k].dip * rimGain * Math.exp(-rRing * rRing * 1.4);
          }
        }
        const weight = smoothstep(floorY, topThresholdY + 0.01, ry);
        pArr[i3] = rx;
        pArr[i3 + 1] = Math.max(floorY + 0.002, ry + (-maxD + rim * 0.45) * weight);
        pArr[i3 + 2] = rz;
      }
      posAttr.needsUpdate = true;
      geo.computeVertexNormals();
      norAttr.needsUpdate = true;
    }
  };
}

// Create a subdivided rounded box grid geometry (top surface has dense vertices for smooth dips)
function subRBox(w, h, d, r = 0.012, nx = 24, nz = 24) {
  const geo = new THREE.BoxGeometry(w, h, d, nx, 4, nz);
  const pos = geo.getAttribute('position');
  const hw = w / 2, hh = h / 2, hd = d / 2;
  const rx = Math.max(0.001, hw - r), ry = Math.max(0.001, hh - r), rz = Math.max(0.001, hd - r);
  for (let i = 0; i < pos.count; i++) {
    const x = pos.getX(i), y = pos.getY(i), z = pos.getZ(i);
    const cx = clamp(x, -rx, rx), cy = clamp(y, -ry, ry), cz = clamp(z, -rz, rz);
    let dx = x - cx, dy = y - cy, dz = z - cz;
    const len = Math.hypot(dx, dy, dz);
    if (len > 1e-6) {
      const k = r / len;
      pos.setXYZ(i, cx + dx * k, cy + dy * k, cz + dz * k);
    }
  }
  geo.computeVertexNormals();
  return geo;
}

/* ---------- flat ribbon / braided rope / woven strap / draped towel ---------- */
function ribbonProp(o, cfg) {
  const SEGS = 48;
  const RING = cfg.ring || 10; // cross-section points
  const nVerts = (SEGS + 1) * (RING + 1);
  const positions = new Float32Array(nVerts * 3);
  const normals = new Float32Array(nVerts * 3);
  const uvs = new Float32Array(nVerts * 2);
  const indices = [];
  for (let i = 0; i < SEGS; i++) {
    for (let j = 0; j < RING; j++) {
      const a = i * (RING + 1) + j;
      const b = (i + 1) * (RING + 1) + j;
      const c = b + 1, d = a + 1;
      indices.push(a, b, d, b, c, d);
    }
  }
  const geo = new THREE.BufferGeometry();
  geo.setAttribute('position', new THREE.BufferAttribute(positions, 3));
  geo.setAttribute('normal', new THREE.BufferAttribute(normals, 3));
  geo.setAttribute('uv', new THREE.BufferAttribute(uvs, 2));
  geo.setIndex(indices);

  // Precompute cross-section unit shape (cos, sin) or rounded flat ribbon
  const csX = new Float32Array(RING + 1), csY = new Float32Array(RING + 1);
  for (let j = 0; j <= RING; j++) {
    const a = (j / RING) * Math.PI * 2;
    if (cfg.round) {
      csX[j] = Math.cos(a);
      csY[j] = Math.sin(a);
    } else {
      // Superellipse for flat ribbon with rounded edges
      const ca = Math.cos(a), sa = Math.sin(a);
      csX[j] = Math.sign(ca) * Math.pow(Math.abs(ca), 0.55);
      csY[j] = Math.sign(sa) * Math.pow(Math.abs(sa), 0.85);
    }
  }
  for (let i = 0; i <= SEGS; i++) {
    for (let j = 0; j <= RING; j++) {
      const idx = (i * (RING + 1) + j) * 2;
      uvs[idx] = j / RING;
      uvs[idx + 1] = (i / SEGS) * (cfg.uvRepeat || 1);
    }
  }

  const baseColor = COL[o.col || cfg.col] || o.col || COL.coral;
  const material = mat(baseColor, cfg.gloss, cfg.alpha ?? 1, {
    tex: cfg.tex,
    uvScale: 1,
    bump: cfg.bump || 0,
    sheen: cfg.sheen || 0,
    translu: cfg.translu || 0,
    unique: cfg.elastic // latex bands dynamically lighten color on stretch
  });
  const mesh = new THREE.Mesh(geo, material);
  mesh.frustumCulled = false;
  const g = grp(mesh);

  // Optional pulley handles for rope
  const handles = [];
  if (cfg.handles) {
    for (let k = 0; k < 2; k++) {
      const hg = grp(
        at(M(rcyl(0.013, 0.115, 0.004, 16), 'dark', 0.25, { tex: rubberTex(), bump: 0.0005 }), 0, 0, 0, 0, 0, 90),
        at(M(tor(0.013, 0.0025, 8, 16), 'teal', 0.35), 0.045, 0, 0, 0, 90),
        at(M(tor(0.013, 0.0025, 8, 16), 'teal', 0.35), -0.045, 0, 0, 0, 90),
        at(M(cyl(0.003, 0.045, 8), 'steel', 0.75, 0.003), 0, 0.02, 0)
      );
      g.add(hg);
      handles.push(hg);
    }
  }

  let restLen = o.rest ?? null;
  const rawPts = Array.from({ length: 8 }, () => V());
  const ctrlPts = Array.from({ length: 48 }, () => V());
  const spanAnchors = new Array(8);
  const samplePts = Array.from({ length: SEGS + 1 }, () => V());
  const tang = V(), norm = V(), bin = V(), prevT = V(), rotQ = new THREE.Quaternion();
  const baseLin = lin(baseColor);
  const paleLin = new THREE.Vector3(0.92, 0.92, 0.92);

  // Pre-allocated curve workspace
  const tmpA = V(), tmpB = V(), tmpC = V(), tmpD = V(), tmpE = V(), tmpG = V(), tmpG2 = V(), tmpG3 = V(), tmpMat = new THREE.Matrix4();

  function addHandWrap(idx, rig, s, adjPt, isEnd, outArr, nOut) {
    const gr = rig.grip(s);
    const dir = tmpA.copy(adjPt).sub(gr.p).normalize();
    // Local palm wrap plane: across palm normal & pull direction
    const side = tmpB.crossVectors(dir, gr.bar).normalize();
    if (side.lengthSq() < 0.01) side.copy(gr.n);
    const p = gr.p;
    const rad = 0.026;
    if (isEnd === 'start') {
      // Wrap around back of hand/fingers and exit toward adjPt
      outArr[nOut++].copy(p).addScaledVector(dir, -rad * 0.6).addScaledVector(side, -rad * 0.7);
      outArr[nOut++].copy(p).addScaledVector(dir, -rad * 0.95);
      outArr[nOut++].copy(p).addScaledVector(dir, -rad * 0.3).addScaledVector(side, rad * 0.95);
      outArr[nOut++].copy(p).addScaledVector(dir, rad * 1.1).addScaledVector(side, rad * 0.45);
    } else {
      outArr[nOut++].copy(p).addScaledVector(dir, rad * 1.1).addScaledVector(side, rad * 0.45);
      outArr[nOut++].copy(p).addScaledVector(dir, -rad * 0.3).addScaledVector(side, rad * 0.95);
      outArr[nOut++].copy(p).addScaledVector(dir, -rad * 0.95);
      outArr[nOut++].copy(p).addScaledVector(dir, -rad * 0.6).addScaledVector(side, -rad * 0.7);
    }
    return nOut;
  }

  function addFootWrap(rig, s, prevPt, nextPt, outArr, nOut) {
    // Wrap smoothly under the forefoot/arch so it never goes through the middle of the foot
    const med = rig.at('foot' + s, rig.J('hal1' + s));
    const lat = rig.at('foot' + s, rig.J('toe1' + s));
    const sole = rig.sole(s);
    const mid = tmpA.copy(med).lerp(lat, 0.5);
    const down = tmpB.copy(sole).sub(mid);
    if (down.lengthSq() < 1e-6) down.set(0, -0.02, 0);
    down.normalize();
    const archPt = tmpC.copy(mid).addScaledVector(down, 0.024);
    tmpE.copy(lat).sub(med).normalize();
    const latEdge = tmpD.copy(lat).addScaledVector(down, 0.012).addScaledVector(tmpE, 0.016);
    const medEdge = tmpG.copy(tmpE).multiplyScalar(-0.016).add(med).addScaledVector(down, 0.012); // its own vector: tmpE is used again below
    if (prevPt && nextPt) {
      // Choose entry side closer to prevPt
      if (tmpG2.copy(prevPt).sub(nextPt).dot(tmpG3.copy(lat).sub(med)) > 0) { // the end that lies further out goes to the outer edge, so the strands never cross
        outArr[nOut++].copy(latEdge);
        outArr[nOut++].copy(archPt);
        outArr[nOut++].copy(medEdge);
      } else {
        outArr[nOut++].copy(medEdge);
        outArr[nOut++].copy(archPt);
        outArr[nOut++].copy(latEdge);
      }
    } else {
      // End anchor: loop around forefoot/sole
      const adj = prevPt || nextPt;
      tmpE.copy(adj).sub(mid).normalize();
      if (tmpE.dot(down) < -0.2) {
        // Pulling upward (e.g. standing on band): wrap around sole
        outArr[nOut++].copy(latEdge);
        outArr[nOut++].copy(archPt);
        outArr[nOut++].copy(medEdge);
      } else {
        // Pulling sideways/forward (inversion/eversion/dorsiflexion)
        outArr[nOut++].copy(archPt).addScaledVector(tmpE, -0.02);
        outArr[nOut++].copy(mid).addScaledVector(down, -0.028);
        outArr[nOut++].copy(latEdge);
      }
    }
    return nOut;
  }

  function addLimbWrap(rig, pt, adjPt, rLimb, isStart, outArr, nOut) {
    const dir = tmpA.copy(adjPt).sub(pt).normalize();
    const side = tmpB.set(-dir.z, 0, dir.x).normalize();
    if (side.lengthSq() < 0.01) side.set(1, 0, 0);
    if (isStart) {
      outArr[nOut++].copy(pt).addScaledVector(side, rLimb);
      outArr[nOut++].copy(pt).addScaledVector(dir, -rLimb);
      outArr[nOut++].copy(pt).addScaledVector(side, -rLimb);
      outArr[nOut++].copy(pt).addScaledVector(dir, rLimb * 0.9);
    } else {
      outArr[nOut++].copy(pt).addScaledVector(dir, rLimb * 0.9);
      outArr[nOut++].copy(pt).addScaledVector(side, -rLimb);
      outArr[nOut++].copy(pt).addScaledVector(dir, -rLimb);
      outArr[nOut++].copy(pt).addScaledVector(side, rLimb);
    }
    return nOut;
  }

  return {
    g,
    up(rig) {
      const pts = o.pts || [];
      const N = pts.length;
      if (N < 2) return;
      for (let i = 0; i < N; i++) rawPts[i].copy(anchor(rig, pts[i]));

      let straightLen = 0;
      for (let i = 1; i < N; i++) straightLen += rawPts[i].distanceTo(rawPts[i - 1]);
      if (restLen === null) restLen = o.rest ?? 0.8 * straightLen;

      // Special case: 2-limb mini-band loop (e.g. ['thighR', 'thighL'], ['ankleR', 'ankleL'])
      const isTwoLimbLoop = !o.loop && N === 2 &&
        typeof pts[0] === 'string' && typeof pts[1] === 'string' &&
        /^(thigh|ankle|knee|wrist)/.test(pts[0]) && /^(thigh|ankle|knee|wrist)/.test(pts[1]);

      let nCtrl = 0;
      let isClosed = !!o.loop || isTwoLimbLoop;

      if (isTwoLimbLoop) {
        const p0 = rawPts[0], p1 = rawPts[1];
        const r0 = pts[0].startsWith('thigh') ? 0.082 : 0.056;
        const r1 = pts[1].startsWith('thigh') ? 0.082 : 0.056;
        const span = tmpA.copy(p1).sub(p0);
        const dist = span.length() || 0.01;
        span.divideScalar(dist);
        const perp = tmpB.set(-span.z, 0, span.x).normalize();
        if (perp.lengthSq() < 0.01) perp.set(0, 0, 1);
        ctrlPts[nCtrl++].copy(p0).addScaledVector(perp, r0);
        ctrlPts[nCtrl++].copy(p0).addScaledVector(span, -r0);
        ctrlPts[nCtrl++].copy(p0).addScaledVector(perp, -r0);
        ctrlPts[nCtrl++].copy(p1).addScaledVector(perp, -r1);
        ctrlPts[nCtrl++].copy(p1).addScaledVector(span, r1);
        ctrlPts[nCtrl++].copy(p1).addScaledVector(perp, r1);
      } else {
        for (let i = 0; i < N; i++) {
          const a = pts[i];
          const p = rawPts[i];
          const prev = i > 0 ? rawPts[i - 1] : null;
          const next = i < N - 1 ? rawPts[i + 1] : null;

          if (cfg.handles && typeof a === 'string' && a.startsWith('hand')) {
            const s = a.slice(-1);
            const hIdx = s === 'R' ? 0 : 1;
            const gr = rig.grip(s);
            const dir = tmpA.copy(prev || next).sub(gr.p).normalize();
            const hy = tmpB.copy(dir);
            const hx = gr.bar;
            const hz = tmpC.crossVectors(hx, hy).normalize();
            const hx2 = tmpD.crossVectors(hy, hz).normalize();
            handles[hIdx].position.copy(gr.p);
            handles[hIdx].quaternion.setFromRotationMatrix(tmpMat.makeBasis(hx2, hy, hz));
            ctrlPts[nCtrl++].copy(gr.p).addScaledVector(dir, 0.036);
          } else if (cfg.pulleyGrooves && Array.isArray(a)) {
            // Wrap rope cleanly over the top groove (r = 0.045) of the pulley sheave
            const rSh = 0.046;
            const sideSign = prev && next ? (next.x > p.x ? 1 : -1) : 1;
            if (prev && next) {
              const rx = p.x, ry = p.y, rz = p.z;
              ctrlPts[nCtrl++].set(prev.y < ry ? rx - sideSign * rSh : rx - sideSign * rSh * 0.7, ry, rz);
              ctrlPts[nCtrl++].set(rx, ry + rSh, rz);
              ctrlPts[nCtrl++].set(next.y < ry ? rx + sideSign * rSh : rx + sideSign * rSh * 0.7, ry, rz);
            } else {
              ctrlPts[nCtrl++].copy(p);
            }
          } else if (typeof a === 'string' && a.startsWith('hand')) {
            const s = a.slice(-1);
            nCtrl = addHandWrap(i, rig, s, next || prev, i === 0 ? 'start' : 'end', ctrlPts, nCtrl);
          } else if (typeof a === 'string' && a.startsWith('foot')) {
            nCtrl = addFootWrap(rig, a.slice(-1), prev, next, ctrlPts, nCtrl);
          } else if (typeof a === 'string' && (a.startsWith('ankle') || a.startsWith('thigh'))) {
            const rLimb = a.startsWith('thigh') ? 0.082 : 0.056;
            nCtrl = addLimbWrap(rig, p, next || prev, rLimb, i === 0, ctrlPts, nCtrl);
          } else if (Array.isArray(a) && prev && next) {
            // Fixed post in the middle (e.g. shoulder-band-row) -> wrap around outer side of post
            const toPrev = tmpA.copy(prev).sub(p).normalize();
            const toNext = tmpB.copy(next).sub(p).normalize();
            const bis = tmpC.copy(toPrev).add(toNext);
            if (bis.lengthSq() > 1e-4) bis.normalize(); else bis.set(0, 0, -1);
            const rPost = 0.024;
            ctrlPts[nCtrl++].copy(p).addScaledVector(bis, -rPost).addScaledVector(toPrev, rPost * 0.6);
            ctrlPts[nCtrl++].copy(p).addScaledVector(bis, -rPost * 1.1);
            ctrlPts[nCtrl++].copy(p).addScaledVector(bis, -rPost).addScaledVector(toNext, rPost * 0.6);
          } else {
            ctrlPts[nCtrl++].copy(p);
          }
          spanAnchors[i] = nCtrl - 1;
        }
      }

      // Apply natural catenary sag when slack (straightLen < restLen)
      if (!isClosed && straightLen < restLen && !cfg.noSag) {
        const slack = restLen - straightLen;
        const maxSag = Math.min(0.45, Math.sqrt(Math.max(0, restLen * restLen - straightLen * straightLen)) * 0.42);
        // Apply sag to interior control points or subdivide spans if only 2 anchors
        if (N === 2 && !cfg.handles) {
          // Insert a midpoint sag control point between start wrap and end wrap
          const midIdx = spanAnchors[0] + 1;
          const pA = ctrlPts[midIdx - 1], pB = ctrlPts[midIdx];
          for (let j = nCtrl; j > midIdx; j--) ctrlPts[j].copy(ctrlPts[j - 1]);
          nCtrl++;
          ctrlPts[midIdx].copy(pA).lerp(pB, 0.5);
          ctrlPts[midIdx].y = Math.max(0.008, ctrlPts[midIdx].y - maxSag);
          const q1 = ctrlPts[midIdx - 1].clone().lerp(ctrlPts[midIdx], 0.5);
          q1.y = Math.max(0.008, q1.y - maxSag * 0.35);
          // Smooth midpoint is already plenty with Catmull-Rom
        }
        // With more than two points the ends or the loop are held: the hands take up the slack, so the strap never slips off a foot
      }

      // A band under pull runs straight between its two ends: hold the free stretch with two points on the line
      if (N === 2 && !isClosed && !cfg.handles && (cfg.noSag || straightLen >= restLen)) {
        const k = spanAnchors[0], pA = ctrlPts[k], pB = ctrlPts[k + 1];
        if (k + 1 < nCtrl && nCtrl + 2 <= ctrlPts.length && pA.distanceTo(pB) > 0.12) {
          tmpA.copy(pA); tmpB.copy(pB);
          for (let j = nCtrl + 1; j > k + 2; j--) ctrlPts[j].copy(ctrlPts[j - 2]);
          ctrlPts[k + 1].copy(tmpA).lerp(tmpB, 0.04);
          ctrlPts[k + 2].copy(tmpA).lerp(tmpB, 0.96);
          nCtrl += 2;
        }
      }

      // Sample Catmull-Rom curve directly into samplePts (no allocation)
      const count = isClosed ? nCtrl : nCtrl - 1;
      for (let i = 0; i <= SEGS; i++) {
        const u = (i / SEGS) * count;
        const seg = Math.min(count - 1, Math.floor(u));
        const t = u - seg;
        const i1 = seg;
        const i2 = isClosed ? (seg + 1) % nCtrl : Math.min(nCtrl - 1, seg + 1);
        const i0 = isClosed ? (seg - 1 + nCtrl) % nCtrl : Math.max(0, i1 - 1);
        const i3 = isClosed ? (seg + 2) % nCtrl : Math.min(nCtrl - 1, i2 + 1);
        const p0 = ctrlPts[i0], p1 = ctrlPts[i1], p2 = ctrlPts[i2], p3 = ctrlPts[i3];
        const t2 = t * t, t3 = t2 * t;
        const out = samplePts[i];
        out.x = 0.5 * ((2 * p1.x) + (-p0.x + p2.x) * t + (2 * p0.x - 5 * p1.x + 4 * p2.x - p3.x) * t2 + (-p0.x + 3 * p1.x - 3 * p2.x + p3.x) * t3);
        out.y = 0.5 * ((2 * p1.y) + (-p0.y + p2.y) * t + (2 * p0.y - 5 * p1.y + 4 * p2.y - p3.y) * t2 + (-p0.y + 3 * p1.y - 3 * p2.y + p3.y) * t3);
        out.z = 0.5 * ((2 * p1.z) + (-p0.z + p2.z) * t + (2 * p0.z - 5 * p1.z + 4 * p2.z - p3.z) * t2 + (-p0.z + 3 * p1.z - 3 * p2.z + p3.z) * t3);
        if (out.y < 0.004) out.y = 0.004;
      }

      // Compute ribbon width/thickness & colour from stretch ratio
      const stretch = Math.max(1.0, straightLen / Math.max(0.05, restLen));
      const wScale = cfg.elastic ? Math.max(0.45, Math.pow(stretch, -0.35)) : 1.0;
      const tScale = cfg.elastic ? Math.max(0.40, Math.pow(stretch, -0.45)) : 1.0;
      const halfW = cfg.halfW * wScale;
      const halfT = cfg.halfT * tScale;

      if (cfg.elastic) {
        const lighten = Math.min(0.48, (stretch - 1.0) * 0.24);
        material.uniforms.c.value.copy(baseLin).lerp(paleLin, lighten);
      }

      // Parallel-transport frame along curve -> fill vertex positions & normals in-place
      for (let i = 0; i <= SEGS; i++) {
        const prevI = i > 0 ? i - 1 : (isClosed ? SEGS - 1 : 0);
        const nextI = i < SEGS ? i + 1 : (isClosed ? 1 : SEGS);
        tang.copy(samplePts[nextI]).sub(samplePts[prevI]);
        if (tang.lengthSq() < 1e-10) tang.set(0, 1, 0);
        else tang.normalize();

        if (i === 0) {
          tmpA.set(0, 1, 0);
          if (Math.abs(tang.dot(tmpA)) > 0.92) tmpA.set(1, 0, 0);
          bin.crossVectors(tang, tmpA).normalize();
          norm.crossVectors(bin, tang).normalize();
          prevT.copy(tang);
        } else {
          rotQ.setFromUnitVectors(prevT, tang);
          norm.applyQuaternion(rotQ).normalize();
          bin.crossVectors(tang, norm).normalize();
          prevT.copy(tang);
        }

        const c = samplePts[i];
        for (let j = 0; j <= RING; j++) {
          const sx = csX[j] * halfW, sy = csY[j] * halfT;
          const vIdx = (i * (RING + 1) + j) * 3;
          positions[vIdx] = c.x + bin.x * sx + norm.x * sy;
          positions[vIdx + 1] = c.y + bin.y * sx + norm.y * sy;
          positions[vIdx + 2] = c.z + bin.z * sx + norm.z * sy;
          const nx = bin.x * csX[j] / Math.max(0.001, halfW) + norm.x * csY[j] / Math.max(0.001, halfT);
          const ny = bin.y * csX[j] / Math.max(0.001, halfW) + norm.y * csY[j] / Math.max(0.001, halfT);
          const nz = bin.z * csX[j] / Math.max(0.001, halfW) + norm.z * csY[j] / Math.max(0.001, halfT);
          const nl = Math.hypot(nx, ny, nz) || 1;
          normals[vIdx] = nx / nl;
          normals[vIdx + 1] = ny / nl;
          normals[vIdx + 2] = nz / nl;
        }
      }
      geo.attributes.position.needsUpdate = true;
      geo.attributes.normal.needsUpdate = true;
      geo.computeBoundingSphere();
    }
  };
}

/* strap or cuff round a limb between two joints (with stitched border & Velcro D-ring) */
const cuff = (o, a, b, t, R, h, c) => {
  const s = o.side || 'R';
  const m = M(new THREE.CylinderGeometry(R, R * .93, h, 28, 1, true), c, .15, { tex: strapTex(), uvScale: 2, bump: 0.0005 });
  const rim = M(tor(R, .0055, 8, 28), c, .12);
  const r2 = M(tor(R * .93, .0055, 8, 28), c, .12);
  const tab = M(rbox(0.016, h * 0.72, 0.028, 0.004), 'dark', 0.15);
  const dRing = M(tor(0.012, 0.0025, 8, 16), 'steel', 0.85, { metal: 0.85 });
  const g = grp(m, at(rim, 0, h / 2, 0, 90), at(r2, 0, -h / 2, 0, 90), at(tab, R * 0.96, 0, 0), at(dRing, R + 0.004, 0, 0.016, 0, 90));
  return {
    g,
    up(rig) {
      const p = rig.joint(a + s), q = rig.joint(b + s);
      g.position.copy(p).lerp(q, t);
      g.quaternion.setFromUnitVectors(V(0, 1, 0), p.clone().sub(q).normalize());
    }
  };
};

/* a bar of length 1 stretched from a to b */
const _y = V(0, 1, 0);
function span(m, a, b) { const d = b.clone().sub(a), L = Math.max(.001, d.length()); m.position.copy(a).addScaledVector(d, .5); m.quaternion.setFromUnitVectors(_y, d.multiplyScalar(1 / L)); m.scale.set(1, L, 1); }

/* ---------- EQUIPMENT CATALOG ---------- */
export const PROPS = {
  dumbbell: o => {
    const kg = o.kg || 1, k = Math.cbrt(kg / 1), c = o.col || 'teal';
    const rHead = 0.030 * k, hHead = 0.042 * k;
    const headGeo = hexHead(rHead, hHead, 0.0045 * k);
    const rubOpts = { tex: rubberTex(), bump: 0.0004 };
    const wDecal = () => M(new THREE.CircleGeometry(rHead * 0.72, 20), 'white', 0.25, { tex: weightTex(kg), texAlpha: true, transparent: true, alpha: 0.96 });
    const collar = () => M(rcyl(0.016, 0.014, 0.003, 20), 'steel', 0.82, { metal: 0.8 });
    return held(grp(
      at(M(cyl(0.0125, 0.088, 24), 'steel', 0.78, { tex: knurlTex(), uvScale: 2, bump: 0.0006, metal: 0.75 }), 0, 0, 0, 0, 0, 90),
      at(M(cyl(0.013, 0.124, 20), 'steel', 0.85, { metal: 0.85 }), 0, 0, 0, 0, 0, 90),
      at(collar(), 0.052, 0, 0, 0, 0, 90),
      at(collar(), -0.052, 0, 0, 0, 0, 90),
      at(M(headGeo, c, 0.28, rubOpts), 0.074, 0, 0, 0, 0, 90),
      at(M(headGeo, c, 0.28, rubOpts), -0.074, 0, 0, 0, 0, 90),
      at(wDecal(), 0.074 + hHead / 2 + 0.0008, 0, 0, 0, 90, 0),
      at(wDecal(), -0.074 - hHead / 2 - 0.0008, 0, 0, 0, -90, 0)
    ), o);
  },

  wand: o => {
    const L = o.len || 1.0;
    const cap = () => grp(
      at(M(rcyl(0.0145, 0.032, 0.006, 20), 'dark', 0.25, { tex: rubberTex(), bump: 0.0004 }), 0, 0, 0, 0, 0, 90),
      at(M(tor(0.013, 0.002, 8, 20), 'teal', 0.3), -0.014, 0, 0, 0, 90)
    );
    return held(grp(
      at(M(cyl(0.012, L, 24), 'wood', 0.32, { tex: woodTex(), uvScale: 2, bump: 0.0003 }), 0, 0, 0, 0, 0, 90),
      at(cap(), L / 2, 0, 0),
      at(cap(), -L / 2, 0, 0, 0, 180)
    ), o);
  },

  softball: o => {
    const r = o.r || 0.033;
    const ds = makeDeformSphere(r, o.col || 'coral', 0.18, { tex: foamTex(false), uvScale: 2, bump: 0.0004, sheen: 0.25 }, 28, 20);
    ds.mesh.position.set(0, 0, -0.012);
    const g = grp(ds.mesh);
    const dVec = V(0, 0, 1);
    return held(g, o, (rig, opts, pose) => {
      const s = opts.hand || 'R';
      const curl = fingerCurl(pose, s);
      const squeeze = clamp((curl - 0.44) / 0.46, 0, 0.95);
      // Compress along palm-finger normal (Z) and slightly Y; bulge along X (out of palm)
      const sz = 1 - 0.2 * squeeze;
      const sy = 1 - 0.06 * squeeze;
      const sx = 1 + 0.12 * squeeze;
      ds.mesh.scale.set(sx, sy, sz);
      if (squeeze > 0.05) {
        _contacts[0].dir.copy(dVec);
        _contacts[0].depth = squeeze * r * 0.14;
        _contacts[0].spread = 0.35;
        _contacts[1].dir.set(0, 0, -1);
        _contacts[1].depth = squeeze * r * 0.12;
        _contacts[1].spread = 0.35;
        ds.deform(_contacts, 2);
      } else {
        ds.deform(_contacts, 0);
      }
    });
  },

  gripper: o => {
    // Contoured handles + flexing helical steel torsion spring at x = +0.056
    const knurlOpts = { tex: knurlTex(), uvScale: 1.5, bump: 0.0005, metal: 0.35 };
    const handleGeom = rcyl(0.0105, 0.092, 0.003, 20);
    const sleeveGeom = rcyl(0.0115, 0.014, 0.003, 20);
    const hPalm = grp(
      at(M(handleGeom, 'dark', 0.35, knurlOpts), 0, 0, 0, 0, 0, 90),
      at(M(sleeveGeom, 'teal', 0.4), 0.036, 0, 0, 0, 0, 90),
      at(M(sleeveGeom, 'teal', 0.4), -0.036, 0, 0, 0, 0, 90)
    );
    hPalm.position.set(0, 0, -0.018);

    const hFinger = grp(
      at(M(handleGeom, 'dark', 0.35, knurlOpts), -0.056, 0, 0, 0, 0, 90),
      at(M(sleeveGeom, 'teal', 0.4), -0.020, 0, 0, 0, 0, 90),
      at(M(sleeveGeom, 'teal', 0.4), -0.092, 0, 0, 0, 0, 90)
    );
    const pivot = grp(hFinger);
    pivot.position.set(0.056, 0, 0);

    // Parametric helical torsion spring mesh (64 segments x 8 radial)
    const SEGS = 64, RAD = 8;
    const spPos = new Float32Array((SEGS + 1) * (RAD + 1) * 3);
    const spNor = new Float32Array((SEGS + 1) * (RAD + 1) * 3);
    const spUv = new Float32Array((SEGS + 1) * (RAD + 1) * 2);
    const spIdx = [];
    for (let i = 0; i < SEGS; i++) for (let j = 0; j < RAD; j++) {
      const a = i * (RAD + 1) + j, b = (i + 1) * (RAD + 1) + j;
      spIdx.push(a, b, a + 1, b, b + 1, a + 1);
    }
    const spGeo = new THREE.BufferGeometry();
    spGeo.setAttribute('position', new THREE.BufferAttribute(spPos, 3));
    spGeo.setAttribute('normal', new THREE.BufferAttribute(spNor, 3));
    spGeo.setAttribute('uv', new THREE.BufferAttribute(spUv, 2));
    spGeo.setIndex(spIdx);
    const springMesh = new THREE.Mesh(spGeo, mat(COL.steel, 0.85, 1, { metal: 0.85 }));
    springMesh.frustumCulled = false;

    const g = grp(hPalm, pivot, springMesh);
    const pts = Array.from({ length: SEGS + 1 }, () => V());
    const tang = V(), norm = V(), bin = V(), tmp = V();

    return held(g, o, (rig, opts, pose) => {
      const s = opts.hand || 'R';
      const curl = fingerCurl(pose, s);
      const close = clamp((curl - 0.35) / 0.55, 0, 1);
      // Pivot mobile handle toward palm handle (from z=+0.022 to z=-0.002)
      const angle = THREE.MathUtils.lerp(0.62, 0.12, close);
      pivot.rotation.y = angle;
      hFinger.position.set(0, 0, 0);
      pivot.position.set(0.056, 0, -0.018);

      // Update helical spring coil connecting fixed handle (0.042, 0, -0.018) to mobile handle
      const cx = 0.072, cz = -0.018, rCoil = 0.013;
      const turns = 2.45 + close * 0.25;
      const endAng = Math.PI * 2 * turns - angle;
      const pEndX = 0.056 - 0.014 * Math.cos(angle);
      const pEndZ = -0.018 + 0.014 * Math.sin(angle);
      for (let i = 0; i <= SEGS; i++) {
        const u = i / SEGS;
        if (u < 0.14) {
          const t = u / 0.14;
          pts[i].set(0.042 + t * (cx - 0.042 + rCoil), -0.008, -0.018);
        } else if (u > 0.86) {
          const t = (u - 0.86) / 0.14;
          const sx = cx + Math.cos(endAng) * rCoil, sz = cz + Math.sin(endAng) * rCoil;
          pts[i].set(sx + t * (pEndX - sx), 0.008 * (1 - t), sz + t * (pEndZ - sz));
        } else {
          const t = (u - 0.14) / 0.72;
          const a = t * endAng;
          pts[i].set(cx + Math.cos(a) * rCoil, -0.008 + t * 0.016, cz + Math.sin(a) * rCoil);
        }
      }
      const rWire = 0.0026;
      for (let i = 0; i <= SEGS; i++) {
        const i0 = Math.max(0, i - 1), i1 = Math.min(SEGS, i + 1);
        tang.copy(pts[i1]).sub(pts[i0]).normalize();
        tmp.set(0, 1, 0);
        if (Math.abs(tang.dot(tmp)) > 0.9) tmp.set(0, 0, 1);
        bin.crossVectors(tang, tmp).normalize();
        norm.crossVectors(bin, tang).normalize();
        const p = pts[i];
        for (let j = 0; j <= RAD; j++) {
          const a = (j / RAD) * Math.PI * 2;
          const ca = Math.cos(a), sa = Math.sin(a);
          const idx = (i * (RAD + 1) + j) * 3;
          const nx = bin.x * ca + norm.x * sa, ny = bin.y * ca + norm.y * sa, nz = bin.z * ca + norm.z * sa;
          spPos[idx] = p.x + nx * rWire; spPos[idx + 1] = p.y + ny * rWire; spPos[idx + 2] = p.z + nz * rWire;
          spNor[idx] = nx; spNor[idx + 1] = ny; spNor[idx + 2] = nz;
        }
      }
      spGeo.attributes.position.needsUpdate = true;
      spGeo.attributes.normal.needsUpdate = true;
    });
  },

  putty: o => {
    const r = 0.030;
    const ds = makeDeformSphere(r, o.col || 'yellow', 0.24, { tex: rubberTex(), bump: 0.00025, sheen: 0.15 }, 28, 20);
    const g = grp(ds.mesh);
    const wTip1 = V(), wTip2 = V(), lMid = V(), lDir = V(), invQ = new THREE.Quaternion();
    const basisQ = new THREE.Quaternion(), upV = V(0, 1, 0);
    return held(g, o, (rig, opts, pose, p) => {
      const s = opts.hand || 'R';
      wTip1.copy(rig.tip(s, 1));
      wTip2.copy(rig.tip(s, 2));
      const d = wTip1.distanceTo(wTip2);
      // Transform pinch midpoint & axis into held group local space
      invQ.copy(g.quaternion).invert();
      lMid.copy(wTip1).add(wTip2).multiplyScalar(0.5).sub(p).applyQuaternion(invQ);
      lDir.copy(wTip1).sub(wTip2).applyQuaternion(invQ);
      if (lDir.lengthSq() > 1e-6) lDir.normalize(); else lDir.set(0, 1, 0);

      // Position putty between palm grip and fingertip pinch center
      ds.mesh.position.set(lMid.x * 0.65, lMid.y * 0.65, lMid.z * 0.65 - 0.004);
      const pinch = clamp((0.056 - d) / 0.036, 0, 0.92);
      const sAxis = 1 - 0.62 * pinch;
      const sRad = 1 / Math.sqrt(sAxis);
      basisQ.setFromUnitVectors(upV, lDir);
      ds.mesh.quaternion.copy(basisQ);
      ds.mesh.scale.set(sRad * 1.15, sAxis * 0.85, sRad * 0.95);
      if (pinch > 0.05) {
        _contacts[0].dir.set(0, 1, 0);
        _contacts[0].depth = pinch * r * 0.28;
        _contacts[0].spread = 0.35;
        _contacts[1].dir.set(0, -1, 0);
        _contacts[1].depth = pinch * r * 0.28;
        _contacts[1].spread = 0.35;
        ds.deform(_contacts, 2);
      } else {
        ds.deform(_contacts, 0);
      }
    });
  },

  kettlebell: o => {
    // Flat-bottomed cast-iron bell + teal collar band + U-handle, hanging straight down under gravity
    const bellPts = [
      new THREE.Vector2(0, -0.185),
      new THREE.Vector2(0.044, -0.185),
      new THREE.Vector2(0.052, -0.178),
      new THREE.Vector2(0.068, -0.155),
      new THREE.Vector2(0.073, -0.125),
      new THREE.Vector2(0.068, -0.095),
      new THREE.Vector2(0.050, -0.068),
      new THREE.Vector2(0.038, -0.058),
      new THREE.Vector2(0, -0.058)
    ];
    const bellGeo = new THREE.LatheGeometry([bellPts[0], ...new THREE.SplineCurve(bellPts.slice(1, -1)).getPoints(40), bellPts[bellPts.length - 1]], 56);
    const castOpts = { tex: rubberTex(), uvScale: 2, bump: 0.0006 };
    // Smooth arch handle centered around (0, 0, 0) along X
    const archCurve = new THREE.CatmullRomCurve3([
      V(-0.046, -0.066, 0),
      V(-0.054, -0.015, 0),
      V(-0.038, 0.004, 0),
      V(0, 0.006, 0),
      V(0.038, 0.004, 0),
      V(0.054, -0.015, 0),
      V(0.046, -0.066, 0)
    ]);
    const handleGeo = new THREE.TubeGeometry(archCurve, 28, 0.0115, 12, false);
    const g = grp(
      M(bellGeo, 'dark', 0.32, castOpts),
      at(M(tor(0.041, 0.004, 8, 28), o.col || 'teal', 0.4), 0, -0.061, 0, 90),
      M(handleGeo, 'dark', 0.48, castOpts)
    );
    const p = V(), x = V(), y = V(), z = V(), n = V(), upW = V(0, 1, 0), mat4 = new THREE.Matrix4();
    return {
      g,
      up(rig) {
        heldBasis(rig, o.hand || 'R', p, x, y, z, n);
        // Align handle bar with x, while bell body (-Y) hangs straight down under gravity
        y.copy(upW).addScaledVector(x, -upW.dot(x));
        if (y.lengthSq() < 1e-4) y.copy(n);
        y.normalize();
        z.crossVectors(x, y).normalize();
        g.position.copy(p);
        g.quaternion.setFromRotationMatrix(mat4.makeBasis(x, y, z));
      }
    };
  },

  ball: o => {
    const r = o.r || 0.325;
    const ds = makeDeformSphere(r, o.col || 'teal', 0.42, { tex: ballTex(true), uvScale: 1, bump: 0.0005, sheen: 0.25 }, 44, 30);
    const g = grp(ds.mesh);
    const f = fixed(g, o);
    const invQ = new THREE.Quaternion(), worldCenter = V();
    return {
      g,
      up(rig, opts, pose) {
        f.up(rig, opts, pose);
        g.updateMatrixWorld();
        worldCenter.copy(g.position);
        invQ.copy(g.quaternion).invert();
        let nC = 0;

        // Check body proxies pressing the ball
        const nProx = gatherBodyProxies(rig, true, true, true);
        let topPress = 0, backWallPress = 0;
        for (let i = 0; i < nProx && nC < 4; i++) {
          _tmpV.copy(_bodyProxies[i].p).sub(worldCenter);
          const d = _tmpV.length();
          const pen = r + _bodyProxies[i].r - d;
          if (pen > 0.002 && d > 0.01) {
            _tmpV2.copy(_tmpV).divideScalar(d);
            // Merge into existing contact if nearly same direction
            let merged = false;
            for (let k = 0; k < nC; k++) {
              if (_contacts[k].dir.dot(_tmpV2) > 0.72) {
                if (pen > _contacts[k].depth) _contacts[k].depth = pen;
                merged = true; break;
              }
            }
            if (!merged) {
              _contacts[nC].dir.copy(_tmpV2);
              _contacts[nC].depth = pen;
              _contacts[nC].spread = 0.18;
              nC++;
            }
            if (_tmpV2.y > 0.4) topPress = Math.max(topPress, pen);
            if (_tmpV2.z > 0.4 && worldCenter.y > r + 0.1) backWallPress = Math.max(backWallPress, pen);
          }
        }

        // Floor contact at y = 0 (direct penetration OR compression reaction from top load)
        const floorPen = Math.max(r - worldCenter.y, worldCenter.y <= r + 0.02 ? topPress * 0.72 : 0);
        if (floorPen > 0.002 && nC < 6) {
          _contacts[nC].dir.set(0, -1, 0);
          _contacts[nC].depth = floorPen;
          _contacts[nC].spread = 0.20;
          nC++;
        }

        // Wall contact reaction when pinned between body and wall (e.g. ball-wall-squat)
        if (backWallPress > 0.002 && nC < 6) {
          _contacts[nC].dir.set(0, 0, -1);
          _contacts[nC].depth = backWallPress * 0.82;
          _contacts[nC].spread = 0.20;
          nC++;
        }

        // Rotate world contact directions into ball's local space (so rolling balls squash at world contact)
        for (let k = 0; k < nC; k++) {
          _contacts[k].dir.applyQuaternion(invQ);
        }
        ds.deform(_contacts, nC);
      }
    };
  },

  smallball: o => {
    const r = o.r || 0.1;
    const ds = makeDeformSphere(r, o.col || 'coral', 0.28, { tex: rubberTex(), uvScale: 2, bump: 0.0005, sheen: 0.2 }, 32, 22);
    const g = grp(ds.mesh);
    const f = fixed(g, o);
    const invQ = new THREE.Quaternion(), worldCenter = V();
    return {
      g,
      up(rig, opts, pose) {
        f.up(rig, opts, pose);
        g.updateMatrixWorld();
        worldCenter.copy(g.position);
        invQ.copy(g.quaternion).invert();
        let nC = 0;
        // Check hands and knees (e.g. shoulder-ball-on-wall-circles, hip-adductor-squeeze)
        for (const s of 'RL') {
          const palm = rig.grip(s).palm;
          _tmpV.copy(palm).sub(worldCenter);
          const d = _tmpV.length();
          if (d < r + 0.036 && d > 0.005) {
            const pen = r + 0.036 - d;
            _contacts[nC].dir.copy(_tmpV).divideScalar(d).applyQuaternion(invQ);
            _contacts[nC].depth = pen;
            _contacts[nC].spread = 0.20;
            nC++;
            // If pressed from -Z toward wall (+Z), flatten the wall side too
            if (_tmpV.z < -0.02 && nC < 6) {
              _contacts[nC].dir.set(0, 0, 1).applyQuaternion(invQ);
              _contacts[nC].depth = pen * 0.90;
              _contacts[nC].spread = 0.20;
              nC++;
            }
          }
          // Medial knee / thigh squeeze
          const knee = rig.joint('tib' + s);
          _tmpV.copy(knee).sub(worldCenter);
          const dk = _tmpV.length();
          if (dk < r + 0.072 && dk > 0.005 && nC < 6) {
            _contacts[nC].dir.copy(_tmpV).divideScalar(dk).applyQuaternion(invQ);
            _contacts[nC].depth = (r + 0.072 - dk) * 0.90;
            _contacts[nC].spread = 0.20;
            nC++;
          }
        }
        ds.deform(_contacts, nC);
      }
    };
  },

  tennisball: o => {
    const r = o.r || 0.033;
    const ds = makeDeformSphere(r, [255, 255, 255], 0.08, { tex: tennisTex(), uvScale: 1, bump: 0.0007, sheen: 0.35 }, 28, 20);
    const g = grp(ds.mesh);
    const f = fixed(g, o);
    const invQ = new THREE.Quaternion(), worldCenter = V();
    return {
      g,
      up(rig, opts, pose) {
        f.up(rig, opts, pose);
        g.updateMatrixWorld();
        worldCenter.copy(g.position);
        invQ.copy(g.quaternion).invert();
        let nC = 0;
        let topLoad = 0;
        for (const s of 'RL') {
          _tmpV.copy(rig.sole(s)).sub(worldCenter);
          const d = _tmpV.length();
          if (d < r + 0.032 && d > 0.005) {
            const pen = (r + 0.032 - d) * 0.65;
            _contacts[nC].dir.copy(_tmpV).divideScalar(d).applyQuaternion(invQ);
            _contacts[nC].depth = pen;
            _contacts[nC].spread = 0.34;
            nC++;
            if (_tmpV.y > 0) topLoad = Math.max(topLoad, pen);
          }
        }
        const floorPen = Math.max(r - worldCenter.y, worldCenter.y <= r + 0.01 ? topLoad * 0.7 : 0);
        if (floorPen > 0.001 && nC < 6) {
          _contacts[nC].dir.set(0, -1, 0).applyQuaternion(invQ);
          _contacts[nC].depth = floorPen;
          _contacts[nC].spread = 0.34;
          nC++;
        }
        ds.deform(_contacts, nC);
      }
    };
  },

  bosu: o => {
    const domeGeo = new THREE.SphereGeometry(0.29, 44, 18, 0, Math.PI * 2, 0, Math.PI / 2);
    domeGeo.scale(1, 0.72, 1);
    const d = M(domeGeo, 'blue', 0.35, { tex: ballTex(true), uvScale: 1, bump: 0.0005 });
    d.position.set(0, 0.03, 0);
    const base = M(rcyl(0.31, 0.032, 0.006, 48), 'dark', 0.25, { tex: rubberTex(), bump: 0.0004 });
    base.position.set(0, 0.016, 0);
    const rim = M(tor(0.296, 0.009, 10, 48), 'dark', 0.25);
    rim.position.set(0, 0.03, 0); rim.rotation.x = Math.PI / 2;
    const g = grp(d, base, rim);
    const f = fixed(g, o);
    const dipper = makeSurfaceDip(d, 0.025, 0.0, 0.036, 0.32, 0.095);
    return {
      g,
      up(rig, opts, pose) {
        f.up(rig, opts, pose);
        const n = gatherBodyProxies(rig, false, true, false);
        dipper.apply(g, rig, _bodyProxies, n, (x, z) => {
          const r2 = x * x + z * z;
          if (r2 > 0.29 * 0.29) return null;
          return 0.03 + 0.72 * Math.sqrt(Math.max(0, 0.29 * 0.29 - r2));
        });
      }
    };
  },

  cushion: o => {
    const cGeo = new THREE.SphereGeometry(0.18, 36, 22);
    cGeo.scale(1, 0.2, 1);
    const d = M(cGeo, o.col || 'blue', 0.32, { tex: cushionTex(), uvScale: 1, bump: 0.0007 });
    d.position.set(0, 0.036, 0);
    const g = grp(d);
    const f = fixed(g, o);
    const dipper = makeSurfaceDip(d, 0.004, -0.032, 0.025, 0.35, 0.085);
    return {
      g,
      up(rig, opts, pose) {
        f.up(rig, opts, pose);
        const n = gatherBodyProxies(rig, false, true, false);
        dipper.apply(g, rig, _bodyProxies, n, (x, z) => {
          const r2 = x * x + z * z;
          if (r2 > 0.18 * 0.18) return null;
          return 0.036 + 0.2 * Math.sqrt(Math.max(0, 0.18 * 0.18 - r2));
        });
      }
    };
  },

  wobble: o => {
    const deck = grp(
      at(M(rcyl(0.20, 0.022, 0.005, 44), 'wood', 0.32, { tex: woodTex(), bump: 0.0003 }), 0, 0.025, 0),
      at(M(rcyl(0.175, 0.004, 0.002, 40), 'dark', 0.12, { tex: rubberTex(), bump: 0.0006 }), 0, 0.036, 0),
      at(M(tor(0.178, 0.0035, 8, 40), 'teal', 0.3), 0, 0.037, 0, 90),
      at(M(sph(0.088, 28), 'dark', 0.25, { tex: rubberTex(), bump: 0.0004 }), 0, 0, 0)
    );
    // Pivot around dome center at y = 0.045 (scale dome y = 0.51 -> touches y = 0 cleanly)
    deck.children[3].scale.y = 0.51;
    deck.position.set(0, 0.045, 0);
    const g = grp(deck);
    return {
      g,
      up(rig, opts, pose) {
        const q = o.name && pose?.obj && pose.obj[o.name], a = q || o.at || [0, 0, 0];
        g.position.set(a[0], a[1], a[2]);
        let rx = (a[3] ?? o.rx ?? 0) * D, ry = (a[4] ?? o.ry ?? 0) * D, rz = (a[5] ?? o.rz ?? 0) * D;
        if (Math.abs(rx) < 1e-4 && Math.abs(rz) < 1e-4) {
          // Fallback: infer tilt from right/left foot heights if no obj angles set
          const sR = rig.sole('R'), sL = rig.sole('L');
          const dx = sL.x - sR.x;
          if (Math.abs(dx) > 0.05) rz = clamp(Math.atan2(sL.y - sR.y, dx), -0.3, 0.3);
        }
        deck.rotation.set(rx, ry, rz);
      }
    };
  },

  foampad: o => {
    const pad = M(subRBox(0.42, 0.06, 0.36, 0.012, 22, 20), 'blue', 0.12, { tex: foamTex(false), uvScale: 2, bump: 0.0006 });
    pad.position.set(0, 0.03, 0);
    const g = grp(pad);
    const f = fixed(g, o);
    const dipper = makeSurfaceDip(pad, 0.01, -0.028, 0.026, 0.14, 0.095);
    return {
      g,
      up(rig, opts, pose) {
        f.up(rig, opts, pose);
        const n = gatherBodyProxies(rig, false, true, false);
        dipper.apply(g, rig, _bodyProxies, n, (x, z) => (Math.abs(x) <= 0.21 && Math.abs(z) <= 0.18) ? 0.06 : null);
      }
    };
  },

  roller: o => {
    const r = o.r || 0.075, len = o.len || 0.9;
    const rollMesh = M(rcyl(r, len, 0.008, 36), 'teal', 0.18, { tex: foamTex(true), uvScale: 2, bump: 0.0012 });
    const core = M(cyl(r * 0.44, len + 0.002, 20), 'dark', 0.12, { tex: rubberTex(), bump: 0.0004 });
    const spin = grp(
      at(rollMesh, 0, 0, 0, 0, 0, 90),
      at(core, 0, 0, 0, 0, 0, 90)
    );
    spin.position.set(0, r, 0);
    const g = grp(spin);
    const f = fixed(g, o);
    return {
      g,
      up(rig, opts, pose) {
        f.up(rig, opts, pose);
        // Stateless rolling rotation derived from thigh/trunk Z over the roller
        const zAvg = 0.5 * (rig.joint('femR').z + rig.joint('tibR').z);
        spin.rotation.x = (zAvg - g.position.z) / r;
      }
    };
  },

  mat: o => {
    const w = o.w || 0.75, len = o.len || 1.95;
    const m = M(subRBox(w, 0.014, len, 0.005, 22, 38), o.col || 'teal', 0.08, { tex: matTex(), uvScale: 3, bump: 0.0007, sheen: 0.15 });
    m.position.set(0, -0.007, 0);
    const g = grp(m);
    const f = fixed(g, o);
    const dipper = makeSurfaceDip(m, 0.001, -0.007, 0.008, 0, 0.11);
    return {
      g,
      up(rig, opts, pose) {
        f.up(rig, opts, pose);
        const n = gatherBodyProxies(rig, true, true, true);
        dipper.apply(g, rig, _bodyProxies, n, (x, z) => (Math.abs(x) <= w / 2 && Math.abs(z) <= len / 2) ? 0.003 : null);
      }
    };
  },

  step: o => {
    const h = o.h || 0.15, w = o.w || 0.72, d = o.d || 0.32;
    return fixed(grp(
      at(M(rbox(w, h - 0.014, d, 0.02), 'dark', 0.2, { tex: rubberTex(), bump: 0.0003 }), 0, (h - 0.014) / 2, 0),
      at(M(rbox(w - 0.022, 0.015, d - 0.022, 0.005), 'teal', 0.12, { tex: matTex(), uvScale: 3, bump: 0.0009 }), 0, h - 0.0075, 0)
    ), o);
  },

  chair: o => {
    const vinOpts = { tex: vinylTex(), uvScale: 2, bump: 0.0003, sheen: 0.15 };
    const chrOpts = { metal: 0.85 };
    const g = grp(
      at(M(rbox(0.44, 0.048, 0.42, 0.02), 'teal', 0.24, vinOpts), 0, 0.426, 0),
      at(M(rbox(0.42, 0.34, 0.032, 0.014), 'teal', 0.24, vinOpts), 0, 0.80, -0.215, -5)
    );
    for (const x of [-0.19, 0.19]) {
      g.add(
        at(M(cyl(0.013, 0.40, 16), 'steel', 0.85, chrOpts), x, 0.215, 0.18),
        at(M(cyl(0.013, 0.96, 16), 'steel', 0.85, chrOpts), x, 0.50, -0.20),
        at(M(rcyl(0.017, 0.026, 0.004, 16), 'dark', 0.2, { tex: rubberTex() }), x, 0.013, 0.18),
        at(M(rcyl(0.017, 0.026, 0.004, 16), 'dark', 0.2, { tex: rubberTex() }), x, 0.013, -0.20),
        at(M(rcyl(0.014, 0.012, 0.003, 14), 'dark', 0.2), x, 0.982, -0.20)
      );
    }
    return fixed(g, o);
  },

  stool: o => {
    const h = o.h || 0.45;
    const g = grp(
      at(M(rcyl(0.18, 0.062, 0.014, 36), 'teal', 0.25, { tex: vinylTex(), bump: 0.0003 }), 0, h - 0.031, 0),
      at(M(cyl(0.024, h - 0.08, 20), 'steel', 0.86, { metal: 0.85 }), 0, (h - 0.06) / 2, 0),
      at(M(cyl(0.032, 0.05, 20), 'dark', 0.3), 0, 0.04, 0)
    );
    for (let i = 0; i < 5; i++) {
      const a = i * 72 * D;
      g.add(
        at(M(rbox(0.03, 0.022, 0.24, 0.007), 'dark', 0.3), Math.sin(a) * 0.115, 0.032, Math.cos(a) * 0.115, 0, i * 72),
        at(M(rcyl(0.018, 0.024, 0.004, 14), 'dark', 0.25), Math.sin(a) * 0.21, 0.012, Math.cos(a) * 0.21, 0, i * 72, 90)
      );
    }
    return fixed(g, o);
  },

  plinth: o => {
    const h = o.h || 0.55, L = o.len || 1.95, W = o.w || 0.72;
    const g = grp(
      at(M(rbox(W, 0.075, L, 0.028), 'vinyl', 0.28, { tex: vinylTex(), uvScale: 3, bump: 0.0004 }), 0, h - 0.0375, 0),
      at(M(rbox(W - 0.06, 0.05, L - 0.1, 0.01), 'white', 0.32), 0, h - 0.1, 0)
    );
    for (const x of [-1, 1]) for (const z of [-1, 1]) {
      const px = x * (W / 2 - 0.08), pz = z * (L / 2 - 0.14);
      g.add(
        at(M(rbox(0.054, h - 0.13, 0.054, 0.01), 'white', 0.32), px, (h - 0.11) / 2, pz),
        at(M(rcyl(0.034, 0.022, 0.004, 16), 'dark', 0.2, { tex: rubberTex() }), px, 0.011, pz)
      );
    }
    for (const z of [-1, 1]) g.add(at(M(rbox(W - 0.16, 0.04, 0.04, 0.01), 'white', 0.32), 0, 0.14, z * (L / 2 - 0.14)));
    return fixed(g, o);
  },

  table: o => {
    const h = o.h || 0.72, W = o.w || 0.9, d = o.d || 0.5;
    const g = grp(
      at(M(rbox(W, 0.032, d, 0.01), 'wood', 0.30, { tex: woodTex(true), uvScale: 2, bump: 0.0003 }), 0, h - 0.016, 0)
    );
    for (const x of [-1, 1]) for (const z of [-1, 1]) {
      const px = x * (W / 2 - 0.05), pz = z * (d / 2 - 0.05);
      g.add(
        at(M(cyl(0.016, h - 0.045, 16), 'steel', 0.85, { metal: 0.85 }), px, (h - 0.015) / 2, pz),
        at(M(rcyl(0.020, 0.024, 0.004, 16), 'dark', 0.2, { tex: rubberTex() }), px, 0.012, pz)
      );
    }
    return fixed(g, o);
  },

  pillow: o => {
    const w = o.w || 0.5, h = o.h || 0.1, d = o.d || 0.32;
    const pGeo = new THREE.SphereGeometry(1, 32, 20);
    pGeo.scale(w / 2, h / 2, d / 2);
    const m = M(pGeo, 'white', 0.05, { tex: clothTex(false), uvScale: 3, bump: 0.0005, sheen: 0.25 });
    const seam = M(tor(1, 0.012, 8, 40), 'sand', 0.08);
    seam.rotation.x = Math.PI / 2;
    seam.scale.set(w / 2, d / 2, 1);
    const g = grp(m, seam);
    const f = fixed(g, o);
    const dipper = makeSurfaceDip(m, 0.005, -h * 0.45, h * 0.44, 0.22, 0.10);
    return {
      g,
      up(rig, opts, pose) {
        f.up(rig, opts, pose);
        const n = gatherBodyProxies(rig, false, false, true);
        dipper.apply(g, rig, _bodyProxies, n, (x, z) => {
          const k = 1 - (x * x) / ((w / 2) * (w / 2)) - (z * z) / ((d / 2) * (d / 2));
          return k > 0 ? (h / 2) * Math.sqrt(k) : null;
        });
      }
    };
  },

  bolster: o => {
    const r = o.r || 0.1, len = o.len || 0.6;
    const bGeo = rcyl(r, len, 0.014, 32);
    bGeo.rotateZ(Math.PI / 2);
    const m = M(bGeo, 'vinyl', 0.24, { tex: vinylTex(), uvScale: 2, bump: 0.0004 });
    const g = grp(m);
    const f = fixed(g, o);
    const dipper = makeSurfaceDip(m, 0.02, -r * 0.85, r * 0.28, 0.14, 0.09);
    return {
      g,
      up(rig, opts, pose) {
        f.up(rig, opts, pose);
        const n = gatherBodyProxies(rig, false, true, false);
        dipper.apply(g, rig, _bodyProxies, n, (x, z) => {
          if (Math.abs(x) > len / 2 || Math.abs(z) > r) return null;
          return Math.sqrt(Math.max(0, r * r - z * z));
        });
      }
    };
  },

  towelroll: o => {
    const r = o.r || 0.045, len = o.len || 0.34;
    const g = grp(at(M(rcyl(r, len, 0.005, 30), 'sand', 0.04, { tex: clothTex(true), uvScale: 2, bump: 0.0008, sheen: 0.25 }), 0, 0, 0, 0, 0, 90));
    for (const s of [-1, 1]) for (const k of [0.3, 0.55, 0.8]) {
      g.add(at(M(tor(r * k, 0.0025, 8, 28), 'white', 0.05), s * (len / 2), 0, 0, 0, 90));
    }
    return fixed(g, o);
  },

  flattowel: o => {
    const w = o.w || 0.3, d = o.d || 0.5;
    const geo = subRBox(w, 0.011, d, 0.0035, 22, 28);
    const m = M(geo, 'sand', 0.04, { tex: clothTex(true), uvScale: 1, bump: 0.0008, sheen: 0.25 });
    m.position.set(0, 0.0055, 0);
    const g = grp(m);
    const f = fixed(g, o);
    const posAttr = geo.getAttribute('position');
    const norAttr = geo.getAttribute('normal');
    const restPos = new Float32Array(posAttr.array);
    const restNor = new Float32Array(norAttr.array);
    const nVerts = posAttr.count;
    const invMat = new THREE.Matrix4(), lFoot = V(), lToe = V();

    return {
      g,
      up(rig, opts, pose) {
        f.up(rig, opts, pose);
        g.updateMatrixWorld();
        invMat.copy(g.matrixWorld).invert();

        // Check foot/toe scrunch over the towel
        let scrunch = 0, fx = 0, fz = 0;
        for (const s of 'RL') {
          lFoot.copy(rig.sole(s)).applyMatrix4(invMat);
          if (Math.abs(lFoot.x) < w * 0.65 && Math.abs(lFoot.z) < d * 0.65 && lFoot.y < 0.06) {
            const toeDeg = Math.min(pose?.['toe' + s] ?? 0, pose?.['hal' + s] ?? 0);
            const c = clamp(-toeDeg / 38, 0, 1);
            if (c > scrunch) {
              scrunch = c;
              fx = lFoot.x;
              lToe.copy(rig.at('foot' + s, rig.J('toe1' + s))).applyMatrix4(invMat);
              fz = lToe.z;
            }
          }
        }
        // Also check head resting on folded towel (neck-deep-flexor-nod)
        const headL = _tmpV.copy(rig.at('head', rig.J('head'))).applyMatrix4(invMat);
        const headDip = (Math.abs(headL.x) < w * 0.6 && Math.abs(headL.z) < d * 0.6 && headL.y < 0.14)
          ? clamp((0.125 - headL.y) * 0.4, 0, 0.005) : 0;

        const pArr = posAttr.array;
        if (scrunch < 0.02 && headDip < 0.0005) {
          pArr.set(restPos);
          norAttr.array.set(restNor);
          posAttr.needsUpdate = true;
          norAttr.needsUpdate = true;
          return;
        }

        for (let i = 0; i < nVerts; i++) {
          const i3 = i * 3;
          const rx = restPos[i3], ry = restPos[i3 + 1], rz = restPos[i3 + 2];
          let nx = rx, ny = ry, nz = rz;
          if (scrunch >= 0.02) {
            // Bunch forward half of towel toward the foot/toes with accordion cloth folds
            const frontMask = smoothstep(fz - 0.12, fz + 0.16, rz);
            const xEnv = Math.exp(-Math.pow((rx - fx) / (w * 0.55), 2));
            const amp = scrunch * frontMask * xEnv;
            const foldWave = Math.sin((rz - fz) * 72 + scrunch * 3.2) * 0.5 + 0.5;
            nz -= amp * 0.068 * (0.4 + 0.6 * smoothstep(fz - 0.04, d * 0.5, rz));
            nx += (fx - rx) * amp * 0.12;
            if (ry > -0.002) {
              ny += amp * (0.005 + 0.023 * Math.pow(foldWave, 1.3));
            } else {
              ny += amp * 0.008 * foldWave;
            }
          }
          if (headDip > 0.0005 && ry > 0) {
            const hd = Math.exp(-((rx - headL.x) ** 2 + (rz - headL.z) ** 2) / 0.012);
            ny = Math.max(-0.004, ny - headDip * hd);
          }
          pArr[i3] = nx; pArr[i3 + 1] = ny; pArr[i3 + 2] = nz;
        }
        posAttr.needsUpdate = true;
        geo.computeVertexNormals();
        norAttr.needsUpdate = true;
      }
    };
  },

  wall: o => {
    const w = o.w || 1.7, h = o.h || 2.15, al = o.alpha || 0.42;
    const g = grp(
      new THREE.Mesh(rbox(w, h, 0.05, 0.012), mat(COL.sand, 0.05, al)),
      at(M(rbox(w, 0.08, 0.062, 0.006), 'white', 0.15, { alpha: Math.min(1, al + 0.25) }), 0, -h / 2 + 0.04, 0)
    );
    return fixed(g, {
      ...o,
      at: [(o.at || [0, 0, 0])[0], h / 2 + ((o.at || [0, 0, 0])[1] || 0), (o.at || [0, 0, 0.5])[2] + (o.side === 'back' ? -0.025 : 0.025)]
    });
  },

  doorway: o => {
    const w = o.w || 0.95, g = grp();
    const wOpts = { tex: woodTex(), uvScale: 2, bump: 0.0003 };
    for (const x of [-1, 1]) {
      g.add(
        at(M(rbox(0.09, 2.1, 0.12, 0.01), 'wood', 0.25, wOpts), x * (w / 2 + 0.045), 1.05, 0),
        at(M(rbox(0.02, 2.1, 0.135, 0.005), 'sand', 0.2, wOpts), x * (w / 2 + 0.005), 1.05, 0)
      );
    }
    g.add(
      at(M(rbox(w + 0.18, 0.09, 0.12, 0.01), 'wood', 0.25, wOpts), 0, 2.14, 0),
      at(M(rbox(w + 0.02, 0.02, 0.135, 0.005), 'sand', 0.2, wOpts), 0, 2.10, 0)
    );
    return fixed(g, o);
  },

  /* finger ladder: board on a wall, one rung every 3.8 cm. Rung n sits at y=y0+n*.038 */
  fingerladder: o => {
    const n = o.n || 34, y0 = o.y0 || 0.75, H = n * 0.038;
    const wOpts = { tex: woodTex(), uvScale: 2, bump: 0.0003 };
    const g = grp(at(M(rbox(0.13, H + 0.06, 0.018, 0.006), 'wood', 0.3, wOpts), 0, y0 + H / 2, 0));
    for (let i = 0; i <= n; i++) {
      g.add(at(M(rbox(0.1, 0.009, 0.032, 0.004), i % 5 ? 'sand' : 'teal', 0.3, wOpts), 0, y0 + i * 0.038, -0.022));
    }
    return fixed(g, o);
  },

  shoulderwheel: o => {
    const g = grp(
      at(M(tor(0.4, 0.014, 14, 48), 'steel', 0.85, { metal: 0.85 })),
      at(M(rcyl(0.048, 0.06, 0.006, 24), 'dark', 0.4), 0, 0, 0, 90),
      at(M(cyl(0.018, 0.08, 16), 'steel', 0.85, { metal: 0.85 }), 0, 0, 0, 90)
    );
    for (let i = 0; i < 4; i++) g.add(at(M(cyl(0.007, 0.8, 12), 'steel', 0.85, { metal: 0.85 }), 0, 0, 0, 0, 0, i * 45));
    g.add(
      at(M(rcyl(0.015, 0.12, 0.005, 18), 'wood', 0.3, { tex: woodTex(), bump: 0.0003 }), 0, -0.4, -0.06, 90),
      at(M(rcyl(0.018, 0.018, 0.004, 16), 'dark', 0.25), 0, -0.4, -0.115, 90)
    );
    return fixed(g, o);
  },

  pegboard: o => {
    const g = grp(at(M(rbox(0.34, 0.026, 0.24, 0.008), 'wood', 0.3, { tex: woodTex(true), bump: 0.0003 }), 0, 0.013, 0));
    for (let i = 0; i < 5; i++) for (let j = 0; j < 3; j++) {
      const px = -0.12 + i * 0.06, pz = -0.07 + j * 0.07;
      g.add(
        at(M(cyl(0.011, 0.004, 14), 'dark', 0.15), px, 0.027, pz),
        at(M(rcyl(0.0085, 0.052, 0.003, 14), ['coral', 'teal', 'yellow'][j], 0.32), px, 0.048, pz)
      );
    }
    return fixed(g, o);
  },

  cones: o => {
    const g = grp();
    (o.list || [[0, 0]]).forEach(([x, z]) => {
      g.add(
        at(M(rbox(0.15, 0.014, 0.15, 0.004), 'dark', 0.25, { tex: rubberTex() }), x, 0.007, z),
        at(M(cyl(0.068, 0.175, 28, 0.014), 'coral', 0.28), x, 0.095, z),
        at(M(cyl(0.046, 0.036, 28, 0.035), 'white', 0.3), x, 0.10, z),
        at(M(sph(0.014, 16), 'coral', 0.28), x, 0.182, z)
      );
    });
    return fixed(g, o);
  },

  tape: o => fixed(grp(at(M(rbox(0.048, 0.003, o.len || 2.4, 0.001), 'yellow', 0.12, { tex: strapTex(), uvScale: 4 }), 0, 0.0015, 0)), o),

  bars: o => {
    const g = grp(), w = o.w || 0.62, L = o.len || 2.2, h = o.h || 0.88;
    const chr = { metal: 0.85 };
    for (const x of [-1, 1]) {
      g.add(
        at(M(cyl(0.019, L, 20), 'steel', 0.86, chr), x * w / 2, h, 0, 90),
        at(M(rcyl(0.022, 0.026, 0.005, 16), 'dark', 0.2, { tex: rubberTex() }), x * w / 2, h, L / 2, 90),
        at(M(rcyl(0.022, 0.026, 0.005, 16), 'dark', 0.2, { tex: rubberTex() }), x * w / 2, h, -L / 2, 90)
      );
      for (const z of [-0.45, 0.45]) {
        g.add(
          at(M(cyl(0.017, h, 18), 'steel', 0.85, chr), x * w / 2, h / 2, z * L),
          at(M(rcyl(0.038, 0.014, 0.004, 18), 'dark', 0.25, { tex: rubberTex() }), x * w / 2, 0.007, z * L)
        );
      }
    }
    return fixed(g, o);
  },

  walker: o => {
    const g = grp(), w = 0.52, h = o.h || 0.84;
    const chr = { metal: 0.85 }, rub = { tex: rubberTex(), bump: 0.0004 };
    for (const x of [-1, 1]) {
      g.add(
        at(M(cyl(0.013, h - 0.02, 16), 'steel', 0.85, chr), x * w / 2, h / 2 + 0.01, 0.2, 4),
        at(M(cyl(0.013, h - 0.02, 16), 'steel', 0.85, chr), x * w / 2, h / 2 + 0.01, -0.18, -4),
        at(M(rcyl(0.019, 0.42, 0.008, 18), 'dark', 0.22, rub), x * w / 2, h, 0, 90),
        at(M(rcyl(0.015, 0.36, 0.003, 14), 'steel', 0.85, chr), x * w / 2, h * 0.65, 0.01, 90),
        at(M(rcyl(0.021, 0.034, 0.005, 16), 'dark', 0.2, rub), x * w / 2, 0.017, 0.225),
        at(M(rcyl(0.021, 0.034, 0.005, 16), 'dark', 0.2, rub), x * w / 2, 0.017, -0.205)
      );
    }
    g.add(
      at(M(cyl(0.012, w, 16), 'steel', 0.85, chr), 0, h * 0.55, 0.2, 0, 0, 90),
      at(M(cyl(0.012, w, 16), 'steel', 0.85, chr), 0, h * 0.82, 0.215, 0, 0, 90)
    );
    return fixed(g, o);
  },

  crutch: o => {
    const s = o.side || 'R';
    const chr = { metal: 0.85 }, rub = { tex: rubberTex(), bump: 0.0004 };
    const cuffGeo = new THREE.CylinderGeometry(0.052, 0.050, 0.055, 22, 1, true, Math.PI * 0.28, Math.PI * 1.44);
    const g = grp(
      at(M(cyl(0.011, 0.90, 16), 'steel', 0.85, chr), 0, -0.44, 0),
      at(M(rcyl(0.015, 0.12, 0.005, 16), 'dark', 0.22, rub), 0, 0, 0.03, 90),
      at(M(rcyl(0.021, 0.044, 0.006, 18), 'dark', 0.2, rub), 0, -0.89, 0),
      at(M(cuffGeo, 'dark', 0.3), 0, 0.24, -0.01),
      at(M(tor(0.051, 0.005, 8, 20, Math.PI * 1.44), 'teal', 0.3), 0, 0.267, -0.01, 90, 0, 50),
      at(M(cyl(0.010, 0.25, 14), 'steel', 0.85, chr), 0, 0.12, -0.022)
    );
    return { g, up(rig) { g.position.copy(rig.grip(s).p); } };
  },

  cuffweight: o => cuff(o, 'tib', 'tal', 0.86, 0.052, 0.095, o.col || 'dark'),
  armcuff: o => cuff(o, 'ulna', 'hand', 0.86, 0.036, 0.07, o.col || 'dark'),

  /* resistance band through two or more points; loop:true closes it. Points: see anchor() */
  band: o => {
    const scale = (o.r || 0.0055) / 0.0055;
    return ribbonProp(o, {
      col: 'coral',
      halfW: 0.024 * scale,
      halfT: 0.0014 * scale,
      gloss: 0.42,
      alpha: 0.90,
      elastic: true,
      sheen: 0.35,
      translu: 0.45,
      tex: rubberTex(),
      uvRepeat: 4
    });
  },

  rope: o => ribbonProp(o, {
    col: 'sand',
    halfW: 0.005,
    halfT: 0.005,
    round: true,
    gloss: 0.08,
    sheen: 0.25,
    tex: ropeTex(),
    bump: 0.0009,
    uvRepeat: 12,
    handles: true,
    pulleyGrooves: true,
    noSag: true
  }),

  strap: o => ribbonProp(o, {
    col: 'blue',
    halfW: 0.017,
    halfT: 0.0018,
    gloss: 0.12,
    sheen: 0.2,
    tex: strapTex(),
    bump: 0.0005,
    uvRepeat: 8
  }),

  towel: o => ribbonProp(o, {
    col: 'sand',
    halfW: 0.042,
    halfT: 0.007,
    gloss: 0.04,
    sheen: 0.3,
    tex: clothTex(true),
    bump: 0.0008,
    uvRepeat: 4
  }),

  anchorpost: o => fixed(grp(
    at(M(rcyl(0.020, 1.90, 0.005, 22), 'steel', 0.85, { metal: 0.85 }), 0, 0.95, 0),
    at(M(rcyl(0.023, 0.022, 0.004, 18), 'dark', 0.25), 0, 1.90, 0),
    at(M(rcyl(0.16, 0.032, 0.008, 36), 'dark', 0.25, { tex: rubberTex() }), 0, 0.016, 0)
  ), o),

  pulley: o => {
    const h = o.h || 2.15;
    const chr = { metal: 0.85 };
    const g = grp(
      at(M(rbox(0.52, 0.04, 0.05, 0.01), 'steel', 0.8, chr), 0, h, 0),
      at(M(rbox(0.04, 0.06, 0.06, 0.006), 'dark', 0.3), -0.25, h, 0),
      at(M(rbox(0.04, 0.06, 0.06, 0.006), 'dark', 0.3), 0.25, h, 0)
    );
    const wheels = [];
    for (const x of [-1, 1]) {
      const px = x * 0.20, py = h - 0.075;
      // U-bracket clevis connecting bar to axle
      g.add(
        at(M(rbox(0.018, 0.075, 0.006, 0.002), 'steel', 0.85, chr), px, h - 0.038, 0.014),
        at(M(rbox(0.018, 0.075, 0.006, 0.002), 'steel', 0.85, chr), px, h - 0.038, -0.014),
        at(M(cyl(0.006, 0.036, 12), 'steel', 0.85, chr), px, py, 0, 90)
      );
      const w = grp(
        at(M(tor(0.042, 0.008, 10, 28), 'dark', 0.38), 0, 0, 0),
        at(M(cyl(0.036, 0.010, 24), 'teal', 0.35), 0, 0, 0, 90),
        at(M(rbox(0.068, 0.006, 0.014, 0.002), 'steel', 0.85, chr), 0, 0, 0),
        at(M(rbox(0.006, 0.068, 0.014, 0.002), 'steel', 0.85, chr), 0, 0, 0)
      );
      w.position.set(px, py, 0);
      g.add(w);
      wheels.push(w);
    }
    const f = fixed(g, o);
    const wPosR = V(), wPosL = V();
    return {
      g,
      up(rig, opts, pose) {
        f.up(rig, opts, pose);
        g.updateMatrixWorld();
        wPosR.set(-0.20, h - 0.075, 0).applyMatrix4(g.matrixWorld);
        wPosL.set(0.20, h - 0.075, 0).applyMatrix4(g.matrixWorld);
        const dR = rig.grip('R').p.distanceTo(wPosR);
        const dL = rig.grip('L').p.distanceTo(wPosL);
        const rot = (dL - dR) / 0.045;
        wheels[0].rotation.z = rot;
        wheels[1].rotation.z = rot;
      }
    };
  },

  bike: o => {
    const chr = { metal: 0.85 }, rub = { tex: rubberTex(), bump: 0.0004 };
    const vin = { tex: vinylTex(), bump: 0.0003 };
    const g = grp(
      // Base stabilizer tubes + dark rubber end caps
      at(M(rbox(0.42, 0.032, 0.05, 0.012), 'dark', 0.25, rub), 0, 0.016, 0.62),
      at(M(rbox(0.42, 0.032, 0.05, 0.012), 'dark', 0.25, rub), 0, 0.016, -0.30),
      at(M(rcyl(0.024, 0.028, 0.005, 16), 'dark', 0.2, rub), -0.21, 0.016, 0.62, 0, 0, 90),
      at(M(rcyl(0.024, 0.028, 0.005, 16), 'dark', 0.2, rub), 0.21, 0.016, 0.62, 0, 0, 90),
      at(M(rcyl(0.024, 0.028, 0.005, 16), 'dark', 0.2, rub), -0.21, 0.016, -0.30, 0, 0, 90),
      at(M(rcyl(0.024, 0.028, 0.005, 16), 'dark', 0.2, rub), 0.21, 0.016, -0.30, 0, 0, 90),
      // Main frame spine + seat post + contoured clinic saddle
      at(M(rbox(0.052, 0.052, 0.94, 0.015), 'steel', 0.8, chr), 0, 0.085, 0.16),
      at(M(rbox(0.050, 0.62, 0.050, 0.015), 'steel', 0.8, chr), 0, 0.40, -0.14, -14),
      at(M(rbox(0.20, 0.06, 0.26, 0.028), 'dark', 0.2, vin), 0, 0.74, -0.22),
      // Front stem + split fork flanking the flywheel + handlebars + console
      at(M(rbox(0.050, 0.62, 0.050, 0.014), 'steel', 0.8, chr), 0, 0.74, 0.48, -8),
      at(M(rbox(0.018, 0.36, 0.034, 0.006), 'steel', 0.8, chr), -0.042, 0.46, 0.48, 10),
      at(M(rbox(0.018, 0.36, 0.034, 0.006), 'steel', 0.8, chr), 0.042, 0.46, 0.48, 10),
      at(M(rcyl(0.015, 0.44, 0.005, 18), 'dark', 0.25, rub), 0, 1.06, 0.42, 0, 0, 90),
      at(M(rbox(0.14, 0.08, 0.035, 0.008), 'dark', 0.35), 0, 1.08, 0.46, -28),
      // Belt guard linking crank (z=0.10) to flywheel (z=0.45)
      at(M(rbox(0.036, 0.13, 0.38, 0.016), 'dark', 0.3), 0, 0.30, 0.27),
      at(M(rcyl(0.075, 0.040, 0.008, 28), 'dark', 0.3), 0, 0.30, 0.10, 0, 0, 90)
    );

    // Proper flywheel at (0, 0.30, 0.45) with weighted steel outer rim, teal spoked disc, hub nut
    const flywheel = grp(
      at(M(tor(0.135, 0.018, 12, 36), 'steel', 0.86, chr), 0, 0, 0, 0, 90),
      at(M(rcyl(0.124, 0.026, 0.005, 32), 'teal', 0.35), 0, 0, 0, 0, 0, 90),
      at(M(rbox(0.032, 0.23, 0.020, 0.004), 'steel', 0.85, chr), 0, 0, 0),
      at(M(rbox(0.032, 0.020, 0.23, 0.004), 'steel', 0.85, chr), 0, 0, 0),
      at(M(rcyl(0.026, 0.068, 0.004, 18), 'steel', 0.88, chr), 0, 0, 0, 0, 0, 90)
    );
    flywheel.position.set(0, 0.30, 0.45);
    g.add(flywheel);

    // Cranks + level-keeping pedals centered at (0, 0.30, 0.10) directly under the feet
    const cr = grp();
    const pedals = [];
    for (const s of [-1, 1]) {
      cr.add(at(M(rbox(0.018, 0.185, 0.028, 0.006), 'steel', 0.82, chr), s * 0.072, -0.085 * s, 0));
      const pd = grp(
        at(M(rbox(0.095, 0.022, 0.084, 0.006), 'dark', 0.25, rub), 0, 0, 0),
        at(M(tor(0.044, 0.005, 8, 18, Math.PI), 'teal', 0.3), 0, 0.006, 0, 0, 90)
      );
      pd.position.set(s * 0.12, -0.17 * s, 0);
      cr.add(pd);
      pedals.push(pd);
    }
    cr.position.set(0, 0.30, 0.10);
    g.add(cr);

    const f = fixed(g, o);
    return {
      g,
      up(r, q, p) {
        f.up(r, q, p);
        const rad = ((p?.obj?.crank?.[0]) || 0) * D;
        cr.rotation.x = rad;
        pedals[0].rotation.x = -rad;
        pedals[1].rotation.x = -rad;
        flywheel.rotation.x = rad * 3.2;
      }
    };
  },

  spirometer: o => {
    const g = grp(
      at(M(rbox(0.132, 0.155, 0.068, 0.012), [205, 226, 230], 0.55, { alpha: 0.45, depthWrite: false }), 0, 0, 0),
      at(M(rbox(0.140, 0.020, 0.076, 0.008), 'teal', 0.35), 0, -0.082, 0),
      at(M(rbox(0.140, 0.018, 0.076, 0.008), 'teal', 0.35), 0, 0.082, 0),
      at(M(new THREE.PlaneGeometry(0.125, 0.145), 'white', 0.3, { tex: spiroScaleTex(), texAlpha: true, transparent: true, alpha: 0.95, depthWrite: false }), 0, 0, 0.036)
    );
    const balls = [];
    for (let i = 0; i < 3; i++) {
      const cx = -0.041 + i * 0.041;
      g.add(
        at(new THREE.Mesh(cyl(0.017, 0.135, 22), mat([190, 220, 228], 0.72, 0.32)), cx, 0, 0.008),
        at(M(tor(0.017, 0.002, 8, 22), 'teal', 0.4), cx, 0.066, 0.008, 90)
      );
      const m = M(sph(0.0145, 20), ['blue', 'yellow', 'coral'][i], 0.45);
      balls.push(m);
      g.add(m);
    }

    // Flexible corrugated breathing tube from base port to patient's mouth
    const SEGS = 28, RAD = 10;
    const tPos = new Float32Array((SEGS + 1) * (RAD + 1) * 3);
    const tNor = new Float32Array((SEGS + 1) * (RAD + 1) * 3);
    const tUv = new Float32Array((SEGS + 1) * (RAD + 1) * 2);
    const tIdx = [];
    for (let i = 0; i < SEGS; i++) for (let j = 0; j < RAD; j++) {
      const a = i * (RAD + 1) + j, b = (i + 1) * (RAD + 1) + j;
      tIdx.push(a, b, a + 1, b, b + 1, a + 1);
    }
    const tGeo = new THREE.BufferGeometry();
    tGeo.setAttribute('position', new THREE.BufferAttribute(tPos, 3));
    tGeo.setAttribute('normal', new THREE.BufferAttribute(tNor, 3));
    tGeo.setAttribute('uv', new THREE.BufferAttribute(tUv, 2));
    tGeo.setIndex(tIdx);
    const tubeMesh = new THREE.Mesh(tGeo, mat(COL.teal, 0.35, 0.88, { tex: matTex(), uvScale: 2, bump: 0.001 }));
    tubeMesh.frustumCulled = false;
    const mouthpiece = M(rcyl(0.011, 0.036, 0.003, 14), 'white', 0.4);
    g.add(tubeMesh, mouthpiece);

    const f = fixed(g, o);
    const invM = new THREE.Matrix4(), mouthL = V(), jawOff = V(), cPts = Array.from({ length: 4 }, () => V());
    const sPts = Array.from({ length: SEGS + 1 }, () => V()), tang = V(), norm = V(), bin = V(), tmp = V();

    return {
      g,
      up(r, q, p) {
        f.up(r, q, p);
        const puff = p?.puff || 0;
        balls.forEach((m, i) => m.position.set(-0.041 + i * 0.041, -0.052 + 0.102 * clamp(puff * 3 - i, 0, 1), 0.008));

        g.updateMatrixWorld();
        invM.copy(g.matrixWorld).invert();
        jawOff.copy(r.J('jaw')).add(tmp.set(0, 0.01, 0.065));
        mouthL.copy(r.at('jaw', jawOff)).applyMatrix4(invM);
        cPts[0].set(-0.068, -0.082, 0.01);
        cPts[1].set(-0.105, -0.03, -0.05);
        cPts[2].set(mouthL.x - 0.03, mouthL.y - 0.04, mouthL.z + 0.06);
        cPts[3].copy(mouthL);

        mouthpiece.position.copy(mouthL);
        mouthpiece.rotation.set(Math.PI / 2, 0, 0);

        for (let i = 0; i <= SEGS; i++) {
          const t = i / SEGS, u = 1 - t;
          sPts[i].set(
            u * u * u * cPts[0].x + 3 * u * u * t * cPts[1].x + 3 * u * t * t * cPts[2].x + t * t * t * cPts[3].x,
            u * u * u * cPts[0].y + 3 * u * u * t * cPts[1].y + 3 * u * t * t * cPts[2].y + t * t * t * cPts[3].y,
            u * u * u * cPts[0].z + 3 * u * u * t * cPts[1].z + 3 * u * t * t * cPts[2].z + t * t * t * cPts[3].z
          );
        }
        for (let i = 0; i <= SEGS; i++) {
          const i0 = Math.max(0, i - 1), i1 = Math.min(SEGS, i + 1);
          tang.copy(sPts[i1]).sub(sPts[i0]).normalize();
          tmp.set(0, 1, 0);
          if (Math.abs(tang.dot(tmp)) > 0.9) tmp.set(1, 0, 0);
          bin.crossVectors(tang, tmp).normalize();
          norm.crossVectors(bin, tang).normalize();
          const rad = 0.009 + 0.0018 * Math.sin(i * 2.2);
          const pt = sPts[i];
          for (let j = 0; j <= RAD; j++) {
            const a = (j / RAD) * Math.PI * 2;
            const ca = Math.cos(a), sa = Math.sin(a);
            const idx = (i * (RAD + 1) + j) * 3;
            const nx = bin.x * ca + norm.x * sa, ny = bin.y * ca + norm.y * sa, nz = bin.z * ca + norm.z * sa;
            tPos[idx] = pt.x + nx * rad; tPos[idx + 1] = pt.y + ny * rad; tPos[idx + 2] = pt.z + nz * rad;
            tNor[idx] = nx; tNor[idx + 1] = ny; tNor[idx + 2] = nz;
          }
        }
        tGeo.attributes.position.needsUpdate = true;
        tGeo.attributes.normal.needsUpdate = true;
      }
    };
  },

  /* ---- treatment room ---- */
  /* knee machine: two frames that hinge beside the knee, cloth slings, a foot plate, and a carriage that runs on rails */
  cpm: o => {
    const s = o.side || 'R', y0 = o.y || 0, w = .112, bars = [], g = grp();
    const bar = (r, c, gl = .8) => { const m = M(cyl(r, 1, 18), c, gl, c === 'steel' ? { metal: .8 } : null); g.add(m); bars.push(m); return m; };
    const S2 = [-1, 1];
    const thigh = S2.map(() => bar(.010, 'steel')), shin = S2.map(() => bar(.010, 'steel')), post = S2.map(() => bar(.009, 'steel')), rail = S2.map(() => bar(.012, 'steel'));
    const hinge = S2.map(() => { const m = M(rcyl(.030, .022, .005, 32), 'teal', .5); g.add(m); return m; });
    const foot = S2.map(() => { const m = M(rcyl(.017, .026, .004, 24), 'dark', .3); g.add(m); return m; });
    const sling = (R, L) => { const m = M(new THREE.CylinderGeometry(R, R * .9, L, 30, 1, true, -Math.PI / 2, Math.PI), 'white', .08, { tex: clothTex(false), uvScale: 2, bump: .0004, sheen: .2 }); g.add(m); return m; };
    const sl = [sling(w - .004, .20), sling(w - .010, .20)];
    const plate = M(rbox(.115, .014, .27, .006), 'white', .3), strapB = M(tor(.055, .006, 10, 30), 'blue', .15, { tex: strapTex() });
    strapB.scale.set(1, .95, 1.6);
    const base = M(rbox(.30, .045, .16, .016), 'white', .4), motor = M(rbox(.13, .085, .20, .02), 'white', .4), lamp = M(rbox(.05, .004, .09, .001), 'teal', .5);
    g.add(plate, base, motor, lamp);
    return {
      g,
      up(rig) {
        const H = rig.joint('fem' + s), K = rig.joint('tib' + s), A = rig.joint('tal' + s), x = K.x, r = y0 + .03, z0 = H.z + .16, z1 = H.z + 1.02;
        const u = K.clone().sub(H).setX(0).normalize(), d = A.clone().sub(K).setX(0).normalize(), dn = (q) => V(0, -q.z, q.y).multiplyScalar(q.z > 0 ? 1 : -1);
        const T0 = V(x, y0 + .075, z0), Kc = V(x, K.y, K.z), Ac = V(x, A.y, A.z).addScaledVector(d, -.02);
        S2.forEach((q, i) => {
          const off = V(q * w, 0, 0), e = m => m.clone().add(off);
          span(thigh[i], e(T0), e(Kc)); span(shin[i], e(Kc), e(Ac)); span(post[i], e(Ac), e(V(x, r, Ac.z))); span(rail[i], V(x + q * w, r, z0 - .05), V(x + q * w, r, z1));
          hinge[i].position.copy(e(Kc)).x += q * .008; hinge[i].rotation.z = Math.PI / 2;
          foot[i].position.set(x + q * w, r, Ac.z); foot[i].rotation.z = Math.PI / 2;
        });
        [[H, K, u, .60], [K, A, d, .50]].forEach(([a, b, dir, t], i) => {
          const m = sl[i], n = dn(dir), X = V().crossVectors(dir, n);
          m.quaternion.setFromRotationMatrix(new THREE.Matrix4().makeBasis(X, dir, V().crossVectors(X, dir)));
          m.position.set(x, 0, 0).add(V(0, a.y + (b.y - a.y) * t, a.z + (b.z - a.z) * t)).addScaledVector(n, i ? -.034 : -.012);
        });
        const f = rig.b[rig.ix['foot' + s]], J = rig.J('tal' + s);
        plate.quaternion.copy(f.q); plate.position.copy(rig.at('foot' + s, V(J.x, -.003, .030)));
        base.position.set(x, y0 + .0225, z0 - .06); motor.position.set(x, y0 + .066, z1 + .03); lamp.position.set(x, y0 + .110, z1 + .03);
      }
    };
  },
  /* traction: straps from the belts to a bar, and a rope to the pulling unit; pose.obj.pull is 0 slack to 1 pulling */
  traction: o => {
    const y0 = o.y || 0, neck = o.kind === 'neck', g = grp(), sgn = neck ? -1 : 1, zU = neck ? -1.36 : 1.22;
    const tape = c => { const m = M(rbox(.026, 1, .004, .0015), c, .12, { tex: strapTex() }); g.add(m); return m; };
    const st = [-1, 1].map(() => tape('blue')), st2 = [-1, 1].map(() => tape('blue')), barM = at(M(rcyl(.008, neck ? .25 : .42, .003, 18), 'steel', .8, { metal: .8 }), 0, 0, 0, 0, 0, 90), hold = new THREE.Group(); hold.add(barM); g.add(hold);
    const ropeM = [0, 1].map(() => { const m = M(cyl(.0032, 1, 12), 'dark', .2); g.add(m); return m; });
    const hU = y0 + (neck ? .34 : .30), unit = grp(
      at(M(rbox(.40, .05, .34, .02), 'dark', .3), 0, .03, 0), at(M(rbox(.10, hU - .12, .09, .02), 'white', .4), 0, (hU - .12) / 2 + .04, 0),
      at(M(rbox(.26, .20, .17, .03), 'white', .45), 0, hU, 0), at(M(rbox(.17, .10, .006, .002), 'dark', .6), 0, hU + .02, sgn * -.0 + .087 * sgn), at(M(rbox(.07, .016, .008, .003), 'teal', .5), 0, hU - .06, .087 * sgn),
      at(M(rcyl(.024, .020, .005, 24), 'steel', .8, { metal: .8 }), 0, hU - .02, -.092 * sgn, 0, 0, 90));
    unit.position.set(0, 0, zU); g.add(unit);
    const out = V(0, hU - .02, zU - .10 * sgn);
    return {
      g,
      up(rig, _, pose) {
        const k = pose?.obj?.pull?.[0] ?? 0;
        const bar = neck ? V(0, y0 + .185 + .018 * k, -1.07 - .012 * k) : V(0, y0 + .165 + .03 * k, .74 + .018 * k);
        hold.position.copy(bar);
        [-1, 1].forEach((q, i) => {
          const e = bar.clone().add(V(q * (neck ? .10 : .185), 0, 0));
          if (neck) { span(st[i], rig.at('head', V(q * .060, 1.508, .030)), e); span(st2[i], rig.at('head', V(q * .056, 1.532, -.058)), e); }
          else { span(st[i], rig.at('pelvis', V(q * .172, .985, .010)), e); span(st2[i], rig.at('T10', V(q * .150, 1.160, .005)), V(q * .20, y0 + .02, -.93)); }
        });
        const mid = bar.clone().lerp(out, .5); mid.y -= .035 * (1 - k); span(ropeM[0], bar, mid); span(ropeM[1], mid, out);
      }
    };
  },
  /* wax bath: a warm box with a rim; the wax hides what is dipped */
  waxbath: o => {
    const w = .26, d = .34, h = .20, t = .016, g = grp(
      at(M(rbox(w - .02, h - .03, d - .02, .02), 'white', .5), 0, (h - .03) / 2, 0), at(M(rbox(w - 2 * t, .004, d - 2 * t, .002), [250, 236, 200], .9), 0, h - .022, 0),
      at(M(rbox(.06, .03, .006, .002), 'dark', .6), 0, .07, d / 2 - .008), at(M(rbox(.012, .012, .008, .003), 'teal', .5), .05, .07, d / 2 - .008));
    for (const q of [-1, 1]) g.add(at(M(rbox(t, .05, d, .006), 'white', .5), q * (w - t) / 2, h - .02, 0), at(M(rbox(w, .05, t, .006), 'white', .5), 0, h - .02, q * (d - t) / 2));
    const st = grp(at(M(rbox(.34, .03, .42, .01), 'white', .4), 0, -.015, 0)); for (const x of [-1, 1]) for (const z of [-1, 1]) st.add(at(M(cyl(.011, (o.at?.[1] || .4) - .03, 14), 'steel', .8, { metal: .8 }), x * .15, -(o.at?.[1] || .4) / 2 - .015, z * .19));
    g.add(st); return fixed(g, o);
  },
  /* foot tub with water; tone 'warm' or 'cool' */
  tub: o => {
    const c = o.tone === 'cool' ? [96, 168, 214] : [236, 150, 96], wall = (r0, r1) => { const G_ = new THREE.CylinderGeometry(r1, r0, .20, 48, 1, true); G_.scale(.92, 1, 1.12); return G_; };
    const m = M(wall(.140, .158), 'white', .5, { alpha: .55 }), rim = M(tor(.158, .006, 12, 60), 'white', .5); m.material = m.material.clone(); m.material.side = THREE.DoubleSide; rim.rotation.x = Math.PI / 2; rim.scale.set(.92, 1.12, 1);
    const floor = M(new THREE.CylinderGeometry(.139, .139, .006, 48), 'white', .4), w = M(new THREE.CylinderGeometry(.152, .150, .002, 48), c, .9, { alpha: .5 }), body = M(wall(.137, .150), c, .6, { alpha: .22 }); floor.scale.set(.92, 1, 1.12); w.scale.set(.92, 1, 1.12); body.scale.y = .72;
    return fixed(grp(at(floor, 0, .004, 0), at(body, 0, .078, 0), at(w, 0, .150, 0), at(m, 0, .10, 0), at(rim, 0, .20, 0, 90)), o);
  },
  /* padded box that holds the lower legs */
  legrest: o => fixed(grp(at(M(rbox(o.w || .36, o.h || .4, o.d || .34, .035), 'teal', .24, { tex: vinylTex(), uvScale: 2, bump: .0003 }), 0, (o.h || .4) / 2, 0)), o),

  block: o => fixed(grp(at(M(rbox(o.w || 0.23, o.h || 0.1, o.d || 0.15, 0.012), 'wood', 0.22, { tex: woodTex(true), uvScale: 2, bump: 0.0003 }), 0, (o.h || 0.1) / 2, 0)), o)
};

export function make(list) {
  const out = [];
  for (const [k, o = {}] of list || []) {
    if (!PROPS[k]) { console.error('unknown equipment', k); continue; }
    const p = PROPS[k](o);
    p.o = o; p.k = k;
    out.push(p);
  }
  return out;
}
