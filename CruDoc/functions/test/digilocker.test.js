/**
 * Tests for filling patient details from DigiLocker (src/digilocker).
 *
 * Run with:  npm run build && node test/digilocker.test.js
 *
 * The real callables and callback run against the in-memory Firestore fake and
 * a fake DigiLocker (global fetch).
 */
process.env.PATIENT_KEK_PEPPER = 'test-pepper-not-the-real-one';

const assert = require('assert');
const crypto = require('crypto');
const {NestedFakeDb, installNestedFake, Timestamp} = require('./fake-firestore-nested');

const db = new NestedFakeDb();
installNestedFake(db);

// ---- fake DigiLocker -------------------------------------------------------
const AADHAAR = '234567890123';
const USER = {
  digilockerid: '123e4567-e89b-12d3-a456-426655440000',
  name: ' Asha  Kulkarni ',
  dob: '31121970',
  gender: 'F',
  mobile: '9876543210',
  email: 'asha@example.com',
  picture: '/9j/4AAQSkZJRg',
  eaadhaar: 'Y',
  reference_key: 'ref-key',
  masked_aadhaar: `xxxxxxxx${AADHAAR.slice(-4)}`,
  aadhaar: AADHAAR,
};
const dl = {calls: [], user: USER, tokenStatus: 200, userStatus: 200, down: false, duringUser: null};
global.fetch = async (url, init = {}) => {
  const path = url.replace('https://digilocker.meripehchaan.gov.in/public/oauth2/1', '');
  dl.calls.push({path, method: init.method, headers: init.headers || {}, body: new URLSearchParams(init.body || '')});
  if (dl.down) throw new Error('connect ECONNREFUSED');
  const json = (status, body) => ({ok: status >= 200 && status < 300, status, json: async () => body});
  if (path === '/token') {
    if (dl.tokenStatus !== 200) return json(dl.tokenStatus, {error: 'invalid_grant'});
    return json(200, {access_token: 'access-1', refresh_token: 'refresh-1', name: 'Asha', dob: '31121970'});
  }
  if (path === '/user') {
    if (dl.duringUser) await dl.duringUser();
    return json(dl.userStatus, dl.user);
  }
  if (path === '/revoke') return json(200, {});
  return json(404, {});
};

const {digilockerStart, digilockerCancel} = require('../lib/digilocker/endpoints');
const {digilockerCallback} = require('../lib/digilocker/callback');

// ---- harness ---------------------------------------------------------------
let passed = 0;
const queue = [];
function test(name, fn) {
  queue.push(async () => {
    db.store.clear();
    Object.assign(dl, {calls: [], user: USER, tokenStatus: 200, userStatus: 200, down: false, duringUser: null});
    try {
      await fn();
      passed += 1;
      console.log(`  ok  ${name}`);
    } catch (err) {
      console.error(`FAIL  ${name}`);
      console.error(`      ${err.stack}`);
      process.exitCode = 1;
    }
  });
}
async function rejects(code, promise) {
  try {
    await promise;
  } catch (err) {
    assert.strictEqual(err.code, code, `expected ${code}, got ${err.code} (${err.message})`);
    return err;
  }
  assert.fail(`expected ${code}, but it succeeded`);
}

const OWNER = 'owner-1';
const RECEP = 'recep-1';
const RECEP2 = 'recep-2';
const NURSE = 'nurse-1';
const CONFIG = {
  clientId: 'in.svayatta', clientSecret: 'app-secret', enabled: true,
  redirectUri: 'https://example.test/digilockerCallback',
};
const call = (fn, data = {}, uid = RECEP, token = {}) =>
  fn.run({auth: {uid, token}, data: {clinicId: OWNER, ...data}});

function setup({config = CONFIG} = {}) {
  if (config) db.seed('server_config/digilocker', config);
  for (const uid of [RECEP, RECEP2]) {
    db.seed(`users/${uid}`, {clinicId: OWNER});
    db.seed(`clinics/${OWNER}/members/${uid}`,
      {active: true, roleId: 'receptionist', perms: ['patients.view', 'patients.edit']});
  }
  db.seed(`users/${NURSE}`, {clinicId: OWNER});
  db.seed(`clinics/${OWNER}/members/${NURSE}`,
    {active: true, roleId: 'assistant', perms: ['patients.view', 'clinical.view']});
}

const request = (id) => db.peek(`clinics/${OWNER}/digilocker_requests/${id}`);
const session = (id) => db.peek(`digilocker_sessions/${id}`);

async function start() {
  const out = await call(digilockerStart);
  const url = new URL(out.url);
  return {...out, params: url.searchParams, state: url.searchParams.get('state'), url};
}

/** The patient's browser coming back to us. */
async function visit(query, method = 'GET') {
  const out = {status: 0, body: '', headers: {}};
  const res = {
    set(headers) {
      Object.assign(out.headers, headers);
      return res;
    },
    status(c) {
      out.status = c;
      return res;
    },
    send(body) {
      out.body = body;
      return res;
    },
    on: () => {},
    setHeader: () => {},
    getHeader: () => undefined,
  };
  await digilockerCallback({method, query, headers: {}, on: () => {}}, res);
  return out;
}

// ---- tests -----------------------------------------------------------------
test('off until the credentials are saved and switched on', async () => {
  for (const config of [null, {...CONFIG, enabled: false}, {...CONFIG, clientSecret: ''}]) {
    db.store.clear();
    setup({config});
    await rejects('failed-precondition', call(digilockerStart));
    assert.strictEqual(db.all(`clinics/${OWNER}/digilocker_requests`).length, 0);
    assert.strictEqual(db.all('digilocker_sessions').length, 0);
  }
});

test('start: a PKCE link, a waiting request, the verifier sealed', async () => {
  setup();
  const before = Date.now();
  const out = await start();
  assert.strictEqual(`${out.url.origin}${out.url.pathname}`,
    'https://digilocker.meripehchaan.gov.in/public/oauth2/1/authorize');
  assert.strictEqual(out.params.get('response_type'), 'code');
  assert.strictEqual(out.params.get('client_id'), CONFIG.clientId);
  assert.strictEqual(out.params.get('redirect_uri'), CONFIG.redirectUri);
  assert.strictEqual(out.params.get('code_challenge_method'), 'S256');
  assert.ok(out.params.get('purpose') && out.params.get('service_name'));
  assert.ok(!out.url.toString().includes(CONFIG.clientSecret));
  assert.ok(out.expiresAt - before >= 600000 && out.expiresAt - before < 605000);
  const doc = request(out.sessionId);
  assert.deepStrictEqual(Object.keys(doc).sort(), ['createdAt', 'createdBy', 'expiresAt', 'status']);
  assert.strictEqual(doc.status, 'waiting');
  assert.strictEqual(doc.createdBy, RECEP);
  assert.strictEqual(doc.expiresAt.toMillis(), out.expiresAt);
  const stored = session(out.sessionId);
  assert.ok(stored.sealedVerifier.startsWith('dl:v1:'));
  assert.ok(!JSON.stringify(stored).includes(out.state));
});

test('only whoever may edit patients can start or cancel', async () => {
  setup();
  await rejects('unauthenticated', digilockerStart.run({data: {clinicId: OWNER}}));
  await rejects('permission-denied', call(digilockerStart, {}, NURSE));
  await rejects('permission-denied', call(digilockerStart, {}, 'stranger'));
  await rejects('permission-denied', call(digilockerStart, {}, OWNER, {role: 'superAdmin'}));
  await rejects('invalid-argument', call(digilockerStart, {clinicId: 'a/b'}));
  await call(digilockerStart, {}, OWNER);
  const {sessionId} = await start();
  await rejects('permission-denied', call(digilockerCancel, {sessionId}, NURSE));
  await rejects('permission-denied', call(digilockerCancel, {sessionId}, RECEP2));
  await rejects('invalid-argument', call(digilockerCancel, {sessionId: 'a/b'}));
  assert.ok(request(sessionId) && session(sessionId));
});

test('consent: stores the four fields only, and revokes the tokens', async () => {
  setup();
  const {sessionId, state, params} = await start();
  const out = await visit({state, code: 'the-code'});
  assert.strictEqual(out.status, 200);
  assert.ok(out.body.includes('Done. You can return this phone to the desk.'));
  assert.ok(!out.body.includes('<script') && !out.body.includes('the-code'));
  assert.strictEqual(out.headers['Cache-Control'], 'no-store');

  const doc = request(sessionId);
  assert.strictEqual(doc.status, 'received');
  assert.deepStrictEqual(doc.profile,
    {name: 'Asha Kulkarni', dob: '1970-12-31', gender: 'Female', phone: '9876543210'});
  assert.deepStrictEqual(Object.keys(doc).sort(),
    ['createdAt', 'createdBy', 'expiresAt', 'profile', 'status']);
  // No Aadhaar, token or other detail anywhere we keep.
  const kept = JSON.stringify([...db.store]);
  for (const secret of [AADHAAR, AADHAAR.slice(-4) + '"', 'access-1', 'refresh-1',
    'asha@example.com', '/9j/4AAQ', USER.digilockerid, 'ref-key']) {
    assert.ok(!kept.includes(secret), `stored ${secret}`);
  }
  assert.strictEqual(session(sessionId), undefined);

  const [token, user, ...revokes] = dl.calls;
  assert.strictEqual(token.body.get('grant_type'), 'authorization_code');
  assert.strictEqual(token.body.get('code'), 'the-code');
  assert.strictEqual(token.body.get('client_id'), CONFIG.clientId);
  assert.strictEqual(token.body.get('client_secret'), CONFIG.clientSecret);
  assert.strictEqual(token.body.get('redirect_uri'), CONFIG.redirectUri);
  const challenge = crypto.createHash('sha256').update(token.body.get('code_verifier')).digest('base64url');
  assert.strictEqual(challenge, params.get('code_challenge'));
  assert.strictEqual(user.headers.Authorization, 'Bearer access-1');
  assert.deepStrictEqual(revokes.map((c) => c.body.get('token')).sort(), ['access-1', 'refresh-1']);
});

test('no phone, or one that is not a mobile number, is left out', async () => {
  setup();
  dl.user = {...USER, mobile: 'XXXXXX3210', gender: 'T'};
  const {sessionId, state} = await start();
  await visit({state, code: 'c'});
  assert.deepStrictEqual(request(sessionId).profile,
    {name: 'Asha Kulkarni', dob: '1970-12-31', gender: 'Other'});
});

test('a state works once', async () => {
  setup();
  const {sessionId, state} = await start();
  await visit({state, code: 'c'});
  dl.calls.length = 0;
  db.seed(`clinics/${OWNER}/digilocker_requests/${sessionId}`, {status: 'waiting'});
  assert.strictEqual((await visit({state, code: 'c2'})).status, 400);
  assert.strictEqual(dl.calls.length, 0);
  assert.deepStrictEqual(request(sessionId), {status: 'waiting'});
});

test('a wrong or malformed state changes nothing', async () => {
  setup();
  const {sessionId, state} = await start();
  const forged = `${sessionId}-${'0'.repeat(64)}`;
  for (const bad of [forged, 'nonsense', `<script>-x`, `${state}x`, [state, state], undefined]) {
    const out = await visit({state: bad, code: 'c'});
    assert.strictEqual(out.status, 400);
    assert.ok(!out.body.includes('<script'));
  }
  assert.strictEqual((await visit({state, code: 'c'}, 'POST')).status, 405);
  assert.strictEqual(dl.calls.length, 0);
  assert.strictEqual(request(sessionId).status, 'waiting');
  // The real one still works afterwards.
  assert.strictEqual((await visit({state, code: 'c'})).status, 200);
});

test('an expired session is refused and marked', async () => {
  setup();
  const {sessionId, state} = await start();
  db.write(`digilocker_sessions/${sessionId}`, {expiresAt: Timestamp.fromMillis(Date.now() - 1)}, true);
  const out = await visit({state, code: 'c'});
  assert.strictEqual(out.status, 400);
  assert.ok(out.body.includes('expired'));
  assert.strictEqual(request(sessionId).status, 'expired');
  assert.strictEqual(session(sessionId), undefined);
  assert.strictEqual(dl.calls.length, 0);
});

test('denied: says so, fetches nothing, and uses up the state', async () => {
  setup();
  const {sessionId, state} = await start();
  const out = await visit({state, error: 'access_denied', error_description: '<b>no</b>'});
  assert.strictEqual(out.status, 200);
  assert.ok(!out.body.includes('<b>'));
  assert.strictEqual(request(sessionId).status, 'denied');
  assert.strictEqual((await visit({state, code: 'c'})).status, 400);
  assert.strictEqual(request(sessionId).status, 'denied');
  assert.strictEqual(dl.calls.length, 0);
});

test('any DigiLocker trouble ends as failed, with nothing stored', async () => {
  const troubles = [
    {tokenStatus: 400}, {userStatus: 401}, {down: true},
    {user: {...USER, dob: '31022001'}}, {user: {...USER, gender: ''}},
    {user: {...USER, name: ' '}},
  ];
  for (const trouble of [...troubles, {query: {code: undefined}}, {query: {error: 'server_error'}}]) {
    db.store.clear();
    Object.assign(dl, {calls: [], user: USER, tokenStatus: 200, userStatus: 200, down: false}, trouble);
    setup();
    const {sessionId, state} = await start();
    const out = await visit({state, code: 'c', ...trouble.query});
    assert.strictEqual(out.status, 502, JSON.stringify(trouble));
    assert.strictEqual(request(sessionId).status, 'failed');
    assert.strictEqual(request(sessionId).profile, undefined);
    // Tokens we did get are still revoked.
    if (dl.calls.some((c) => c.path === '/user')) {
      assert.ok(dl.calls.some((c) => c.path === '/revoke'));
    }
  }
});

test('cancel removes both; a late visit fetches and recreates nothing', async () => {
  setup();
  const {sessionId, state} = await start();
  await call(digilockerCancel, {sessionId});
  assert.strictEqual(request(sessionId), undefined);
  assert.strictEqual(session(sessionId), undefined);
  assert.strictEqual((await visit({state, code: 'c'})).status, 400);
  assert.strictEqual(request(sessionId), undefined);
  assert.strictEqual(dl.calls.length, 0);

  // The app deleted the request itself; then cancels: the session goes too.
  const second = await start();
  db.store.delete(`clinics/${OWNER}/digilocker_requests/${second.sessionId}`);
  await call(digilockerCancel, {sessionId: second.sessionId});
  assert.strictEqual(session(second.sessionId), undefined);
});

test('cancelled while DigiLocker is answering: nothing is written', async () => {
  setup();
  const {sessionId, state} = await start();
  dl.duringUser = () => call(digilockerCancel, {sessionId});
  assert.strictEqual((await visit({state, code: 'c'})).status, 400);
  assert.strictEqual(request(sessionId), undefined);
});

test('a clinic can start only so many an hour, and old leftovers are cleared', async () => {
  setup();
  const old = Timestamp.fromMillis(Date.now() - 3600000);
  db.seed(`clinics/${OWNER}/digilocker_requests/old`, {status: 'received', expiresAt: old, profile: {name: 'x'}});
  db.seed('digilocker_sessions/old', {clinicId: OWNER, expiresAt: old});
  const first = await start();
  assert.strictEqual(request('old'), undefined);
  assert.strictEqual(session('old'), undefined);
  assert.ok(request(first.sessionId) && session(first.sessionId));
  for (let i = 1; i < 60; i++) await start();
  await rejects('resource-exhausted', call(digilockerStart));
  await rejects('resource-exhausted', call(digilockerStart, {}, OWNER));
  db.write(`rate_limits/digilocker_${OWNER}`, {windowStart: Date.now() - 3600001}, true);
  await start();
});

(async () => {
  for (const run of queue) await run();
  console.log(`\n${passed} passed`);
})();
