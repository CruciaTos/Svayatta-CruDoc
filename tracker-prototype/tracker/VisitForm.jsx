import { useState } from 'react'
import Icon from '../src/ui/Icon.jsx'
import Camera, { canMeasure } from './Camera.jsx'
import { JOINTS, MOVES, iso, move, num, uid } from './data.js'

const GRADES = ['0 No contraction', '1 Flicker', '2 Moves without gravity', '3 Moves against gravity', '4 Some resistance', '5 Normal']

export default function VisitForm({ p, visit, onSave, onCancel }) {
  const [joint, setJoint] = useState(p.joint)
  const [date, setDate] = useState(visit?.date ?? iso())
  const [pain, setPain] = useState(visit?.pain ?? null)
  const [session, setSession] = useState(visit?.session ?? true)
  const [note, setNote] = useState(visit?.note ?? '')
  const [angles, setAngles] = useState(() => Object.fromEntries(Object.entries(visit?.angles ?? {}).map(([k, a]) => [k, { t: String(a.v), by: a.by }])))
  const [strength, setStrength] = useState(visit?.strength ?? {})
  const [cam, setCam] = useState(null)
  const [error, setError] = useState('')
  // Room above the normal range for people who move further than most.
  const limit = (key) => Math.max(30, Math.min(200, move(key.slice(0, -2)).normal * 1.5))
  const bad = (key) => Number.isNaN(num(angles[key]?.t, limit(key)))

  const submit = (e) => {
    e.preventDefault()
    const wrong = Object.keys(angles).find(bad)
    if (wrong) { setJoint(wrong.split('.')[0]); setError(`${move(wrong.slice(0, -2)).label} should be between 0 and ${Math.floor(limit(wrong))}°.`); return }
    const kept = Object.fromEntries(Object.entries(angles).map(([k, a]) => [k, { v: num(a.t, limit(k)), by: a.by }]).filter(([, a]) => a.v !== null))
    const grades = Object.fromEntries(Object.entries(strength).filter(([, g]) => g !== ''))
    if (pain === null && !session && !note.trim() && !Object.keys(kept).length && !Object.keys(grades).length) { setError('Record at least one thing before saving.'); return }
    onSave({ id: visit?.id ?? uid(), date, pain, session, angles: kept, strength: grades, note: note.trim() })
  }
  const count = (j) => new Set([...Object.keys(angles).filter((k) => angles[k].t !== ''), ...Object.keys(strength).filter((k) => strength[k] !== '')].filter((k) => k.startsWith(j + '.'))).size

  return (
    <form className="card form" onSubmit={submit} noValidate>
      <div className="row between wraps"><h2 className="t2">{visit ? 'Edit visit' : 'New visit'}</h2>
        <label className="row">Date <input type="date" required value={date} max={iso()} onChange={(e) => e.target.value && setDate(e.target.value)} /></label></div>

      <fieldset><legend>Pain today</legend>
        <div className="pain">{Array.from({ length: 11 }, (_, i) => <label key={i}><input type="radio" name="pain" checked={pain === i} onChange={() => setPain(i)} /><span>{i}</span></label>)}</div>
        <p className="fine row between"><span>0 is no pain</span><span>10 is the worst imaginable</span></p>
      </fieldset>

      <fieldset><legend>Angles and strength</legend>
        <div className="pills">{JOINTS.map((j) => <button type="button" key={j.id} aria-pressed={joint === j.id} onClick={() => setJoint(j.id)}>{j.name}{count(j.id) > 0 && <b><span className="vh">, recorded: </span>{count(j.id)}</b>}</button>)}</div>
        <div className="moves">{MOVES.filter((m) => m.joint.id === joint).map((m) => (
          <div className="mv" key={m.id}>
            <p><b>{m.name}</b><span className="mut">Normal {m.normal}°</span></p>
            {m.sides.map(([s, sn]) => {
              const k = m.id + '.' + s, a = angles[k]
              return <div className="mside" key={k}>
                <span className="sn">{sn}</span>
                <span className={'deg' + (bad(k) ? ' bad' : '')}><input inputMode="numeric" value={a?.t ?? ''} placeholder="–" aria-invalid={bad(k)} aria-label={`${sn} ${m.label} in degrees`} onChange={(e) => setAngles({ ...angles, [k]: { t: e.target.value.trim(), by: 'hand' } })} />°</span>
                {canMeasure(m) ? <button type="button" className={'camb' + (a?.by === 'camera' ? ' used' : '')} onClick={() => setCam({ m, s, sn })} aria-label={`Measure ${sn} ${m.label} with the camera`} title="Measure with the camera"><Icon n="scan" s={1.2} /></button> : <span />}
                <select value={strength[k] ?? ''} aria-label={`${sn} ${m.label} strength`} onChange={(e) => setStrength({ ...strength, [k]: e.target.value === '' ? '' : Number(e.target.value) })}><option value="">Strength</option>{GRADES.map((g, i) => <option key={g} value={i}>{g}</option>)}</select>
              </div>
            })}
          </div>))}</div>
      </fieldset>

      <label className="stack">Note<textarea rows={3} value={note} onChange={(e) => setNote(e.target.value)} /></label>
      <label className="row"><input type="checkbox" checked={session} onChange={(e) => setSession(e.target.checked)} />Count this visit as a session from the package</label>
      {error && <p className="err" role="alert">{error}</p>}
      <div className="row"><button className="btn" type="submit">Save visit</button><button className="btn line" type="button" onClick={onCancel}>Cancel</button></div>
      {cam && <Camera m={cam.m} side={cam.s} sideName={cam.sn} onClose={() => setCam(null)} onUse={(v) => setAngles((o) => ({ ...o, [cam.m.id + '.' + cam.s]: { t: String(v), by: 'camera' } }))} />}
    </form>
  )
}
