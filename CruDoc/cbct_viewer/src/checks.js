// Every warning about one implant: nerve canal, sinus / nose floor, the other
// implants and the neighbouring roots. Plain numbers, unit-tested.
// A check that could not be made reads 'unknown', never 'safe'.
import { implantAxis, clearance, safety, segmentDistance } from './plan.js';
import { sampler } from './assist.js';

// Published spacing (mm):
//   nerve canal 2 (plan.js SAFE_MM): Greenstein, Cavallaro, Romanos, Tarnow, J Periodontol 2008;79:1317-1329.
//   implant to implant 3: Tarnow, Cho, Wallace, J Periodontol 2000;71:546-549, https://pubmed.ncbi.nlm.nih.gov/10807116/
//   implant to root 1.5: systematic review, https://www.ncbi.nlm.nih.gov/pmc/articles/PMC12791176/
// Sinus / nose floor 1: no published consensus was found. It is the margin this
// viewer already uses in Suggest size; a dentist should confirm it.
export const KEEP = { sinus: 1, implant: 3, root: 1.5 };
// Marked root points further than this from an implant belong to another site.
const NEIGHBOUR_MM = 10;

const add = (a, b) => [a[0] + b[0], a[1] + b[1], a[2] + b[2]];
const mul = (a, s) => [a[0] * s, a[1] * s, a[2] * s];
const sub = (a, b) => [a[0] - b[0], a[1] - b[1], a[2] - b[2]];
const cross = (a, b) => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
const norm = (a) => mul(a, 1 / (Math.hypot(...a) || 1));

export const levelOf = (mm, keep) => (mm == null ? 'unknown' : mm <= 0 ? 'danger' : mm < keep ? 'close' : 'safe');

// Free bone between the implant and the first air beyond it (sinus or nose
// floor), measured along the implant's direction on its axis and eight lines on
// its surface. Negative = the implant goes into the air. null = no air found.
export function sinusGap(voxels, geo, im, lv) {
  const val = sampler(voxels, geo);
  const { top, dir } = implantAxis(im);
  const ridge = lv.soft + 0.5 * (lv.bone - lv.soft);
  const airLine = (lv.air + lv.soft) / 2;
  const u = norm(cross(dir, Math.abs(dir[2]) < 0.9 ? [0, 0, 1] : [1, 0, 0]));
  const w = cross(dir, u);
  const r = im.diameter / 2;
  const starts = [top];
  for (let a = 0; a < 8; a++) starts.push(add(top, add(mul(u, r * Math.cos((a * Math.PI) / 4)), mul(w, r * Math.sin((a * Math.PI) / 4)))));
  let best = null;
  for (const s of starts) {
    let bone = false; // air counts only beyond bone, not the mouth beside a sloping crest
    let run = 0;
    // From the implant's top onwards, so the opposing jaw behind it is never read.
    for (let t = 0; t <= im.length + 40; t += 0.2) {
      const x = val(add(s, mul(dir, t)));
      if (x == null) break; // out of the scan
      if (x >= ridge) bone = true;
      if (bone && x < airLine) {
        run += 0.2;
        if (run >= 1) {
          const gap = t - run + 0.2 - im.length;
          if (best == null || gap < best) best = gap;
          break;
        }
      } else run = 0;
    }
  }
  return best;
}

// Free space between two implants' surfaces (capsules, so the ends err on the safe side).
export function implantGap(a, b) {
  const p = implantAxis(a);
  const q = implantAxis(b);
  return segmentDistance(p.top, p.apex, q.top, q.apex) - a.diameter / 2 - b.diameter / 2;
}

// Implant surface to the closest point the dentist marked on a neighbouring root.
export function markedRootGap(im, points) {
  const { top, apex } = implantAxis(im);
  let best = null;
  for (const p of points || []) {
    const d = segmentDistance(top, apex, p, p) - im.diameter / 2;
    if (d <= NEIGHBOUR_MM && (best == null || d < best)) best = d;
  }
  return best;
}

// A tooth part ({ points: xyz triples }) with its box, so far teeth are skipped.
export function toothCloud(points) {
  const lo = [Infinity, Infinity, Infinity];
  const hi = [-Infinity, -Infinity, -Infinity];
  for (let i = 0; i < points.length; i++) {
    const k = i % 3;
    if (points[i] < lo[k]) lo[k] = points[i];
    if (points[i] > hi[k]) hi[k] = points[i];
  }
  return { points, centre: mul(add(lo, hi), 0.5), radius: Math.hypot(...sub(hi, lo)) / 2 };
}

// Implant surface to the nearest tooth surface from the scan AI, or null with no teeth.
export function toothGap(im, clouds) {
  const { top, apex } = implantAxis(im);
  const d = sub(apex, top);
  const len2 = d[0] * d[0] + d[1] * d[1] + d[2] * d[2] || 1;
  let best = Infinity;
  for (const c of clouds || []) {
    if (segmentDistance(top, apex, c.centre, c.centre) - c.radius > best) continue;
    const p = c.points;
    for (let i = 0; i < p.length; i += 3) {
      const x = p[i] - top[0];
      const y = p[i + 1] - top[1];
      const z = p[i + 2] - top[2];
      let t = (x * d[0] + y * d[1] + z * d[2]) / len2;
      t = t < 0 ? 0 : t > 1 ? 1 : t;
      const dx = x - t * d[0];
      const dy = y - t * d[1];
      const dz = z - t * d[2];
      const q = dx * dx + dy * dy + dz * dz;
      if (q < best * best) best = Math.sqrt(q);
    }
  }
  return best === Infinity ? null : best - im.diameter / 2;
}

const RANK = { danger: 3, close: 2 };
const WORD = { safe: 'safe', danger: 'too close', unknown: 'not checked' };
const word = (level, keep) => (level === 'close' ? `close: keep ${keep} mm` : WORD[level]);

// All checks of implant `i`. ctx: { implants, nerves, roots, teeth (clouds), voxels, geo, lv }.
// Returns { level, items: [{ key, label, mm, level, word, why }] }.
export function implantReport(ctx, i) {
  const im = ctx.implants[i];
  const upper = im.jaw === 'upper';
  const items = [];
  const push = (key, label, mm, level, keep, why) => items.push({ key, label, mm, level, word: word(level, keep), why: mm == null ? why : '' });

  const nerve = clearance(im, ctx.nerves);
  // An upper implant is nowhere near this canal: say it only when something is wrong.
  if (!upper || (nerve != null && safety(nerve) !== 'safe')) push('nerve', 'To the nerve canal', nerve, safety(nerve), 2, 'trace the canal first');
  if (upper) {
    const gap = ctx.voxels && ctx.geo ? sinusGap(ctx.voxels, ctx.geo, im, ctx.lv) : null;
    const level = levelOf(gap, KEEP.sinus);
    push('sinus', 'To the sinus or nose floor', gap, level, KEEP.sinus, 'no floor found beyond the implant, check the slices');
    if (level === 'danger') items[items.length - 1].word = 'goes into the sinus or nose';
  }
  if (ctx.implants.length > 1) {
    let best = Infinity;
    let other = 0;
    ctx.implants.forEach((b, k) => {
      if (k === i) return;
      const d = implantGap(im, b);
      if (d < best) [best, other] = [d, k];
    });
    push('implant', `To implant ${other + 1}`, best, levelOf(best, KEEP.implant), KEEP.implant, '');
  }
  const marked = markedRootGap(im, ctx.roots);
  const tooth = toothGap(im, ctx.teeth);
  const fromTooth = tooth != null && (marked == null || tooth < marked);
  const root = fromTooth ? tooth : marked;
  push('root', fromTooth ? 'To the nearest tooth (AI parts)' : marked != null ? 'To the root you marked' : 'To neighbouring roots', root, levelOf(root, KEEP.root), KEEP.root, 'mark the roots beside this implant');

  // Worst wins. Without the jaw's own check (nerve below, sinus above) it is never green.
  let level = 'safe';
  for (const it of items) if ((RANK[it.level] || 0) > (RANK[level] || 0)) level = it.level;
  if (level === 'safe' && items.some((it) => it.level === 'unknown' && it.key === (upper ? 'sinus' : 'nerve'))) level = 'unknown';
  return { level, items };
}

export const checkText = (it) => (it.mm == null ? `${it.label}: ${it.word}, ${it.why}` : `${it.label} ${it.mm.toFixed(1)} mm (${it.word})`);
