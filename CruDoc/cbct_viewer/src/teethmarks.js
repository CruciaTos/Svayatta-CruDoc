// Marking teeth on a CBCT, without any drawing: which tooth and which point comes next, undo, not there.
// Points are the scan's own mm. { marks: { 11: { edge, apex, m?, d? } }, missing: [], now, sides, history }
const UP = [18, 17, 16, 15, 14, 13, 12, 11, 21, 22, 23, 24, 25, 26, 27, 28];
const LOW = [48, 47, 46, 45, 44, 43, 42, 41, 31, 32, 33, 34, 35, 36, 37, 38];
export const ORDER = { upper: UP, lower: LOW };
const ALL = [...UP, ...LOW];
export const LEAST = 5; // whole teeth needed before a fit makes sense
export const archOf = (fdi) => (fdi < 30 ? 'upper' : 'lower');
export const pointsOf = (t) => (t.sides ? ['edge', 'apex', 'm', 'd'] : ['edge', 'apex']);

export const emptyTeeth = () => ({ marks: {}, missing: [], now: 17, sides: false, history: [] });
export const isFull = (t, fdi) => pointsOf(t).every((k) => t.marks[fdi] && t.marks[fdi][k]);
export const pointNow = (t) => (t.now ? pointsOf(t).find((k) => !(t.marks[t.now] && t.marks[t.now][k])) || null : null);

// The next tooth to mark: onwards from here, then whatever was skipped. Wisdom teeth only when picked.
export function nextTooth(t, after = null) {
  const open = (f) => f % 10 !== 8 && !t.missing.includes(f) && !isFull(t, f);
  const from = after ? ALL.indexOf(after) + 1 : 0;
  return ALL.slice(from).find(open) || ALL.find(open) || null;
}

export function addPoint(t, p) {
  if (!t.now) return t;
  // a tap on a finished tooth starts it again
  const old = pointNow(t) ? t.marks[t.now] || {} : {};
  const key = pointsOf(t).find((k) => !old[k]);
  const out = { ...t, marks: { ...t.marks, [t.now]: { ...old, [key]: [...p] } }, missing: t.missing.filter((f) => f !== t.now), history: [...t.history, [t.now, key]] };
  return isFull(out, t.now) ? { ...out, now: nextTooth(out, t.now) } : out;
}

export function undoPoint(t) {
  if (!t.history.length) return t;
  const [fdi, key] = t.history[t.history.length - 1];
  const { [key]: _, ...left } = t.marks[fdi] || {};
  const marks = { ...t.marks, [fdi]: left };
  if (!Object.keys(left).length) delete marks[fdi];
  return { ...t, marks, now: fdi, history: t.history.slice(0, -1) };
}

export function toggleMissing(t) {
  const f = t.now;
  if (!f) return t;
  if (t.missing.includes(f)) return { ...t, missing: t.missing.filter((x) => x !== f) };
  const { [f]: _, ...marks } = t.marks;
  const out = { ...t, marks, missing: [...t.missing, f], history: t.history.filter(([x]) => x !== f) };
  return { ...out, now: nextTooth(out, f) };
}

const whole = (t) => ALL.filter((f) => t.marks[f] && t.marks[f].edge && t.marks[f].apex);
export const canFit = (t) => whole(t).length >= LEAST;
// What the 3D mouth gets: positions only.
export const fitRequest = (t) => ({ marks: Object.fromEntries(whole(t).map((f) => [f, t.marks[f]])), missing: [...t.missing] });

// Saved marks, checked: anything that isn't a tooth with real numbers is dropped.
export function restoreTeeth(saved, missing = []) {
  const out = emptyTeeth();
  const src = saved && typeof saved === 'object' ? saved : {};
  for (const f of ALL) {
    const m = src.marks && src.marks[f];
    if (!m) continue;
    const ok = Object.fromEntries(['edge', 'apex', 'm', 'd'].filter((k) => Array.isArray(m[k]) && m[k].length === 3 && m[k].every(Number.isFinite)).map((k) => [k, m[k]]));
    if (Object.keys(ok).length) out.marks[f] = ok;
  }
  // teeth the chart says are gone, unless they are marked on this scan
  out.missing = ALL.filter((f) => !out.marks[f] && ((Array.isArray(src.missing) && src.missing.includes(f)) || (!src.missing && missing.includes(f))));
  out.sides = !!src.sides;
  out.now = nextTooth(out);
  return out;
}

const PART = { edge: 'the biting edge', apex: 'the root end', m: 'the mesial side', d: 'the distal side' };
export function askFor(t) {
  if (!t.now) return 'All teeth are marked.';
  if (t.missing.includes(t.now)) return `${t.now} is marked as not there.`;
  const k = pointNow(t);
  if (!k) return `${t.now} is marked. Click it again to start over.`;
  const middle = k === 'edge' || (k === 'apex' && t.now % 10 > 5) ? 'the middle of ' : '';
  return `Click ${middle}${k === 'apex' && t.now % 10 > 5 ? 'the root ends' : PART[k]} of ${t.now}, in any slice view.`;
}
