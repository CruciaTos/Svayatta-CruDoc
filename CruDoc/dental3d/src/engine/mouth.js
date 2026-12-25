// Tongue, lips, cheeks, palate, throat, floor of the mouth and the jaw joints: shown with the mouth open.
// Which part is looked at and what is wrong is in the store (`mouth`); a treatment that plays says the rest in `preview.mouth`.
import * as THREE from 'three';
import { Sheet, tongue, frenum, floor, lips, velum, tonsil, pharynx, bag, lipBand, guard, JAW, MOUTH_W } from './mouthShape.js';
import { createMouthMaterial, KIND, SPOTS } from './mouthMaterial.js';
import { loadJoint } from './loader.js';
import { MOUTH_PARTS, mouthPart, isJoint } from '../data/mouth.js';

const HOME = { up: 0, out: 0, side: 0, tie: 0 };
// Where a finding sits on the unrolled surface: [sheet, x, y, radius, stretch]. The first one of a part is the clearest place.
const AT = {
  tongueTop: ['tongue', [6, 56, 3], [-7, 48, 3.4], [-5.5, 63, 2.6], [8, 42, 3]],
  tongueSideR: ['tongue', [-14.6, 55, 3], [-15.6, 44, 3.4], [-13, 64, 2.4]],
  tongueSideL: ['tongue', [14.6, 55, 3], [15.6, 44, 3.4], [13, 64, 2.4]],
  tongueUnder: ['tongue', [20.5, 60, 2.6], [-20.5, 57, 2.8], [21, 50, 2.6]],
  floor: ['floor', [5.5, 5, 2.6], [-6, 3, 2.8], [7, -4, 2.6]],
  lipUpper: ['lips', [57, 3.4, 2.6], [43, 3.6, 2.6], [50, -5, 2.6]],
  lipLower: ['lips', [143, 3, 2.6], [157, 3.4, 2.6], [150, -5, 2.6]],
  cheekR: ['lips', [103, -17, 4.2], [109, -28, 3.6], [96, -24, 3.2]],
  cheekL: ['lips', [197, -17, 4.2], [191, -28, 3.6], [4, -24, 3.2]],
  palateHard: ['roof', [7, 0, 3.6], [-8, -6, 3.6], [6, 10, 3]],
  palateSoft: ['velum', [7, 13, 3], [-8, 12, 3], [2, 6, 2.8]],
};
// Findings that cover the whole part, or sit in one certain place.
const WHOLE = {
  coated: () => [['tongue', 0, 40, 30, 1.25, KIND.coated]],
  cracked: () => [['tongue', 0, 50, 22, 1, KIND.cracked]],
  geographic: () => [['tongue', -5, 57, 6.5, 1.1, KIND.geographic], ['tongue', 7.5, 47, 5.2, 1.3, KIND.geographic], ['tongue', -8, 42, 4.6, 1, KIND.geographic], ['tongue', 5, 66, 3.6, 0.9, KIND.geographic]],
  tight: (p) => (p === 'palateSoft' ? [['velum', 0, 10, 17, 0.9, KIND.tight]] : [['lips', p === 'cheekR' ? 100 : 0, -22, 19, 1.2, KIND.tight]]),
  thrush: (p) => (p === 'tongueTop' ? [['tongue', 0, 50, 15, 1.4, KIND.thrush]] : p === 'palateHard' ? [['roof', 0, -2, 13, 1.2, KIND.thrush]] : [['velum', 0, 11, 12, 0.8, KIND.thrush]]),
  smoker: () => [['roof', 0, 0, 20, 1.1, KIND.smoker]],
  dentureSore: () => [['roof', 0, 4, 17, 1, KIND.redPatch, 0.75]],
  cornerCracks: () => [['lips', 100, 1.5, 3.4, 1.5, KIND.ulcer, 0.8], ['lips', 0, 1.5, 3.4, 1.5, KIND.ulcer, 0.8]],
  coldSore: (p) => [['lips', p === 'lipUpper' ? 62 : 138, 7.4, 4, 0.8, KIND.crust]],
};

// the n-th place of a part, as [sheet, x, y, radius, stretch]
export const placeOf = (part, n = 0) => { const A = AT[part]; return A ? [A[0], ...A[1 + (n % (A.length - 1))]] : null; };

const wrap = new THREE.Vector4();
export function createMouth({ stage, registry, store, gums }) {
  const root = registry.nodes.subject, lower = registry.nodes.arch_lower, hinge = registry.nodes.jaw_hinge;
  const make = (name, nu, nv, round, parent, face, mat = {}) => {
    const sheet = new Sheet(nu, nv, round, face), mesh = new THREE.Mesh(sheet.geometry, createMouthMaterial(mat));
    mesh.name = `mouth_${name}`; mesh.visible = false; mesh.frustumCulled = false; mesh.userData.kind = 'mouth'; parent.add(mesh);
    return { sheet, mesh, name };
  };
  const M = {
    tongue: make('tongue', 88, 72, false, lower, [0.5, 0.5, 1, 1]), frenum: make('frenum', 22, 14, false, lower, [0.5, 0.5, 2, 1]), floor: make('floor', 44, 40, false, lower, [0.5, 0.4, 1, 1]),
    lips: make('lips', 160, 46, true, root, [0.25, 0.7, 2, 1]), velum: make('velum', 96, 26, true, root, [0.25, 0.3, 1, -1]), roof: make('roof', 1, 1, false, registry.nodes.arch_upper),
    tonsilR: make('tonsilR', 26, 18, true, root, [0.25, 0.5, 2, 1]), tonsilL: make('tonsilL', 26, 18, true, root, [0.25, 0.5, 2, 1]), lipBand: make('lipBand', 18, 12, false, root, [0.5, 0.5, 2, 1]),
    pharynx: make('pharynx', 20, 24, false, root, [0.5, 0.5, 2, 1]), bag: make('bag', 66, 16, true, root, [0.25, 0.4, 1, -1]),
  };
  const all = Object.values(M), sameSkin = { tonsilR: 'velum', tonsilL: 'velum' };
  // The skin fades out into nothing, and what is inside the mouth must not show through there: the whole sheet is laid down
  // first, unseen, and what lies behind it is left out.
  M.bag.mesh.material = new THREE.MeshStandardMaterial({ vertexColors: true, roughness: 0.6, side: THREE.DoubleSide });
  const veil = new THREE.Mesh(M.lips.sheet.geometry, new THREE.MeshBasicMaterial({ colorWrite: false })); veil.renderOrder = -5; veil.frustumCulled = false; veil.raycast = () => {}; veil.visible = false; root.add(veil);
  M.lips.mesh.renderOrder = 3; M.roof.mesh.renderOrder = 1; M.roof.mesh.material.depthWrite = false;

  for (const p of MOUTH_PARTS) registry.parts.set(`mouth_${p.id}`, { nodeId: `mouth_${p.id}`, kind: 'mouth', mouth: p.id, displayName: p.name });
  all.forEach((m) => { m.mesh.userData.soft = true; });
  const own = (m, id) => { m.mesh.userData.ownerId = `mouth_${id}`; };
  own(M.lipBand, 'lipUpper'); own(M.floor, 'floor'); own(M.frenum, 'tongueUnder'); own(M.velum, 'palateSoft'); own(M.tonsilR, 'throat'); own(M.tonsilL, 'throat'); own(M.pharynx, 'throat'); own(M.bag, 'throat'); own(M.roof, 'palateHard');
  M.tongue.mesh.userData.partAt = (hit) => { const [x, y] = [hit.uv.x, hit.uv.y], w = 13; return `mouth_${Math.abs(x) > 19 ? 'tongueUnder' : y < 72 && x < -w ? 'tongueSideR' : y < 72 && x > w ? 'tongueSideL' : 'tongueTop'}`; };
  M.lips.mesh.userData.partAt = (hit) => { const u = ((hit.uv.x % 200) + 200) % 200, v = hit.uv.y; if (v < -1 && (u < 20 || u > 180)) return 'mouth_cheekL'; if (v < -1 && u > 80 && u < 120) return 'mouth_cheekR'; return u < 100 ? 'mouth_lipUpper' : 'mouth_lipLower'; };

  /* ---------- the jaw joint, fetched when it is first needed ---------- */
  let joint = null, asked = null;
  const bone = new THREE.MeshStandardMaterial({ color: '#E6DCC4', roughness: 0.72 }), skull = new THREE.MeshStandardMaterial({ color: '#D9CDB2', roughness: 0.8, transparent: true, opacity: 1 });
  const disc = new THREE.MeshPhysicalMaterial({ color: '#7FA9CC', roughness: 0.42, clearcoat: 0.35 });
  // the cut edge of the bone fades into the jaw in front of it, and the skull piece into nothing
  for (const [m, code] of [[bone, 'diffuseColor.a *= smoothstep(-15.0, -21.0, vAt.z) ;'], [skull, 'diffuseColor.a *= smoothstep(61.0, 47.0, vAt.y) * smoothstep(-87.0, -78.0, vAt.z) * smoothstep(-29.0, -37.0, vAt.z);']]) {
    m.transparent = true;
    m.onBeforeCompile = (s) => { s.vertexShader = s.vertexShader.replace('#include <common>', '#include <common>\nvarying vec3 vAt;').replace('#include <begin_vertex>', '#include <begin_vertex>\nvAt = position;'); s.fragmentShader = s.fragmentShader.replace('#include <common>', '#include <common>\nvarying vec3 vAt;').replace('#include <color_fragment>', `#include <color_fragment>\n${code}`); };
    m.customProgramCacheKey = () => code;
  }
  function needJoint() {
    asked ||= loadJoint().then((scene) => {
      joint = { ramus: [], disc: [], socket: [] };
      const list = []; scene.traverse((o) => { if (o.isMesh) list.push(o); });
      for (const o of list) {
        const name = o.name || o.parent.name, [, what, side] = name.match(/joint_(\w+?)_(left|right)/), id = side === 'left' ? 'jointL' : 'jointR';
        o.updateWorldMatrix(true, false); const g = o.geometry.clone().applyMatrix4(o.matrixWorld);
        const mesh = new THREE.Mesh(g, what === 'ramus' ? bone : what === 'disc' ? disc : skull);
        mesh.name = `mouth_${what}_${side}`; mesh.visible = false; mesh.userData = { kind: 'mouth', ownerId: `mouth_${id}`, side: id };
        (what === 'ramus' ? lower : root).add(mesh); joint[what].push(mesh); mesh.renderOrder = what === 'socket' ? 2 : 0;
      }
      draw(); stage.invalidate();
    }).catch((e) => { asked = null; console.error('Jaw joint could not be loaded', e); });
    return asked;
  }

  /* ---------- what a treatment uses ---------- */
  const steel = new THREE.MeshStandardMaterial({ color: '#C9D1D9', metalness: 0.85, roughness: 0.28 }), grip = new THREE.MeshStandardMaterial({ color: '#3E5C76', roughness: 0.5 });
  const clear = new THREE.MeshPhysicalMaterial({ color: '#BFE3F2', transparent: true, opacity: 0.42, roughness: 0.12, clearcoat: 1, depthWrite: false }), white = new THREE.MeshStandardMaterial({ color: '#F2F4F6', roughness: 0.6 });
  const light = new THREE.MeshBasicMaterial({ color: '#FF7A5C' }), calcium = new THREE.MeshStandardMaterial({ color: '#D8C48E', roughness: 0.9, flatShading: true });
  const rod = (r0, r1, from, to, m) => { const o = new THREE.Mesh(new THREE.CylinderGeometry(r1, r0, to - from, 20), m); o.position.y = (from + to) / 2; return o; };
  // every tool points down at y = 0
  const TOOLS = {
    needle: () => [rod(0.16, 0.22, 0, 14, steel), rod(1.5, 1.5, 14, 17, steel), rod(2.4, 2.4, 17, 44, clear), rod(1.6, 1.6, 26, 56, white)],
    applicator: () => [rod(1.3, 1.1, 0, 3.4, white), rod(0.75, 0.75, 3.4, 50, grip)],
    punch: () => [rod(1.5, 1.5, 0, 7, steel), rod(1.5, 2.6, 7, 11, steel), rod(2.6, 2.6, 11, 48, grip)],
    blade: () => { const s = new THREE.Shape(); s.moveTo(0, 0); s.quadraticCurveTo(2.6, 3, 2.2, 9); s.lineTo(0, 9); const b = new THREE.Mesh(new THREE.ExtrudeGeometry(s, { depth: 0.25, bevelEnabled: false }), steel); b.position.set(-1.1, 0, -0.12); return [b, rod(1.3, 1.6, 9, 48, steel)]; },
    laser: () => [new THREE.Mesh(new THREE.SphereGeometry(0.55, 16, 12), light), rod(0.4, 0.5, 0.3, 8, steel), rod(1.4, 2.1, 8, 14, steel), rod(2.1, 2.1, 14, 50, grip)],
    scraper: () => { const b = new THREE.Mesh(new THREE.TorusGeometry(8, 0.55, 10, 40, Math.PI), steel); b.rotation.x = Math.PI; b.position.y = 8.4; const c = [-8, 8].map((x) => { const q = rod(0.55, 0.55, 8.4, 52, steel); q.position.x = x; return q; }); return [b, ...c]; },
  };
  const tools = {}, UP = new THREE.Vector3(0, 1, 0), P0 = new THREE.Vector3(), N0 = new THREE.Vector3();
  const gel = new THREE.Mesh(new THREE.SphereGeometry(1, 32, 16), new THREE.MeshPhysicalMaterial({ color: '#CFEAF5', transparent: true, opacity: 0.55, roughness: 0.05, clearcoat: 1, depthWrite: false })); gel.renderOrder = 4;
  const stone = new THREE.Mesh(new THREE.IcosahedronGeometry(1.5, 1), calcium); stone.scale.set(1, 0.85, 1.35);
  const splint = make('guard', 90, 28, false, registry.nodes.arch_upper, [0.5, 0.5, 1, -1]); all.push(splint); splint.mesh.material = clear; splint.mesh.renderOrder = 5;
  const extras = [gel, stone]; for (const o of extras) { o.visible = false; root.add(o); }
  // the point of a surface that carries these mm (or, for a band, that share of its length), in its own frame
  function pointOn(m, x, y, u) {
    const g = m.sheet.geometry, at = g.attributes, n = at.position.count; let best = 0, d0 = 1e9;
    if (u != null) best = Math.round(u * m.sheet.nu) * (m.sheet.nv + 1) + (m.sheet.nv >> 1);
    else for (let i = 0; i < n; i++) { let a = Math.abs(at.uv.getX(i) - x); if (m.name === 'lips') a = Math.min(a, 200 - a); const d = a * a + (at.uv.getY(i) - y) ** 2; if (d < d0) { d0 = d; best = i; } }
    P0.fromBufferAttribute(at.position, best); N0.fromBufferAttribute(at.normal, best); return m.mesh.parent;
  }
  function props(P) {
    const T = P?.tool, m = T && M[T.mesh || T.sheet];
    if (T && !tools[T.kind]) { const g = tools[T.kind] = new THREE.Group(); g.add(...TOOLS[T.kind]()); g.traverse((o) => { o.raycast = () => {}; }); }
    for (const [k, g] of Object.entries(tools)) g.visible = !!m && k === T.kind;
    if (m) {
      const g = tools[T.kind], parent = pointOn(m, T.x, T.y, T.u); if (g.parent !== parent) parent.add(g);
      // held from where the dentist looks in, a little from the side, so the place stays in view
      const [vx, vy, vz] = mouthPart(P.part).view.dir, cheek = /cheek/.test(P.part) ? -Math.sign(vx) : 0, side = cheek ? -cheek : 1;
      const dir = T.kind === 'scraper' ? new THREE.Vector3(0, 0.3, 1).normalize() : new THREE.Vector3(vx + 0.6 * side * vz, vy - 0.35, vz - 0.6 * side * vx).normalize().addScaledVector(N0, 0.25).normalize();
      g.position.copy(P0).addScaledVector(dir, T.lift || 0); g.quaternion.setFromUnitVectors(UP, dir);
    }
    gel.visible = !!P?.gel && P.gel.r > 0.05;
    if (gel.visible) { pointOn(M[P.gel.sheet], P.gel.x, P.gel.y).add(gel); gel.position.copy(P0); gel.quaternion.setFromUnitVectors(UP, N0); gel.scale.set(P.gel.r, P.gel.r * 0.3, P.gel.r); }
    stone.visible = P?.stone != null && P.stone < 1;
    if (stone.visible) { pointOn(M.floor, 4, 8).add(stone); stone.position.copy(P0).add(N0.set(0, 0.2 + 13 * P.stone, 9 * P.stone * P.stone)); }
    splint.mesh.visible = P?.guard != null;
    if (splint.mesh.visible) { const k = JSON.stringify(shapeNow()); if (splint.done !== k) { guard(splint.sheet, shapeNow()); splint.done = k; } splint.mesh.position.set(0, -18 * P.guard, 14 * P.guard); }
  }

  /* ---------- what is shown now ---------- */
  const now = { ...HOME }, goal = { ...HOME };
  let ground = null, shown = null, open = -1, gumKey = null; const did = {};
  // each surface is worked out again only when something it depends on has changed
  const redo = (name, sig, fn) => { const k = JSON.stringify(sig); if (did[name] !== k) { did[name] = k; fn(); } };
  const st = () => store.get(), look = () => { const s = st(); return s.preview?.mouth || s.mouth; };
  const issuesOf = (id) => (st().preview?.mouth ? st().preview.mouth.findings?.[id] || [] : st().mouth.findings[id] || []);
  const shapeNow = () => ({ wide: st().profile?.archWidth ?? 1, deep: st().profile?.archDepth ?? 1 });

  // Findings as spots on the surfaces, and as lumps in them.
  function marks() {
    const s = st(), P = s.preview?.mouth, spots = {}, lumps = { tongue: [], floor: [], lips: [], velum: [], roof: [] };
    const put = (sheet, x, y, r, w, kind, k = 1) => { (spots[sheet] ||= []).push([x, y, r, w || 1, kind, k]); };
    const lump = (sheet, x, y, r, h, id) => lumps[sheet].push({ x, y, v: y, r, h, under: id === 'tongueUnder' });
    for (const part of MOUTH_PARTS) {
      const list = issuesOf(part.id); let n = 0;
      for (const issue of list) {
        if (WHOLE[issue]) { for (const q of WHOLE[issue](part.id)) put(...q); continue; }
        const A = AT[part.id], here = A && A[1 + (n % (A.length - 1))];
        if (KIND[issue] && here) { put(A[0], here[0], here[1], here[2] * (issue === 'thrush' || issue === 'lace' ? 2.2 : issue === 'ulcer' ? 0.85 : 1.15), here[3] || 1, KIND[issue]); n++; }
        else if (issue === 'lump' && here) { lump(A[0], here[0], here[1], 4.4, 3.4, part.id); put(A[0], here[0], here[1], 4.4, 1, KIND.pink, 0.7); n++; }
        else if (issue === 'boneBump') { if (part.id === 'palateHard') lump('roof', 0, 2, 7.5, 3.4); else for (const k of [-1, 1]) lump('floor', 10.5 * k, 2, 5, 3.4); }
        else if (issue === 'swelling') { if (part.id === 'floor') { lump('floor', 7, 1, 8.5, 6); } else lump('lips', part.id === 'lipUpper' ? 56 : 144, 5, 13, 4.6); }
        else if (issue === 'ductStone') { lump('floor', 4, 8, 3.2, 2.2); put('floor', 4, 8, 1.5, 1.4, KIND.whitePatch, 0.8); put('floor', 4, 7, 5, 1, KIND.redPatch, 0.5); }
      }
    }
    if (issuesOf('throat').length) { // the tonsils carry the throat's findings
      const l = issuesOf('throat'); let n = 0;
      for (const i of l) if (KIND[i]) put(n++ % 2 ? 'tonsilR' : 'tonsilL', (n % 2 ? 60 : -60) + 8, 12, i === 'ulcer' ? 2.2 : 3.2, 1, KIND[i]); else if (i === 'lump') put('tonsilL', 68, 12, 3, 1, KIND.pink);
      if (l.includes('bigTonsil')) { put('tonsilR', -52, 12, 9, 1, KIND.redPatch, 0.55); put('tonsilL', 68, 12, 9, 1, KIND.redPatch, 0.55); }
    }
    for (const q of P?.spots || []) put(...q);
    for (const q of P?.lumps || []) lump(...q);
    return { spots, lumps };
  }

  // the roof of the mouth: the gum's own vault, a hair lower, so it can carry findings
  function roof(lumps, spots) {
    const g = gums.meshes.gum_upper.geometry, v = g.userData.vault, pos = g.attributes.position, m = M.roof;
    if (m.sheet.nu !== v.rows || m.sheet.nv !== v.cols) { m.sheet.geometry.dispose(); m.sheet = new Sheet(v.rows, v.cols, false, [0.5, 0.5, 1, -1]); m.mesh.geometry = m.sheet.geometry; }
    m.sheet.fill((a, b) => {
      const r = Math.round(a * v.rows), c = Math.round(b * v.cols), i = v.at(r, c), x = pos.getX(i), z = pos.getZ(i); let y = pos.getY(i) - 0.16;
      for (const l of lumps) { const d = Math.hypot(x - l.x, z - l.y); if (d < l.r) y -= l.h * (0.5 + 0.5 * Math.cos((d / l.r) * Math.PI)); }
      // only where something is wrong; the gum's own roof shows everywhere else
      let al = 0; for (const [sx, sz, r2, w] of [...spots, ...lumps.map((l) => [l.x, l.y, l.r, 1])]) al = Math.max(al, 1 - THREE.MathUtils.smoothstep(Math.hypot(x - sx, (z - sz) / w) / (r2 * 1.5 + 1.5), 0.7, 1));
      const e = Math.min(b, 1 - b) * v.cols; al *= Math.min(1, Math.max(0, (e - 0.3) / 1.6)) * Math.min(1, Math.max(0, (v.rows - r) / 6));
      return { p: [x, y, z], uv: [x, z], c: [0.7, 0.34, 0.31, al], f: [0, 0.3, 0.8] };
    });
  }
  const backEdge = () => { const g = gums.meshes.gum_upper.geometry, v = g.userData.vault, p = g.attributes.position, r = 3; return Array.from({ length: v.cols + 1 }, (_, c) => { const i = v.at(r, c); return [p.getX(i), p.getY(i) - 0.5, p.getZ(i)]; }).sort((a, b) => a[0] - b[0]); };

  function setSpots(spots) {
    for (const m of all) {
      const U = m.mesh.material.userData.spots, list = spots[m.name] || [];
      if (!U) continue;
      for (let i = 0; i < SPOTS; i++) { const q = list[i]; if (q) { U.uSpots.value[i].copy(wrap.set(q[0], q[1], q[2], q[3])); U.uSpotK.value[i].set(q[4], q[5]); } else U.uSpotK.value[i].set(0, 0); }
    }
  }

  function draw() {
    const s = st(), L = look(), P = s.preview?.mouth, on = !!(P || (s.mouth.on && !s.preview)), part = L?.part ? mouthPart(L.part) : null, jointView = on && !!part?.view.joint;
    const soft = on && !jointView && s.mode !== 'xray', a = hinge.rotation.x / JAW, up = s.layers.upper, low = s.layers.lower;
    if (jointView) needJoint();
    for (const m of all) if (m !== splint) m.mesh.visible = soft && (m.name === 'roof' ? up && s.layers.gums : ['tongue', 'floor', 'frenum'].includes(m.name) ? low : true);
    M.frenum.mesh.visible &&= now.up > 0.12; veil.visible = M.lips.mesh.visible;
    ground ||= stage.scene.getObjectByName('contact_shadow'); if (ground) ground.visible = !soft; // the veil would cut a piece out of it
    for (const g of ['gum_upper', 'gum_lower']) { const v = gums.meshes[g].material.userData.solid; if (v) v.value = soft ? 1 : 0; }
    if (joint) moveJoint(jointView, a, P);
    if (!on) { if (shown !== false) props(null); shown = false; return; }
    if (soft) {
      const { spots, lumps } = marks(), shape = shapeNow(), G = gums.meshes.gum_upper.geometry, tie = P?.lipTie ?? (issuesOf('lipUpper').includes('lipTie') ? 1 : 0), big = issuesOf('throat').includes('bigTonsil') ? 1.55 : 0.85;
      if (G !== gumKey) { gumKey = G; did.velum = did.roof = did.lipBand = null; }
      redo('tongue', [now, shape, lumps.tongue], () => tongue(M.tongue.sheet, now, shape, lumps.tongue));
      redo('frenum', [now, shape, P?.cut], () => frenum(M.frenum.sheet, now, shape, P?.cut || 0));
      redo('floor', [shape, lumps.floor], () => floor(M.floor.sheet, shape, lumps.floor));
      if (M.roof.mesh.visible) redo('roof', [spots.roof, lumps.roof], () => roof(lumps.roof, spots.roof || []));
      redo('spots', spots, () => setSpots(spots));
      const raise = P?.raise ?? (tie && L?.part === 'lipUpper' ? 1 : 0);
      redo('lips', [a, shape, lumps.lips, raise], () => {
        M.lips.sheet.opening(a, JSON.stringify([shape, lumps.lips, raise]), (k) => lips(M.lips.sheet, k, shape, lumps.lips, raise)); did.lipBand = null;
        const L0 = M.lips.sheet, Q = L0.geometry.attributes.position, from = []; for (let u = 0; u <= L0.nu; u += 2) { const i = u * (L0.nv + 1); from.push([Q.getX(i), Q.getY(i), Q.getZ(i)]); } bag(M.bag.sheet, from, a);
      });
      redo('lipBand', tie, () => {
        const V = G.userData.midline || [[0, 22, 25], [0, 9, 29.5]], q = (y) => { pointOn(M.lips, 50, y); return P0.toArray(); };
        lipBand(M.lipBand.sheet, tie, (t) => V[0].map((x, i) => x + (V[1][i] - x) * t), (t) => q(-13 + 11 * t));
      });
      redo('velum', [a, shape, lumps.velum], () => M.velum.sheet.opening(a, JSON.stringify([shape, lumps.velum, G.uuid]), (k) => velum(M.velum.sheet, k, shape, backEdge(), lumps.velum)));
      redo('throat', [a, shape, big], () => { pharynx(M.pharynx.sheet, a); tonsil(M.tonsilR.sheet, -1, big, shape); tonsil(M.tonsilL.sheet, 1, big, shape); });
    }
    open = a; shown = true; props(P);
  }

  // The head of the jaw turns first and then slides forward, with the disc between it and the skull.
  const calm = new THREE.Color('#7FA9CC'), hot = new THREE.Color('#E0483C');
  function moveJoint(on, a, P) {
    let load = P?.load ?? 0;
    for (const [what, list] of Object.entries(joint)) for (const o of list) {
      o.visible = on; if (!on) continue;
      const bad = issuesOf(o.userData.side), locked = bad.includes('locked'), slip = locked || bad.includes('slipped') || bad.includes('clicking') ? 1 : 0, back = locked ? 1 : slip ? 1 - THREE.MathUtils.smoothstep(a, 0.45, 0.55) : 0;
      if (P?.load == null && look()?.part === o.userData.side && bad.some((x) => x === 'jointPain' || x === 'locked')) load = 0.85;
      if (what === 'disc') { const f = a * 9; o.position.set(0, -f * 0.55 - slip * back * 1.6, f * 0.8 + slip * back * 6.5); }
    }
    disc.color.copy(calm).lerp(hot, load); disc.emissive.copy(hot).multiplyScalar(0.35 * load);
  }

  stage.addTicker((dt) => {
    let busy = false;
    for (const q of Object.keys(HOME)) { const d = goal[q] - now[q]; if (Math.abs(d) > 5e-4) { now[q] += d * (1 - Math.exp(-dt * 7.5)); busy = true; } else now[q] = goal[q]; }
    if (st().mouth.on || st().preview?.mouth || shown) draw();
    return busy;
  });
  function aim() { // how the tongue should be held for what is looked at
    const s = st(), P = s.preview?.mouth, part = mouthPart(look()?.part), pose = { ...HOME, ...(part?.view.pose || {}), ...(P?.pose || {}) };
    pose.tie = P?.tie ?? (issuesOf('tongueUnder').includes('tongueTie') ? 1 : 0);
    Object.assign(goal, pose); if (!shown || P?.jump) Object.assign(now, goal);
  }
  store.subscribe((s, ch) => { if (['mouth', 'preview', 'layers', 'profile', 'gumStyle', 'mode', 'teeth'].some((k) => ch.has(k))) { aim(); draw(); stage.invalidate(); } });

  // its shaders are made ready in the background, or the first look into the mouth would stand still for a second
  async function warm() {
    const sheet = M.lips.sheet, sig = () => JSON.stringify([shapeNow(), marks().lumps.lips, 0]);
    for (let k = 4; k >= 0; k--) { await new Promise((r) => setTimeout(r, 90)); if (!shown) sheet.opening(k / 4, sig(), (a) => lips(sheet, a, shapeNow(), marks().lumps.lips, 0)); }
    // made for the way the picture is drawn: straight to the screen on Fast, through the finishing steps otherwise
    const R = stage.renderer, T = st().quality === 'low' ? null : new THREE.WebGLRenderTarget(4, 4, { type: THREE.HalfFloatType });
    R.setRenderTarget(T); const ready = R.compileAsync?.(stage.scene, stage.camera); R.setRenderTarget(null);
    await ready?.catch(() => {}); T?.dispose();
  }

  return { M, draw, warm, needJoint, targets: () => [...all.filter((m) => m !== splint).map((m) => m.mesh), ...(joint ? Object.values(joint).flat() : [])].filter((m) => m.visible), get pose() { return now; }, isJoint, MOUTH_W };
}
