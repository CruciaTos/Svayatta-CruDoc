// The patient's own scan (STL, PLY, OBJ) on screen, ready to be tapped. Its own small scene, thrown away on close.
import * as THREE from 'three';
import { TrackballControls } from 'three/examples/jsm/controls/TrackballControls.js';
import { readScan } from '../fit/surface.js';

export function readScanFile(file) {
  return new Promise((done, fail) => {
    const worker = new Worker(new URL('../../../cbct_viewer/src/mesh/parse.worker.js', import.meta.url), { type: 'module' });
    const end = (f, v) => { worker.terminate(); f(v); };
    worker.onmessage = (e) => (e.data.error ? end(fail, new Error(e.data.error)) : end(done, e.data));
    worker.onerror = () => end(fail, new Error('CruDoc could not read this 3D file.'));
    file.arrayBuffer().then((buffer) => worker.postMessage({ id: 1, buffer, name: file.name }, [buffer]), () => end(fail, new Error('CruDoc could not read this 3D file.')));
  });
}

// Which way the biting side faces: a scan is an open shell, so its surface as a whole points that way.
function facing(mesh) {
  const p = mesh.positions, ix = mesh.indices, n = mesh.triangles;
  const a = new THREE.Vector3(), b = new THREE.Vector3(), c = new THREE.Vector3(), out = new THREE.Vector3(), mid = new THREE.Vector3(); let area = 0;
  for (let t = 0; t < n; t++) {
    const [i, j, k] = ix ? [ix[t * 3], ix[t * 3 + 1], ix[t * 3 + 2]] : [t * 3, t * 3 + 1, t * 3 + 2];
    a.fromArray(p, i * 3); b.fromArray(p, j * 3); c.fromArray(p, k * 3);
    const centre = a.clone().add(b).add(c).divideScalar(3); b.sub(a).cross(c.sub(a)); const s = b.length();
    out.add(b); mid.addScaledVector(centre, s); area += s;
  }
  mid.divideScalar(area || 1);
  const box = mesh.bounds, size = [box[1] - box[0], box[3] - box[2], box[5] - box[4]];
  if (out.length() < area * 0.04) out.set(0, 0, 0).setComponent(size.indexOf(Math.min(...size)), 1); // a closed model: along its thinnest side
  out.normalize();
  // the front of a jaw is where most of the surface sits, away from the open back
  const front = mid.clone().sub(new THREE.Vector3((box[0] + box[1]) / 2, (box[2] + box[3]) / 2, (box[4] + box[5]) / 2));
  front.addScaledVector(out, -front.dot(out));
  if (front.length() < 0.5) front.set(0, 1, 0).addScaledVector(out, -out.y);
  return { out, front: front.normalize(), mid, size: Math.max(...size) };
}

export function createScanView(mesh, arch, { onTap, onMove }) {
  const el = document.createElement('div'); el.className = 'fit-canvas';
  const renderer = new THREE.WebGLRenderer({ antialias: true, alpha: true });
  renderer.setPixelRatio(Math.min(2, window.devicePixelRatio || 1)); el.append(renderer.domElement);
  const scene = new THREE.Scene(), camera = new THREE.PerspectiveCamera(26, 1, 1, 2000);
  scene.add(new THREE.HemisphereLight(0xffffff, 0x8d95a3, 1.5));
  const key = new THREE.DirectionalLight(0xffffff, 1.9); key.position.set(-0.5, 0.8, 1); camera.add(key); scene.add(camera);
  const bvh = readScan(mesh.positions, mesh.indices), geometry = bvh.geometry;
  if (mesh.normals) geometry.setAttribute('normal', new THREE.BufferAttribute(mesh.normals, 3)); else geometry.computeVertexNormals();
  if (mesh.colors) geometry.setAttribute('color', new THREE.BufferAttribute(mesh.colors, 3, mesh.colors instanceof Uint8Array || mesh.colors instanceof Uint8ClampedArray));
  const material = new THREE.MeshStandardMaterial({ color: mesh.colors ? 0xffffff : 0xece1c9, vertexColors: !!mesh.colors, roughness: 0.55, side: THREE.DoubleSide });
  scene.add(new THREE.Mesh(geometry, material));

  const way = facing(mesh), controls = new TrackballControls(camera, renderer.domElement);
  controls.rotateSpeed = 2.6; controls.zoomSpeed = 1.1; controls.panSpeed = 0.5; controls.staticMoving = true;
  // charts show the patient's right on the left: front teeth up for the upper jaw, down for the lower
  function look(turned = false) {
    const far = (way.size * 0.62) / Math.tan(THREE.MathUtils.degToRad(13)) / Math.min(1, camera.aspect);
    camera.up.copy(way.front).multiplyScalar(arch === 'upper' ? 1 : -1);
    controls.target.copy(way.mid); camera.position.copy(way.mid).addScaledVector(way.out, turned ? -far : far);
    controls.minDistance = far * 0.15; controls.maxDistance = far * 2.5; draw();
  }
  let turned = false, frame = 0;
  function draw() { if (!frame) frame = requestAnimationFrame(() => { frame = 0; controls.update(); renderer.render(scene, camera); onMove(); }); }
  controls.addEventListener('change', draw);
  const size = () => { const w = el.clientWidth, h = el.clientHeight; if (!w || !h) return; renderer.setSize(w, h); camera.aspect = w / h; camera.updateProjectionMatrix(); controls.handleResize(); draw(); };
  const watch = new ResizeObserver(size); watch.observe(el);

  // a tap marks; a drag turns the scan
  let down = null; const pointers = new Set();
  const dom = renderer.domElement;
  dom.addEventListener('pointerdown', (e) => { pointers.add(e.pointerId); down = pointers.size === 1 ? { x: e.clientX, y: e.clientY } : null; draw(); });
  dom.addEventListener('pointermove', () => pointers.size && draw());
  dom.addEventListener('wheel', () => draw(), { passive: true });
  const up = (e) => { pointers.delete(e.pointerId); };
  dom.addEventListener('pointercancel', (e) => { up(e); down = null; });
  dom.addEventListener('pointerup', (e) => {
    up(e); const from = down; down = null; draw();
    if (!from || Math.hypot(e.clientX - from.x, e.clientY - from.y) > 7) return;
    const r = dom.getBoundingClientRect(), ray = new THREE.Raycaster();
    ray.setFromCamera(new THREE.Vector2(((e.clientX - r.left) / r.width) * 2 - 1, 1 - ((e.clientY - r.top) / r.height) * 2), camera);
    const hit = bvh.raycastFirst(ray.ray, THREE.DoubleSide); if (hit) onTap(hit.point.toArray());
  });
  const v = new THREE.Vector3();
  return {
    el, bvh, size,
    // where a marked point is on screen, or null when it is behind the scan
    project(p) {
      v.fromArray(p); const dir = v.clone().sub(camera.position), far = dir.length(), hit = bvh.raycastFirst(new THREE.Ray(camera.position.clone(), dir.normalize()), THREE.DoubleSide);
      if (hit && hit.distance < far - 0.8) return null;
      v.project(camera); return Math.abs(v.x) > 1 || Math.abs(v.y) > 1 ? null : { x: ((v.x + 1) / 2) * el.clientWidth, y: ((1 - v.y) / 2) * el.clientHeight };
    },
    turn() { turned = !turned; look(turned); },
    start() { size(); look(); },
    destroy() { watch.disconnect(); cancelAnimationFrame(frame); controls.dispose(); geometry.dispose(); material.dispose(); renderer.dispose(); renderer.forceContextLoss(); el.remove(); },
  };
}
