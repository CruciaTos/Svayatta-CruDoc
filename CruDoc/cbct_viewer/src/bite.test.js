import test from 'node:test';
import assert from 'node:assert/strict';
import { BITE_GROUPS, BITE_POINTS, biteSummary, biteText, measureBite, restoreBite } from './bite.js';
import { levelBasis } from './ortho.js';
import { add, mul } from './core.js';

// x: the patient's left, y: back, z: up. Upper front edge 3 mm in front of the lower and 2 mm below it.
const MOUTH = {
  U1T: [0, -43, -1], L1T: [0, -40, 1], MoR: [-25, 0, 0], MoL: [25, 0, 0],
  UcR: [-4, -42, 9], LcR: [-3, -40, -8.5], UcL: [4, -42, 9], LcL: [3, -40, -8],
  UM: [0, -43, 0], LM: [-1.2, -40, 0],
  MxR: [-30, 0, 10], MxL: [31, 2, 10], MdR: [-28, 0, -10], MdL: [28, 0, -10],
};
const by = (points, level) => Object.fromEntries(measureBite(points, level).map((r) => [r.key, r]));
const near = (got, want, tol = 1e-9) => assert.ok(Math.abs(got - want) <= tol, `${got} is not ${want}`);

test('a level mouth gives the numbers it was made with', () => {
  const r = by(MOUTH);
  near(r.overjet.value, 3);
  near(r.overbite.value, 2);
  near(r.shimbashiR.value, 17.5);
  near(r.shimbashiL.value, 17);
  near(r.midline.value, -1.2);
  assert.equal(biteText(r.midline), "1.2 mm to the patient's right");
  near(r.upperWidth.value, 61); // from the front: one point lying further back adds nothing
  near(r.lowerWidth.value, 56);
  near(r.widthDifference.value, 5);
  assert.equal(biteText(r.overjet), '3.0 mm');
});

test('reverse bite and open bite are minus, a midline to the left says left', () => {
  const r = by({ ...MOUTH, U1T: [0, -40, 1], L1T: [0, -42, -1], LM: [0.8, -40, 0] });
  near(r.overjet.value, -2);
  near(r.overbite.value, -2);
  assert.equal(biteText(r.overjet), '−2.0 mm');
  assert.equal(biteText(r.midline), "0.8 mm to the patient's left");
  assert.equal(biteText(by({ ...MOUTH, LM: [-0.04, -40, 0] }).midline), 'In line with the upper');
});

test('a head turned in the scanner gives the same numbers once it is levelled', () => {
  const level = { roll: 7, pitch: -12, yaw: 9 };
  const { L, P, S } = levelBasis(level.roll, level.pitch, level.yaw);
  const turned = Object.fromEntries(Object.entries(MOUTH).map(([k, [x, y, z]]) => [k, add(add(mul(L, x), mul(P, y)), mul(S, z))]));
  const want = by(MOUTH);
  const got = by(turned, level);
  for (const k of Object.keys(want)) near(got[k].value, want[k].value, 1e-9);
  assert.ok(Math.abs(by(turned).midline.value - want.midline.value) > 0.3); // not levelled: another number
});

test('overjet and overbite follow the biting plane, as on the flat ceph', () => {
  // The whole mouth nodding 15 degrees: along the plane nothing changes.
  const a = (15 * Math.PI) / 180;
  const nod = ([x, y, z]) => [x, y * Math.cos(a) - z * Math.sin(a), y * Math.sin(a) + z * Math.cos(a)];
  const r = by(Object.fromEntries(Object.entries(MOUTH).map(([k, p]) => [k, nod(p)])));
  near(r.overjet.value, 3);
  near(r.overbite.value, 2);
});

test('nothing is guessed when a point is missing', () => {
  for (const r of measureBite({})) {
    assert.equal(r.value, null);
    assert.ok(r.missing.length);
    assert.equal(biteText(r), 'Not measured');
  }
  assert.ok(measureBite(null).every((r) => r.value === null));
  const { MoL, MdR, ...some } = MOUTH;
  const r = by(some);
  assert.deepEqual(r.overjet.missing, ['MoL']);
  assert.equal(r.widthDifference.value, null);
  assert.deepEqual(r.widthDifference.missing, ['MdR']);
  near(r.upperWidth.value, 61);
  assert.equal(biteSummary({}), '');
  assert.ok(MoL && MdR);
});

test('swapped points give a plain warning and no number', () => {
  const r = by({ ...MOUTH, MxR: MOUTH.MxL, MxL: MOUTH.MxR, MoR: MOUTH.MoL, MoL: MOUTH.MoR, UcR: MOUTH.LcR, LcR: MOUTH.UcR });
  for (const k of ['upperWidth', 'widthDifference', 'overjet', 'overbite', 'shimbashiR']) {
    assert.equal(r[k].value, null, k);
    assert.match(biteText(r[k]), /swapped/, k);
  }
  near(r.lowerWidth.value, 56);
  assert.match(biteText(by({ ...MOUTH, U1T: [0, 20, 0], L1T: [0, 21, 0] }).overjet), /behind the front teeth/);
});

test('the text to copy holds only what was measured', () => {
  const text = biteSummary({ UM: MOUTH.UM, LM: MOUTH.LM, MxR: MOUTH.MxL, MxL: MOUTH.MxR });
  assert.equal(text, "Bite and jaw width (from the 3D scan)\nLower midline: 1.2 mm to the patient's right");
});

test('an older save opens, junk is dropped and newer keys are kept', () => {
  for (const saved of [undefined, null, 3, 'x', [], {}, { points: null }, { points: [1] }]) assert.deepEqual(restoreBite(saved).points, {});
  const back = restoreBite({ later: 1, points: { U1T: [1, 2, 3], L1T: [1, 2], MoR: [1, NaN, 3], MoL: ['1', 2, 3], xx: [1, 2, 3] } });
  assert.deepEqual(back, { later: 1, points: { U1T: [1, 2, 3] } });
});

test('every point and every result is on the panel once', () => {
  assert.deepEqual(BITE_GROUPS.flatMap((g) => g.points).sort(), Object.keys(BITE_POINTS).sort());
  assert.deepEqual(BITE_GROUPS.flatMap((g) => g.results).sort(), measureBite({}).map((r) => r.key).sort());
});
