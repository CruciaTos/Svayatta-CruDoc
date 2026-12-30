import { useEffect, useRef, useState } from 'react'
import { CAMERA, makeTracker, measure, smoother } from './pose.js'
import { fromBehind, loadCv, makePoints, tapsFor, travel } from './points.js'

const WHY = {
  NotAllowedError: 'The browser blocked the camera. Allow it for this page in the address bar, then try again.',
  NotFoundError: 'No camera was found on this device.',
  NotReadableError: 'Another app is using the camera. Close it, then try again.',
}
export const canMeasure = (m) => !!(CAMERA[m.id] || tapsFor(m))

function paint(c, v, px) {
  if (c.width !== v.videoWidth || c.height !== v.videoHeight) { c.width = v.videoWidth; c.height = v.videoHeight }
  const g = c.getContext('2d')
  g.clearRect(0, 0, c.width, c.height)
  if (!px?.length) return
  const u = c.width / 640
  const path = () => { g.beginPath(); px.forEach((p, i) => (i ? g.lineTo(p.x, p.y) : g.moveTo(p.x, p.y))); g.stroke() }
  g.lineCap = g.lineJoin = 'round'
  g.strokeStyle = '#fff'; g.lineWidth = 11 * u; path()
  g.strokeStyle = '#3155e0'; g.lineWidth = 6 * u; path()
  px.forEach((p) => { g.beginPath(); g.arc(p.x, p.y, 9 * u, 0, 7); g.fillStyle = '#fff'; g.fill(); g.lineWidth = 4 * u; g.stroke() })
}

// Two ways to get a reading. Both give look(video) -> { px, deg }, with deg null while there is no angle.
async function bodyReader(m, side) {
  const t = await makeTracker()
  return {
    look(v) { const got = measure(t.detectForVideo(v, performance.now()).landmarks[0], m.id, side, v.videoWidth, v.videoHeight); return { px: got?.px, deg: got?.deg ?? null } },
    close: () => t.close(),
  }
}
async function pointReader() {
  await loadCv()
  const pts = makePoints(), moved = travel(), small = document.createElement('canvas')
  const g = small.getContext('2d', { willReadFrequently: true })
  let k = 1
  return {
    look(v) {
      k = Math.min(1, 640 / Math.max(v.videoWidth, v.videoHeight))
      const w = Math.round(v.videoWidth * k), h = Math.round(v.videoHeight * k)
      if (small.width !== w || small.height !== h) { small.width = w; small.height = h }
      g.drawImage(v, 0, 0, w, h)
      const lost = pts.step(small) === 'lost'
      if (lost) moved.clear()
      const j = pts.joints
      return { px: j.map((p) => ({ x: p.x / k, y: p.y / k })), deg: j.length === 3 ? moved.add(j) : null, count: j.length, lost }
    },
    // The start position is where the limb is at the third tap, or when "Set as start" is pressed.
    tap(x, y) { const ok = pts.add(x * k, y * k); if (pts.joints.length === 3) moved.add(pts.joints); return ok },
    zero() { moved.clear(); if (pts.joints.length === 3) moved.add(pts.joints) },
    clear() { pts.clear(); moved.clear() },
    close: () => pts.close(),
  }
}

// Follows one joint and offers the highest steady angle it saw. Nothing is recorded or sent.
export default function Camera({ m, side, sideName, onUse, onClose }) {
  const spec = CAMERA[m.id], taps = tapsFor(m)
  const dlg = useRef(null), video = useRef(null), canvas = useRef(null), best = useRef(null), reader = useRef(null), smooth = useRef(smoother())
  const [mode, setMode] = useState(spec ? 'body' : 'points')
  const [face, setFace] = useState('user')
  const [tries, setTries] = useState(0)
  const [state, setState] = useState('load')
  const [error, setError] = useState('')
  const [live, setLive] = useState(null)
  const [peak, setPeak] = useState(null)
  const [count, setCount] = useState(0)
  const [hint, setHint] = useState('')

  const fresh = () => { smooth.current.clear(); best.current = null; setPeak(null); setLive(null) }
  useEffect(() => { dlg.current.showModal() }, [])

  useEffect(() => {
    let off = false, stream, raf, lastT = -1
    fresh(); setState('load'); setError(''); setCount(0); setHint('')
    const stop = () => { stream?.getTracks().forEach((t) => t.stop()); reader.current?.close(); reader.current = null }
    const fail = (text) => { if (!off) { setError(text); setState('error') } stop() }
    const tick = () => {
      if (off) return
      raf = requestAnimationFrame(tick)
      const v = video.current
      if (v.readyState < 2 || v.currentTime === lastT) return
      lastT = v.currentTime
      try {
        const got = reader.current.look(v)
        paint(canvas.current, v, got.px)
        if (got.count !== undefined) setCount(got.count)
        // The highest angle is kept, since it was seen before the points were lost.
        if (got.lost) setHint('Lost the points. Go back to the start position and tap all three again.')
        if (got.deg === null) { smooth.current.clear(); setLive(null); return }
        const s = smooth.current.add(got.deg)
        if (s === null) return
        const r = Math.round(s)
        setLive(r)
        if (best.current === null || r > best.current) { best.current = r; setPeak(r) }
      } catch { cancelAnimationFrame(raf); fail('Tracking stopped working. Try again, or type the angle in.'); off = true }
    }
    ;(async () => {
      try {
        if (!navigator.mediaDevices?.getUserMedia) throw new Error('insecure')
        stream = await navigator.mediaDevices.getUserMedia({ audio: false, video: { facingMode: face, width: { ideal: 1280 }, height: { ideal: 720 } } })
        if (off) return stop()
        video.current.srcObject = stream
        await video.current.play()
      } catch (e) { return fail(e.message === 'insecure' ? 'The camera only works on localhost or a secure (https) address.' : WHY[e.name] ?? 'The camera could not start.') }
      let made
      try { made = await (mode === 'body' ? bodyReader(m, side) : pointReader()) } catch { return fail(mode === 'body' ? 'The tracking model could not load. It needs an internet connection the first time.' : 'OpenCV could not load. Reload the page and try again.') }
      if (off) { made.close(); return stop() }
      reader.current = made
      setState('on')
      tick()
    })()
    return () => { off = true; cancelAnimationFrame(raf); stop() }
  }, [m.id, side, face, tries, mode])

  const tap = (e) => {
    if (mode !== 'points' || state !== 'on' || count >= 3) return
    const v = video.current, r = v.getBoundingClientRect()
    const k = Math.min(r.width / v.videoWidth, r.height / v.videoHeight) // the picture is fitted inside the box
    let x = (e.clientX - r.left - (r.width - v.videoWidth * k) / 2) / k
    const y = (e.clientY - r.top - (r.height - v.videoHeight * k) / 2) / k
    if (face === 'user') x = v.videoWidth - x
    if (x < 0 || y < 0 || x > v.videoWidth || y > v.videoHeight) return
    if (!reader.current.tap(x, y)) { setHint('That spot is too plain to follow. Put a small patterned sticker there, or tap a nearby edge.'); return }
    if (count === 0) fresh()
    setHint(''); setCount(count + 1)
  }
  const again = () => { reader.current?.zero?.(); fresh() }
  const retap = () => { reader.current?.clear(); setCount(0); setHint(''); fresh() }

  const name = `${sideName} ${m.label.toLowerCase()}`
  const wait = mode === 'body' ? live === null && `Looking for the ${spec.pts.map((p) => (p === 'otherHip' ? 'other hip' : p)).join(', ')}…` : hint || (count < 3 && `Tap ${count + 1} of 3: ${taps[count]}`)
  return (
    <dialog ref={dlg} className="cam" aria-labelledby="cam-h" onClose={onClose}>
      <div className="row between"><h2 id="cam-h" className="t2">{name}</h2><button type="button" className="btn line sm" onClick={onClose}>Close</button></div>
      {spec && taps && <div className="pills">{[['body', 'Find the joint for me'], ['points', 'Tap the points']].map(([k, n]) => <button type="button" key={k} aria-pressed={mode === k} onClick={() => setMode(k)}>{n}</button>)}</div>}
      <p className="mut">{mode === 'body' ? <>{spec.view === 'side' ? `Stand side-on, with the ${sideName.toLowerCase()} side nearest the camera.` : 'Face the camera.'} Keep the whole limb in view. Hold still for a moment at the furthest point.</>
        : (fromBehind(m) ? 'Point the camera at the back of the heel and keep it still. ' : 'Keep the camera still and square to the movement. ') + 'Start in the neutral position, tap three points, then move slowly in one direction. The angle is how far the joint has moved from the start.'}</p>
      <div className={'view' + (face === 'user' ? ' flip' : '') + (mode === 'points' && count < 3 ? ' aim' : '')} onClick={tap}>
        <video ref={video} muted playsInline /><canvas ref={canvas} aria-hidden="true" />
        {state === 'load' && <p className="over" role="status">Starting the camera and loading {mode === 'body' ? 'the tracking model' : 'OpenCV'}…</p>}
        {state === 'error' && <div className="over" role="alert"><p>{error}</p><button type="button" className="btn sm" onClick={() => setTries(tries + 1)}>Try again</button></div>}
      </div>
      <p className="say" role="status">{state === 'on' && wait}</p>
      <div className="row between wraps">
        <dl className="read"><div><dt>Now</dt><dd>{live === null ? '–' : live + '°'}</dd></div><div><dt>Highest</dt><dd>{peak === null ? '–' : peak + '°'}</dd></div></dl>
        <div className="row wraps">
          <button type="button" className="btn line sm" onClick={() => setFace(face === 'user' ? 'environment' : 'user')}>Switch camera</button>
          {mode === 'points' && <button type="button" className="btn line sm" disabled={!count} onClick={retap}>Tap again</button>}
          <button type="button" className="btn line sm" disabled={mode === 'points' ? count < 3 : peak === null} onClick={again}>{mode === 'points' ? 'Set as start' : 'Start again'}</button>
          <button type="button" className="btn sm" disabled={peak === null} onClick={() => { onUse(peak); onClose() }}>Use {peak === null ? 'angle' : peak + '°'}</button>
        </div>
      </div>
      <p className="fine">This is an estimate, not a goniometer reading. Video stays on this device and isn’t recorded.</p>
    </dialog>
  )
}
