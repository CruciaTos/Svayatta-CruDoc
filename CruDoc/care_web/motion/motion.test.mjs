// node --test care_web/motion/motion.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import {MOVES, EXERCISES, measure, facing, steady, reader, counter, change} from './motion.mjs';

const ASPECT = 9 / 16, rad = (d) => (d * Math.PI) / 180;

/* A stick person. Lengths are in picture heights; `turn` is front or side on. Every joint is set by the
   angle a goniometer would show, and measure() has to give the same number back. */
function person({view = 'side', shoulder = 0, abduct = 0, elbow = 0, hip = 0, knee = 0, legOut = 0, neck = 0, back = 0, tilt = 0, side = 'R', see = {}} = {}) {
  const half = view === 'front' ? 0.09 : 0.01, pts = Array.from({length: 33}, () => ({x: 0.28, y: 0.5, visibility: 0.99}));
  const put = (i, x, y) => { pts[i] = {x, y, visibility: 0.99}; };
  const s = side === 'R' ? 1 : -1; // facing the camera, the person's right is on the picture's left
  const dir = view === 'front' ? -s : 1, hc = {x: 0.28, y: 0.55}, b = rad(back) * -s;
  const up = {x: Math.sin(b), y: -Math.cos(b)}, sc = {x: hc.x + up.x * 0.27, y: hc.y + up.y * 0.27};
  const n = b + rad(neck) * -s, hd = {x: sc.x + Math.sin(n) * 0.12, y: sc.y - Math.cos(n) * 0.12};
  const pair = (l, r, c, a, h) => { const ac = {x: Math.cos(a) * h, y: Math.sin(a) * h}; put(l, c.x + ac.x, c.y + ac.y); put(r, c.x - ac.x, c.y - ac.y); };
  pair(11, 12, sc, b, half); pair(23, 24, hc, 0, half * 0.7); pair(7, 8, hd, n, 0.04);
  const w = side === 'R' ? 1 : 0, sh = pts[11 + w], hp = pts[23 + w];
  const limb = (from, a, l) => ({x: from.x + Math.sin(a) * l * dir, y: from.y + Math.cos(a) * l});
  const arm = rad(shoulder || abduct), el = limb(sh, arm, 0.15), wr = limb(el, arm + rad(elbow), 0.14);
  const th = rad(hip || legOut), kn = limb(hp, th, 0.2), an = limb(kn, th - rad(knee), 0.2);
  put(13 + w, el.x, el.y); put(15 + w, wr.x, wr.y); put(25 + w, kn.x, kn.y); put(27 + w, an.x, an.y);
  if (tilt) { const t = rad(tilt), c = {x: 0.28, y: 0.5}; for (const p of pts) { const d = {x: p.x - c.x, y: p.y - c.y}; p.x = c.x + d.x * Math.cos(t) - d.y * Math.sin(t); p.y = c.y + d.x * Math.sin(t) + d.y * Math.cos(t); } }
  for (const p of pts) p.x /= ASPECT;
  for (const [i, v] of Object.entries(see)) pts[i].visibility = v;
  return pts;
}
const angle = (move, pose, side = 'R') => measure(person({...pose, side, view: MOVES[move].view}), move, side, ASPECT);
const near = (got, want, by = 0.8) => { assert.ok(got.angle !== undefined, `no angle: ${got.say}`); assert.ok(Math.abs(got.angle - want) <= by, `${got.angle} is not ${want}`); };

test('each movement gives the angle a goniometer would', () => {
  for (const side of ['L', 'R']) {
    for (const d of [0, 45, 90, 135, 170]) near(angle('shoulder-flexion', {shoulder: d}, side), d);
    for (const d of [0, 60, 120, 175]) near(angle('shoulder-abduction', {abduct: d}, side), d);
    for (const d of [0, 70, 140]) near(angle('elbow-flexion', {shoulder: 20, elbow: d}, side), d);
    for (const d of [0, 60, 110]) near(angle('hip-flexion', {hip: d}, side), d);
    for (const d of [0, 45, 90, 130]) near(angle('knee-flexion', {hip: 30, knee: d}, side), d);
    for (const d of [0, 20, 40]) near(angle('hip-abduction', {legOut: d}, side), d);
    for (const d of [0, 20, 40]) near(angle('neck-side-bend', {neck: d}, side), d);
    for (const d of [0, 15, 25]) near(angle('back-side-bend', {back: d}, side), d);
  }
});

test('a phone that is not level changes nothing', () => {
  for (const tilt of [-12, 12]) {
    near(angle('shoulder-flexion', {shoulder: 90, tilt}), 90);
    near(angle('knee-flexion', {knee: 90, tilt}), 90);
    near(angle('hip-abduction', {legOut: 30, tilt}), 30);
    near(angle('neck-side-bend', {neck: 20, tilt}), 20);
  }
});

test('bending the other way is not the same as bending this way', () => {
  near(angle('neck-side-bend', {neck: -20}), -20);
  near(angle('hip-abduction', {legOut: -10}), -10);
});

test('no number when it cannot see', () => {
  const p = person({shoulder: 90, see: {14: 0.3}});
  assert.match(measure(p, 'shoulder-flexion', 'R', ASPECT).say, /can't see your arm/);
  const out = person({shoulder: 90}); out[14].x = 1.05;
  assert.equal(measure(out, 'shoulder-flexion', 'R', ASPECT).say, 'Step back so I can see your arm and hip');
  assert.match(measure(null, 'shoulder-flexion', 'R', ASPECT).say, /Step into/);
  assert.match(measure(person({view: 'front', shoulder: 90}), 'shoulder-flexion', 'R', ASPECT).say, /right side faces me/);
  assert.match(measure(person({view: 'side', abduct: 90}), 'shoulder-abduction', 'L', ASPECT).say, /face me/);
});

test('which way they face', () => {
  assert.equal(facing(person({view: 'front'}), ASPECT), 'front');
  assert.equal(facing(person({view: 'side'}), ASPECT), 'side');
});

test('one bad picture is passed over', () => {
  const s = steady(); for (const v of [50, 51, 140, 52]) s.add(v);
  assert.equal(s.add(53), 52);
});

// 20 pictures a second along the points [seconds, degrees]
function* moving(path, shake = 0, fps = 20) {
  let k = 0;
  for (let t = 0; t <= path.at(-1)[0]; t += 1 / fps) {
    const i = path.findIndex((p) => p[0] >= t), [t1, a1] = path[i], [t0, a0] = path[Math.max(0, i - 1)];
    yield [t * 1000, a0 + (t1 > t0 ? ((a1 - a0) * (t - t0)) / (t1 - t0) : 0) + shake * Math.sin(k++ * 2.3)];
  }
}
const lifts = (tops, from = 0) => { const p = [[0, from]]; let t = 0; for (const a of tops) p.push([t += 1.5, a], [t += 1, a], [t += 1.5, from]); return p; };
const read = (move, path, shake, change = (r) => r) => { const r = reader(move); let last; for (const [t, a] of moving(path, shake)) { last = r.add(t, change({angle: a}, t)); if (last.reading || last.apart) return last; } return r.stop(); };

test('three lifts give one reading, the best clear one', () => {
  const got = read('shoulder-flexion', lifts([110, 116, 113]), 2);
  assert.ok(Math.abs(got.reading - 116) <= 2, JSON.stringify(got));
  assert.equal(got.all.length, 3);
});

test('straightening keeps the lowest', () => {
  const got = read('knee-extension', lifts([12, 8, 10], 90), 1);
  assert.ok(Math.abs(got.reading - 8) <= 2, JSON.stringify(got));
});

test('a jump in the picture is never the reading', () => {
  const got = read('shoulder-flexion', lifts([80, 80, 80]), 1, (r, t) => (Math.abs(t - 2000) < 80 ? {angle: 170} : r));
  assert.ok(got.reading <= 83, JSON.stringify(got));
});

test('a swing that is never held is no reading', () => {
  const path = [[0, 0]]; for (let i = 0; i < 6; i++) path.push([i * 0.8 + 0.4, 120], [i * 0.8 + 0.8, 0]);
  assert.match(read('shoulder-flexion', path).say, /No clear reading/);
});

test('tries that differ too much are no reading', () => {
  const got = read('shoulder-flexion', lifts([70, 100, 72]));
  assert.equal(got.reading, undefined); assert.match(got.say, /too different/);
});

test('standing still, or never seen, is no reading', () => {
  assert.equal(read('shoulder-flexion', [[0, 5], [6, 5]], 1).reading, undefined);
  assert.equal(read('shoulder-flexion', lifts([90, 90, 90]), 0, () => ({say: 'x'})).reading, undefined);
});

const count = (id, path, shake = 0, change = (r) => r, o) => { const c = counter(id, o); let last, tips = new Set(); for (const [t, a] of moving(path, shake)) { last = c.add(t, change({angle: a}, t)); if (last.tip) tips.add(last.tip); } return {...last, tips: [...tips]}; };

test('every exercise is counted, shaky or not', () => {
  for (const [id, e] of Object.entries(EXERCISES)) for (const shake of [0, 4]) {
    const r = count(id, lifts(Array(10).fill(e.aim + Math.sign(e.aim - e.rest) * 4), e.rest - Math.sign(e.aim - e.rest) * 10), shake);
    assert.equal(r.count, 10, `${id} ${shake}`); assert.equal(r.short, 0); assert.deepEqual(r.tips, []);
  }
});

test('not far enough is not counted, and one tip is given', () => {
  const r = count('shoulder-raise', lifts([95, 60, 95]));
  assert.deepEqual([r.count, r.short, r.tips], [2, 1, ['Lift a little higher']]);
  assert.equal(count('shoulder-raise', lifts([60]), 0, undefined, {aim: 60}).count, 1);
});

test('too fast is counted, with a tip', () => {
  const r = count('shoulder-raise', [[0, 0], [0.4, 95], [0.6, 95], [1, 0], [2, 0]]);
  assert.deepEqual([r.count, r.tips], [1, ['Slow down']]);
});

test('small shifts are not repetitions', () => {
  assert.equal(count('shoulder-raise', [[0, 5], [1, 35], [2, 5], [3, 35], [4, 5]]).count, 0);
  assert.equal(count('sit-to-stand', [[0, 90], [5, 90]], 5).count, 0);
});

test('walking out of view mid-way does not count', () => {
  const r = count('shoulder-raise', [[0, 0], [1.5, 95], [5, 95], [6, 0], [7, 0]], 0, (r, t) => (t > 1600 && t < 4000 ? {say: 'Step back'} : r));
  assert.equal(r.count, 1);
  const gone = count('shoulder-raise', [[0, 0], [1.5, 95], [5, 95], [6, 0], [7, 0]], 0, (r, t) => (t > 1000 && t < 5900 ? {say: 'Step back'} : r));
  assert.equal(gone.count, 0);
});

test('under 10 degrees is about the same', () => {
  assert.equal(change(92, 97), 'about the same'); assert.equal(change(70, 115), '70\u00b0 \u2192 115\u00b0');
});
