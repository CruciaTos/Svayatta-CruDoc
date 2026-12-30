import { useRef, useState } from 'react'
import Icon from '../src/ui/Icon.jsx'
import Chart from './Chart.jsx'
import VisitForm from './VisitForm.jsx'
import { EXERCISES, JOINTS, MOVES, byDate, daysAgo, exName, homeRate, iso, load, move, nice, sample, save, uid, valid } from './data.js'

const TONE = { L: 'left', R: 'right', M: 'left' }
const plural = (n, w) => `${n} ${w}${n === 1 ? '' : 's'}`

export default function Tracker() {
  const [first] = useState(load)
  const [data, setData] = useState(first.data)
  const [pid, setPid] = useState(first.data.patients[0]?.id)
  const [form, setForm] = useState(null) // null, 'visit', a visit to edit, or 'patient'
  const [msg, setMsg] = useState(first.error ? { t: first.error, bad: true } : null)
  const file = useRef(null)
  const p = data.patients.find((x) => x.id === pid)

  const commit = (next, said) => {
    setData(next)
    setMsg(save(next) ? (said ? { t: said } : null) : { t: 'This browser could not save the change. It will be lost when the page closes. Download a backup to keep it.', bad: true })
  }
  const change = (fn, said) => commit({ ...data, patients: data.patients.map((x) => (x.id === pid ? fn(x) : x)) }, said)
  const leave = () => !form || confirm('Leave without saving this form?')
  const go = (id) => { if (leave()) { setForm(null); setPid(id); setMsg(null) } }

  const backup = () => {
    const a = document.createElement('a')
    a.href = URL.createObjectURL(new Blob([JSON.stringify(data, null, 2)], { type: 'application/json' }))
    a.download = `physio-tracker-${iso()}.json`
    a.click()
    setTimeout(() => URL.revokeObjectURL(a.href), 1000)
  }
  const restore = async (e) => {
    const f = e.target.files[0]
    e.target.value = ''
    if (!f || !leave()) return
    let next
    try { next = JSON.parse(await f.text()) } catch { /* reported below */ }
    if (!valid(next)) { setMsg({ t: 'That file isn’t a tracker backup. Nothing was changed.', bad: true }); return }
    if (!confirm(`Replace everything here with ${plural(next.patients.length, 'patient')} from this backup?`)) return
    setForm(null); setPid(next.patients[0]?.id); commit(next, 'Backup restored.')
  }
  const reset = () => {
    if (!confirm('Delete every patient and visit here and go back to the sample patients? This can’t be undone.')) return
    const next = sample()
    setForm(null); setPid(next.patients[0].id); commit(next, 'Back to the sample patients.')
  }

  return (
    <div className="tk">
      <header className="top"><span className="logo"><span className="mark" aria-hidden="true"><Icon n="plus" s={0.72} w={3} /></span>Physio tracker</span><span className="tag">Prototype</span></header>
      <aside>
        <div className="row between"><h2 className="t3">Patients</h2><button type="button" className="btn line sm" onClick={() => leave() && setForm('patient')}>Add</button></div>
        <ul className="plist">{data.patients.map((x) => <li key={x.id}><button type="button" aria-current={x.id === pid && form !== 'patient' ? 'true' : undefined} onClick={() => go(x.id)}><b>{x.name}</b><span>{x.about}</span></button></li>)}</ul>
        <div className="keep">
          <p className="fine">Saved only in this browser, without a password or encryption. Use test names, not real patients.</p>
          <button type="button" onClick={backup}>Download backup</button><button type="button" onClick={() => file.current.click()}>Restore backup</button><button type="button" onClick={reset}>Reset to samples</button>
          <input ref={file} type="file" accept=".json,application/json" hidden onChange={restore} />
        </div>
      </aside>
      <main id="main">
        <div role="status">{msg && <p className={'msg' + (msg.bad ? ' bad' : '')}>{msg.t}</p>}</div>
        {form === 'patient' ? <PatientForm onCancel={() => setForm(null)} onSave={(n) => { setForm(null); setPid(n.id); commit({ ...data, patients: [...data.patients, n] }, 'Patient added.') }} />
          : !p ? <p className="card">Add a patient to begin.</p>
            : form ? <VisitForm key={p.id + (form.id ?? '')} p={p} visit={form === 'visit' ? null : form} onCancel={() => setForm(null)} onSave={(v) => { setForm(null); change((x) => ({ ...x, visits: [...x.visits.filter((o) => o.id !== v.id), v] }), 'Visit saved.') }} />
              : <Patient key={p.id} p={p} change={change} onVisit={setForm} onDelete={() => { if (!confirm(`Delete ${p.name} and ${plural(p.visits.length, 'visit')}? This can’t be undone.`)) return; const left = data.patients.filter((x) => x.id !== p.id); setPid(left[0]?.id); commit({ ...data, patients: left }, 'Patient deleted.') }} />}
      </main>
    </div>
  )
}

function PatientForm({ onSave, onCancel }) {
  const [f, setF] = useState({ name: '', about: '', joint: 'knee', pack: '10' })
  const [error, setError] = useState('')
  const set = (k) => (e) => setF({ ...f, [k]: e.target.value })
  const submit = (e) => {
    e.preventDefault()
    const pack = Number(f.pack)
    if (!f.name.trim()) { setError('Enter a name.'); return }
    if (!Number.isInteger(pack) || pack < 0 || pack > 200) { setError('Sessions should be a whole number from 0 to 200.'); return }
    onSave({ id: uid(), name: f.name.trim(), about: f.about.trim(), joint: f.joint, pack, plan: [], log: {}, visits: [] })
  }
  return (
    <form className="card form" onSubmit={submit} noValidate>
      <h2 className="t2">New patient</h2>
      <label className="stack">Name<input autoFocus value={f.name} onChange={set('name')} /></label>
      <label className="stack">Condition<input value={f.about} onChange={set('about')} /></label>
      <label className="stack">Main joint<select value={f.joint} onChange={set('joint')}>{JOINTS.map((j) => <option key={j.id} value={j.id}>{j.name}</option>)}</select></label>
      <label className="stack">Sessions in the package<input inputMode="numeric" value={f.pack} onChange={set('pack')} /></label>
      {error && <p className="err" role="alert">{error}</p>}
      <div className="row"><button className="btn" type="submit">Add patient</button><button className="btn line" type="button" onClick={onCancel}>Cancel</button></div>
    </form>
  )
}

function Patient({ p, change, onVisit, onDelete }) {
  const visits = byDate(p.visits)
  const seen = MOVES.filter((m) => m.sides.some(([s]) => visits.some((v) => v.angles[m.id + '.' + s] || v.strength[m.id + '.' + s] != null)))
  const [pick, setPick] = useState(null)
  const [kind, setKind] = useState('angles')
  const m = seen.find((x) => x.id === pick) ?? seen.find((x) => x.joint.id === p.joint) ?? seen[0]
  const line = (get) => visits.map((v) => ({ date: v.date, v: get(v) })).filter((q) => q.v != null)
  const series = m ? m.sides.map(([s, name]) => ({ name, tone: TONE[s], pts: line((v) => (kind === 'angles' ? v.angles[m.id + '.' + s]?.v : v.strength[m.id + '.' + s])) })).filter((s) => s.pts.length) : []
  const pains = line((v) => v.pain)
  const used = visits.filter((v) => v.session).length
  const home = homeRate(p)
  const top = m && Math.max(m.normal, ...series.flatMap((s) => s.pts.map((q) => q.v)))
  const step = top > 100 ? 45 : top > 40 ? 20 : 10

  return <>
    <div className="row between wraps head"><div><h1 className="t1">{p.name}</h1><p className="mut">{p.about}</p></div><button type="button" className="btn" onClick={() => onVisit('visit')}><Icon n="plus" />Record visit</button></div>
    <dl className="stats">
      <div><dt>Pain</dt><dd>{pains.length ? <>{pains.at(-1).v}<small>/10</small></> : '–'}</dd><p>{pains.length > 1 ? `Was ${pains[0].v} on ${nice(pains[0].date)}` : 'Not enough visits to compare'}</p></div>
      <div><dt>Sessions used</dt><dd>{used}<small>/{p.pack}</small></dd><p>{used > p.pack ? `${used - p.pack} over the package` : `${p.pack - used} left`}</p></div>
      <div><dt>Home exercise, 7 days</dt><dd>{home.pct === null ? '–' : <>{home.pct}<small>%</small></>}</dd><p>{home.due ? `${home.done} of ${home.due} done` : 'No exercises set'}</p></div>
    </dl>

    <section className="card">
      <div className="row between wraps"><h2 className="t2">Movement</h2>{m && <div className="row wraps">
        <select aria-label="Movement" value={m.id} onChange={(e) => setPick(e.target.value)}>{seen.map((x) => <option key={x.id} value={x.id}>{x.label}</option>)}</select>
        <div className="pills">{[['angles', 'Angle'], ['strength', 'Strength']].map(([k, n]) => <button type="button" key={k} aria-pressed={kind === k} onClick={() => setKind(k)}>{n}</button>)}</div></div>}</div>
      {series.length ? <Chart series={series} max={kind === 'angles' ? Math.ceil(top / step) * step : 5} step={kind === 'angles' ? step : 1} unit={kind === 'angles' ? '°' : ''} normal={kind === 'angles' ? m.normal : null} label={`${m.label}, ${kind === 'angles' ? 'angle' : 'strength'} over time. The visits table below lists every value.`} />
        : <p className="mut">{m ? `No ${kind === 'angles' ? 'angle' : 'strength'} recorded for this movement yet.` : 'Record a visit to see progress here.'}</p>}
    </section>

    {pains.length > 0 && <section className="card"><h2 className="t2">Pain</h2><Chart series={[{ name: 'Pain', tone: 'left', pts: pains }]} max={10} step={2} label="Pain out of 10 over time. The visits table below lists every value." /></section>}
    <Home p={p} change={change} />

    <section className="card"><h2 className="t2">Visits</h2>
      {visits.length ? <div className="scroll" tabIndex={0} role="region" aria-label="Visits"><table><thead><tr><th>Date</th><th>Pain</th><th>Angles</th><th>Strength</th><th>Note</th><th><span className="vh">Actions</span></th></tr></thead><tbody>
        {[...visits].reverse().map((v) => <tr key={v.id}><td>{nice(v.date, { day: 'numeric', month: 'short', year: 'numeric' })}{!v.session && <small>Not a session</small>}</td><td>{v.pain ?? '–'}</td>
          <td>{Object.entries(v.angles).map(([k, a]) => <span key={k}>{name(k)} <b>{a.v}°</b>{a.by === 'camera' && ' (camera estimate)'}</span>)}</td><td>{Object.entries(v.strength).map(([k, g]) => <span key={k}>{name(k)} <b>{g}/5</b></span>)}</td><td className="note">{v.note}</td>
          <td className="acts"><button type="button" onClick={() => onVisit(v)}>Edit<span className="vh"> visit of {nice(v.date)}</span></button><button type="button" onClick={() => confirm(`Delete the visit of ${nice(v.date)}? This can’t be undone.`) && change((x) => ({ ...x, visits: x.visits.filter((o) => o.id !== v.id) }), 'Visit deleted.')}>Delete<span className="vh"> visit of {nice(v.date)}</span></button></td></tr>)}
      </tbody></table></div> : <p className="mut">No visits yet.</p>}
    </section>
    <button type="button" className="del" onClick={onDelete}>Delete this patient</button>
  </>
}
const name = (k) => { const m = move(k.slice(0, -2)), s = k.at(-1); return m ? `${s === 'M' ? '' : (s === 'L' ? 'Left ' : 'Right ')}${s === 'M' ? m.label : m.label.toLowerCase()}` : k }

function Home({ p, change }) {
  const [add, setAdd] = useState('')
  const days = Array.from({ length: 7 }, (_, i) => daysAgo(6 - i))
  const rest = EXERCISES.filter(([id]) => !p.plan.some((e) => e.id === id))
  const tick = (d, id) => change((x) => { const l = x.log[d] ?? []; return { ...x, log: { ...x.log, [d]: l.includes(id) ? l.filter((i) => i !== id) : [...l, id] } } })
  const set = (id, k, v) => change((x) => ({ ...x, plan: x.plan.map((e) => (e.id === id ? { ...e, [k]: v } : e)) }))
  const pickN = (e, k, n, what) => <select aria-label={`${exName(e.id)} ${what}`} value={e[k]} onChange={(v) => set(e.id, k, Number(v.target.value))}>{Array.from({ length: n }, (_, i) => <option key={i} value={i + 1}>{i + 1}</option>)}</select>
  return (
    <section className="card"><div className="row between wraps"><h2 className="t2">Home exercises</h2>
      {rest.length > 0 && <div className="row"><select aria-label="Exercise to add" value={add} onChange={(e) => setAdd(e.target.value)}><option value="">Choose exercise</option>{rest.map(([id, n]) => <option key={id} value={id}>{n}</option>)}</select><button type="button" className="btn line sm" disabled={!add} onClick={() => { change((x) => ({ ...x, plan: [...x.plan, { id: add, sets: 3, reps: 10 }] })); setAdd('') }}>Add</button></div>}</div>
      {p.plan.length ? <div className="scroll" tabIndex={0} role="region" aria-label="Home exercises, last 7 days"><table className="ex"><thead><tr><th>Exercise</th><th>Sets × reps</th>{days.map((d) => <th key={d}>{d === iso() ? 'Today' : nice(d, { weekday: 'short' })}</th>)}<th><span className="vh">Remove</span></th></tr></thead><tbody>
        {p.plan.map((e) => <tr key={e.id}><td><span className="row"><img src={`/media/ex/${e.id}.webp`} alt="" width="44" height="44" />{exName(e.id)}</span></td><td><span className="row tight">{pickN(e, 'sets', 6, 'sets')}×{pickN(e, 'reps', 30, 'reps')}</span></td>
          {days.map((d) => <td key={d}><label className="tick"><input type="checkbox" checked={(p.log[d] ?? []).includes(e.id)} onChange={() => tick(d, e.id)} aria-label={`${exName(e.id)} done on ${nice(d)}`} /></label></td>)}
          <td className="acts"><button type="button" onClick={() => change((x) => ({ ...x, plan: x.plan.filter((o) => o.id !== e.id) }))}>Remove<span className="vh"> {exName(e.id)}</span></button></td></tr>)}
      </tbody></table></div> : <p className="mut">No exercises set yet.</p>}
    </section>
  )
}
