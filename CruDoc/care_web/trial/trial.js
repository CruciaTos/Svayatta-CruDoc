import {MOVES, EXERCISES, measure, reader, counter} from './motion.mjs';
import {openCamera, openFinder, watch} from './camera.mjs';
const $ = (id) => document.getElementById(id), video = $('video'), pen = $('draw').getContext('2d');
const KEY = 'crudoc-camera-trial', r = {tries: [], counts: [], minutes: []};
try { Object.assign(r, JSON.parse(localStorage.getItem(KEY) ?? '{}')); } catch { /* a private window */ }
let finder, job = null, times = [];
const say = (t = '') => { if ($('say').textContent !== t) $('say').textContent = t; };
const busy = (on) => { for (const b of ['measure', 'count', 'long', 'open']) $(b).disabled = on; };
for (const [id, m] of Object.entries(MOVES)) $('move').add(new Option(m.label, id));
for (const [id, e] of Object.entries(EXERCISES)) $('exercise').add(new Option(e.label, id));
const stand = () => { const m = MOVES[$('move').value]; $('stand').textContent = `${m.view === 'side' ? `Stand with that side to the camera` : 'Face the camera'}, ${m.body} in view, phone upright at hip height. Move, hold for a second, and come back, three times.`; };
$('move').onchange = stand; stand();

const LINES = [[11, 13], [13, 15], [12, 14], [14, 16], [11, 12], [11, 23], [12, 24], [23, 24], [23, 25], [25, 27], [24, 26], [26, 28]];
function draw(p) {
  const c = pen.canvas; if (c.width !== video.videoWidth) { c.width = video.videoWidth; c.height = video.videoHeight; }
  pen.clearRect(0, 0, c.width, c.height); if (!p) return;
  pen.lineWidth = c.width / 120; pen.lineCap = 'round'; pen.strokeStyle = '#fff';
  for (const [a, b] of LINES) { if (p[a].visibility < .6 || p[b].visibility < .6) continue; pen.beginPath(); pen.moveTo(p[a].x * c.width, p[a].y * c.height); pen.lineTo(p[b].x * c.width, p[b].y * c.height); pen.stroke(); }
}
function each(points, t) {
  times.push(t); if (times.length > 60) times.shift();
  draw(points); job?.(points, t, video.videoWidth / video.videoHeight);
}
const fps = () => times.length < 2 ? 0 : (times.length - 1) * 1000 / (times.at(-1) - times[0]);

$('open').onclick = async () => {
  busy(true); $('view').hidden = false; say('Opening');
  try {
    const front = $('lens').value === 'user';
    await openCamera(video, $('lens').value); $('stage').classList.toggle('mirror', front);
    if (!finder) {
      const began = performance.now(); say('Loading the first time. It is about 10 MB');
      finder = await openFinder(new URL('.', location.href).href.replace(/\/$/, ''));
      r.load = {seconds: +((performance.now() - began) / 1000).toFixed(1), on: finder.on,
        mb: +(performance.getEntriesByType('resource').reduce((n, e) => n + (e.transferSize || 0), 0) / 1e6).toFixed(1)};
      watch(video, finder, each);
    }
    $('tests').hidden = false; say(); show();
  } catch (e) { say(e.message || 'It did not start.'); }
  busy(false);
};

$('measure').onclick = () => {
  const id = $('move').value, side = $('side').value, read = reader(id); busy(true); $('compare').hidden = true;
  const until = performance.now() + 60000;
  job = (p, t, aspect) => {
    let got = read.add(t, measure(p, id, side, aspect));
    if (t > until) got = read.stop();
    $('big').textContent = got.angle === undefined ? '' : `${Math.round(got.angle)}\u00b0`;
    say(got.reading !== undefined ? `Reading ${got.reading}\u00b0` : got.say ?? `${got.tries} of 3`);
    if (got.reading === undefined && !got.apart && t <= until) return;
    job = null; busy(false); if (got.reading === undefined) return;
    $('big').textContent = `${got.reading}\u00b0`; $('compare').hidden = false;
    $('compare').onsubmit = (e) => { e.preventDefault(); r.tries.push({move: id, side, app: got.reading, by: +$('gonio').value, all: got.all}); $('gonio').value = ''; $('compare').hidden = true; show(); };
  };
};
$('drop').onclick = () => { $('compare').hidden = true; };

$('count').onclick = () => {
  if ($('count').dataset.on) return stopCount();
  const id = $('exercise').value, side = $('side').value, c = counter(id), move = EXERCISES[id].move; let last = {count: 0, short: 0}, told = null;
  busy(true); $('count').disabled = false; $('count').dataset.on = '1'; $('count').textContent = 'Stop'; speak('Start');
  job = (p, t, aspect) => {
    last = c.add(t, measure(p, move, side, aspect)); $('big').textContent = last.count; say(last.tip ?? '');
    if (last.counted) speak(String(last.count)); if (last.tip && last.tip !== told) speak(last.tip); told = last.tip;
  };
  function stopCount() {
    job = null; busy(false); delete $('count').dataset.on; $('count').textContent = 'Start counting'; $('count').onclick = begin; $('really').hidden = false;
    $('really').onsubmit = (e) => { e.preventDefault(); r.counts.push({exercise: id, app: last.count, short: last.short, by: +$('done').value}); $('done').value = ''; $('really').hidden = true; show(); };
  }
  const begin = $('count').onclick; $('count').onclick = stopCount;
};
function speak(t) { try { speechSynthesis.cancel(); speechSynthesis.speak(new SpeechSynthesisUtterance(t)); } catch { /* no voice */ } }

$('long').onclick = () => {
  busy(true); r.minutes = []; let n = 0, from = performance.now();
  job = (p, t) => {
    n++; $('big').textContent = Math.round(fps()); say(`Minute ${r.minutes.length + 1} of 5, pictures a second`);
    if (t - from < 60000) return;
    r.minutes.push(+(n * 1000 / (t - from)).toFixed(1)); n = 0; from = t; show();
    if (r.minutes.length === 5) { job = null; busy(false); say('Done. Feel the phone'); $('heat').hidden = false; }
  };
};
$('heat').onsubmit = (e) => { e.preventDefault(); r.warm = $('warm').value; $('heat').hidden = true; show(); };

function show() {
  try { localStorage.setItem(KEY, JSON.stringify(r)); } catch { /* kept until the page closes */ }
  const near = r.tries.filter((t) => Math.abs(t.app - t.by) <= 10).length;
  $('text').textContent = [navigator.userAgent,
    r.load && `Loaded in ${r.load.seconds} s, ${r.load.mb} MB, on the ${r.load.on}`,
    `${fps().toFixed(0)} pictures a second now`,
    r.minutes.length && `By minute: ${r.minutes.join(', ')}${r.warm ? `. ${r.warm}` : ''}`,
    ...r.tries.map((t) => `${MOVES[t.move].label}, ${t.side === 'R' ? 'right' : 'left'}: app ${t.app}, goniometer ${t.by} (tries ${t.all.join(', ')})`),
    r.tries.length && `${near} of ${r.tries.length} within 10 degrees`,
    ...r.counts.map((c) => `${EXERCISES[c.exercise].label}: app ${c.app}, really ${c.by}${c.short ? `, ${c.short} too short` : ''}`),
  ].filter(Boolean).join('\n');
  $('results').hidden = false;
}
$('copy').onclick = async () => { show(); try { await navigator.clipboard.writeText($('text').textContent); $('copy').textContent = 'Copied'; } catch { getSelection().selectAllChildren($('text')); } setTimeout(() => { $('copy').textContent = 'Copy'; }, 2000); };
$('clear').onclick = () => { if (!confirm('Clear the results?')) return; Object.assign(r, {tries: [], counts: [], minutes: [], warm: undefined}); show(); };
