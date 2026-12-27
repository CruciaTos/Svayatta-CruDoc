import test from 'node:test';
import assert from 'node:assert/strict';
import { parseSizes, usable, addEntry, removeEntry, pickEntry, namedImplant, implantName, DIAMETER_RANGE } from './library.js';

test('typed sizes: sorted, unique, and nothing half-understood', () => {
  assert.deepEqual(parseSizes('4, 3.5 4;4.5', DIAMETER_RANGE), [3.5, 4, 4.5]);
  for (const bad of ['', 'abc', '3.5, x', '0', '40', '-4']) assert.equal(parseSizes(bad, DIAMETER_RANGE), null, bad);
});

test('the list keeps what it does not understand', () => {
  const unknown = { kit: 'from a newer version' };
  const list = [unknown, { maker: 'A', name: 'One', diameters: [4], lengths: [10], code: 'x' }];
  assert.equal(usable(list).length, 1);
  const more = addEntry(list, { maker: 'a', name: 'one', diameters: [3.5], lengths: [8] });
  assert.equal(more.length, 2);
  assert.equal(more[1].code, 'x');
  assert.deepEqual(more[1].diameters, [3.5]);
  assert.deepEqual(removeEntry(more, 'A', 'One'), [unknown]);
  assert.deepEqual(usable(null), []);
});

test('picking takes the nearest listed size; an unlisted size drops the name', () => {
  const list = [{ maker: 'A', name: 'One', diameters: [3.5, 4.3], lengths: [8, 11.5] }];
  const before = { diameter: 4, length: 10, jaw: 'lower' };
  const picked = { ...before, ...pickEntry(before, usable(list)[0]) };
  assert.deepEqual([picked.diameter, picked.length, implantName(picked)], [4.3, 11.5, 'A One']);
  assert.equal(namedImplant(picked, { ...picked, length: 8 }, list).name, 'One');
  assert.equal(namedImplant(picked, { ...picked, length: 9 }, list).name, undefined);
  assert.equal(namedImplant(picked, { ...picked, tiltAP: 5 }, []).name, 'One'); // removed from the list: still named
});
