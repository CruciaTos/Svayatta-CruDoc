import { test } from 'node:test';
import assert from 'node:assert/strict';
import { GUIDE_DEFAULTS, buildGuide, isClosed, restoreGuide, sleeveReady, volumeOf } from './guide.js';
import { scan, spot, teethCount } from './madejaw.js';

const STILL = { r: [1, 0, 0, 0, 1, 0, 0, 0, 1], t: [0, 0, 0] };
const SLEEVE = { hole: 5, height: 5, distance: 5 };
const implant = (number, i, sleeve = SLEEVE, z = -2) => {
  const [x, y] = spot(i);
  return { number, top: [x, y, z], apex: [x, y, z - 10], sleeve };
};
const build = (over) => buildGuide({ transform: STILL, jaw: 'lower', params: { ...GUIDE_DEFAULTS, windows: [] }, maxNodes: 6e6, ...over });
const has = (r, text) => r.notes.some((n) => n.text.includes(text));

test('a guide over one gap is one closed solid that sits on the teeth and leaves the hole free', () => {
  const { mesh, surface } = scan([2]);
  const r = build({ mesh, implants: [implant(1, 2)] });
  assert.equal(r.ok, true, r.message);
  assert.ok(isClosed(r.mesh.polys));
  assert.ok(volumeOf(r.mesh) > 500, 'faces point outward');
  const [x, y] = spot(2);
  let narrow = Infinity, deep = -Infinity;
  for (let i = 0; i < r.mesh.points.length; i += 3) {
    const [a, b, c] = r.mesh.points.subarray(i, i + 3);
    narrow = Math.min(narrow, Math.hypot(a - x, b - y));
    deep = Math.max(deep, surface(a, b) - c);
  }
  assert.ok(Math.abs(narrow - 2.55) < 0.03, `hole radius ${narrow}`);
  assert.ok(deep < 0, `a guide point lies ${deep} mm inside a tooth`);
  assert.ok(r.stats.hold.right >= 5 && r.stats.hold.left >= 5);
  assert.ok(!r.notes.some((n) => n.level === 'bad'), JSON.stringify(r.notes));
  assert.deepEqual(r.sides, { right: 'Back', left: 'Front' });
});

test('the same guide comes out wherever the scan file has its own origin, and for an upper jaw', () => {
  const lower = build({ mesh: scan([2]).mesh, implants: [implant(1, 2)] });
  const moved = build({ mesh: scan([2], ([x, y, z]) => [y + 40, -x, z - 7]).mesh, transform: { r: [0, -1, 0, 1, 0, 0, 0, 0, 1], t: [0, -40, 7] }, implants: [implant(1, 2)] });
  assert.ok(moved.ok, moved.message);
  assert.ok(Math.abs(moved.stats.volume - lower.stats.volume) < lower.stats.volume * 0.02);
  // Turned over about the front-back axis: an upper jaw, and right becomes left.
  const turned = scan([2], ([x, y, z]) => [-x, y, -z]);
  const im = implant(1, 2);
  const over = ([x, y, z]) => [-x, y, -z];
  const upper = build({ mesh: turned.mesh, jaw: 'upper', implants: [{ ...im, top: over(im.top), apex: over(im.apex) }] });
  assert.ok(upper.ok, upper.message);
  assert.ok(Math.abs(upper.stats.volume - lower.stats.volume) < lower.stats.volume * 0.05);
  assert.deepEqual(upper.sides, { right: 'Front', left: 'Back' });
});

test('an implant behind the last tooth is warned about: nothing holds the guide there', () => {
  const r = build({ mesh: scan([0, 1]).mesh, implants: [implant(1, 1)] });
  assert.ok(r.ok, r.message);
  assert.ok(has(r, 'No teeth hold the guide toward the back'));
});

test('windows open the guide, and one beside it is named', () => {
  const [x, y] = spot(4);
  const { mesh } = scan([2]);
  const plain = build({ mesh, implants: [implant(1, 2)] });
  const r = build({ mesh, implants: [implant(1, 2)], params: { ...GUIDE_DEFAULTS, windows: [[x, y, 7], [0, 20, 0]] } });
  assert.ok(r.ok, r.message);
  assert.ok(r.stats.volume < plain.stats.volume - 10);
  assert.ok(!has(r, 'Window 1') && has(r, 'Window 2 is not on the guide'));
  assert.ok(has(plain, 'No window yet'));
});

test('a sleeve that runs into a tooth is marked as wrong', () => {
  const im = implant(1, 2);
  const next = spot(3);
  const shift = [0, 1].map((k) => (next[k] - im.top[k]) * 0.5);
  const move = (p) => [p[0] + shift[0], p[1] + shift[1], p[2]];
  const r = build({ mesh: scan([2]).mesh, implants: [{ ...im, top: move(im.top), apex: move(im.apex) }] });
  assert.ok(r.ok, r.message);
  assert.ok(r.notes.some((n) => n.level === 'bad' && n.text.includes('into a tooth')));
});

test('it refuses what it cannot make, and says why', () => {
  const { mesh } = scan([2]);
  const im = implant(1, 2);
  assert.match(build({ mesh, implants: [] }).message, /Place an implant/);
  assert.match(build({ mesh, implants: [{ ...im, sleeve: { hole: 5, height: 5 } }] }).message, /Implant 1 needs its sleeve sizes/);
  assert.match(build({ mesh, implants: [{ ...im, top: [0, 15, -2], apex: [0, 15, -12] }] }).message, /not under this mouth scan/);
  assert.match(build({ mesh, implants: [im], params: { ...GUIDE_DEFAULTS, right: 0, left: 0 } }).message, /not enough teeth|not joined/);
  assert.equal(build({ mesh: scan(Array.from({ length: teethCount }, (_, i) => i)).mesh, implants: [im] }).ok, false);
  assert.match(build({ mesh, implants: [im], maxNodes: 1e5 }).message, /too large for this device/);
});

test('a small device gets a coarser guide, still closed', () => {
  const r = build({ mesh: scan([2]).mesh, implants: [implant(1, 2)], maxNodes: 1e6 });
  assert.ok(r.ok, r.message);
  assert.ok(r.stats.step > 0.25 && r.stats.nodes <= 1e6);
});

test('saved settings are read back safely', () => {
  assert.equal(restoreGuide(null), undefined);
  assert.equal(restoreGuide([1]), undefined);
  const r = restoreGuide({ depth: 99, gap: 'x', windows: [[1, 2, 3], [1, 2], 'no'] });
  assert.equal(r.depth, 10);
  assert.equal(r.gap, GUIDE_DEFAULTS.gap);
  assert.deepEqual(r.windows, [[1, 2, 3]]);
  assert.ok(sleeveReady(SLEEVE));
  assert.ok(!sleeveReady({ hole: 5, height: 5, distance: NaN }) && !sleeveReady(undefined));
});
