// Joint angles from a camera picture. The picture is read in this browser and never sent anywhere.
import loader from '../node_modules/@mediapipe/tasks-vision/wasm/vision_wasm_internal.js?url'
import wasm from '../node_modules/@mediapipe/tasks-vision/wasm/vision_wasm_internal.wasm?url'

const MODEL = 'https://storage.googleapis.com/mediapipe-models/pose_landmarker/pose_landmarker_full/float16/1/pose_landmarker_full.task'

// Positions in the model's list of 33 body points. Left and right are the patient's own.
const PT = { L: { shoulder: 11, elbow: 13, wrist: 15, hip: 23, knee: 25, ankle: 27 }, R: { shoulder: 12, elbow: 14, wrist: 16, hip: 24, knee: 26, ankle: 28 } }
const bend = (a) => 180 - a
// The corner is the middle point. A flat picture only gives a true angle when the limb moves across it, hence the view.
export const CAMERA = {
  'knee.flexion': { pts: ['hip', 'knee', 'ankle'], from: bend, view: 'side' },
  'hip.flexion': { pts: ['shoulder', 'hip', 'knee'], from: bend, view: 'side' },
  'shoulder.flexion': { pts: ['hip', 'shoulder', 'elbow'], from: (a) => a, view: 'side' },
  'elbow.flexion': { pts: ['shoulder', 'elbow', 'wrist'], from: bend, view: 'side' },
  'shoulder.abduction': { pts: ['hip', 'shoulder', 'elbow'], from: (a) => a, view: 'front' },
  'hip.abduction': { pts: ['otherHip', 'hip', 'knee'], from: (a) => a - 90, view: 'front' },
}

export function corner(a, b, c) {
  const x1 = a.x - b.x, y1 = a.y - b.y, x2 = c.x - b.x, y2 = c.y - b.y
  const n = Math.hypot(x1, y1) * Math.hypot(x2, y2)
  return n ? (Math.acos(Math.max(-1, Math.min(1, (x1 * x2 + y1 * y2) / n))) * 180) / Math.PI : NaN
}

// marks run 0 to 1 on both axes, so they are scaled to pixels first or a wide picture would skew the angle.
export function measure(marks, moveId, side, w, h) {
  const c = CAMERA[moveId]
  if (!c || !marks) return null
  const pts = c.pts.map((p) => marks[p === 'otherHip' ? PT[side === 'L' ? 'R' : 'L'].hip : PT[side][p]])
  if (pts.some((p) => !p || (p.visibility ?? 0) < 0.6)) return null
  const px = pts.map((p) => ({ x: p.x * w, y: p.y * h }))
  const deg = c.from(corner(...px))
  return Number.isFinite(deg) ? { deg: Math.max(0, deg), px } : null
}

// The middle of the last few readings, so one bad frame can't set the peak.
export function smoother(size = 7) {
  const buf = []
  return {
    add(v) { buf.push(v); if (buf.length > size) buf.shift(); return buf.length === size ? [...buf].sort((a, b) => a - b)[size >> 1] : null },
    clear() { buf.length = 0 },
  }
}

export async function makeTracker() {
  const { PoseLandmarker } = await import('@mediapipe/tasks-vision')
  const files = { wasmLoaderPath: loader, wasmBinaryPath: wasm }
  const make = (delegate) => PoseLandmarker.createFromOptions(files, { baseOptions: { modelAssetPath: MODEL, delegate }, runningMode: 'VIDEO', numPoses: 1 })
  try { return await make('GPU') } catch { return make('CPU') }
}
