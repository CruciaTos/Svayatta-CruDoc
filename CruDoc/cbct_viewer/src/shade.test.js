import test from 'node:test';
import assert from 'node:assert/strict';
import { openness } from './shade.js';

// A flat sheet of points at height z, facing up or down.
const sheet = (z, up, size = 20, step = 0.5) => {
  const points = [];
  const normals = [];
  for (let x = 0; x <= size; x += step) for (let y = 0; y <= size; y += step) {
    points.push(x, y, z);
    normals.push(0, 0, up ? 1 : -1);
  }
  return { points, normals };
};
const middle = (a, n) => a[Math.floor(n / 2)];

test('an open flat surface stays bright', () => {
  const s = sheet(0, true);
  const o = openness(new Float32Array(s.points), new Float32Array(s.normals));
  assert.ok(middle(o, o.length) > 240, `${middle(o, o.length)}`);
});

test('two surfaces facing each other across a narrow gap are darker, and less so when wide', () => {
  const gap = (mm) => {
    const a = sheet(0, true);
    const b = sheet(mm, false);
    const o = openness(new Float32Array([...a.points, ...b.points]), new Float32Array([...a.normals, ...b.normals]));
    return middle(o, a.points.length / 3);
  };
  assert.ok(gap(2) < 190, `${gap(2)}`);
  assert.ok(gap(2) < gap(8), `${gap(2)} ${gap(8)}`);
});

test('the back of a surface with another behind it is not darkened', () => {
  const a = sheet(0, true);
  const b = sheet(-3, false);
  const o = openness(new Float32Array([...a.points, ...b.points]), new Float32Array([...a.normals, ...b.normals]));
  assert.ok(middle(o, a.points.length / 3) > 235);
});

test('nothing in, nothing out', () => {
  assert.equal(openness(new Float32Array(0), new Float32Array(0)).length, 0);
});
