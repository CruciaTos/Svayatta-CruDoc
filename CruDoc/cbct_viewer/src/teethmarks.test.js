import test from 'node:test';
import assert from 'node:assert/strict';
import { emptyTeeth, addPoint, undoPoint, toggleMissing, nextTooth, canFit, fitRequest, restoreTeeth, askFor, isFull } from './teethmarks.js';

const tap = (t, n) => Array.from({ length: n }).reduce((s, _, i) => addPoint(s, [i, 0, 0]), t);

test('two clicks finish a tooth and the next one is asked for', () => {
  let t = emptyTeeth();
  assert.match(askFor(t), /middle of the biting edge of 17/);
  t = tap(t, 1);
  assert.match(askFor(t), /middle of the root ends of 17/);
  t = tap(t, 1);
  assert.equal(t.now, 16);
  assert.ok(isFull(t, 17));
});

test('all 28 teeth, upper then lower, wisdom teeth left out', () => {
  const t = tap(emptyTeeth(), 56);
  assert.equal(t.now, null);
  assert.equal(Object.keys(t.marks).length, 28);
  assert.ok(!t.marks[18] && t.marks[37]);
  assert.equal(addPoint(t, [1, 1, 1]), t);
});

test('undo takes back one click at a time', () => {
  let t = undoPoint(tap(emptyTeeth(), 3));
  assert.equal(t.now, 16);
  assert.equal(t.marks[16], undefined);
  t = undoPoint(t);
  assert.equal(t.now, 17);
  assert.ok(t.marks[17].edge && !t.marks[17].apex);
  assert.equal(undoPoint(emptyTeeth()).now, 17);
});

test('not there: skipped, its marks dropped, and back again', () => {
  let t = toggleMissing(tap(emptyTeeth(), 1));
  assert.deepEqual(t.missing, [17]);
  assert.equal(t.marks[17], undefined);
  assert.equal(t.now, 16);
  assert.equal(undoPoint(t), t);
  t = toggleMissing({ ...t, now: 17 });
  assert.deepEqual(t.missing, []);
  assert.equal(addPoint({ ...toggleMissing(emptyTeeth()), now: 17 }, [0, 0, 0]).missing.length, 0);
});

test('a finished tooth can be marked again', () => {
  const t = addPoint({ ...tap(emptyTeeth(), 2), now: 17 }, [9, 9, 9]);
  assert.deepEqual(t.marks[17], { edge: [9, 9, 9] });
});

test('with sides on, a tooth takes four clicks, and marked teeth are asked for their sides', () => {
  const t = { ...tap(emptyTeeth(), 2), sides: true };
  assert.equal(nextTooth(t), 17);
  assert.match(askFor({ ...t, now: 17 }), /mesial side of 17/);
  assert.equal(tap({ ...t, now: 17 }, 2).now, 16);
});

test('only whole teeth are sent, from five on', () => {
  assert.equal(canFit(tap(emptyTeeth(), 9)), false);
  const t = tap(emptyTeeth(), 11);
  assert.ok(canFit(t));
  assert.equal(Object.keys(fitRequest(t).marks).length, 5);
});

test('saved marks come back clean; the chart only fills in what this scan does not say', () => {
  const t = restoreTeeth({ marks: { 11: { edge: [1, 2, 3], apex: [1, 'x', 3] }, 99: { edge: [1, 2, 3] }, 12: 'no' } }, [11, 24]);
  assert.deepEqual(t.marks, { 11: { edge: [1, 2, 3] } });
  assert.deepEqual(t.missing, [24]);
  assert.deepEqual(restoreTeeth({ marks: {}, missing: [] }, [24]).missing, []);
  assert.deepEqual(restoreTeeth(null).marks, {});
  assert.deepEqual(restoreTeeth('junk').missing, []);
});
