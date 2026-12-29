// The two colour views on the teeth: what a dentist confirmed on X-rays, and gum depth site by site.
// Pure: no three.js, so the rules can be tested on their own.

export const STEPS = 10; // the last step is "10 mm or more"
// One hue, light to dark: 0 mm ... 10 mm or more.
export const DEPTH_COLOURS = ['#d8f6fa', '#bfeef5', '#9fe2ee', '#78d3e4', '#4cc0d6', '#2aa8c2', '#1d8ca4', '#167186', '#105768', '#0a3e4b', '#052730'];
export const depthColour = (mm) => DEPTH_COLOURS[Math.min(STEPS, Math.max(0, Math.round(mm)))];

// The charted order of a tooth's six sites: MB, B, DB, ML, L, DL. In the tooth's own space +z is the
// cheek or lip side and +x * mesialSign is mesial. The middle site is the 60 degrees facing straight out.
export const MID_SITE = 0.57735; // tan 30
export function siteAt(x, z, mesialSign, md, bl) {
  const m = (x * mesialSign) / md, f = z / bl;
  return (f >= 0 ? 0 : 3) + (Math.abs(m) <= Math.abs(f) * MID_SITE ? 1 : m > 0 ? 0 : 2);
}

export const hasXray = (teeth) => Object.values(teeth).some((t) => t.present !== false && !!t.xray);
export const hasDepth = (teeth) => Object.values(teeth).some((t) => t.present !== false && !!t.pd);

const STATES = ['needsCare', 'treated', 'missing', 'notErupted', 'healthy'];
export function readXray(x) {
  if (!x || !STATES.includes(x.state) || !Array.isArray(x.films)) return null;
  const films = x.films.filter((f) => f && Array.isArray(f.found) && f.found.length)
    .map((f) => ({ date: String(f.date || ''), found: f.found.map(String) }));
  return films.length ? { state: x.state, films } : null;
}
// null = that site was not measured; a tooth with none has no readings at all.
export function readDepths(pd) {
  if (!Array.isArray(pd)) return null;
  const out = [0, 1, 2, 3, 4, 5].map((i) => (Number.isFinite(pd[i]) && pd[i] >= 0 ? Math.min(20, pd[i]) : null));
  return out.some((v) => v !== null) ? out : null;
}

export const filmWords = (x) => x.films.map((f) => `${f.date}: ${f.found.join(', ')}`);
// outer / inner: what the two sides of this tooth are called.
export const depthWords = (pd, outer, inner) => [outer, inner].map((side, s) => {
  const v = pd.slice(s * 3, s * 3 + 3);
  const said = ['mesial', 'middle', 'distal'].map((n, i) => `${n} ${v[i] ?? 'not measured'}`);
  return `${side}: ${v.every((x) => x === null) ? 'not measured' : `${said.join(', ')} mm`}`;
});
