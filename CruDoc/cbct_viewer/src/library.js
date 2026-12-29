// The clinic's own implant list: [{ maker, name, diameters: [mm], lengths: [mm] }].
// The app keeps it (synced radiology settings); the page only edits it. Nothing is
// pre-filled. Entries and fields this version does not know are kept as they are.

// Typing guards only, not clinical limits.
export const DIAMETER_RANGE = [1.5, 10];
export const LENGTH_RANGE = [3, 60];

const text = (x) => (typeof x === 'string' ? x.trim() : '');
const sizes = (list, [lo, hi]) => (Array.isArray(list) ? [...new Set(list.filter((n) => typeof n === 'number' && n >= lo && n <= hi))].sort((a, b) => a - b) : []);
const same = (e, maker, name) => !!e && text(e.maker).toLowerCase() === text(maker).toLowerCase() && text(e.name).toLowerCase() === text(name).toLowerCase();

// "3.5, 4 4.5" -> [3.5, 4, 4.5], or null when anything in it is not a size in range.
export function parseSizes(input, range) {
  const parts = String(input).split(/[,;\s]+/).filter(Boolean);
  if (!parts.length || parts.some((p) => !/^\d+(\.\d+)?$/.test(p))) return null;
  const nums = parts.map(Number);
  return nums.every((n) => n >= range[0] && n <= range[1]) ? sizes(nums, range) : null;
}

// The entries that can be offered, in the order they are shown.
export function usable(list) {
  return (Array.isArray(list) ? list : [])
    .map((e) => (e && typeof e === 'object' ? { maker: text(e.maker), name: text(e.name), diameters: sizes(e.diameters, DIAMETER_RANGE), lengths: sizes(e.lengths, LENGTH_RANGE) } : null))
    .filter((e) => e && e.maker && e.name && e.diameters.length && e.lengths.length)
    .sort((a, b) => `${a.maker} ${a.name}`.localeCompare(`${b.maker} ${b.name}`));
}

export const findEntry = (list, maker, name) => usable(list).find((e) => same(e, maker, name)) || null;

// The same maker and name again replaces its sizes.
export function addEntry(list, entry) {
  const all = Array.isArray(list) ? list : [];
  const old = all.find((e) => same(e, entry.maker, entry.name));
  return [...all.filter((e) => e !== old), { ...(old || {}), ...entry }];
}

export const removeEntry = (list, maker, name) => (Array.isArray(list) ? list : []).filter((e) => !same(e, maker, name));

const nearest = (list, x) => list.reduce((best, n) => (Math.abs(n - x) < Math.abs(best - x) ? n : best), list[0]);

// What choosing `entry` changes on an implant: its name, and the listed size nearest to the one it had.
export const pickEntry = (im, entry) => ({ maker: entry.maker, name: entry.name, diameter: nearest(entry.diameters, im.diameter), length: nearest(entry.lengths, im.length) });

// A changed implant keeps its maker and name only while its size is one that product has.
export function namedImplant(before, after, list) {
  if (!after.name || (before.diameter === after.diameter && before.length === after.length)) return after;
  const e = findEntry(list, after.maker, after.name);
  if (e && e.diameters.includes(after.diameter) && e.lengths.includes(after.length)) return after;
  const { maker, name, ...rest } = after;
  return rest;
}

export const implantName = (im) => (im && im.name ? `${im.maker ? `${im.maker} ` : ''}${im.name}` : '');
