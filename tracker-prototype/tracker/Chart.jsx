import { useEffect, useRef, useState } from 'react'
import { nice } from './data.js'

const H = 230, T = 16, B = 30, L = 38, R = 74
const time = (s) => new Date(s + 'T00:00').getTime()

// One measure over time. series: [{ name, tone, pts: [{ date, v }] }]
export default function Chart({ series, max, normal, unit = '', step, label }) {
  const box = useRef(null)
  const [w, setW] = useState(600)
  const [at, setAt] = useState(null)
  useEffect(() => {
    const o = new ResizeObserver(([e]) => setW(Math.max(260, e.contentRect.width)))
    o.observe(box.current)
    return () => o.disconnect()
  }, [])
  const dates = [...new Set(series.flatMap((s) => s.pts.map((p) => p.date)))].sort()
  const lo = time(dates[0]), span = time(dates.at(-1)) - lo
  const x = (d) => (span ? L + ((time(d) - lo) / span) * (w - L - R) : L + (w - L - R) / 2)
  const y = (v) => T + (1 - v / max) * (H - T - B)
  const ticks = Array.from({ length: Math.floor(max / step) + 1 }, (_, i) => i * step)
  const fits = Math.max(2, Math.floor((w - L - R) / 70))
  const every = Math.ceil(dates.length / fits)
  // End labels move apart when two lines finish close together.
  const ends = series.map((s) => ({ s, p: s.pts.at(-1) })).filter((e) => e.p).sort((a, b) => y(a.p.v) - y(b.p.v))
  let last = -99
  ends.forEach((e) => { e.y = Math.max(y(e.p.v), last + 17); last = e.y })
  const near = (e) => {
    const mx = e.clientX - box.current.getBoundingClientRect().left
    setAt(dates.reduce((a, d) => (Math.abs(x(d) - mx) < Math.abs(x(a) - mx) ? d : a), dates[0]))
  }
  const key = (e) => {
    const i = at ? dates.indexOf(at) : -1
    if (e.key === 'ArrowRight') setAt(dates[Math.min(dates.length - 1, i + 1)])
    else if (e.key === 'ArrowLeft') setAt(dates[Math.max(0, i < 0 ? dates.length - 1 : i - 1)])
    else return
    e.preventDefault()
  }
  const on = dates.includes(at) ? at : null
  return (
    <div className="chart">
      {(series.length > 1 || normal) && <p className="legend">{series.length > 1 && series.map((s) => <span key={s.name}><i className={s.tone} />{s.name}</span>)}{normal && <span><i className="norm" />Normal {normal}{unit}</span>}</p>}
      <div className="plot" ref={box} tabIndex={0} role="img" aria-label={label} onPointerMove={near} onPointerDown={near} onPointerLeave={() => setAt(null)} onKeyDown={key} onBlur={() => setAt(null)}>
        <svg width={w} height={H} aria-hidden="true">
          {ticks.map((t) => <g key={t}><line className="gridl" x1={L} x2={w - R} y1={y(t)} y2={y(t)} /><text x={L - 9} y={y(t) + 4} textAnchor="end">{t}{unit}</text></g>)}
          {dates.map((d, i) => (dates.length - 1 - i) % every === 0 && <text key={d} x={x(d)} y={H - 8} textAnchor="middle">{nice(d)}</text>)}
          {normal && <line className="normal" x1={L} x2={w - R} y1={y(normal)} y2={y(normal)} />}
          {on && <line className="cross" x1={x(on)} x2={x(on)} y1={T} y2={H - B} />}
          {series.map((s) => <g key={s.name} className={s.tone}><polyline points={s.pts.map((p) => `${x(p.date)},${y(p.v)}`).join(' ')} />{s.pts.map((p, i) => <circle key={i} cx={x(p.date)} cy={y(p.v)} r={p.date === on ? 6 : 4.5} />)}</g>)}
          {ends.map((e) => <text key={e.s.name} className="end" x={x(e.p.date) + 12} y={e.y + 4}>{e.p.v}{unit}{series.length > 1 && ' ' + e.s.name}</text>)}
        </svg>
        {on && <div className="tip" style={{ left: Math.min(w - 80, Math.max(70, x(on))) }}><b>{nice(on)}</b>{series.map((s) => { const p = s.pts.findLast((q) => q.date === on); return p && <span key={s.name}><i className={s.tone} />{s.name}: {p.v}{unit}</span> })}</div>}
      </div>
    </div>
  )
}
