/**
 * Tests for scanExtract (src/scan-extract.ts) with a stand-in for Sarvam and
 * for Firestore. Nothing leaves this machine.
 *
 * Run with:  npm run build && node test/scan-extract.test.js
 */
const assert = require('node:assert/strict');
const {describe, it, beforeEach, afterEach} = require('node:test');
const {NestedFakeDb, installNestedFake} = require('./fake-firestore-nested');

const {
  handleScanExtract,
  decodeJpeg,
  cleanResult,
  DEADLINE_MS,
  MAX_IMAGE_BYTES,
  EXTRACT_SCHEMA,
} = require('../lib/scan-extract');

const OWNER = 'doctor1';
const START = 50;
const JPEG = Buffer.from([0xff, 0xd8, 0xff, 0xe0, 1, 2, 3, 4]);
const KEY = 'test-key-not-real';
const NOW = Date.parse('2026-11-29T06:00:00Z');

const RESULT = {
  patient_name: '  Asha Patil ',
  age: 42,
  gender: 'F',
  phone: '',
  patient_id: 'P-7',
  document_type: 'Prescription',
  document_date: '12/11/26',
  clinical_lines: ['Fever x 3 days', '  ', 'Tab. PCM 500', 7, {a: 1}],
  page_text: 'Asha Patil 42/F\nFever x 3 days',
  note: ' • Patient has had fever for 3 days.\n\n • Patient is to take Tab. PCM 500. ',
  extra: 'must not come back',
};

const reply = (status, body) => new Response(JSON.stringify(body), {
  status,
  headers: {'Content-Type': 'application/json'},
});

/**
 * Sarvam, scripted. Each of [submit], [status] and [results] is a list of
 * replies (or Errors to throw) used in order; the last one repeats.
 */
function sarvam({
  submit = [reply(201, {job_id: 'job-1', status: 'pending'})],
  status = [reply(200, {status: 'completed'})],
  results = [reply(200, {result: RESULT, annotations: {}, usage: {}})],
  apiKey = KEY,
} = {}) {
  const queues = {submit: [...submit], status: [...status], results: [...results]};
  const calls = [];
  let clock = NOW;
  const take = (name) => {
    const q = queues[name];
    const next = q.length > 1 ? q.shift() : q[0];
    if (next instanceof Error) throw next;
    return next.clone();
  };
  return {
    calls,
    elapsed: () => clock - NOW,
    deps: {
      apiKey: () => apiKey,
      now: () => clock,
      sleep: async (ms) => {
        clock += ms;
      },
      fetch: async (url, init = {}) => {
        calls.push({url, init});
        if (url.endsWith('/job/extract')) return take('submit');
        if (url.endsWith('/status')) return take('status');
        if (url.endsWith('/results')) return take('results');
        throw new Error(`unexpected url ${url}`);
      },
    },
  };
}

const request = (data = {}, uid = OWNER) => ({
  auth: uid ? {uid, token: {}} : undefined,
  data: {clinicId: OWNER, imageBase64: JPEG.toString('base64'), ...data},
});

const named = (name) => Object.assign(new Error(name), {name});

let db;
let logs;
const originals = {};

beforeEach(() => {
  db = new NestedFakeDb();
  installNestedFake(db);
  db.seed(`users/${OWNER}`, {enabledModules: ['patients', 'ai_assistant']});
  db.seed(`scan_credits/${OWNER}`, {balance: START, purchased: START, used: 0});
  logs = [];
  for (const level of ['log', 'warn', 'error', 'info']) {
    originals[level] = console[level];
    console[level] = (...args) => logs.push(args.map(String).join(' '));
  }
});

afterEach(() => {
  Object.assign(console, originals);
});

const balance = () => db.peek(`scan_credits/${OWNER}`)?.balance;
/** Credits spent net of refunds. */
const used = () => START - balance();
const ledger = () => db.all('scan_credit_ledger');
const apiUsage = () => db.all(`users/${OWNER}/api_usage`)[0]?.sarvam;

async function refuses(promise, code) {
  await assert.rejects(promise, (err) => {
    assert.equal(err.code, code, `${err.code}: ${err.message}`);
    return true;
  });
}

describe('who may call', () => {
  it('needs a signed-in user', async () => {
    const s = sarvam();
    await refuses(handleScanExtract(request({}, null), s.deps), 'unauthenticated');
    assert.equal(s.calls.length, 0);
  });

  it('refuses someone outside the clinic', async () => {
    const s = sarvam();
    await refuses(handleScanExtract(request({}, 'stranger'), s.deps), 'permission-denied');
    assert.equal(s.calls.length, 0);
  });

  it('needs clinical.edit, not only clinical.view', async () => {
    db.seed(`clinics/${OWNER}`, {name: 'C'});
    db.seed(`clinics/${OWNER}/members/nurse`, {active: true, roleId: 'assistant', perms: ['clinical.view']});
    await refuses(handleScanExtract(request({}, 'nurse'), sarvam().deps), 'permission-denied');
    db.seed(`clinics/${OWNER}/members/assoc`, {active: true, roleId: 'doctor', perms: ['clinical.edit']});
    const result = await handleScanExtract(request({}, 'assoc'), sarvam().deps);
    assert.equal(result.patient_name, 'Asha Patil');
  });

  it('refuses a clinicId that is a path', async () => {
    await refuses(handleScanExtract(request({clinicId: 'a/b'}), sarvam().deps), 'invalid-argument');
  });
});

describe('credits', () => {
  it('needs no plan module, only credits', async () => {
    for (const profile of [null, {name: 'New sign-up'}, {enabledModules: ['patients']},
      {enabledModules: ['ai_assistant'], status: 'expired'}]) {
      db.store.delete(`users/${OWNER}`);
      if (profile) db.seed(`users/${OWNER}`, profile);
      assert.equal((await handleScanExtract(request(), sarvam().deps)).patient_id, 'P-7');
    }
    assert.equal(used(), 4);
  });

  it('refuses with no-credits, calling nobody, when the balance is empty or missing', async () => {
    for (const seed of [{balance: 0, purchased: 5, used: 5}, null]) {
      db.store.delete(`scan_credits/${OWNER}`);
      if (seed) db.seed(`scan_credits/${OWNER}`, seed);
      const s = sarvam();
      await assert.rejects(handleScanExtract(request(), s.deps), (err) => {
        assert.equal(err.code, 'resource-exhausted');
        assert.equal(err.details.code, 'no-credits');
        assert.equal(err.message, 'No Sarvam page credits left. Buy a pack in Subscription & Billing.');
        return true;
      });
      assert.equal(s.calls.length, 0);
    }
    assert.equal(ledger().length, 0);
  });

  it('takes one credit and writes a use row', async () => {
    await handleScanExtract(request(), sarvam().deps);
    assert.deepEqual(db.peek(`scan_credits/${OWNER}`), {
      balance: START - 1, purchased: START, used: 1, updatedAt: db.peek(`scan_credits/${OWNER}`).updatedAt,
    });
    const [row] = ledger();
    assert.equal(row.clinicId, OWNER);
    assert.equal(row.reason, 'use');
    assert.equal(row.delta, -1);
    assert.equal(row.balanceAfter, START - 1);
    assert.equal(row.feature, 'scan_extract');
  });

  it('spends the last credit, then refuses the next page', async () => {
    db.seed(`scan_credits/${OWNER}`, {balance: 1, purchased: 1, used: 0});
    await handleScanExtract(request(), sarvam().deps);
    assert.equal(balance(), 0);
    const s = sarvam();
    await refuses(handleScanExtract(request(), s.deps), 'resource-exhausted');
    assert.equal(s.calls.length, 0);
  });

  it('has no daily limit: only the balance stops a clinic', async () => {
    db.seed(`scan_credits/${OWNER}`, {balance: 150, purchased: 150, used: 0});
    for (let i = 0; i < 120; i++) await handleScanExtract(request(), sarvam().deps);
    assert.equal(balance(), 30);
    assert.equal(db.peek(`scan_extract_usage/${OWNER}_2026-11-29`), undefined);
  });

  it('refunds exactly one credit with a refund row when the reading fails', async () => {
    await refuses(handleScanExtract(request(), sarvam({submit: [reply(500, {})]}).deps), 'internal');
    assert.equal(balance(), START);
    const rows = ledger();
    assert.deepEqual(rows.map((r) => r.reason).sort(), ['refund', 'use']);
    assert.equal(rows.find((r) => r.reason === 'refund').delta, 1);
    assert.equal(rows.find((r) => r.reason === 'use').refunded, true);
    assert.equal(db.peek(`scan_credits/${OWNER}`).used, 0);
  });

  it('refunds when the page comes back shapeless', async () => {
    await refuses(handleScanExtract(request(),
      sarvam({results: [reply(200, {result: 'not an object'})]}).deps), 'internal');
    assert.equal(balance(), START);
  });

  it('takes no credit for a bad picture or a missing key', async () => {
    await refuses(handleScanExtract(request({imageBase64: 'AAAA'}), sarvam().deps), 'invalid-argument');
    await refuses(handleScanExtract(request(), sarvam({apiKey: ''}).deps), 'failed-precondition');
    assert.equal(balance(), START);
    assert.equal(ledger().length, 0);
  });

  it('does not charge a retry that carries the same requestId, unless it was refunded', async () => {
    await handleScanExtract(request({requestId: 'scan-1'}), sarvam().deps);
    await handleScanExtract(request({requestId: 'scan-1'}), sarvam().deps);
    assert.equal(used(), 1);
    await handleScanExtract(request({requestId: 'scan-2'}), sarvam().deps);
    assert.equal(used(), 2);
    // A failed attempt is refunded, so its retry pays again.
    await refuses(handleScanExtract(request({requestId: 'scan-3'}),
      sarvam({submit: [reply(500, {})]}).deps), 'internal');
    assert.equal(used(), 2);
    await handleScanExtract(request({requestId: 'scan-3'}), sarvam().deps);
    assert.equal(used(), 3);
    await refuses(handleScanExtract(request({requestId: 'a/b'}), sarvam().deps), 'invalid-argument');
  });

  it('charges again when the same requestId carries a different image', async () => {
    const other = Buffer.from([0xff, 0xd8, 0xff, 0xe0, 9, 9, 9, 9]).toString('base64');
    await handleScanExtract(request({requestId: 'scan-1'}), sarvam().deps);
    await handleScanExtract(request({requestId: 'scan-1', imageBase64: other}), sarvam().deps);
    assert.equal(used(), 2);
    // Each image is its own retry group.
    await handleScanExtract(request({requestId: 'scan-1'}), sarvam().deps);
    await handleScanExtract(request({requestId: 'scan-1', imageBase64: other}), sarvam().deps);
    assert.equal(used(), 2);
  });

  it('charges the fourth identical retry, and every call without a requestId', async () => {
    for (let i = 0; i < 4; i++) await handleScanExtract(request({requestId: 'scan-1'}), sarvam().deps);
    assert.equal(used(), 1);
    await handleScanExtract(request({requestId: 'scan-1'}), sarvam().deps);
    assert.equal(used(), 2);
    await handleScanExtract(request(), sarvam().deps);
    await handleScanExtract(request(), sarvam().deps);
    assert.equal(used(), 4);
  });
});

describe('a job that dies', () => {
  const dead = (status) => reply(200, {status});
  const posts = (s) => s.calls.filter((c) => c.url.endsWith('/job/extract'))
    .map((c) => c.init.headers['Idempotency-Key']);
  const twoJobs = () => [reply(201, {job_id: 'job-1'}), reply(201, {job_id: 'job-2'})];

  for (const status of ['failed', 'rejected']) {
    it(`is sent once more under a fresh key when ${status}`, async () => {
      const s = sarvam({submit: twoJobs(), status: [dead(status), dead('completed')]});
      assert.equal((await handleScanExtract(request(), s.deps)).patient_id, 'P-7');
      const [first, second] = posts(s);
      assert.equal(posts(s).length, 2);
      assert.notEqual(first, second);
      assert.ok(s.calls.at(-1).url.endsWith('/job/job-2/results'));
      assert.equal(used(), 1);
    });
  }

  it('gives up after the second, counting no page', async () => {
    const failed = sarvam({status: [dead('failed')]});
    await refuses(handleScanExtract(request(), failed.deps), 'internal');
    const rejected = sarvam({status: [dead('rejected')]});
    await refuses(handleScanExtract(request(), rejected.deps), 'invalid-argument');
    assert.equal(posts(failed).length, 2);
    assert.equal(posts(rejected).length, 2);
    assert.equal(used(), 0);
    assert.equal(apiUsage().errors, 2);
    // A later retry is not tied to either dead job.
    assert.equal(posts(rejected)[0], posts(failed)[0]);
    assert.notEqual(posts(rejected)[1], posts(failed)[1]);
  });

  it('counts no page when the second send is refused', async () => {
    const s = sarvam({submit: [reply(201, {job_id: 'job-1'}), reply(429, {})], status: [dead('failed')]});
    await refuses(handleScanExtract(request(), s.deps), 'resource-exhausted');
    assert.equal(used(), 0);
  });

  it('refunds the page if the second job is still running at the deadline', async () => {
    const s = sarvam({submit: twoJobs(), status: [dead('failed'), dead('running')]});
    await refuses(handleScanExtract(request(), s.deps), 'deadline-exceeded');
    assert.equal(used(), 0);
  });

  it('is not sent again with no time left', async () => {
    const s = sarvam({status: [...Array(25).fill(dead('running')), dead('failed')]});
    await refuses(handleScanExtract(request(), s.deps), 'internal');
    assert.equal(posts(s).length, 1);
    assert.equal(used(), 0);
  });
});

describe('the picture', () => {
  it('takes only base64 JPEG within the limit', () => {
    assert.deepEqual(decodeJpeg(JPEG.toString('base64')), JPEG);
    const big = Buffer.alloc(MAX_IMAGE_BYTES + 1);
    big.set([0xff, 0xd8, 0xff]);
    const png = Buffer.from([0x89, 0x50, 0x4e, 0x47]);
    for (const bad of [undefined, 5, '', 'not base64!!', `data:image/jpeg;base64,${JPEG.toString('base64')}`,
      png.toString('base64'), big.toString('base64')]) {
      assert.throws(() => decodeJpeg(bad), (e) => e.code === 'invalid-argument');
    }
    assert.equal(decodeJpeg(big.subarray(0, MAX_IMAGE_BYTES).toString('base64')).length, MAX_IMAGE_BYTES);
  });

  it('spends nothing on a bad picture', async () => {
    const s = sarvam();
    await refuses(handleScanExtract(request({imageBase64: 'AAAA'}), s.deps), 'invalid-argument');
    assert.equal(s.calls.length, 0);
    assert.equal(used(), 0);
  });
});

describe('a reading', () => {
  it('submits, polls, and returns only the asked fields', async () => {
    const s = sarvam({status: [reply(200, {status: 'pending'}), reply(200, {status: 'running'}),
      reply(200, {status: 'partially_completed'})]});
    const result = await handleScanExtract(request(), s.deps);

    assert.deepEqual(result, {
      patient_name: 'Asha Patil',
      age: '42',
      gender: 'F',
      phone: '',
      patient_id: 'P-7',
      document_type: 'Prescription',
      document_date: '12/11/26',
      clinical_lines: ['Fever x 3 days', 'Tab. PCM 500', '7'],
      page_text: 'Asha Patil 42/F\nFever x 3 days',
      note: '• Patient has had fever for 3 days.\n• Patient is to take Tab. PCM 500.',
    });
    assert.equal(s.elapsed(), 6000);

    const [post] = s.calls;
    assert.equal(post.url, 'https://api.sarvam.ai/doc-ai/v1/job/extract');
    assert.equal(post.init.method, 'POST');
    assert.equal(post.init.headers['api-subscription-key'], KEY);
    assert.match(post.init.headers['Idempotency-Key'], /^[0-9a-f]{64}$/);
    const form = post.init.body;
    assert.deepEqual([...form.keys()].sort(), ['file', 'mode', 'output_format', 'schema']);
    assert.equal(form.get('mode'), 'basic');
    assert.equal(form.get('output_format'), 'json');
    assert.equal(form.get('file').type, 'image/jpeg');
    assert.deepEqual(Buffer.from(await form.get('file').arrayBuffer()), JPEG);
    assert.deepEqual(JSON.parse(form.get('schema')), EXTRACT_SCHEMA);

    assert.equal(used(), 1);
    assert.equal(apiUsage().calls, 1);
    assert.equal(apiUsage().errors, undefined);
    assert.equal(apiUsage().features.scan_extract, 1);
  });

  it('asks for every field with the never-guess rule, no deeper than 4', () => {
    const depth = (node) => 1 + Math.max(0, ...Object.values(node.properties ?? {}).map(depth),
      node.items ? depth(node.items) : 0);
    assert.ok(depth(EXTRACT_SCHEMA) <= 4);
    const {note, ...copied} = EXTRACT_SCHEMA.properties;
    for (const field of Object.values(copied)) {
      assert.match(field.description, /exactly as written; empty if not on the page; never guess/);
    }
    assert.equal(EXTRACT_SCHEMA.properties.clinical_lines.items.type, 'string');
    assert.equal(note.type, 'string');
  });

  it('asks for a note that adds nothing to the page', () => {
    const {description} = EXTRACT_SCHEMA.properties.note;
    for (const rule of [
      "one bullet per line starting with '• '",
      'leave none out',
      'State only what the page states: add no diagnosis, cause, medicine, dose, number or advice',
      'keep negations and question marks of doubt',
      'copy tooth numbers, drug names and doses exactly',
      "use 'Patient', not he or she",
      'do not include name, phone or address',
    ]) {
      assert.ok(description.includes(rule), `missing: ${rule}`);
    }
  });

  it('never cuts a note line short', () => {
    const kept = `• ${'a'.repeat(1200)}`;
    const dropped = `• No allergy ${'b'.repeat(1200)}`;
    assert.equal(cleanResult({note: `${kept}\n${dropped}`}).note, kept);
    assert.equal(cleanResult({note: 'c'.repeat(2001)}).note, '');
    assert.equal(cleanResult({note: 12}).note, '');
  });

  it('uses one idempotency key per clinic and picture', async () => {
    db.seed('users/doctor2', {enabledModules: ['ai_assistant']});
    db.seed('scan_credits/doctor2', {balance: 5, purchased: 5, used: 0});
    const keyFor = async (data, uid) => {
      const s = sarvam();
      await handleScanExtract(request(data, uid), s.deps);
      return s.calls[0].init.headers['Idempotency-Key'];
    };
    const first = await keyFor({});
    assert.equal(await keyFor({}), first);
    const other = Buffer.concat([JPEG, Buffer.from([9])]).toString('base64');
    assert.notEqual(await keyFor({imageBase64: other}), first);
    assert.notEqual(await keyFor({clinicId: 'doctor2'}, 'doctor2'), first);
  });

  it('bounds long values and refuses a shapeless result', () => {
    const cleaned = cleanResult({
      patient_name: 'x'.repeat(999),
      clinical_lines: Array.from({length: 400}, () => 'y'.repeat(900)),
      page_text: 'z'.repeat(50000),
    });
    assert.equal(cleaned.patient_name.length, 200);
    assert.equal(cleaned.clinical_lines.length, 150);
    assert.equal(cleaned.clinical_lines[0].length, 500);
    assert.equal(cleaned.page_text.length, 20000);
    assert.equal(cleaned.age, '');
    for (const bad of [null, undefined, 'text', []]) {
      assert.throws(() => cleanResult(bad), (e) => e.code === 'internal');
    }
  });

  it('keeps going past a lost or throttled status check', async () => {
    const s = sarvam({status: [named('TypeError'), reply(429, {}), reply(503, {}),
      reply(200, {status: 'completed'})]});
    assert.equal((await handleScanExtract(request(), s.deps)).patient_id, 'P-7');
  });

  it('tries a 503 once more on submit and on results', async () => {
    const s = sarvam({
      submit: [reply(503, {}), reply(201, {job_id: 'job-1'})],
      results: [reply(503, {}), reply(200, {result: RESULT})],
    });
    await handleScanExtract(request(), s.deps);
    const posts = s.calls.filter((c) => c.url.endsWith('/job/extract'));
    assert.equal(posts.length, 2);
    assert.equal(posts[0].init.headers['Idempotency-Key'], posts[1].init.headers['Idempotency-Key']);
    assert.equal(used(), 1);
  });
});

describe('failures', () => {
  it('says not set up without a key, and calls nobody', async () => {
    const s = sarvam({apiKey: ''});
    await refuses(handleScanExtract(request(), s.deps), 'failed-precondition');
    assert.equal(s.calls.length, 0);
    assert.equal(used(), 0);
  });

  const submitCases = [
    [400, 'invalid-argument'],
    [401, 'failed-precondition'],
    [403, 'failed-precondition'],
    [402, 'resource-exhausted'],
    [413, 'invalid-argument'],
    [429, 'resource-exhausted'],
    [500, 'internal'],
    [503, 'internal'],
  ];
  for (const [status, code] of submitCases) {
    it(`maps a ${status} on submit to ${code} and gives the page back`, async () => {
      const s = sarvam({submit: [reply(status, {error: {message: 'secret detail'}})]});
      await refuses(handleScanExtract(request(), s.deps), code);
      assert.equal(used(), 0);
      assert.equal(apiUsage().errors, 1);
    });
  }

  it('gives the page back when the submit times out or the network fails', async () => {
    await refuses(handleScanExtract(request(), sarvam({submit: [named('TimeoutError')]}).deps),
      'deadline-exceeded');
    await refuses(handleScanExtract(request(), sarvam({submit: [named('TypeError')]}).deps), 'internal');
    assert.equal(used(), 0);
  });

  it('gives up at the deadline and refunds the page', async () => {
    const s = sarvam({status: [reply(200, {status: 'running'})]});
    await refuses(handleScanExtract(request(), s.deps), 'deadline-exceeded');
    assert.ok(s.elapsed() < DEADLINE_MS);
    assert.ok(s.elapsed() >= DEADLINE_MS - 4000);
    assert.ok(!s.calls.some((c) => c.url.endsWith('/results')));
    assert.equal(used(), 0);
    assert.equal(apiUsage().errors, 1);
  });

  it('logs nothing about the page, the patient or the key', async () => {
    await handleScanExtract(request(), sarvam().deps);
    await refuses(handleScanExtract(request(), sarvam({submit: [reply(400, {detail: 'Asha Patil'})]}).deps),
      'invalid-argument');
    await refuses(handleScanExtract(request(), sarvam({results: [reply(200, {result: 'Asha Patil'})]}).deps),
      'internal');
    const written = logs.join('\n') + JSON.stringify([...db.store.entries()]);
    for (const secret of ['Asha', 'Fever', 'fever', KEY, JPEG.toString('base64')]) {
      assert.ok(!written.includes(secret), `leaked: ${secret}`);
    }
  });
});
