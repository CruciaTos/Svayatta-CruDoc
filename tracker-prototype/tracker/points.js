// Follows points tapped on the body with OpenCV optical flow, and measures the angle between them.
// Works for joints the body model can't measure, such as the ankle and wrist. Everything runs in this browser.
import src from '../node_modules/@techstark/opencv-js/dist/opencv.js?url'

let loading
export function loadCv() {
  loading ??= new Promise((done, fail) => {
    const s = document.createElement('script')
    s.src = src
    s.onerror = () => fail(new Error('OpenCV did not load'))
    s.onload = () => {
      const t0 = Date.now()
      // The engine is ready once its classes exist. cv itself may look like a promise, so it is never resolved directly.
      const t = setInterval(() => {
        if (window.cv?.Mat) { clearInterval(t); done() } else if (Date.now() - t0 > 60000) { clearInterval(t); fail(new Error('OpenCV did not start')) }
      }, 50)
    }
    document.head.append(s)
  }).catch((e) => { loading = null; throw e })
  return loading
}

// What to tap for each joint: above it, on it, below it. The neck and back need more than three points in one flat view.
const TAP = {
  knee: ['outer thigh, near the hip', 'side of the knee', 'ankle bone'],
  ankle: ['side of the shin, below the knee', 'ankle bone', 'side of the foot, near the little toe'],
  hip: ['side of the chest', 'side of the hip', 'side of the knee'],
  shoulder: ['side of the hip', 'shoulder', 'elbow'],
  elbow: ['shoulder', 'elbow', 'wrist'],
  wrist: ['forearm, near the elbow', 'wrist', 'knuckle of the little finger'],
}
// Tilting the heel in or out is seen from behind.
const HEEL = ['middle of the calf', 'back of the heel, at ankle height', 'bottom of the heel']
const SKIP = ['hip.internal', 'hip.external', 'shoulder.internal', 'shoulder.external']
export const fromBehind = (m) => m.id === 'ankle.inversion' || m.id === 'ankle.eversion'
export const tapsFor = (m) => (SKIP.includes(m.id) ? null : fromBehind(m) ? HEEL : TAP[m.joint.id] ?? null)

// Turn from the upper arm of the angle to the lower one, -180 to 180.
export function turn([a, b, c]) {
  const x1 = a.x - b.x, y1 = a.y - b.y, x2 = c.x - b.x, y2 = c.y - b.y
  return (Math.atan2(x1 * y2 - y1 * x2, x1 * x2 + y1 * y2) * 180) / Math.PI
}
const wrap = (d) => ((((d + 180) % 360) + 360) % 360) - 180
// Degrees moved since the start position. Adds up small steps, so passing straight (180) doesn't fold the reading back.
export function travel() {
  let last = null, sum = 0
  return { add(pts) { const t = turn(pts); if (last !== null) sum += wrap(t - last); last = t; return Math.abs(sum) }, clear() { last = null; sum = 0 } }
}

const mid = (list) => { const s = [...list].sort((a, b) => a - b); return s.length % 2 ? s[s.length >> 1] : (s[s.length / 2 - 1] + s[s.length / 2]) / 2 }
const PATCH = 16, MIN = 4

// Each tapped joint is carried by a cluster of small details around it, so one slipping detail can't drag it away.
export function makePoints() {
  const { cv } = window
  let prev = null, joints = [], shape = ''
  const crit = new cv.TermCriteria(cv.TermCriteria_EPS + cv.TermCriteria_COUNT, 30, 0.01), win = new cv.Size(21, 21)
  const grey = (canvas) => { const a = cv.imread(canvas), b = new cv.Mat(); cv.cvtColor(a, b, cv.COLOR_RGBA2GRAY); a.delete(); return b }

  const flow = (from, to, list) => {
    const a = cv.matFromArray(list.length, 1, cv.CV_32FC2, list.flatMap((p) => [p.x, p.y])), b = new cv.Mat(), back = new cv.Mat(), ok = new cv.Mat(), ok2 = new cv.Mat(), err = new cv.Mat()
    try {
      cv.calcOpticalFlowPyrLK(from, to, a, b, ok, err, win, 3, crit)
      cv.calcOpticalFlowPyrLK(to, from, b, back, ok2, err, win, 3, crit)
      // A detail counts only if following it backwards returns to where it began.
      return list.map((p, i) => {
        const good = ok.data[i] && ok2.data[i] && Math.hypot(back.data32F[i * 2] - p.x, back.data32F[i * 2 + 1] - p.y) < 1
        return good ? { x: b.data32F[i * 2], y: b.data32F[i * 2 + 1] } : null
      })
    } finally { [a, b, back, ok, ok2, err].forEach((m) => m.delete()) }
  }

  return {
    get joints() { return joints.map((j) => ({ x: j.x, y: j.y })) },
    // Returns 'lost' if a joint could no longer be followed.
    step(canvas) {
      const next = grey(canvas), size = canvas.width + 'x' + canvas.height
      let lost = false
      if (prev && joints.length && size !== shape) lost = true
      else if (prev && joints.length) {
        const all = flow(prev, next, joints.flatMap((j) => j.bits))
        let i = 0
        for (const j of joints) {
          const got = j.bits.map((p) => ({ p, q: all[i++] })).filter((g) => g.q)
          if (got.length < MIN) { lost = true; break }
          const dx = mid(got.map((g) => g.q.x - g.p.x)), dy = mid(got.map((g) => g.q.y - g.p.y))
          const kept = got.filter((g) => Math.hypot(g.q.x - g.p.x - dx, g.q.y - g.p.y - dy) < 3 + 0.3 * Math.hypot(dx, dy))
          j.x += dx; j.y += dy; j.bits = kept.map((g) => g.q)
          if (j.bits.length < MIN || j.x < 0 || j.y < 0 || j.x > canvas.width || j.y > canvas.height) { lost = true; break }
        }
      }
      prev?.delete(); prev = next; shape = size
      if (lost) joints = []
      return lost ? 'lost' : 'ok'
    },
    // False when there is nothing distinct to follow near the tap.
    add(x, y) {
      if (!prev) return false
      const mask = cv.Mat.zeros(prev.rows, prev.cols, cv.CV_8UC1), found = new cv.Mat()
      try {
        cv.circle(mask, new cv.Point(Math.round(x), Math.round(y)), PATCH, new cv.Scalar(255), -1)
        cv.goodFeaturesToTrack(prev, found, 20, 0.05, 3, mask, 3)
        const bits = Array.from({ length: found.rows }, (_, i) => ({ x: found.data32F[i * 2], y: found.data32F[i * 2 + 1] }))
        if (bits.length < MIN) return false
        joints.push({ x, y, bits })
        return true
      } finally { mask.delete(); found.delete() }
    },
    clear() { joints = [] },
    close() { prev?.delete(); prev = null; joints = [] },
  }
}
