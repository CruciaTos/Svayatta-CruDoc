import test from 'node:test';
import assert from 'node:assert/strict';
import { stlOf } from './stl.js';
import { parseStl } from './mesh/parse.js';

test('what is saved reads back the same, several meshes in one file', () => {
  const tri = (x) => ({ points: new Float32Array([x, 0, 0, x + 2, 0, 0, x, 3, 0]), polys: new Uint32Array([3, 0, 1, 2]) });
  const buffer = stlOf([tri(0), tri(10)]);
  assert.equal(buffer.byteLength, 84 + 2 * 50);
  assert.deepEqual([...parseStl(buffer).positions], [0, 0, 0, 2, 0, 0, 0, 3, 0, 10, 0, 0, 12, 0, 0, 10, 3, 0]);
  // The side that faces out is kept.
  assert.equal(new DataView(buffer).getFloat32(84 + 8, true), 1);
});
