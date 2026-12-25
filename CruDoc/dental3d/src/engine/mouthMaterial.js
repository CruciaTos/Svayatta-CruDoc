// Wet lining of the mouth. The colour comes with the shape (vertex colours); fine bumps, vessels and
// what is wrong (spots) are worked out per pixel on the unrolled surface, in millimetres.
import * as THREE from 'three';
import { gumTextures } from './materials.js';

export const SPOTS = 10;
export const KIND = { ulcer: 1, whitePatch: 2, redPatch: 3, thrush: 4, lace: 5, darkPatch: 6, coated: 7, geographic: 8, cracked: 9, tight: 10, burn: 11, sutures: 12, smoker: 13, crust: 14, scrape: 15, pink: 16 };
export const spotUniforms = () => ({ uSpots: { value: Array.from({ length: SPOTS }, () => new THREE.Vector4()) }, uSpotK: { value: Array.from({ length: SPOTS }, () => new THREE.Vector2()) } });

// uSpots: x, y, radius, stretch; uSpotK: kind, strength
export const SPOT_GLSL = `
uniform vec4 uSpots[${SPOTS}]; uniform vec2 uSpotK[${SPOTS}];
// Everything rough or grainy is read from one small picture (noiseMap): worked out per pixel it took a PC 18 s to get the shader ready.
uniform sampler2D uNoise; float mLod;
vec4 mTex(vec2 p) { return textureLod(uNoise, p / 16.0, mLod); }
float mNoise(vec2 p) { return mTex(p).a; }
float mFbm(vec2 p) { return mTex(p * 0.5).r; }
vec2 mCell(vec2 p) { vec2 t = mTex(p).gb * 1.5; return vec2(t.x, t.x + t.y); }
vec3 mRgb(float r, float g, float b) { return pow(vec3(r, g, b) / 255.0, vec3(2.2)); }
// returns (dryness, sunk)
vec2 spots(vec2 q, inout vec3 c) {
  vec2 res = vec2(0.0);
  for (int n = 0; n < ${SPOTS}; n++) {
    float kind = uSpotK[n].x, s = uSpotK[n].y; if (kind < 0.5 || s <= 0.0) continue;
    vec2 o = q - uSpots[n].xy; o.x -= 200.0 * floor(o.x / 200.0 + 0.5); // the lips and cheeks go round
    vec2 d = o / vec2(1.0, max(0.2, uSpots[n].w)); float R = uSpots[n].z;
    if (dot(d, d) > R * R * 6.5) continue;
    float wob = (mFbm(d * 1.6 / max(1.0, R * 0.3) + float(n) * 3.1) - 0.5), r = length(d) / R + wob * 0.55;
    if (kind < 1.5) { // ulcer: red rim, yellow-grey floor
      float rim = smoothstep(1.75, 1.05, r), fl = smoothstep(1.0, 0.86, r);
      c = mix(c, mRgb(186.0, 34.0, 40.0), rim * 0.78 * s); c = mix(c, mix(mRgb(226.0, 205.0, 160.0), mRgb(205.0, 178.0, 140.0), mFbm(d * 2.4)), fl * s); res += vec2(0.35 * fl, 1.0 * fl) * s;
    } else if (kind < 2.5) { // white patch: a little raised, cracked like dry paint
      float m = smoothstep(1.08, 0.82, r), cr = smoothstep(0.03, 0.2, mCell(d * 0.55).y - mCell(d * 0.55).x);
      c = mix(c, mix(mRgb(214.0, 188.0, 180.0), mRgb(240.0, 232.0, 224.0), cr * (0.6 + 0.4 * mFbm(d))), m * 0.92 * s); res += vec2(0.7 * m, -0.5 * m) * s;
    } else if (kind < 3.5) { float m = smoothstep(1.15, 0.7, r); c = mix(c, mix(mRgb(176.0, 24.0, 32.0), mRgb(206.0, 52.0, 52.0), mFbm(d * 1.3)), m * 0.82 * s); res.y += 0.15 * m * s;
    } else if (kind < 4.5) { float g = smoothstep(0.46, 0.6, mFbm(d * 0.62 + 3.0)) * smoothstep(1.3, 0.5, r); c = mix(c, mRgb(180.0, 40.0, 44.0), smoothstep(1.4, 0.4, r) * 0.35 * s); c = mix(c, mRgb(244.0, 238.0, 222.0), g * s); res += vec2(0.8 * g, -1.1 * g) * s;
    } else if (kind < 5.5) { // lace
      vec2 e = mCell(d * 0.4 + wob); float l = smoothstep(0.2, 0.05, e.y - e.x) * smoothstep(1.3, 0.75, r); c = mix(c, mRgb(170.0, 60.0, 66.0), smoothstep(1.3, 0.5, r) * 0.3 * s); c = mix(c, mRgb(240.0, 228.0, 224.0), l * 0.88 * s); res.x += 0.4 * l * s;
    } else if (kind < 6.5) { float m = smoothstep(1.05, 0.75, r); c = mix(c, mix(mRgb(58.0, 34.0, 44.0), mRgb(96.0, 60.0, 62.0), mFbm(d * 1.8)), m * 0.86 * s);
    } else if (kind < 7.5) { // coating: thick far back, thin to the edges
      float m = smoothstep(1.15, 0.35, length(d) / R + wob * 0.25) * (0.55 + 0.7 * mFbm(q * 0.4)); vec3 cc = mix(mRgb(236.0, 226.0, 200.0), mRgb(206.0, 180.0, 130.0), smoothstep(0.2, 1.0, -d.y / R) * 0.8); c = mix(c, cc, clamp(m, 0.0, 0.93) * s); res += vec2(0.75 * m, -0.4 * m) * s;
    } else if (kind < 8.5) { float w = smoothstep(0.76, 0.92, r) * smoothstep(1.16, 1.0, r), m = smoothstep(0.98, 0.84, r); c = mix(c, mRgb(196.0, 58.0, 62.0), m * 0.72 * s); c = mix(c, mRgb(244.0, 232.0, 222.0), w * 0.85 * s); res += vec2(0.0, 0.25 * m) * s;
    } else if (kind < 9.5) { // cracks running from the middle groove
      float side = abs(d.x), l = d.y * 0.16 + side * 0.055 + (mFbm(vec2(side * 0.25, d.y * 0.12)) - 0.5) * 0.9; float k = abs(fract(l) - 0.5) * 2.0; float m = smoothstep(0.86, 0.99, k) * smoothstep(1.0, 0.6, side / 12.5) * smoothstep(1.1, 0.8, abs(d.y) / R); m = max(m, smoothstep(1.1, 0.2, side + wob) * smoothstep(1.1, 0.8, abs(d.y) / R));
      c = mix(c, mRgb(112.0, 28.0, 36.0), m * 0.8 * s); res.y += 2.2 * m * s;
    } else if (kind < 10.5) { // OSMF: blanched, with pale upright bands
      float m = smoothstep(1.35, 0.5, r), b = smoothstep(0.35, 0.8, mFbm(vec2(d.x * 0.42, d.y * 0.05) + 4.0)); c = mix(c, mRgb(232.0, 204.0, 194.0), m * (0.62 + 0.3 * b) * s); res += vec2(0.3 * m, -0.9 * b * m) * s;
    } else if (kind < 11.5) { float m = smoothstep(1.2, 0.8, r), w = smoothstep(0.45, 0.62, mFbm(d * 0.8)) * smoothstep(1.0, 0.7, r); c = mix(c, mRgb(196.0, 36.0, 40.0), m * 0.72 * s); c = mix(c, mRgb(234.0, 214.0, 196.0), w * 0.8 * s); res += vec2(0.4 * w, 0.5 * w) * s;
    } else if (kind < 12.5) { // a stitched line along x
      float ln = smoothstep(0.32, 0.1, abs(d.y)) * step(abs(d.x), R); c = mix(c, mRgb(150.0, 30.0, 38.0), ln * 0.8 * s);
      float u = abs(fract(d.x / 2.6 + 0.5) - 0.5) * 2.6, st = smoothstep(0.26, 0.14, u) * step(abs(d.y), 1.5) * step(abs(d.x), R); c = mix(c, mRgb(36.0, 40.0, 70.0), st * s); res.y += (0.8 * ln - 1.2 * st) * s;
    } else if (kind < 13.5) { // smoker's palate: grey white with red dots
      float m = smoothstep(1.2, 0.6, r), g = mCell(q * 0.26).x; c = mix(c, mRgb(222.0, 208.0, 202.0), m * 0.8 * s); c = mix(c, mRgb(186.0, 30.0, 36.0), smoothstep(0.2, 0.1, g) * m * s); res += vec2(0.4 * m, -0.6 * smoothstep(0.42, 0.1, g) * m) * s;
    } else if (kind < 14.5) { // cold sore: small blisters with a crust
      float m = smoothstep(1.25, 0.8, r); vec2 e = mCell(d * 0.62); c = mix(c, mRgb(178.0, 36.0, 38.0), m * 0.7 * s); float b = smoothstep(0.55, 0.3, e.x) * smoothstep(1.0, 0.7, r); c = mix(c, mix(mRgb(216.0, 150.0, 96.0), mRgb(150.0, 76.0, 44.0), mFbm(d * 1.5)), b * 0.9 * s); res += vec2(0.4 * m, -1.8 * b) * s;
    } else if (kind > 15.5) { float m = smoothstep(1.1, 0.6, r); c = mix(c, mRgb(222.0, 140.0, 138.0), m * 0.7 * s); }
  }
  return res;
}`;

// 16 x 16 cells that repeat: r = cloudy (its own scale is 2), g = how far to the nearest grain, b = how much further to the next, a = smooth noise
let noise = null;
function noiseMap() {
  if (noise) return noise;
  const N = 512, C = 16, d = new Uint8Array(N * N * 4), rnd = (seed) => { let x = seed; return () => (x = (x * 16807) % 2147483647) / 2147483647; };
  const grid = (n, seed) => { const r = rnd(seed); return Float32Array.from({ length: n * n }, r); };
  const smooth = (g, n, x, y) => { const i = Math.floor(x), j = Math.floor(y); let u = x - i, v = y - j; u *= u * (3 - 2 * u); v *= v * (3 - 2 * v); const a = i % n, b = (i + 1) % n, e = (j % n) * n, f = ((j + 1) % n) * n; return (g[e + a] * (1 - u) + g[e + b] * u) * (1 - v) + (g[f + a] * (1 - u) + g[f + b] * u) * v; };
  const A = grid(C, 11), B = [grid(32, 23), grid(64, 37), grid(128, 53)], X = grid(C, 71), Y = grid(C, 97);
  for (let y = 0, o = 0; y < N; y++) for (let x = 0; x < N; x++, o += 4) {
    const s = x / N, t = y / N, px = s * C, py = t * C, i = Math.floor(px), j = Math.floor(py); let a = 9, b = 9;
    for (let v = -1; v <= 1; v++) for (let u = -1; u <= 1; u++) { const k = ((j + v + C) % C) * C + ((i + u + C) % C), dx = i + u + X[k] - px, dy = j + v + Y[k] - py, q = dx * dx + dy * dy; if (q < a) { b = a; a = q; } else if (q < b) b = q; }
    a = Math.sqrt(a); b = Math.sqrt(b);
    d[o] = 255 * (smooth(B[0], 32, s * 32, t * 32) * 0.55 + smooth(B[1], 64, s * 64, t * 64) * 0.3 + smooth(B[2], 128, s * 128, t * 128) * 0.15);
    d[o + 1] = Math.min(255, (a / 1.5) * 255); d[o + 2] = Math.min(255, ((b - a) / 1.5) * 255); d[o + 3] = 255 * smooth(A, C, px, py);
  }
  noise = new THREE.DataTexture(d, N, N, THREE.RGBAFormat); noise.wrapS = noise.wrapT = THREE.RepeatWrapping; noise.magFilter = THREE.LinearFilter; noise.minFilter = THREE.LinearMipmapLinearFilter; noise.generateMipmaps = true; noise.needsUpdate = true;
  return noise;
}

export function createMouthMaterial({ side = THREE.FrontSide } = {}) {
  const maps = gumTextures(), spot = spotUniforms();
  const m = new THREE.MeshPhysicalMaterial({
    color: '#FFFFFF', vertexColors: true, roughness: 0.46, metalness: 0, clearcoat: 0.55, clearcoatRoughness: 0.26,
    sheen: 0.3, sheenRoughness: 0.5, sheenColor: new THREE.Color('#FFB9AE'), transparent: true, depthWrite: true, side,
  });
  m.userData.spots = spot;
  m.userData.glow = { value: 0 };
  m.onBeforeCompile = (shader) => {
    Object.assign(shader.uniforms, spot, { uVessel: { value: maps.vessel }, uNoise: { value: noiseMap() }, uGlow: m.userData.glow });
    shader.vertexShader = shader.vertexShader
      .replace('#include <common>', '#include <common>\nattribute vec3 feel; varying vec3 vFeel; varying vec2 vMm;')
      .replace('#include <begin_vertex>', '#include <begin_vertex>\nvFeel = feel; vMm = uv;');
    shader.fragmentShader = shader.fragmentShader
      .replace('#include <common>', `#include <common>
uniform sampler2D uVessel; uniform float uGlow; varying vec3 vFeel; varying vec2 vMm; vec2 mSpot; float mBump;
${SPOT_GLSL}
// height of the fine surface in mm: many small points with a few round ones on the tongue, soft creases on the lips
float mHeight(vec2 q, float papil, float lip, float soft) {
  float h = (mFbm(q * 0.55) - 0.5) * 0.16 * soft;
  if (papil > 0.01) { vec2 a = mCell(q * 1.15); h += papil * 0.24 * smoothstep(0.62, 0.08, a.x); vec2 b = mCell(q * 0.27 + 3.7); h += papil * 0.2 * smoothstep(0.13, 0.05, b.x); }
  if (lip > 0.01) { float w = q.x * 0.72 + (mNoise(q * vec2(0.5, 0.25)) - 0.5) * 1.5; h -= lip * 0.17 * pow(abs(sin(w * 3.14159)), 5.0) * smoothstep(0.25, 0.75, mNoise(q * vec2(0.33, 0.2) + 5.0)); }
  return h;
}`)
      .replace('#include <color_fragment>', `
      mLod = max(0.0, log2(max(length(dFdx(vMm)), length(dFdy(vMm))) * 32.0)); // 512 points over 16 mm
      vec3 mc = vColor.rgb; float mPap = max(0.0, vFeel.x), mLip = max(0.0, -vFeel.x);
      vec4 vs = texture2D(uVessel, vMm / 32.0), vs2 = texture2D(uVessel, vMm.yx / 19.0 + 0.37);
      float tone = vs.g + vs2.g - 1.0; mc *= 1.0 + tone * 0.5 + (mFbm(vMm * 0.35) - 0.5) * 0.18;
      mc = mix(mc, mRgb(132.0, 28.0, 42.0), max(vs.r, vs2.r * 0.6) * 0.34 * vFeel.y);
      if (mPap > 0.01) { float fine = smoothstep(0.6, 0.15, mCell(vMm * 1.15).x), dot1 = smoothstep(0.13, 0.04, mCell(vMm * 0.27 + 3.7).x) * (0.35 + 0.65 * smoothstep(48.0, 74.0, vMm.y + abs(vMm.x) * 0.8)); mc *= 0.93 + 0.2 * mFbm(vMm * 0.16 + 2.0); mc = mix(mc, mRgb(232.0, 192.0, 184.0), fine * 0.34 * mPap); mc = mix(mc, mRgb(204.0, 84.0, 86.0), dot1 * 0.5 * mPap); }
      mSpot = spots(vMm, mc);
      diffuseColor.rgb = mc; diffuseColor.a *= vColor.a; if (diffuseColor.a < 0.01) discard;
      totalGlow = uGlow;`.replace('totalGlow = uGlow;', 'diffuseColor.rgb = mix(diffuseColor.rgb, mRgb(96.0, 150.0, 250.0), uGlow * 0.34);'))
      .replace('#include <roughnessmap_fragment>', '#include <roughnessmap_fragment>\nroughnessFactor = clamp(mix(0.72, 0.34, vFeel.z) + 0.35 * mSpot.x, 0.2, 0.95);')
      .replace('#include <normal_fragment_maps>', `
      {
        vec2 q = vMm, qx = dFdx(q), qy = dFdy(q); float px = max(length(qx), length(qy)), near = smoothstep(0.7, 0.22, px);
        float pap = max(0.0, vFeel.x) * near, lip = max(0.0, -vFeel.x) * smoothstep(1.2, 0.4, px);
        float h0 = mHeight(q, pap, lip, 1.0), hx = mHeight(q + qx, pap, lip, 1.0) - h0, hy = mHeight(q + qy, pap, lip, 1.0) - h0;
        hx -= dFdx(mSpot.y) * 0.32; hy -= dFdy(mSpot.y) * 0.32;
        vec3 sx = dFdx(-vViewPosition), sy = dFdy(-vViewPosition), r1 = cross(sy, normal), r2 = cross(normal, sx); float det = dot(sx, r1) * faceDirection;
        normal = normalize(abs(det) * normal - sign(det) * (hx * r1 + hy * r2));
      }`)
      .replace('#include <clearcoat_normal_fragment_begin>', '#ifdef USE_CLEARCOAT\n vec3 clearcoatNormal = normalize(mix(nonPerturbedNormal, normal, 0.6));\n#endif')
      .replace('#include <emissivemap_fragment>', '#include <emissivemap_fragment>\ntotalEmissiveRadiance += diffuseColor.rgb * vec3(0.16, 0.07, 0.06);')
      .replace('#include <lights_physical_fragment>', `#include <lights_physical_fragment>
      float fadeK = smoothstep(0.55, 1.0, vColor.a);
      material.clearcoat *= fadeK * vFeel.z * (1.0 - 0.8 * clamp(mSpot.x, 0.0, 1.0)); material.specularF90 *= fadeK; material.sheenColor *= fadeK; material.specularColor *= fadeK;`);
  };
  m.customProgramCacheKey = () => 'mouth-v6';
  return m;
}
