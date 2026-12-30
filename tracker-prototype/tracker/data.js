// What the tracker can record, and how it is kept. No screen code here.

// Each movement: id, name, normal adult range in degrees. Published normals vary by source, age and sex.
export const JOINTS = [
  { id: 'knee', name: 'Knee', moves: [['flexion', 'Flexion', 135], ['extension', 'Hyperextension', 10]] },
  { id: 'ankle', name: 'Ankle', moves: [['dorsiflexion', 'Dorsiflexion', 20], ['plantarflexion', 'Plantarflexion', 50], ['inversion', 'Inversion', 35], ['eversion', 'Eversion', 15]] },
  { id: 'hip', name: 'Hip', moves: [['flexion', 'Flexion', 120], ['extension', 'Extension', 30], ['abduction', 'Abduction', 45], ['internal', 'Internal rotation', 45], ['external', 'External rotation', 45]] },
  { id: 'shoulder', name: 'Shoulder', moves: [['flexion', 'Flexion', 180], ['abduction', 'Abduction', 180], ['internal', 'Internal rotation', 70], ['external', 'External rotation', 90]] },
  { id: 'elbow', name: 'Elbow', moves: [['flexion', 'Flexion', 150]] },
  { id: 'wrist', name: 'Wrist', moves: [['flexion', 'Flexion', 80], ['extension', 'Extension', 70]] },
  { id: 'neck', name: 'Neck', mid: true, moves: [['flexion', 'Flexion', 50], ['extension', 'Extension', 60], ['side', 'Side bend', 45], ['rotation', 'Rotation', 80]] },
  { id: 'back', name: 'Lower back', mid: true, moves: [['flexion', 'Flexion', 60], ['extension', 'Extension', 25], ['side', 'Side bend', 25]] },
]
export const SIDES = [['L', 'Left'], ['R', 'Right']]
// Bending the neck or back forwards or backwards has no left and right.
export const sidesOf = (joint, move) => (joint.mid && move !== 'side' && move !== 'rotation' ? [['M', 'Middle']] : SIDES)
export const MOVES = JOINTS.flatMap((j) => j.moves.map(([m, name, normal]) => ({ id: j.id + '.' + m, joint: j, name, label: j.name + ' ' + name.toLowerCase(), normal, sides: sidesOf(j, m) })))
export const move = (id) => MOVES.find((m) => m.id === id)

export const EXERCISES = [['knee-bodyweight-squat', 'Squat'], ['ankle-calf-raise', 'Calf raise'], ['lb-bridge', 'Bridge'], ['hip-clamshell', 'Clamshell'], ['hip-flexor-stretch', 'Hip flexor stretch'], ['shoulder-pendulum', 'Pendulum'], ['shoulder-wall-slide', 'Wall slide'], ['neck-chin-tuck', 'Chin tuck'], ['back-open-book', 'Open book'], ['lb-cat-camel', 'Cat camel'], ['core-bird-dog', 'Bird dog'], ['core-dead-bug', 'Dead bug']]
export const exName = (id) => EXERCISES.find((e) => e[0] === id)?.[1] ?? id

const pad = (n) => String(n).padStart(2, '0')
export const iso = (d = new Date()) => `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`
export const daysAgo = (n) => { const d = new Date(); d.setDate(d.getDate() - n); return iso(d) }
export const nice = (s, o = { day: 'numeric', month: 'short' }) => new Date(s + 'T00:00').toLocaleDateString('en-IN', o)
export const uid = () => Date.now().toString(36) + Math.random().toString(36).slice(2, 7)
export const byDate = (visits) => [...visits].sort((a, b) => a.date.localeCompare(b.date))

// The last n days of home exercise: how many of the set exercises were ticked, out of how many were due.
export function homeRate(p, n = 7) {
  let done = 0
  for (let i = 0; i < n; i++) done += (p.log[daysAgo(i)] ?? []).filter((x) => p.plan.some((e) => e.id === x)).length
  const due = p.plan.length * n
  return { done, due, pct: due ? Math.round((done / due) * 100) : null }
}

// Text from an input to a stored number. Empty means "not measured", which is different from 0.
export function num(text, max) {
  if (text === '' || text == null) return null
  const n = Number(text)
  return Number.isFinite(n) && n >= 0 && n <= max ? Math.round(n) : NaN
}

const visit = (ago, pain, angles, strength, note = '') => ({ id: uid(), date: daysAgo(ago), pain, session: true, angles: Object.fromEntries(Object.entries(angles).map(([k, v]) => [k, { v, by: 'hand' }])), strength, note })
const logOf = (ids, skip) => Object.fromEntries(Array.from({ length: 14 }, (_, i) => [daysAgo(i + 1), ids.filter((_, k) => (i * 3 + k) % skip !== 0)]))

export function sample() {
  const knee = ['knee-bodyweight-squat', 'lb-bridge', 'ankle-calf-raise'], sh = ['shoulder-pendulum', 'shoulder-wall-slide']
  return {
    v: 1,
    patients: [
      { id: 'sample-1', name: 'Sample patient A', about: 'Right knee, after ACL repair', joint: 'knee', pack: 12, plan: knee.map((id) => ({ id, sets: 3, reps: 10 })), log: logOf(knee, 4),
        visits: [
          visit(35, 7, { 'knee.flexion.R': 60, 'knee.flexion.L': 136 }, { 'knee.flexion.R': 2, 'knee.flexion.L': 5 }, 'Swelling present.'),
          visit(28, 6, { 'knee.flexion.R': 74, 'knee.flexion.L': 135 }, { 'knee.flexion.R': 3, 'knee.flexion.L': 5 }),
          visit(21, 5, { 'knee.flexion.R': 88, 'knee.flexion.L': 136 }, { 'knee.flexion.R': 3, 'knee.flexion.L': 5 }),
          visit(14, 4, { 'knee.flexion.R': 101, 'knee.flexion.L': 136 }, { 'knee.flexion.R': 4, 'knee.flexion.L': 5 }),
          visit(7, 2, { 'knee.flexion.R': 112, 'knee.flexion.L': 137 }, { 'knee.flexion.R': 4, 'knee.flexion.L': 5 }, 'Walking without support.'),
        ] },
      { id: 'sample-2', name: 'Sample patient B', about: 'Left frozen shoulder', joint: 'shoulder', pack: 10, plan: sh.map((id) => ({ id, sets: 2, reps: 12 })), log: logOf(sh, 3),
        visits: [
          visit(20, 8, { 'shoulder.flexion.L': 85, 'shoulder.flexion.R': 172, 'shoulder.abduction.L': 70 }, { 'shoulder.flexion.L': 3 }),
          visit(10, 6, { 'shoulder.flexion.L': 104, 'shoulder.flexion.R': 173, 'shoulder.abduction.L': 88 }, { 'shoulder.flexion.L': 4 }),
        ] },
    ],
  }
}

const KEY = 'crudoc-physio-tracker'
export const valid = (d) => d?.v === 1 && Array.isArray(d.patients) && d.patients.every((p) => p && typeof p.id === 'string' && typeof p.name === 'string' && Array.isArray(p.visits) && p.visits.every((v) => v && /^\d{4}-\d\d-\d\d$/.test(v.date) && v.angles && v.strength) && Array.isArray(p.plan) && p.log && typeof p.log === 'object')
// Saved data that can't be read is reported and left where it is until the person changes something.
export function load() {
  try {
    const raw = localStorage.getItem(KEY)
    if (!raw) return { data: sample() }
    const data = JSON.parse(raw)
    return valid(data) ? { data } : { data: sample(), error: 'The saved records could not be read, so sample patients are shown. Saving a change will replace the old records.' }
  } catch { return { data: sample(), error: 'This browser could not open saved records, so sample patients are shown.' } }
}
export function save(data) {
  try { localStorage.setItem(KEY, JSON.stringify(data)); return true } catch { return false }
}
