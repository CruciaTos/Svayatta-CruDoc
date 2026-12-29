// Bite and jaw width from points the dentist puts on the scan. Numbers only,
// no norm and no judgement. Pure geometry, unit-tested in bite.test.js.
//
// The same landmarks, signs and names as the app's flat ceph (ceph_analysis.dart
// and ceph_front_analysis.dart), so a number here means what it means there:
// - Overjet runs along the biting plane (first molars to the front teeth),
//   overbite at right angles to it. Minus: reverse bite, open bite.
// - Shimbashi: neck (CEJ) of the upper central incisor to the neck of the lower
//   one, teeth together; straight up and down here.
// - Jaw width, the Penn way (Tamburrino et al., RWISO J 2010): between the outer
//   bone walls at the furcation of the first molars, seen from the front.
// All in the levelled head (Head level in the ortho panel).
import { add, dot, mul, sub } from './core.js';
import { levelBasis } from './ortho.js';

export const BITE_POINTS = {
  U1T: ['Upper front tooth edge', 'Biting edge of the most prominent upper front tooth'],
  L1T: ['Lower front tooth edge', 'Biting edge of the most prominent lower front tooth'],
  MoR: ['Right molar bite', "Where the right first molars' cusps meet"],
  MoL: ['Left molar bite', "Where the left first molars' cusps meet"],
  UcR: ['Right upper neck', 'Neck (CEJ) of the right upper central tooth, front side'],
  LcR: ['Right lower neck', 'Neck (CEJ) of the right lower central tooth, front side'],
  UcL: ['Left upper neck', 'Neck (CEJ) of the left upper central tooth, front side'],
  LcL: ['Left lower neck', 'Neck (CEJ) of the left lower central tooth, front side'],
  UM: ['Upper midline', 'Between the two upper central teeth'],
  LM: ['Lower midline', 'Between the two lower central teeth'],
  MxR: ['Upper jaw right', 'Outer bone at the furcation of the right upper first molar'],
  MxL: ['Upper jaw left', 'Outer bone at the furcation of the left upper first molar'],
  MdR: ['Lower jaw right', 'Outer bone at the furcation of the right lower first molar'],
  MdL: ['Lower jaw left', 'Outer bone at the furcation of the left lower first molar'],
};

export const BITE_GROUPS = [
  { key: 'front', label: 'Front', points: ['U1T', 'L1T', 'MoR', 'MoL'], results: ['overjet', 'overbite'] },
  { key: 'necks', label: 'Necks', points: ['UcR', 'LcR', 'UcL', 'LcL'], results: ['shimbashiR', 'shimbashiL'] },
  { key: 'midline', label: 'Midline', points: ['UM', 'LM'], results: ['midline'] },
  { key: 'width', label: 'Width', points: ['MxR', 'MxL', 'MdR', 'MdL'], results: ['upperWidth', 'lowerWidth', 'widthDifference'] },
];

const SIDES = 'Right and left look swapped. Place both again.';
const JAWS = 'Upper and lower look swapped. Place both again.';

const place = (p, { L, P, S }) => [dot(p, L), dot(p, P), dot(p, S)];

/** Every measurement: { key, label, value (mm) or null, missing: [point ids], warn, words }. */
export function measureBite(points, { roll = 0, pitch = 0, yaw = 0 } = {}) {
  const basis = levelBasis(roll, pitch, yaw);
  const at = {}; // [to the patient's left, back, up]
  for (const id of Object.keys(BITE_POINTS)) if (points && points[id]) at[id] = place(points[id], basis);

  const one = (key, label, ids, work) => {
    const missing = ids.filter((id) => !at[id]);
    const got = missing.length ? {} : work(...ids.map((id) => at[id]));
    return { key, label, value: null, warn: '', words: '', ...got, missing };
  };

  // Along the biting plane, seen from the side: the way forward and the way down.
  const bite = (which) => (u, l, mr, ml) => {
    if (mr[0] >= ml[0]) return { warn: SIDES };
    const front = mul(add(u, l), 0.5);
    const back = mul(add(mr, ml), 0.5);
    const [, y, z] = sub(front, back);
    const len = Math.hypot(y, z);
    if (!(y < 0) || len < 5) return { warn: 'The molar points must be behind the front teeth.' };
    const [fy, fz] = [y / len, z / len]; // forward along the plane; (-fz, fy) is down
    const [, dy, dz] = sub(u, l);
    return { value: which === 'jet' ? dy * fy + dz * fz : dz * fy - dy * fz };
  };
  const necks = (u, l) => (u[2] <= l[2] ? { warn: JAWS } : { value: u[2] - l[2] });
  const width = (r, l) => (r[0] >= l[0] ? { warn: SIDES } : { value: Math.hypot(l[0] - r[0], l[2] - r[2]) });

  const out = [
    one('overjet', 'Overjet', ['U1T', 'L1T', 'MoR', 'MoL'], bite('jet')),
    one('overbite', 'Overbite', ['U1T', 'L1T', 'MoR', 'MoL'], bite('bite')),
    one('shimbashiR', 'Shimbashi, right', ['UcR', 'LcR'], necks),
    one('shimbashiL', 'Shimbashi, left', ['UcL', 'LcL'], necks),
    one('midline', 'Lower midline', ['UM', 'LM'], (u, l) => {
      const v = l[0] - u[0];
      const size = Math.abs(v).toFixed(1);
      return { value: v, words: size === '0.0' ? 'In line with the upper' : `${size} mm to the patient's ${v > 0 ? 'left' : 'right'}` };
    }),
    one('upperWidth', 'Upper jaw width', ['MxR', 'MxL'], width),
    one('lowerWidth', 'Lower jaw width', ['MdR', 'MdL'], width),
  ];
  const [up, low] = out.slice(-2);
  out.push({
    key: 'widthDifference',
    label: 'Difference (upper − lower)',
    value: up.value != null && low.value != null ? up.value - low.value : null,
    missing: [...up.missing, ...low.missing],
    warn: up.warn || low.warn,
    words: '',
  });
  return out;
}

const mm = (v) => {
  const s = v.toFixed(1);
  return `${s === '-0.0' ? '0.0' : s.replace('-', '−')} mm`;
};

/** What a result says on screen. */
export function biteText(r) {
  if (r.warn) return r.warn;
  if (r.value == null) return 'Not measured';
  return r.words || mm(r.value);
}

/** The measured ones as text to paste into a report. */
export function biteSummary(points, level) {
  const got = measureBite(points, level).filter((r) => r.value != null);
  return got.length ? ['Bite and jaw width (from the 3D scan)', ...got.map((r) => `${r.label}: ${biteText(r)}`)].join('\n') : '';
}

/** Saved points; an older save has none, and junk is dropped. */
export function restoreBite(saved) {
  const from = saved && typeof saved === 'object' && !Array.isArray(saved) ? saved : {};
  const pts = from.points && typeof from.points === 'object' ? from.points : {};
  const points = {};
  for (const id of Object.keys(BITE_POINTS)) {
    const p = pts[id];
    if (Array.isArray(p) && p.length === 3 && p.every(Number.isFinite)) points[id] = [...p];
  }
  return { ...from, points };
}
