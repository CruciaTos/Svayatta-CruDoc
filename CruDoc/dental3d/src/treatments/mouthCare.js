// Care for the tongue, cheeks, lips, palate and jaw joint. Each step says for every moment (k: 0..1) what the mouth
// looks like: engine/mouth.js draws it from `preview.mouth`. Nothing adds up, so a step can be shown on its own.
import { KIND } from '../engine/mouthMaterial.js';
import { placeOf } from '../engine/mouth.js';
import { MOUTH_PARTS, mouthPart, isJoint } from '../data/mouth.js';

const SOFT = ['tongueTop', 'tongueSideR', 'tongueSideL', 'tongueUnder', 'floor', 'lipUpper', 'lipLower', 'cheekR', 'cheekL', 'palateHard', 'palateSoft'];
// Where each one can be done (the first is the usual place) and the findings it is for.
export const MOUTH_CARE = {
  ulcerCare: { sites: ['lipLower', ...SOFT.filter((x) => x !== 'lipLower')], for: ['ulcer', 'burn', 'dentureSore'] },
  biopsy: { sites: ['cheekL', ...SOFT.filter((x) => x !== 'cheekL')], for: ['whitePatch', 'redPatch', 'ulcer', 'lace', 'darkPatch', 'lump'] },
  lesionRemoval: { sites: ['lipLower', ...SOFT.filter((x) => x !== 'lipLower')], for: ['lump', 'whitePatch', 'redPatch', 'darkPatch'] },
  tongueClean: { sites: ['tongueTop'], for: ['coated'] },
  tongueTie: { sites: ['tongueUnder'], for: ['tongueTie'] },
  lipTie: { sites: ['lipUpper'], for: ['lipTie'] },
  stoneRemoval: { sites: ['floor'], for: ['ductStone'] },
  mouthOpening: { sites: ['cheekL', 'cheekR', 'palateSoft', 'jointR', 'jointL'], for: ['tight', 'limited', 'locked'] },
  nightGuard: { sites: ['jointR', 'jointL'], for: ['clicking', 'jointPain', 'slipped', 'limited', 'locked'] },
};
export const isMouthCare = (t) => !!MOUTH_CARE[t?.type];
export const careFor = (part, issues) => Object.keys(MOUTH_CARE).filter((id) => MOUTH_CARE[id].sites.includes(part) && MOUTH_CARE[id].for.some((x) => issues.includes(x)));
export const siteFor = (id, findings, near) => {
  const c = MOUTH_CARE[id], has = (p) => (findings[p] || []).some((x) => c.for.includes(x));
  if (near && c.sites.includes(near)) return near;
  return MOUTH_PARTS.find((p) => c.sites.includes(p.id) && has(p.id))?.id || c.sites[0];
};
// What the patient has there that this is for; nothing: it is shown on an example.
export const seenAt = (t, findings) => (findings[t.site] || []).filter((x) => MOUTH_CARE[t.type].for.includes(x));

const ease = (x) => x * x * (3 - 2 * x), sm = (a, b, x) => ease(Math.min(1, Math.max(0, (x - a) / (b - a)))), mix = (a, b, t) => a + (b - a) * t;

// the sore, patch or lump itself; `k` 1 = as it is, 0 = gone
function sore(c, k = 1, only = null) {
  const [sheet, x, y, r, w = 1] = c.at, is = only || c.seen.find((i) => KIND[i] || i === 'lump') || (c.type === 'ulcerCare' ? 'ulcer' : c.type === 'lesionRemoval' ? 'lump' : 'whitePatch');
  if (k <= 0) return {};
  if (is === 'lump') return { lumps: [[sheet, x, y, 4.4, 3.4 * k, c.site]], spots: [[sheet, x, y, 4.4, 1, KIND.pink, 0.7 * k]] };
  return { spots: [[sheet, x, y, r * (is === 'ulcer' ? mix(0.45, 1.1, k) : 1.25), w, KIND[is] || KIND.ulcer, Math.min(1, k * 1.6)]] };
}
const tool = (c, kind, lift, dx = 0, dy = 0) => ({ tool: { kind, sheet: c.at[0], x: c.at[1] + dx, y: c.at[2] + dy, lift } });
const join = (...l) => l.reduce((a, b) => ({ ...a, ...b, spots: [...(a.spots || []), ...(b.spots || [])], lumps: [...(a.lumps || []), ...(b.lumps || [])] }), {});
const spot = (c, kind, k, r = 1, w = c.at[4] || 1) => ({ spots: k > 0 ? [[c.at[0], c.at[1], c.at[2], c.at[3] * r, w, kind, k]] : [] });
const comes = (k) => mix(16, 0, sm(0, 0.25, k)) + mix(0, 16, sm(0.8, 1, k)); // a tool comes near and goes away again

const SHOW = {
  m_see: (k, c) => sore(c),
  m_numb: (k, c) => join(sore(c), tool(c, 'needle', comes(k), 3.5)),
  m_gel: (k, c) => join(sore(c), { gel: { sheet: c.at[0], x: c.at[1], y: c.at[2], r: 4.6 * sm(0.3, 0.7, k) } }, tool(c, 'applicator', comes(k))),
  m_soreHeals: (k, c) => join(sore(c, 1 - sm(0.1, 0.9, k)), spot(c, KIND.redPatch, 0.45 * (1 - sm(0.5, 1, k)))),
  // a small round piece from the edge
  m_punch: (k, c) => join(sore(c), tool(c, 'punch', comes(k), 1.6), k > 0.5 ? { spots: [[c.at[0], c.at[1] + 1.6, c.at[2], 1.5, 1, KIND.redPatch, 1]] } : {}),
  m_stitch: (k, c) => join(sore(c), { spots: [[c.at[0], c.at[1] + 1.6, c.at[2], 2.6, 1, KIND.sutures, sm(0.2, 0.7, k)]] }),
  m_cutOut: (k, c) => join(sore(c, 1 - sm(0.55, 0.75, k)), spot(c, KIND.redPatch, sm(0.4, 0.7, k), 0.9), tool(c, 'blade', comes(k), 4 * Math.cos(k * 16), 4 * Math.sin(k * 16))),
  m_close: (k, c) => join(spot(c, KIND.redPatch, 1 - 0.6 * k, 0.9 - 0.4 * k), spot(c, KIND.sutures, sm(0.25, 0.8, k), 1.5)),
  m_healed: (k, c) => join(spot(c, KIND.sutures, 1 - sm(0.1, 0.4, k), 1.5), spot(c, KIND.redPatch, 0.4 * (1 - sm(0.3, 0.95, k)), 0.5)),
  // tongue
  m_coat: () => ({ spots: [['tongue', 0, 40, 30, 1.25, KIND.coated, 1]] }),
  m_scrape: (k) => { const n = 3, q = Math.min(n - 1e-6, k * n), i = Math.floor(q), t = q - i, pull = sm(0.08, 0.72, t); return { spots: [['tongue', 0, 40, 30, 1.25, KIND.coated, 1 - (i + pull) / n]], tool: { kind: 'scraper', sheet: 'tongue', x: 0, y: mix(34, 74, pull), lift: 6 * (1 - sm(0, 0.08, t)) + 6 * sm(0.74, 0.95, t) } }; },
  m_cleaned: () => ({}),
  m_tied: (k) => ({ tie: 1, pose: { up: 0.55 + 0.45 * sm(0.1, 0.5, k) } }),
  m_release: (k) => ({ tie: 1 - 0.75 * sm(0.3, 0.85, k), cut: sm(0.3, 0.85, k), pose: { up: 1 }, tool: { kind: 'laser', mesh: 'frenum', u: mix(0.78, 0.5, k), lift: comes(k) } }),
  m_free: (k) => ({ tie: 0.25 * (1 - sm(0, 0.5, k)), cut: 1 - sm(0, 0.5, k), pose: k < 0.55 ? { up: 1 } : { up: 1 - sm(0.55, 0.75, k), out: sm(0.65, 1, k) } }),
  m_lipTied: (k) => ({ lipTie: 1, raise: sm(0, 1, k) }),
  m_lipRelease: (k) => ({ raise: 1, lipTie: 1 - sm(0.3, 0.85, k), tool: { kind: 'laser', mesh: 'lipBand', u: 0.35, lift: comes(k) } }),
  m_lipFree: (k) => ({ lipTie: 0, raise: 1 - sm(0.4, 1, k) }),
  // a stone in the duct under the tongue
  m_stone: () => ({ findings: { floor: ['ductStone'] } }),
  m_openDuct: (k) => ({ findings: { floor: ['ductStone'] }, spots: [['floor', 4, 8, 2.4, 2, KIND.redPatch, sm(0.45, 0.7, k)]], tool: { kind: 'laser', sheet: 'floor', x: 4, y: mix(10, 6, k), lift: comes(k) } }),
  m_stoneOut: (k) => ({ stone: sm(0.1, 0.9, k), spots: [['floor', 4, 8, 2.6, 1.8, KIND.redPatch, 0.9 - 0.3 * k]] }),
  m_ductHeals: (k) => ({ spots: [['floor', 4, 8, 2.6, 1.8, KIND.redPatch, 0.6 * (1 - sm(0.1, 0.9, k))]] }),
  // tight cheeks or a stiff joint: a little wider each week
  m_tight: (k, c) => ({ ...stiff(c, 1), jaw: 0.3 * sm(0, 0.5, k) }),
  m_stretch: (k, c) => { const n = 4, q = Math.min(n - 1e-6, k * n), i = Math.floor(q); return { ...stiff(c, 1 - 0.3 * k), jaw: mix(0.1, 0.36 + 0.13 * i, Math.sin(Math.PI * (q - i)) ** 0.7) }; },
  m_wider: (k, c) => ({ ...stiff(c, 0.7 - 0.25 * k), jaw: mix(0.1, 0.85, sm(0, 0.7, k)) }),
  // clenching at night
  m_clench: (k) => ({ jaw: 0.03 * (0.5 + 0.5 * Math.cos(k * 22)), load: 0.45 + 0.55 * (0.5 - 0.5 * Math.cos(k * 22)) }),
  m_guardOn: (k) => ({ jaw: mix(0.42, 0.11, sm(0.62, 1, k)), load: 0.45, guard: 1 - sm(0.05, 0.6, k) }),
  m_rest: (k) => ({ jaw: 0.11 + 0.015 * Math.sin(k * 12), load: 0.45 * (1 - sm(0, 0.8, k)), guard: 0 }),
};
const stiff = (c, k) => (isJoint(c.site) ? { load: 0.5 * k } : { spots: c.site === 'palateSoft' ? [['velum', 0, 10, 17, 0.9, KIND.tight, k]] : [['lips', c.site === 'cheekR' ? 100 : 0, -22, 19, 1.2, KIND.tight, k]] });

const VIEWS = {
  joint: (id) => { const d = id === 'jointR' ? -1 : 1; return { dir: [d, 0.04, 0.42], target: [d * 22, 0, -18], halfW: 47, halfH: 42, jaw: null }; },
  open: { dir: [0, 0.04, 1], target: [0, -13, 0], halfW: 38, halfH: 40, jaw: null },
  lip: { dir: [0, -0.16, 1], target: [0, 9, 24], halfW: 19, halfH: 16, jaw: 0.4 },
};
export function viewFor(t) {
  if (t.type === 'nightGuard' || isJoint(t.site)) return VIEWS.joint(t.site);
  if (t.type === 'mouthOpening') return VIEWS.open;
  if (t.type === 'lipTie') return VIEWS.lip;
  const v = mouthPart(t.site).view, near = ['tongueClean', 'tongueTie'].includes(t.type) ? 1 : 0.8;
  return { ...v, halfW: v.halfW * near, halfH: v.halfH * near };
}
export function mouthFrame(visual, k, t, findings) {
  const seen = seenAt(t, findings), at = placeOf(t.site) || [];
  return { part: t.site, findings: {}, ...(t.type === 'mouthOpening' ? { pose: { side: 0 } } : {}), ...SHOW[visual](k, { site: t.site, type: t.type, seen, at }) };
}
