/* Joint angles and repetitions from the 33 body points a camera finds. One file for the patient's page and
   for the app, with no browser in it: care_web/motion/motion.test.mjs checks it.

   A point is {x, y, visibility}: x and y are fractions of the picture, x to the right and y down.
   Nothing here is stored or sent. When the points are not clear it says what to do and gives no number:
   a wrong number is worse than none. */

/** The points used, by MediaPipe's numbers. [left, right] */
const P = {
  ear: [7, 8], shoulder: [11, 12], elbow: [13, 14], wrist: [15, 16],
  hip: [23, 24], knee: [25, 26], ankle: [27, 28],
};
const CLEAR = 0.6, EDGE = 0.01;
const deg = (r) => (r * 180) / Math.PI;
const sub = (a, b) => ({x: a.x - b.x, y: a.y - b.y});
const mid = (a, b) => ({x: (a.x + b.x) / 2, y: (a.y + b.y) / 2});
const len = (v) => Math.hypot(v.x, v.y);

/** The angle between two directions, 0 to 180. */
export function between(u, v) {
  const l = len(u) * len(v);
  return l ? deg(Math.acos(Math.max(-1, Math.min(1, (u.x * v.x + u.y * v.y) / l)))) : NaN;
}

/** Each movement: where the camera stands, the points it needs, and the angle a physio would write.
    `body` is what must be in the picture. `region` and `move` are the app's own names (kRomRegions). */
export const MOVES = {
  'shoulder-flexion': {label: 'Shoulder: lift forward', region: 'shoulder', move: 'Flexion', view: 'side', body: 'arm and hip',
    needs: ['shoulder', 'elbow', 'hip'], angle: (q) => between(sub(q.elbow, q.shoulder), sub(q.hip, q.shoulder))},
  'shoulder-abduction': {label: 'Shoulder: lift to the side', region: 'shoulder', move: 'Abduction', view: 'front', body: 'arm and hip',
    // against the middle of the trunk: shoulders are wider than hips, and the line between them leans
    needs: ['shoulder', 'elbow', 'hip'], both: ['shoulder', 'hip'], angle: (q) => between(
      sub(q.elbow, q.shoulder), sub(mid(q.hip, q.otherHip), mid(q.shoulder, q.otherShoulder)))},
  'elbow-flexion': {label: 'Elbow: bend', region: 'elbow', move: 'Flexion', view: 'side', body: 'whole arm',
    needs: ['shoulder', 'elbow', 'wrist'], angle: (q) => 180 - between(sub(q.shoulder, q.elbow), sub(q.wrist, q.elbow))},
  'hip-flexion': {label: 'Hip: bend', region: 'hip', move: 'Flexion', view: 'side', body: 'body from shoulder to knee',
    needs: ['shoulder', 'hip', 'knee'], angle: (q) => 180 - between(sub(q.shoulder, q.hip), sub(q.knee, q.hip))},
  'hip-abduction': {label: 'Hip: move out to the side', region: 'hip', move: 'Abduction', view: 'front', body: 'hips and knees',
    // against the line across the hips, so leaning over does not count as moving the leg
    needs: ['hip', 'knee'], both: ['hip'], angle: (q) => {
      const across = sub(q.hip, q.otherHip), down = {x: -across.y, y: across.x}, leg = sub(q.knee, q.hip);
      if (down.y < 0) { down.x = -down.x; down.y = -down.y; }
      const out = leg.x * across.x + leg.y * across.y;
      return between(leg, down) * (out < 0 ? -1 : 1);
    }},
  'knee-flexion': {label: 'Knee: bend', region: 'knee', move: 'Flexion', view: 'side', body: 'whole leg',
    needs: ['hip', 'knee', 'ankle'], angle: (q) => 180 - between(sub(q.hip, q.knee), sub(q.ankle, q.knee))},
  // how far from straight: the lowest reading is the one that counts
  'knee-extension': {label: 'Knee: straighten', region: 'knee', move: 'Extension', view: 'side', body: 'whole leg', low: true,
    needs: ['hip', 'knee', 'ankle'], angle: (q) => 180 - between(sub(q.hip, q.knee), sub(q.ankle, q.knee))},
  'neck-side-bend': {label: 'Neck: bend to the side', region: 'neck', move: 'Lateral flexion', view: 'front', body: 'head and shoulders',
    needs: ['ear', 'shoulder'], both: ['ear', 'shoulder'], angle: (q, side) => lean(
      mid(q.shoulder, q.otherShoulder), mid(q.ear, q.otherEar), sub(q.shoulder, q.otherShoulder), side)},
  'back-side-bend': {label: 'Back: bend to the side', region: 'lumbar', move: 'Lateral flexion', view: 'front', body: 'body from hips to shoulders',
    needs: ['hip', 'shoulder'], both: ['hip', 'shoulder'], angle: (q, side) => lean(
      mid(q.hip, q.otherHip), mid(q.shoulder, q.otherShoulder), sub(q.hip, q.otherHip), side)},
};

/** How far the line from [base] to [top] leans towards the side [toward] points to. */
function lean(base, top, toward) {
  const up = {x: toward.y, y: -toward.x};
  if (up.y > 0) { up.x = -up.x; up.y = -up.y; }
  const l = sub(top, base);
  return between(l, up) * (l.x * toward.x + l.y * toward.y < 0 ? -1 : 1);
}

/** One picture: {angle} in degrees, or {say} with what to do instead. [aspect] is width / height. */
export function measure(points, moveId, side, aspect) {
  const m = MOVES[moveId], s = side === 'L' ? 0 : 1;
  if (!points || points.length < 33) return {say: 'Step into the picture'};
  const at = (name, which) => points[P[name][which]];
  const q = {};
  for (const n of m.needs) for (const w of m.both?.includes(n) ? [s, 1 - s] : [s]) {
    const p = at(n, w);
    if (!(p.x > EDGE && p.x < 1 - EDGE && p.y > EDGE && p.y < 1 - EDGE)) return {say: `Step back so I can see your ${m.body}`};
    if ((p.visibility ?? 0) < CLEAR) return {say: `I can't see your ${m.body} clearly`};
    // the picture is not square, and an angle is only right when it is measured as if it were
    q[w === s ? n : 'other' + n[0].toUpperCase() + n.slice(1)] = {x: p.x * aspect, y: p.y};
  }
  const turned = facing(points, aspect);
  if (turned && turned !== m.view) return {say: m.view === 'side' ? `Turn so your ${side === 'L' ? 'left' : 'right'} side faces me` : 'Turn to face me'};
  const angle = m.angle(q, side);
  return Number.isFinite(angle) ? {angle} : {say: 'Hold still'};
}

/** 'front', 'side', or null when it is in between or the body cannot be seen. */
export function facing(points, aspect) {
  const p = [P.shoulder[0], P.shoulder[1], P.hip[0], P.hip[1]].map((i) => points[i]);
  if (p.some((x) => !x || x.x < 0 || x.x > 1 || x.y < 0 || x.y > 1)) return null;
  const [l, r, hl, hr] = p.map((x) => ({x: x.x * aspect, y: x.y}));
  const trunk = len(sub(mid(l, r), mid(hl, hr)));
  if (!trunk) return null;
  const wide = len(sub(l, r)) / trunk;
  return wide > 0.5 ? 'front' : wide < 0.35 ? 'side' : null;
}

/** Takes one shaky picture out of a run of them: the middle one of the last five. */
export function steady(size = 5) {
  const last = [];
  return {
    add(v) { last.push(v); if (last.length > size) last.shift(); const s = [...last].sort((a, b) => a - b); return s[s.length >> 1]; },
    clear() { last.length = 0; },
  };
}

/** The best of three tries. A try counts when the end position is held for a moment (HOLD ms) with clear
    points, so one bad picture can never be the reading. When the tries differ by more than APART there is
    no reading at all. */
export function reader(moveId, {tries = 3} = {}) {
  const HOLD = 300, WITHIN = 6, APART = 15, GAP = 500, low = !!MOVES[moveId].low, sign = low ? -1 : 1;
  const smooth = steady();
  let held = [], best = null, start = null, turned = 0, lastT = null, broken = false;
  const done = [];
  const finish = () => { if (best !== null) done.push(best); best = null; start = null; held = []; };
  return {
    /** [t] in ms, [r] from measure(). Answers {angle, tries, reading, say}. */
    add(t, r) {
      if (lastT !== null && t - lastT > GAP) { smooth.clear(); held = []; }
      if (r.angle === undefined) return {say: r.say, tries: done.length};
      lastT = t;
      const v = smooth.add(r.angle), up = v * sign;
      if (broken) return {angle: v, tries: done.length};
      if (start === null || up < start) start = up;
      held.push({t, v}); held = held.filter((h) => t - h.t <= HOLD);
      const span = held.map((h) => h.v), wide = Math.max(...span) - Math.min(...span);
      if (t - held[0].t >= HOLD * 0.8 && wide <= WITHIN && up - start >= 10) {
        const s = [...span].sort((a, b) => a - b), m = s[s.length >> 1];
        if (best === null || m * sign > best * sign) best = m;
      }
      // a third of the way back ends the try
      if (best !== null && best * sign - up > Math.max(10, (best * sign - start) / 3)) { finish(); turned++; }
      if (done.length >= tries) broken = true;
      return {angle: v, tries: done.length, ...(broken ? this.result() : {})};
    },
    /** Ends early with what there is. */
    stop() { finish(); broken = true; return this.result(); },
    result() {
      if (!done.length) return {say: 'No clear reading. Try again'};
      if (Math.max(...done) - Math.min(...done) > APART) return {say: 'The tries were too different. Try again', apart: true};
      return {reading: Math.round(low ? Math.min(...done) : Math.max(...done)), all: done.map(Math.round)};
    },
  };
}

/** Exercises the camera can count. The angle goes from `rest` to `aim`; the physio can set another aim. */
export const EXERCISES = {
  'shoulder-raise': {label: 'Shoulder raise', move: 'shoulder-flexion', rest: 25, aim: 90, more: 'Lift a little higher'},
  'sit-to-stand': {label: 'Sit to stand', move: 'knee-flexion', rest: 70, aim: 15, more: 'Stand up fully'},
  'seated-knee-straighten': {label: 'Seated knee straightening', move: 'knee-flexion', rest: 65, aim: 20, more: 'Straighten a little more'},
};

/** Counts repetitions of one exercise. One tip at a time. */
export function counter(exerciseId, {aim} = {}) {
  const e = EXERCISES[exerciseId], to = aim ?? e.aim, dir = Math.sign(to - e.rest), FAST = 1000, GAP = 1500;
  const smooth = steady(), way = (v) => ((v - e.rest) * dir) / Math.abs(to - e.rest);
  let out = false, far = 0, began = 0, count = 0, short = 0, tip = null, lastT = null;
  return {
    /** Answers {count, short, tip, counted}: `counted` is true on the picture that ends a good one. */
    add(t, r) {
      if (r.angle === undefined) return {count, short, tip: r.say, counted: false};
      // lost from view for a while: the one under way cannot be judged
      if (lastT !== null && t - lastT > GAP) { smooth.clear(); out = false; }
      lastT = t;
      const w = way(smooth.add(r.angle));
      let counted = false;
      if (!out && w > 0.35) { out = true; far = w; began = t; }
      else if (out) {
        far = Math.max(far, w);
        if (w < 0.15) {
          out = false;
          // within a tenth of the aim is there: the camera itself is no better than that
          if (far >= 0.9) { count++; counted = true; tip = t - began < FAST ? 'Slow down' : null; }
          else { short++; tip = e.more; }
        }
      }
      return {count, short, tip, counted};
    },
  };
}

/** What may be said about two readings. Under 10 degrees apart it is the camera, not the patient. */
export function change(from, to) {
  return Math.abs(to - from) < 10 ? 'about the same' : `${from}\u00b0 \u2192 ${to}\u00b0`;
}
