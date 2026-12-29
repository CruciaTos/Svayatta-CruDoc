import * as THREE from 'three';
import { SHADES } from '../data/treatments.js';
import { MID_SITE, depthColour } from './colourViews.js';

const CEMENTUM = '#DDCEB2';
const INCISAL_GREY = '#B4C0CC';
const NEUTRAL_LIGHT = '#D5D8DE';

// One enamel material per tooth. Everything visual that pass 2 needs to vary
// per tooth lives in `material.userData.u` (uniform value holders).
export function createToothMaterial(toothPart, { vertexColors = true } = {}) {
  const isAnterior = toothPart.toothClass === 'incisor' || toothPart.toothClass === 'canine';
  const dims = toothPart.dims;
  const u = {
    uShade: { value: new THREE.Color(SHADES.A2) },
    uCementum: { value: new THREE.Color(CEMENTUM) },
    uIncisal: { value: new THREE.Color(INCISAL_GREY) },
    uCrownH: { value: dims.crownHeight },
    uNeck: { value: new THREE.Vector3(...(NECK[toothPart.fdi % 10] ?? NECK[6])) },
    uAnterior: { value: isAnterior ? 1 : 0 },
    uTint: { value: new THREE.Vector4(1, 1, 1, 0) }, // rgb (linear) + amount
    // --- reserved for pass 2 (neutral defaults) ---
    uMd: { value: dims.md },
    uBl: { value: dims.bl },
    uMesialSign: { value: toothPart.mesialSign },
    uSurfFill: { value: Array.from({ length: 5 }, () => new THREE.Vector4(0, 0, 0, 0)) },
    uSurfCaries: { value: [0, 0, 0, 0, 0] },
    uSurfMetal: { value: [0, 0, 0, 0, 0] },
    uPrep: { value: 0 },
    uStain: { value: 0 },
    uCalculus: { value: 0 },
    uDeep: { value: 0.5 }, // how far tartar goes down the root, mm
    uWear: { value: 0 },
    uChip: { value: 0 },
    // gum depth view: one colour for each of the six sites, on the root (w = 0: not measured)
    uDepth: { value: Array.from({ length: 6 }, () => new THREE.Vector4(0, 0, 0, 0)) },
    uDepthOn: { value: 0 },
  };

  const mat = new THREE.MeshPhysicalMaterial({
    color: '#FFFFFF',
    roughness: 0.3,
    metalness: 0,
    clearcoat: 0.6,
    clearcoatRoughness: 0.2,
    sheen: 0.3,
    sheenRoughness: 0.6,
    sheenColor: new THREE.Color('#FFE6D8'),
    vertexColors,
    envMapIntensity: 1,
  });
  mat.userData.u = u;

  mat.onBeforeCompile = (shader) => {
    Object.assign(shader.uniforms, u);
    shader.vertexShader = shader.vertexShader
      .replace('#include <common>', `#include <common>
varying vec3 vLocalPos;
uniform float uCrownH;
uniform float uWear;
uniform float uChip;
uniform float uMd;
uniform float uMesialSign;
uniform float uPrep;`)
      .replace('#include <begin_vertex>', `#include <begin_vertex>
      if (uWear > 0.0) {
        transformed.y = min(transformed.y, uCrownH - uWear);
      }
      if (uChip > 0.0) {
        vec3 chipCentre = vec3(uMesialSign * uMd * 0.5, uCrownH, 0.0);
        float chipRadius = uChip * 0.5 * uMd;
        vec3 chipDir = transformed - chipCentre;
        float chipDist = length(chipDir);
        if (chipDist < chipRadius) {
          transformed = chipCentre + (chipDist > 0.0001 ? (chipDir / chipDist) : vec3(0.0, -1.0, 0.0)) * chipRadius;
        }
      }
      if (uPrep > 0.0 && transformed.y > 0.6) {
        transformed.x *= (1.0 - 0.18 * uPrep);
        transformed.z *= (1.0 - 0.18 * uPrep);
        transformed.y -= 0.12 * uCrownH * uPrep;
      }
      vLocalPos = transformed;`);
    shader.fragmentShader = shader.fragmentShader
      .replace('#include <common>', `#include <common>
varying vec3 vLocalPos;
uniform vec3 uShade; uniform vec3 uCementum; uniform vec3 uIncisal;
uniform float uCrownH; uniform float uAnterior; uniform vec4 uTint;
uniform float uMd; uniform float uBl; uniform float uMesialSign;
uniform vec4 uSurfFill[5]; uniform float uSurfCaries[5]; uniform float uSurfMetal[5];
uniform vec3 uNeck; uniform float uPrep; uniform float uStain; uniform float uCalculus; uniform float uDeep; uniform float uWear; uniform float uChip;
uniform vec4 uDepth[6]; uniform float uDepthOn;
float gRootW;
float gFillMetal;
float gDecay;
float hash3(vec3 p) { p = fract(p * 0.3183099 + 0.1); p *= 17.0; return fract(p.x * p.y * p.z * (p.x + p.y + p.z)); }
float noise3(vec3 x) {
  vec3 i = floor(x), f = fract(x); f = f * f * (3.0 - 2.0 * f);
  return mix(mix(mix(hash3(i), hash3(i + vec3(1, 0, 0)), f.x), mix(hash3(i + vec3(0, 1, 0)), hash3(i + vec3(1, 1, 0)), f.x), f.y),
             mix(mix(hash3(i + vec3(0, 0, 1)), hash3(i + vec3(1, 0, 1)), f.x), mix(hash3(i + vec3(0, 1, 1)), hash3(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}

void calcSurfaceWeights(in vec3 pos, in float signM, in float md, in float bl, in float h, out float w[5]) {
  w[0] = 0.0; w[1] = 0.0; w[2] = 0.0; w[3] = 0.0; w[4] = 0.0;
  if (pos.y > 0.0) {
    float xn = (pos.x * signM) / max(md * 0.5, 0.001);
    float zn = pos.z / max(bl * 0.5, 0.001);
    float yn = pos.y / max(h, 0.001);
    w[1] = smoothstep(0.72, 0.82, yn) * (1.0 - smoothstep(0.55, 0.8, length(vec2(xn, zn))));
    w[0] = smoothstep(0.45, 0.6, xn) * smoothstep(0.25, 0.4, yn);
    w[2] = smoothstep(0.45, 0.6, -xn) * smoothstep(0.25, 0.4, yn);
    float bBase = smoothstep(0.2, 0.35, yn) * (1.0 - smoothstep(0.7, 0.85, yn));
    w[3] = smoothstep(0.45, 0.6, zn) * bBase;
    w[4] = smoothstep(0.45, 0.6, -zn) * bBase;
  }
}`)
      .replace('#include <color_fragment>', `
      float yN = vLocalPos.y / max(uCrownH, 0.001);
      // the neck line curves around the tooth, as a real one does
      float x2 = vLocalPos.x * vLocalPos.x;
      float side = x2 / (x2 + 0.55 * vLocalPos.z * vLocalPos.z + 0.02);
      float neck = side * (uNeck.x + uNeck.y) - uNeck.y + side * uNeck.z * clamp(vLocalPos.x * uMesialSign / 3.2, -1.0, 1.0);
      neck *= 1.0 - smoothstep(2.5, 6.0, abs(vLocalPos.y));
      gRootW = 1.0 - smoothstep(-0.45, 0.35, vLocalPos.y - neck);
      // studio whitening: the default enamel reads pearl white; darker patient shades keep their difference
      float shLum = dot(uShade, vec3(0.2126, 0.7152, 0.0722));
      float shWhite = smoothstep(0.55, 0.72, shLum);
      vec3 studioShade = mix(uShade, min(mix(vec3(shLum), uShade, 0.4) * 1.03, vec3(0.88)), shWhite);
      studioShade *= mix(vec3(0.96, 0.92, 0.84), vec3(1.0), smoothstep(0.0, 0.45, yN)); // warmer near the neck
      vec3 base = mix(studioShade, uCementum, gRootW);
      float incisal = smoothstep(0.88, 1.0, yN) * uAnterior;
      base = mix(base, uIncisal, incisal * 0.45);
      base = mix(base, vec3(0.45, 0.30, 0.14), clamp(uStain, 0.0, 1.0) * 0.6);
      float calc = clamp(uCalculus, 0.0, 1.0);
      if (calc > 0.0) { // a rough crust along the gum line; darker below the gum
        float lump = noise3(vLocalPos * vec3(1.9, 1.5, 1.9)) * 0.65 + noise3(vLocalPos * 5.5) * 0.35;
        float edge = 1.5 + (0.08 + 0.17 * calc) * uCrownH * (0.45 + lump); // the healthy gum ends 1 mm above the neck
        calc *= (1.0 - smoothstep(edge * 0.75, edge, vLocalPos.y)) * smoothstep(-uDeep * 1.3 - 0.6, -uDeep * 0.35, vLocalPos.y + (lump - 0.5) * uDeep * 1.6) * smoothstep(0.18, 0.5, lump + 0.2 * calc);
        vec3 crust = mix(vec3(0.60, 0.47, 0.24), vec3(0.30, 0.20, 0.10), smoothstep(0.6, -1.0, vLocalPos.y)) * (0.75 + 0.5 * lump);
        crust = mix(vec3(0.82, 0.70, 0.36), crust, smoothstep(0.6, 0.95, uCalculus)); // soft pale film first, hard tartar later
        base = mix(base, crust, min(1.0, calc * 1.15) * 0.9);
      }

      float sWeights[5];
      calcSurfaceWeights(vLocalPos, uMesialSign, uMd, uBl, uCrownH, sWeights);
      gDecay = 0.0;
      gFillMetal = 0.0;
      // The patterns are worked out once per point, and only on a tooth that has decay or a filling:
      // inside the loop they would be compiled five times over and make weak phones wait.
      float cariesAny = 0.0, fillAny = 0.0;
      for (int i = 0; i < 5; i++) { cariesAny += uSurfCaries[i]; fillAny += uSurfFill[i].a + uSurfMetal[i]; }
      if (cariesAny + fillAny > 0.0) {
        float n = noise3(vLocalPos * 1.7), grain = 0.5;
        float cut = smoothstep(0.3, 0.42, yN);
        // a filling on the biting side follows the grooves: a rounded, uneven shape with a clean edge
        float df = length(vec2(vLocalPos.x + 0.2, (vLocalPos.z - 0.1) * 1.15)) / (min(uMd, uBl) * 0.27) + 0.09 * sin(vLocalPos.x * 2.1 + 0.6) * cos(vLocalPos.z * 1.8) + 0.07 * sin(vLocalPos.z * 3.1 - vLocalPos.x * 1.4);
        if (cariesAny > 0.0) { grain = noise3(mat3(0.8, 0.36, -0.48, -0.6, 0.48, -0.64, 0.0, 0.8, 0.6) * vLocalPos * 5.0); n = n * 0.74 + grain * 0.26; }
        for (int i = 0; i < 5; i++) {
          // one uneven hole in the middle of the surface: chalky rim, brown wall, dark floor
          vec2 q = i == 1 ? vec2(vLocalPos.x + 0.3, vLocalPos.z - 0.2) : (i == 0 || i == 2) ? vec2(vLocalPos.y - uCrownH * 0.55, vLocalPos.z) : vec2(vLocalPos.x, vLocalPos.y - uCrownH * 0.5);
          float d = length(q) / (min(uMd, uBl) * 0.2) + (n - 0.5) * 1.1;
          float on = (i == 1 ? cut : smoothstep(0.02, 0.2, sWeights[i])) * uSurfCaries[i];
          base = mix(base, vec3(0.66, 0.52, 0.36), (1.0 - smoothstep(1.0, 1.8, d)) * on * 0.6);
          base = mix(base, vec3(0.115, 0.055, 0.026) * (0.55 + 0.8 * grain), (1.0 - smoothstep(0.84, 1.14, d)) * on);
          base = mix(base, vec3(0.016, 0.009, 0.006) * (0.4 + grain), (1.0 - smoothstep(0.45, 0.95, d)) * on);
          gDecay = max(gDecay, (1.0 - smoothstep(0.86, 1.1, d)) * on);
          float fill = i == 1 ? (1.0 - smoothstep(0.98, 1.04, df)) * cut : smoothstep(0.42, 0.52, sWeights[i]);
          base = mix(base, uSurfFill[i].rgb, fill * uSurfFill[i].a);
          gFillMetal = max(gFillMetal, fill * uSurfMetal[i]);
        }
      }

      base = mix(base, uTint.rgb, uTint.a);
      #ifdef USE_COLOR
        base *= mix(0.86, 1.0, vColor.r);
      #endif
      diffuseColor.rgb = base;`)
      .replace('#include <emissivemap_fragment>', `#include <emissivemap_fragment>
      // soft warm lift in the shade (subsurface feel) and a rim for the selection wash
      totalEmissiveRadiance += diffuseColor.rgb * vec3(1.0, 0.82, 0.74) * 0.04;
      float tintRim = pow(1.0 - clamp(dot(normal, normalize(vViewPosition)), 0.0, 1.0), 2.4);
      totalEmissiveRadiance += uTint.rgb * uTint.a * (1.0 - step(0.99, uTint.a)) * tintRim * 1.1;`)
      .replace('#include <roughnessmap_fragment>', `#include <roughnessmap_fragment>
      roughnessFactor = mix(roughnessFactor, 0.62, gRootW);
      roughnessFactor = mix(roughnessFactor, 0.9, gDecay);
      if (gFillMetal > 0.0) {
        roughnessFactor = mix(roughnessFactor, 0.45, gFillMetal);
      }`)
      // put on after the lights and tone mapping, so the root reads as the colour in the key
      .replace('#include <dithering_fragment>', `#include <dithering_fragment>
      if (uDepthOn > 0.0) {
        float sm = vLocalPos.x * uMesialSign / uMd, sf = vLocalPos.z / uBl; // the same rule as siteAt
        int site = (sf >= 0.0 ? 0 : 3) + (abs(sm) <= abs(sf) * ${MID_SITE} ? 1 : sm > 0.0 ? 0 : 2);
        vec4 deep = uDepth[site];
        float face = clamp(dot(normal, normalize(vViewPosition)), 0.0, 1.0);
        gl_FragColor.rgb = mix(gl_FragColor.rgb, deep.rgb * (0.86 + 0.14 * face), deep.a * gRootW);
      }`)
      .replace('#include <lights_physical_fragment>', `#include <lights_physical_fragment>
      material.clearcoat *= 1.0 - gDecay; material.specularColor *= 1.0 - 0.8 * gDecay; // decay is dull and soft`)
      .replace('#include <metalnessmap_fragment>', `#include <metalnessmap_fragment>
      if (gFillMetal > 0.0) {
        metalnessFactor = mix(metalnessFactor, 0.85, gFillMetal);
      }`);
  };
  mat.customProgramCacheKey = () => 'tooth-enamel-v14';
  return mat;
}

export function updateToothMaterial(mat, t, profile) {
  if (!mat?.userData?.u) return;
  const u = mat.userData.u;
  const shadeKey = t.shade ?? profile?.baseShade ?? 'A2';
  const hex = SHADES[shadeKey] || (/^#[0-9a-f]{6}$/i.test(shadeKey) ? shadeKey : SHADES.A2);
  u.uShade.value.set(hex);
  u.uStain.value = Math.min(1, Math.max(0, Number(t.stain) || 0));
  u.uCalculus.value = Math.min(1, Math.max(0, Number(t.calculus) || 0));
  u.uDeep.value = Math.min(4, Math.max(0.5, (Number(t.pocket) || 0) - 2.5));
  u.uWear.value = Math.min(4, Math.max(0, Number(t.wear) || 0));
  u.uChip.value = Math.min(1, Math.max(0, Number(t.chip) || 0));
  u.uPrep.value = 0;

  if (t.surfCaries) {
    for (let i = 0; i < 5; i++) {
      u.uSurfCaries.value[i] = t.surfCaries[i] ?? 0;
    }
  }
  if (t.surfFill) {
    for (let i = 0; i < 5; i++) {
      const f = t.surfFill[i];
      if (f && f.a > 0) {
        u.uSurfFill.value[i].set(f.r, f.g, f.b, f.a);
        u.uSurfMetal.value[i] = f.metal || 0;
      } else {
        u.uSurfFill.value[i].set(0, 0, 0, 0);
        u.uSurfMetal.value[i] = 0;
      }
    }
  }
}

// pd: the six probing depths in mm (null = not measured), or nothing to take the colours off.
export function setDepth(mat, pd) {
  const u = mat.userData.u;
  let on = 0;
  u.uDepth.value.forEach((v, i) => {
    if (pd?.[i] == null) return v.set(0, 0, 0, 0);
    const n = parseInt(depthColour(pd[i]).slice(1), 16); // as written: it goes on after the colour conversion
    v.set((n >> 16) / 255, ((n >> 8) & 255) / 255, (n & 255) / 255, 1);
    on = 1;
  });
  u.uDepthOn.value = on;
}

export function setTint(mat, hex, amount) {
  const t = mat.userData.u.uTint.value;
  if (!hex || amount <= 0) { t.w = 0; return; }
  const c = _c.set(hex);
  t.set(c.r, c.g, c.b, amount);
}
const _c = new THREE.Color();
// The neck line in mm, by tooth position: how far it rises between the teeth,
// how far it dips on the cheek and tongue sides, and how much higher it sits
// on the mesial side. Deepest on the central incisors, nearly flat on molars.
const NECK = [null, [2.6, 0.7, 0.17], [2.0, 0.7, 0.3], [1.4, 0.7, 0.45], [0.55, 0.4, 0.35], [0.55, 0.4, 0.35], [0.4, 0.35, 0.3], [0.4, 0.35, 0.3], [0.4, 0.35, 0.3]];
export { NEUTRAL_LIGHT };
