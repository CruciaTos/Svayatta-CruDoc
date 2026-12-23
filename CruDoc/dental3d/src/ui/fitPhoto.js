// A photo that can be dragged, zoomed and tapped. Points are pixels of the photo. The photo stays on this device.
export async function readPhoto(file) {
  let bmp; try { bmp = await createImageBitmap(file); } catch { throw new Error('This picture could not be opened. Use a JPG or PNG.'); }
  const k = Math.min(1, 2400 / Math.max(bmp.width, bmp.height)), c = document.createElement('canvas');
  c.width = Math.round(bmp.width * k); c.height = Math.round(bmp.height * k); c.getContext('2d').drawImage(bmp, 0, 0, c.width, c.height); bmp.close(); return c;
}

export function createPhotoView(picture, { onTap, onMove }) {
  const el = document.createElement('div'); el.className = 'fit-canvas'; el.append(picture); picture.className = 'fit-photo';
  let k = 1, x = 0, y = 0, least = 1, moved = 0, touched = false; const at = new Map();
  const put = () => { picture.style.transform = `translate(${x}px, ${y}px) scale(${k})`; onMove(); };
  function fit() {
    const w = el.clientWidth, h = el.clientHeight; if (!w || !h) return;
    least = Math.min(w / picture.width, h / picture.height); if (!touched) { k = least; x = (w - picture.width * k) / 2; y = (h - picture.height * k) / 2; } put();
  }
  const zoom = (cx, cy, by) => { const n = Math.min(least * 12, Math.max(least * 0.8, k * by)); x = cx - ((cx - x) * n) / k; y = cy - ((cy - y) * n) / k; k = n; touched = true; put(); };
  const watch = new ResizeObserver(fit); watch.observe(el);
  const local = (e) => { const r = el.getBoundingClientRect(); return { x: e.clientX - r.left, y: e.clientY - r.top }; };
  el.addEventListener('pointerdown', (e) => { el.setPointerCapture(e.pointerId); if (!at.size) moved = 0; at.set(e.pointerId, local(e)); if (at.size > 1) moved = 99; });
  el.addEventListener('pointermove', (e) => {
    const was = at.get(e.pointerId); if (!was) return; const now = local(e);
    if (at.size === 1) { moved += Math.hypot(now.x - was.x, now.y - was.y); if (moved > 7) { x += now.x - was.x; y += now.y - was.y; touched = true; put(); } } else if (at.size === 2) {
      const other = [...at.entries()].find(([id]) => id !== e.pointerId)[1];
      zoom(other.x, other.y, Math.hypot(now.x - other.x, now.y - other.y) / (Math.hypot(was.x - other.x, was.y - other.y) || 1));
    }
    at.set(e.pointerId, now);
  });
  el.addEventListener('pointercancel', (e) => at.delete(e.pointerId));
  el.addEventListener('pointerup', (e) => {
    const p = local(e), known = at.delete(e.pointerId); if (!known || at.size || moved > 7) return;
    const px = (p.x - x) / k, py = (p.y - y) / k; if (px >= 0 && py >= 0 && px <= picture.width && py <= picture.height) onTap([px, py]);
  });
  el.addEventListener('wheel', (e) => { e.preventDefault(); const p = local(e); zoom(p.x, p.y, Math.exp(-e.deltaY * 0.0015)); }, { passive: false });
  return { el, start: fit, size: fit, project: (p) => ({ x: p[0] * k + x, y: p[1] * k + y }), destroy() { watch.disconnect(); el.remove(); } };
}
