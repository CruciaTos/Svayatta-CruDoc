/**
 * Tests for the Sarvam AI phone-line control plane (src/voice-lines.ts).
 *
 * Run with:  npm run build && node test/voice-lines.test.js
 *
 * Firestore and Sarvam are both faked in memory, so nothing leaves the box.
 */
const assert = require('assert');
const {VoiceLines, indianDigits} = require('../lib/voice-lines');
const {SarvamClient, SarvamError, summarize} = require('../lib/sarvam-client');

// ------------------------------------------------------------ fake Firestore

function setPath(obj, dotted, value) {
  const parts = dotted.split('.');
  let cur = obj;
  for (const p of parts.slice(0, -1)) {
    if (typeof cur[p] !== 'object' || cur[p] === null) cur[p] = {};
    cur = cur[p];
  }
  cur[parts[parts.length - 1]] = value;
}

function fakeDb() {
  const store = new Map(); // "col/id" -> data
  const clone = (v) => (v === undefined ? undefined : JSON.parse(JSON.stringify(v)));
  const docRef = (path) => ({
    id: path.split('/').pop(),
    path,
    async get() {
      const data = store.get(path);
      return {id: this.id, exists: data !== undefined, data: () => clone(data), ref: this};
    },
    async set(data, opts) {
      const base = opts && opts.merge ? clone(store.get(path)) || {} : {};
      store.set(path, {...base, ...clone(data)});
    },
    async update(data) {
      if (!store.has(path)) throw new Error(`no document ${path}`);
      const cur = clone(store.get(path));
      for (const [k, v] of Object.entries(data)) setPath(cur, k, clone(v));
      store.set(path, cur);
    },
    async delete() {
      store.delete(path);
    },
  });
  const query = (col, filters) => ({
    where(field, op, value) {
      return query(col, [...filters, {field, op, value}]);
    },
    async get() {
      const docs = [];
      for (const [path, data] of store) {
        const [c, id] = path.split('/');
        if (c !== col || path.split('/').length !== 2) continue;
        const ok = filters.every(({field, op, value}) => {
          const v = data[field];
          if (op === '==') return v === value;
          if (op === 'array-contains') return Array.isArray(v) && v.includes(value);
          throw new Error(`op ${op}`);
        });
        if (ok) docs.push({id, exists: true, data: () => clone(data), ref: docRef(path)});
      }
      return {docs};
    },
  });
  return {
    store,
    // Runs the callback once; good enough for code that only claims a document.
    async runTransaction(fn) {
      return fn({get: (ref) => ref.get(), update: (ref, data) => ref.update(data)});
    },
    doc: (path) => docRef(path),
    collection: (col) => ({...query(col, []), doc: (id) => docRef(`${col}/${id}`)}),
  };
}

// ------------------------------------------------------------ fake Sarvam

function fakeSarvam() {
  const deployments = new Map();
  let n = 0;
  const calls = [];
  const client = {
    calls,
    deployments,
    failNextCreate: null,
    async createDeployment(input) {
      calls.push(['create', input]);
      if (client.failNextCreate) {
        const e = client.failNextCreate;
        client.failNextCreate = null;
        throw e;
      }
      const id = `dep-${++n}`;
      const d = {deploymentId: id, name: input.name, appId: input.appId, appVersion: input.appVersion,
        status: 'active', phoneNumbers: [input.phoneE164], connectionIds: [input.connectionId]};
      deployments.set(id, d);
      return {...d};
    },
    async updateDeployment(id, patch) {
      calls.push(['update', id, patch]);
      const d = deployments.get(id);
      if (!d) throw new SarvamError(404, 'not found');
      if (patch.app_version) d.appVersion = patch.app_version;
      return {...d};
    },
    async setPaused(id, paused) {
      calls.push(['status', id, paused]);
      deployments.get(id).status = paused ? 'paused' : 'active';
    },
    async deleteDeployment(id) {
      calls.push(['delete', id]);
      if (!deployments.delete(id)) throw new SarvamError(404, 'not found');
    },
    async getDeployment(id) {
      const d = deployments.get(id);
      if (!d) throw new SarvamError(404, 'not found');
      return {...d};
    },
    async listDeployments() {
      return [...deployments.values()].map((d) => ({...d, connectionIds: []}));
    },
  };
  return client;
}

// ------------------------------------------------------------ fixtures

const AI = '918064261740';
const AI2 = '918064261741';
const DOC = 'doc-owner';
const DOC2 = 'doc-second';
const OTHER = 'doc-elsewhere';
const DOCTOR_PHONE = '919822011111';
const RECEPTION = '919822022222';

function setup({apiKey = 'key', webhook = 'https://hook?token=t'} = {}) {
  const db = fakeDb();
  const sarvam = fakeSarvam();
  db.store.set('users/' + DOC, {enabledModules: ['ai_agentic_calling'], name: 'enc:v1:xyz'});
  db.store.set('users/' + DOC2, {clinicId: DOC});
  db.store.set('users/' + OTHER, {enabledModules: []});
  db.store.set('platform_settings/voice_receptionist', {
    orgId: 'org', workspaceId: 'ws', connectionId: 'conn', appId: 'CruDoc-Rece', appVersion: 8,
  });
  const lines = new VoiceLines({
    db, sarvamApiKey: apiKey, webhookUrl: webhook, now: () => 'NOW',
    sarvamFactory: () => sarvam,
  });
  return {db, sarvam, lines};
}

async function rejects(promise, code, pattern) {
  try {
    await promise;
  } catch (e) {
    assert.strictEqual(e.code, code, `expected ${code}, got ${e.code}: ${e.message}`);
    if (pattern) assert.match(e.message, pattern);
    return e;
  }
  assert.fail(`expected ${code}`);
}

const tests = [];
const test = (name, fn) => tests.push([name, fn]);

// ------------------------------------------------------------ tests

test('indianDigits normalises the usual ways a number is written', () => {
  assert.strictEqual(indianDigits('+91 80642 61740'), AI);
  assert.strictEqual(indianDigits('08064261740'), AI);
  assert.strictEqual(indianDigits('8064261740'), AI);
  assert.strictEqual(indianDigits('12345'), null);
  assert.strictEqual(indianDigits(undefined), null);
});

test('pool: numbers are added once, bad ones skipped', async () => {
  const {lines, db} = setup();
  const r = await lines.addNumbers(['+91 80642 61740', '8064261740', 'abc']);
  assert.deepStrictEqual(r.added, [AI]);
  assert.strictEqual(r.skipped.length, 2);
  assert.strictEqual(db.store.get(`voice_numbers/${AI}`).status, 'available');
});

test('createLine: writes the line voiceApi reads and deploys the number on the shared agent', async () => {
  const {lines, db, sarvam} = setup();
  await lines.addNumbers([AI]);
  const r = await lines.createLine({
    aiNumber: AI, doctorIds: [DOC, DOC2], publishedNumber: '9822011111', transferNumber: '+91 98220 22222',
  });
  const line = db.store.get(`voice_lines/${AI}`);
  // The exact fields voiceApi's loadLine reads.
  assert.strictEqual(line.doctorId, DOC);
  assert.deepStrictEqual(line.doctorIds, [DOC, DOC2]);
  assert.strictEqual(line.publishedNumber, DOCTOR_PHONE);
  assert.strictEqual(line.transferNumber, RECEPTION);
  assert.strictEqual(line.status, 'pending_test');
  assert.strictEqual(line.sarvam.deploymentId, 'dep-1');
  assert.strictEqual(r.sarvam.appVersion, 8);

  const [, input] = sarvam.calls.find((c) => c[0] === 'create');
  assert.strictEqual(input.phoneE164, '+' + AI);
  assert.strictEqual(input.appId, 'CruDoc-Rece');
  assert.strictEqual(input.connectionId, 'conn');
  assert.strictEqual(input.webhookUrl, 'https://hook?token=t');
  assert.strictEqual(db.store.get(`voice_numbers/${AI}`).status, 'assigned');
});

test('createLine: refuses numbers not in the pool, a second line, and non-premium doctors', async () => {
  const {lines} = setup();
  await rejects(lines.createLine({aiNumber: AI, doctorIds: [DOC], publishedNumber: DOCTOR_PHONE}),
    'failed-precondition', /not in the number pool/);
  await lines.addNumbers([AI, AI2]);
  await rejects(lines.createLine({aiNumber: AI, doctorIds: [OTHER], publishedNumber: DOCTOR_PHONE}),
    'failed-precondition', /ai_agentic_calling/);
  await rejects(lines.createLine({aiNumber: AI, doctorIds: [DOC, OTHER], publishedNumber: DOCTOR_PHONE}),
    'invalid-argument', /not part of clinic/);
  await lines.createLine({aiNumber: AI, doctorIds: [DOC], publishedNumber: DOCTOR_PHONE});
  await rejects(lines.createLine({aiNumber: AI, doctorIds: [DOC], publishedNumber: DOCTOR_PHONE}),
    'already-exists');
  // The same doctor number cannot front two lines.
  await rejects(lines.createLine({aiNumber: AI2, doctorIds: [DOC], publishedNumber: DOCTOR_PHONE}),
    'already-exists', /already forwards to line/);
});

test('createLine: a transfer back to the doctor or the AI number would loop, so it is refused', async () => {
  const {lines} = setup();
  await lines.addNumbers([AI]);
  await rejects(lines.createLine({aiNumber: AI, doctorIds: [DOC], publishedNumber: DOCTOR_PHONE,
    transferNumber: DOCTOR_PHONE}), 'invalid-argument', /loop/);
  await rejects(lines.createLine({aiNumber: AI, doctorIds: [DOC], publishedNumber: DOCTOR_PHONE,
    transferNumber: AI}), 'invalid-argument', /loop/);
  await rejects(lines.createLine({aiNumber: AI, doctorIds: [DOC], publishedNumber: AI}),
    'invalid-argument', /cannot be the AI number/);
});

test("forwarding numbers: other doctors' phones are saved, unique across lines, and never a transfer target", async () => {
  const {lines, db} = setup();
  await lines.addNumbers([AI, AI2]);
  await lines.createLine({
    aiNumber: AI, doctorIds: [DOC, DOC2], publishedNumber: DOCTOR_PHONE,
    forwardingNumbers: ['+91 98220 33333', DOCTOR_PHONE, '9822033333'],
  });
  // Normalised, deduplicated, and without the published number (voiceApi adds that itself).
  assert.deepStrictEqual(db.store.get(`voice_lines/${AI}`).forwardingNumbers, ['919822033333']);
  // A phone that already forwards to one line can't front another.
  await rejects(lines.createLine({aiNumber: AI2, doctorIds: [DOC], publishedNumber: '9822033333'}),
    'already-exists', /already forwards to line 918064261740/);
  // Transferring to a forwarding phone rings the AI again.
  await rejects(lines.updateLine({aiNumber: AI, transferNumber: '9822033333'}), 'invalid-argument', /loop/);
  await rejects(lines.updateLine({aiNumber: AI, forwardingNumbers: ['12345']}), 'invalid-argument');
  // An edit that doesn't mention them keeps them; an empty list clears them.
  await lines.updateLine({aiNumber: AI, transferNumber: RECEPTION});
  assert.deepStrictEqual(db.store.get(`voice_lines/${AI}`).forwardingNumbers, ['919822033333']);
  await lines.updateLine({aiNumber: AI, forwardingNumbers: []});
  assert.deepStrictEqual(db.store.get(`voice_lines/${AI}`).forwardingNumbers, []);
});

test('createLine: with no number chosen, takes the next free pool number', async () => {
  const {lines, db} = setup();
  await rejects(lines.createLine({doctorIds: [DOC], publishedNumber: DOCTOR_PHONE}),
    'failed-precondition', /no free numbers/);
  await lines.addNumbers([AI2, AI]);
  // A pool number whose line is still live is skipped even if marked available by hand.
  db.store.set(`voice_lines/${AI}`, {doctorId: 'someone', released: false});
  const r = await lines.createLine({doctorIds: [DOC], publishedNumber: DOCTOR_PHONE});
  assert.strictEqual(r.aiNumber, AI2);
  assert.strictEqual(db.store.get(`voice_numbers/${AI2}`).status, 'assigned');
  db.store.delete(`voice_lines/${AI}`);
  await lines.addNumbers([]);
  const other = await lines.createLine({doctorIds: [DOC], publishedNumber: '9822044444'});
  assert.strictEqual(other.aiNumber, AI);
});

test('createLine: Sarvam failure leaves nothing behind', async () => {
  const {lines, db, sarvam} = setup();
  await lines.addNumbers([AI]);
  sarvam.failNextCreate = new SarvamError(422, 'Sarvam POST 422: number not found');
  await rejects(lines.createLine({aiNumber: AI, doctorIds: [DOC], publishedNumber: DOCTOR_PHONE}),
    'unavailable', /number not found/);
  assert.strictEqual(db.store.get(`voice_lines/${AI}`), undefined);
  assert.strictEqual(db.store.get(`voice_numbers/${AI}`).status, 'available');
});

test('createLine: missing secret or settings are clear errors, before anything is written', async () => {
  const noKey = setup({apiKey: ''});
  await noKey.lines.addNumbers([AI]);
  await rejects(noKey.lines.createLine({aiNumber: AI, doctorIds: [DOC], publishedNumber: DOCTOR_PHONE}),
    'failed-precondition', /SARVAM_AGENTS_API_KEY/);
  const partial = setup();
  partial.db.store.set('platform_settings/voice_receptionist', {orgId: 'org', workspaceId: 'ws'});
  await partial.lines.addNumbers([AI]);
  await rejects(partial.lines.createLine({aiNumber: AI, doctorIds: [DOC], publishedNumber: DOCTOR_PHONE}),
    'failed-precondition', /connectionId, appId, appVersion/);
  assert.strictEqual(partial.db.store.get(`voice_lines/${AI}`), undefined);
});

test('updateLine: changing the doctor number sends a verified line back to pending_test', async () => {
  const {lines, db} = setup();
  await lines.addNumbers([AI]);
  await lines.createLine({aiNumber: AI, doctorIds: [DOC], publishedNumber: DOCTOR_PHONE});
  await db.doc(`voice_lines/${AI}`).update({status: 'active', verifiedAt: 'T'});
  await lines.updateLine({aiNumber: AI, transferNumber: RECEPTION});
  assert.strictEqual(db.store.get(`voice_lines/${AI}`).status, 'active');
  assert.strictEqual(db.store.get(`voice_lines/${AI}`).transferNumber, RECEPTION);
  await lines.updateLine({aiNumber: AI, publishedNumber: '9822033333'});
  assert.strictEqual(db.store.get(`voice_lines/${AI}`).status, 'pending_test');
  await lines.updateLine({aiNumber: AI, transferNumber: null});
  assert.strictEqual(db.store.get(`voice_lines/${AI}`).transferNumber, null);
});

test('setPaused: pauses on Sarvam and in CruDoc; resume restores active only if verified', async () => {
  const {lines, db, sarvam} = setup();
  await lines.addNumbers([AI]);
  await lines.createLine({aiNumber: AI, doctorIds: [DOC], publishedNumber: DOCTOR_PHONE});
  await lines.setPaused({aiNumber: AI, paused: true});
  assert.strictEqual(db.store.get(`voice_lines/${AI}`).status, 'paused');
  assert.strictEqual(sarvam.deployments.get('dep-1').status, 'paused');
  await lines.setPaused({aiNumber: AI, paused: false});
  assert.strictEqual(db.store.get(`voice_lines/${AI}`).status, 'pending_test');
  await db.doc(`voice_lines/${AI}`).update({verifiedAt: 'T'});
  await lines.setPaused({aiNumber: AI, paused: true});
  await lines.setPaused({aiNumber: AI, paused: false});
  assert.strictEqual(db.store.get(`voice_lines/${AI}`).status, 'active');
});

test('releaseLine: deletes the deployment, keeps history, number returns to the pool and can be reused', async () => {
  const {lines, db, sarvam} = setup();
  await lines.addNumbers([AI]);
  await lines.createLine({aiNumber: AI, doctorIds: [DOC], publishedNumber: DOCTOR_PHONE});
  await lines.releaseLine({aiNumber: AI});
  const line = db.store.get(`voice_lines/${AI}`);
  assert.strictEqual(line.released, true);
  assert.strictEqual(line.status, 'paused');
  assert.strictEqual(sarvam.deployments.size, 0);
  assert.strictEqual(db.store.get(`voice_numbers/${AI}`).status, 'available');
  await rejects(lines.setPaused({aiNumber: AI, paused: false}), 'not-found');
  // The freed number (and the doctor's number) can go to a new line.
  await lines.createLine({aiNumber: AI, doctorIds: [DOC], publishedNumber: DOCTOR_PHONE});
  assert.strictEqual(db.store.get(`voice_lines/${AI}`).released, false);
  // A deployment already gone on Sarvam does not block a release.
  sarvam.deployments.clear();
  await lines.releaseLine({aiNumber: AI});
});

test('removeNumber: only numbers not given to a clinic', async () => {
  const {lines, db} = setup();
  await lines.addNumbers([AI, AI2]);
  await lines.createLine({aiNumber: AI, doctorIds: [DOC], publishedNumber: DOCTOR_PHONE});
  await rejects(lines.removeNumber(AI), 'failed-precondition');
  await lines.removeNumber(AI2);
  assert.strictEqual(db.store.get(`voice_numbers/${AI2}`), undefined);
});

test('rolloutVersion: moves every line on the shared agent, skips lines on another agent', async () => {
  const {lines, db, sarvam} = setup();
  await lines.addNumbers([AI, AI2]);
  await lines.createLine({aiNumber: AI, doctorIds: [DOC], publishedNumber: DOCTOR_PHONE});
  // A hand-made line linked to a deployment of the old test agent.
  db.store.set(`voice_lines/${AI2}`, {doctorId: DOC, publishedNumber: '919822044444', status: 'active'});
  sarvam.deployments.set('old', {deploymentId: 'old', appId: 'CruDoc-Test', appVersion: 1, status: 'active',
    phoneNumbers: ['+' + AI2], connectionIds: ['conn']});
  await lines.linkDeployment({aiNumber: AI2, deploymentId: 'old'});
  const r = await lines.rolloutVersion({appVersion: 9});
  assert.deepStrictEqual(r.results.find((x) => x.aiNumber === AI), {aiNumber: AI, ok: true});
  assert.strictEqual(r.results.find((x) => x.aiNumber === AI2).skipped, true);
  assert.strictEqual(sarvam.deployments.get('dep-1').appVersion, 9);
  assert.strictEqual(sarvam.deployments.get('old').appVersion, 1);
  assert.strictEqual(db.store.get('platform_settings/voice_receptionist').appVersion, 9);
});

test('linkDeployment: the deployment must answer that number', async () => {
  const {lines, db, sarvam} = setup();
  db.store.set(`voice_lines/${AI}`, {doctorId: DOC, publishedNumber: DOCTOR_PHONE, status: 'active'});
  sarvam.deployments.set('x', {deploymentId: 'x', appId: 'A', appVersion: 1, status: 'active',
    phoneNumbers: ['+919999999999'], connectionIds: []});
  await rejects(lines.linkDeployment({aiNumber: AI, deploymentId: 'x'}), 'invalid-argument', /does not answer/);
});

test('syncLines: reports a deployment deleted on Sarvam or running another agent', async () => {
  const {lines, sarvam} = setup();
  await lines.addNumbers([AI, AI2]);
  await lines.createLine({aiNumber: AI, doctorIds: [DOC], publishedNumber: DOCTOR_PHONE});
  await lines.createLine({aiNumber: AI2, doctorIds: [DOC], publishedNumber: '919822044444'});
  sarvam.deployments.delete('dep-1');
  sarvam.deployments.get('dep-2').appId = 'Something-Else';
  const r = await lines.syncLines();
  assert.match(r.results.find((x) => x.aiNumber === AI).error, /no longer exists/);
  assert.match(r.results.find((x) => x.aiNumber === AI2).problems.join(), /runs agent Something-Else/);
});

test('overview: lists settings, pool, lines and premium doctor ids', async () => {
  const {lines} = setup();
  await lines.addNumbers([AI]);
  const o = await lines.overview();
  assert.deepStrictEqual(o.missingSettings, []);
  assert.strictEqual(o.apiKeyConfigured, true);
  assert.deepStrictEqual(o.eligibleDoctorIds, [DOC]);
  assert.strictEqual(o.numbers.length, 1);
});

test('SarvamClient: sends the documented request shapes', async () => {
  const sent = [];
  const fakeFetch = async (url, init) => {
    sent.push({url, init});
    return {ok: true, text: async () => JSON.stringify({deployment_id: 'd1', app_id: 'A', app_version: 3,
      status: 'active', phone_numbers: ['+918064261740']})};
  };
  const c = new SarvamClient('k', {orgId: 'o', workspaceId: 'w'}, fakeFetch);
  const d = await c.createDeployment({name: 'CruDoc 91806 / test!', appId: 'A', appVersion: 3,
    connectionId: 'c', phoneE164: '+918064261740', webhookUrl: 'https://h'});
  assert.strictEqual(d.deploymentId, 'd1');
  assert.strictEqual(sent[0].url, 'https://apps.sarvam.ai/api/app-authoring/v1/orgs/o/workspaces/w/deployments');
  assert.strictEqual(sent[0].init.headers['X-API-Key'], 'k');
  const body = JSON.parse(sent[0].init.body);
  assert.strictEqual(body.name, 'CruDoc 91806 test');
  assert.deepStrictEqual(body.connection_configs, [{connection_id: 'c', phone_numbers: ['+918064261740']}]);
  assert.strictEqual(body.inbound_config.start_time, '00:00');
  assert.strictEqual(body.inbound_config.allowed_days.length, 7);
  await c.setPaused('d1', true);
  assert.strictEqual(sent[1].init.method, 'PUT');
  assert.ok(sent[1].url.endsWith('/deployments/d1/status'));
  assert.deepStrictEqual(JSON.parse(sent[1].init.body), {action: 'pause'});
});

test('SarvamClient: errors carry the status and Sarvam message', async () => {
  const c = new SarvamClient('k', {orgId: 'o', workspaceId: 'w'}, async () => ({
    ok: false, status: 422, text: async () => JSON.stringify({error: {code: 'x', message: 'bad number'}}),
  }));
  await assert.rejects(c.getDeployment('d'), (e) => e instanceof SarvamError && e.status === 422 && /bad number/.test(e.message));
  // Numbers may come back as phone_numbers or inside connection_configs.
  assert.deepStrictEqual(summarize({connection_configs: [{connection_id: 'c', agent_phone_number: '+91x'}]}).phoneNumbers, ['+91x']);
});

// ------------------------------------------------------------ numbers bought in the app

function paidRequest(db, id, extra = {}) {
  db.store.set(`voice_requests/${id}`, {
    clinicId: DOC, doctorId: DOC, publishedNumber: DOCTOR_PHONE, transferNumber: RECEPTION,
    status: 'paid', attempts: 0, createdAt: extra.createdAt || '2026-12-17T10:00:00Z', ...extra,
  });
}

test('provisionRequest: a paid request becomes a line on the next free number, once', async () => {
  const {lines, db, sarvam} = setup();
  await lines.addNumbers([AI]);
  paidRequest(db, 'order1');
  const r = await lines.provisionRequest('order1');
  assert.strictEqual(r.status, 'provisioned');
  const req = db.store.get('voice_requests/order1');
  assert.strictEqual(req.status, 'provisioned');
  assert.strictEqual(req.aiNumber, AI);
  assert.strictEqual(req.attempts, 1);
  const line = db.store.get(`voice_lines/${AI}`);
  assert.strictEqual(line.doctorId, DOC);
  assert.strictEqual(line.publishedNumber, DOCTOR_PHONE);
  assert.strictEqual(line.transferNumber, RECEPTION);
  assert.strictEqual(line.requestId, 'order1');
  assert.strictEqual(line.status, 'pending_test');
  // The trigger firing again does nothing.
  assert.deepStrictEqual(await lines.provisionRequest('order1'), {id: 'order1', skipped: true});
  assert.strictEqual(sarvam.calls.filter((c) => c[0] === 'create').length, 1);
});

test('provisionRequest: with the pool empty it waits; adding numbers serves the oldest first', async () => {
  const {lines, db} = setup();
  db.store.set('users/doc-b', {enabledModules: ['ai_agentic_calling']});
  paidRequest(db, 'late', {clinicId: 'doc-b', doctorId: 'doc-b', publishedNumber: '919822033333',
    transferNumber: null, createdAt: '2026-12-17T12:00:00Z'});
  paidRequest(db, 'early', {createdAt: '2026-12-17T09:00:00Z'});
  assert.strictEqual((await lines.provisionRequest('late')).status, 'waiting_number');
  assert.strictEqual((await lines.provisionRequest('early')).status, 'waiting_number');
  assert.strictEqual(db.store.get('voice_requests/early').error, null);

  const added = await lines.addNumbers([AI]);
  assert.deepStrictEqual(added.woken, ['early']);
  assert.strictEqual(db.store.get('voice_requests/early').status, 'paid');
  assert.strictEqual(db.store.get('voice_requests/late').status, 'waiting_number');
  assert.strictEqual((await lines.provisionRequest('early')).aiNumber, AI);
});

test('provisionRequest: a failure is recorded for Super Admin, who can retry it', async () => {
  const {lines, db} = setup();
  await lines.addNumbers([AI]);
  // The clinic's plan lapsed between paying and provisioning.
  db.store.set('users/' + DOC, {enabledModules: []});
  paidRequest(db, 'order2');
  const r = await lines.provisionRequest('order2');
  assert.strictEqual(r.status, 'failed');
  assert.match(db.store.get('voice_requests/order2').error, /ai_agentic_calling/);
  assert.strictEqual(db.store.get(`voice_numbers/${AI}`).status, 'available');

  await rejects(lines.retryRequest({id: 'nope'}), 'not-found');
  db.store.set('users/' + DOC, {enabledModules: ['ai_agentic_calling']});
  assert.deepStrictEqual(await lines.retryRequest({id: 'order2'}), {id: 'order2', status: 'paid'});
  assert.strictEqual((await lines.provisionRequest('order2')).status, 'provisioned');
  await rejects(lines.retryRequest({id: 'order2'}), 'failed-precondition', /provisioned/);
});

test('provisionRequest: a line Super Admin already made for the clinic is used, not a second one', async () => {
  const {lines, db, sarvam} = setup();
  db.store.set(`voice_lines/${AI2}`, {doctorId: DOC, released: false, status: 'active'});
  paidRequest(db, 'order3');
  const r = await lines.provisionRequest('order3');
  assert.strictEqual(r.aiNumber, AI2);
  assert.strictEqual(sarvam.calls.length, 0);
});

test('overview and settings: the number fee defaults to 60 and requests are listed newest first', async () => {
  const {lines, db} = setup();
  paidRequest(db, 'a', {createdAt: '2026-12-01T00:00:00Z'});
  paidRequest(db, 'b', {createdAt: '2026-12-05T00:00:00Z'});
  let o = await lines.overview();
  assert.strictEqual(o.numberFeeInr, 60);
  assert.deepStrictEqual(o.requests.map((x) => x.id), ['b', 'a']);
  await lines.saveSettings({numberFeeInr: 75});
  await lines.saveSettings({numberFeeInr: -3});
  o = await lines.overview();
  assert.strictEqual(o.numberFeeInr, 75);
  assert.strictEqual(o.settings.appVersion, 8);
});

(async () => {
  let failed = 0;
  for (const [name, fn] of tests) {
    try {
      await fn();
      console.log(`ok - ${name}`);
    } catch (e) {
      failed++;
      console.log(`FAIL - ${name}\n  ${e.stack}`);
    }
  }
  console.log(`${tests.length - failed}/${tests.length} passed`);
  process.exit(failed ? 1 : 0);
})();
