/**
 * Tests for referrer block and report (src/referrer-safety.ts + src/referrals.ts).
 *
 * Run with:  npm run build && node test/referrer-safety.test.js
 */
process.env.PATIENT_KEK_PEPPER = 'test-pepper-not-the-real-one';

const assert = require('assert');
const crypto = require('crypto');
const zlib = require('zlib');
const {PassThrough, Readable, Writable} = require('stream');
const admin = require('firebase-admin');
const {NestedFakeDb, installNestedFake, FakeAuth, installFakeAuth} =
  require('./fake-firestore-nested');

const db = new NestedFakeDb();
installNestedFake(db);
const auth = new FakeAuth();
installFakeAuth(auth);

// Storage fake supporting buffers and streams.
const files = new Map(); // path -> {size, contentType, data: Buffer}
const deleted = [];
let failNextUpload = false;

const bucket = {
  file: (path) => ({
    exists: async () => [files.has(path)],
    getMetadata: async () => [files.get(path) || {size: 0}],
    getSignedUrl: async (o) => [
      `https://signed.test/${path}?expires=${o.expires}&disp=${encodeURIComponent(o.responseDisposition || '')}`,
    ],
    delete: async () => {
      deleted.push(path);
      files.delete(path);
    },
    createReadStream: () => {
      const f = files.get(path);
      return Readable.from(f ? [f.data] : []);
    },
    createWriteStream: (opts = {}) => {
      const chunks = [];
      return new Writable({
        write(chunk, _enc, cb) {
          if (failNextUpload) {
            failNextUpload = false;
            cb(new Error('Simulated upload failure'));
            return;
          }
          chunks.push(Buffer.from(chunk));
          cb();
        },
        final(cb) {
          const data = Buffer.concat(chunks);
          files.set(path, {
            size: data.length,
            contentType: opts.contentType || 'application/octet-stream',
            data,
          });
          cb();
        },
      });
    },
  }),
};
Object.defineProperty(admin, 'storage',
  {value: () => ({bucket: () => bucket}), configurable: true, writable: true});

const pushes = [];
Object.defineProperty(admin, 'messaging', {
  value: () => ({
    sendEachForMulticast: async (m) => {
      pushes.push(m);
      return {responses: m.tokens.map(() => ({success: true}))};
    },
  }),
  configurable: true,
  writable: true,
});

const {referralNetwork, SHARES, CHATS} = require('../lib/referrals');
const {BLOCKS, REPORTS, REPORT_ROOT} = require('../lib/referrer-safety');

let passed = 0;
const queue = [];
function test(name, fn) {
  queue.push(async () => {
    db.store.clear();
    auth.reset();
    files.clear();
    deleted.length = 0;
    pushes.length = 0;
    failNextUpload = false;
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
function section(title) {
  queue.push(async () => console.log(`\n${title}`));
}

async function rejects(code, promise, note = '') {
  try {
    await promise;
  } catch (err) {
    assert.strictEqual(err.code, code, `expected ${code}, got ${err.code} (${err.message}) ${note}`);
    return err;
  }
  assert.fail(`expected ${code}, but it succeeded ${note}`);
}

const call = (uid, data, token = {}) =>
  referralNetwork.run({auth: {uid, token}, data});

const A = 'dr-a';
const B = 'dr-b';
const C = 'dr-c';

function seedDoctors() {
  db.seed(`users/${A}`, {name: 'Asha Rao', specialty: 'General Surgery', clinicName: 'Asha Clinic'});
  db.seed(`users/${A}/device_tokens/t1`, {token: 'tok-a'});
  auth.seedUser({uid: A, phoneNumber: '+919000000001'});

  db.seed(`users/${B}`, {name: 'Smit Patil', specialty: 'Anaesthesiology', clinicName: 'City Hospital'});
  db.seed(`users/${B}/device_tokens/t1`, {token: 'tok-b'});
  auth.seedUser({uid: B, phoneNumber: '+919000000002'});

  db.seed(`users/${C}`, {name: 'Meera Shah', specialty: 'Cardiology'});
  auth.seedUser({uid: C, phoneNumber: '+919000000003'});
}

function connectAccepted(u1 = A, u2 = B) {
  db.seed(`referrer_requests/${u1}_${u2}`, {
    fromUid: u1, toUid: u2, status: 'accepted',
  });
}

function seedShare(shareId, sender = A, recipient = B) {
  const path = `referral_uploads/${sender}/${shareId}/xray.png`;
  files.set(path, {size: 9, contentType: 'image/png', data: Buffer.from('fake-xray')});
  return call(sender, {
    action: 'send',
    clinicId: sender,
    shareId,
    recipientUid: recipient,
    consent: true,
    patientId: 'p1',
    localReferralId: 'loc1',
    patient: {name: 'Ravi Kumar', phone: '9811111111', gender: 'male', age: 54},
    reason: 'Evaluation',
    findings: 'Tenderness',
    question: 'Please advise',
    urgency: 'routine',
    teeth: ['36'],
    attachments: [{name: 'xray.png'}],
  });
}

/** Parses a ZIP buffer into Map<entryName, Buffer> using the Central Directory. */
function readZip(buf) {
  const entries = new Map();
  let eocd = -1;
  for (let i = buf.length - 22; i >= 0; i--) {
    if (buf.readUInt32LE(i) === 0x06054b50) {
      eocd = i;
      break;
    }
  }
  assert.ok(eocd >= 0, 'EOCD not found in zip');
  const cdOffset = buf.readUInt32LE(eocd + 16);
  const total = buf.readUInt16LE(eocd + 10);
  let pos = cdOffset;
  for (let i = 0; i < total; i++) {
    assert.strictEqual(buf.readUInt32LE(pos), 0x02014b50);
    const method = buf.readUInt16LE(pos + 10);
    const compSize = buf.readUInt32LE(pos + 20);
    const nameLen = buf.readUInt16LE(pos + 28);
    const extraLen = buf.readUInt16LE(pos + 30);
    const commentLen = buf.readUInt16LE(pos + 32);
    const localOffset = buf.readUInt32LE(pos + 42);
    const name = buf.subarray(pos + 46, pos + 46 + nameLen).toString('utf8');
    pos += 46 + nameLen + extraLen + commentLen;

    assert.strictEqual(buf.readUInt32LE(localOffset), 0x04034b50);
    const lNameLen = buf.readUInt16LE(localOffset + 26);
    const lExtraLen = buf.readUInt16LE(localOffset + 28);
    const dataStart = localOffset + 30 + lNameLen + lExtraLen;
    const raw = buf.subarray(dataStart, dataStart + compSize);
    const out = method === 0 ? raw : zlib.inflateRawSync(raw);
    entries.set(name, out);
  }
  return entries;
}

section('setBlock');

test('not connected is refused; pending request declined on block; only blocker can unblock', async () => {
  seedDoctors();
  await rejects('failed-precondition', call(A, {action: 'setBlock', uid: B, blocked: true}));

  db.seed(`referrer_requests/${A}_${B}`, {fromUid: A, toUid: B, status: 'pending'});
  await call(B, {action: 'setBlock', uid: A, blocked: true});
  assert.ok(db.peek(`${BLOCKS}/${B}_${A}`));
  assert.strictEqual(db.peek(`referrer_requests/${A}_${B}`).status, 'declined');

  // A cannot unblock B's block on A.
  await call(A, {action: 'setBlock', uid: B, blocked: false});
  assert.ok(db.peek(`${BLOCKS}/${B}_${A}`));

  // B can unblock their own block.
  await call(B, {action: 'setBlock', uid: A, blocked: false});
  assert.strictEqual(db.peek(`${BLOCKS}/${B}_${A}`), undefined);
  assert.ok(db.all('access_logs').some((l) => l.action === 'referrer.block'));
  assert.ok(db.all('access_logs').some((l) => l.action === 'referrer.unblock'));
});

test('every row of the block enforcement table', async () => {
  seedDoctors();
  connectAccepted(A, B);
  await seedShare('share_0000000001', A, B);
  await call(A, {action: 'sendMessage', toUid: B, text: 'Hi', messageId: 'msg_0000000001'});

  // A blocks B.
  await call(A, {action: 'setBlock', uid: B, blocked: true});
  pushes.length = 0;

  // sendMessage
  await rejects('failed-precondition',
    call(A, {action: 'sendMessage', toUid: B, text: 'x', messageId: 'msg_0000000002'}),
    'caller blocked them');
  await rejects('failed-precondition',
    call(B, {action: 'sendMessage', toUid: A, text: 'x', messageId: 'msg_0000000003'}),
    'they blocked caller');

  // send
  await rejects('failed-precondition',
    seedShare('share_0000000002', A, B),
    'caller blocked them');
  await rejects('failed-precondition',
    seedShare('share_0000000003', B, A),
    'they blocked caller');

  // requestReferrer
  await rejects('failed-precondition',
    call(A, {action: 'requestReferrer', uid: B}));
  await rejects('failed-precondition',
    call(B, {action: 'requestReferrer', uid: A}));

  // update: reply / complete with reply text
  await rejects('failed-precondition',
    call(B, {action: 'update', shareId: 'share_0000000001', step: 'reply', reply: 'Thanks'}));
  await rejects('failed-precondition',
    call(B, {action: 'update', shareId: 'share_0000000001', step: 'complete', reply: 'Done'}));

  // update: other steps allowed, no push to blocker
  await call(B, {action: 'update', shareId: 'share_0000000001', step: 'accept'});
  assert.strictEqual(pushes.length, 0);

  // caller can still complete/withdraw
  await call(A, {action: 'update', shareId: 'share_0000000001', step: 'withdraw'});

  // markRead: caller blocked them -> succeed without writing; they blocked caller -> allowed
  const chatId = [A, B].sort().join('_');
  await call(A, {action: 'markRead', otherUid: B, upTo: Date.now()});
  assert.strictEqual(db.peek(`${CHATS}/${chatId}`).readAt, undefined);
  await call(B, {action: 'markRead', otherUid: A, upTo: Date.now()});
  assert.ok(db.peek(`${CHATS}/${chatId}`).readAt[B] > 0);
});

section('report');

test('packages >100 messages, both referral directions, decrypted text, files, manifest; excludes 3rd party', async () => {
  seedDoctors();
  connectAccepted(A, B);
  connectAccepted(A, C);

  // 105 messages between A and B.
  for (let i = 1; i <= 105; i++) {
    await call(i % 2 === 0 ? A : B, {
      action: 'sendMessage',
      toUid: i % 2 === 0 ? B : A,
      text: `Message #${i}`,
      messageId: `msg_${String(i).padStart(10, '0')}`,
    });
  }
  // Message with C (must NOT appear in A<->B report).
  await call(A, {
    action: 'sendMessage',
    toUid: C,
    text: 'Secret with C',
    messageId: 'msg_cccccccccc',
  });

  await seedShare('share_ab_000001', A, B);
  await seedShare('share_ba_000001', B, A);
  await seedShare('share_ac_000001', A, C);

  const res = await call(A, {
    action: 'report',
    uid: B,
    reason: 'abuse',
    note: 'Rude message',
    reportId: 'rep_0000000001',
    block: true,
  });
  assert.strictEqual(res.status, 'open');

  // Report doc holds no free text (no note, no patient name, no message text).
  const repDoc = db.peek(`${REPORTS}/rep_0000000001`);
  assert.ok(repDoc);
  assert.strictEqual(repDoc.note, undefined);
  assert.strictEqual(repDoc.messageCount, 105);
  assert.strictEqual(repDoc.referralCount, 2);
  assert.strictEqual(repDoc.fileCount, 2);
  assert.ok(!JSON.stringify(repDoc).includes('Ravi Kumar'));
  assert.ok(!JSON.stringify(repDoc).includes('Rude message'));
  assert.ok(db.peek(`${BLOCKS}/${A}_${B}`), 'also blocked');

  assert.ok(repDoc.zipPath.startsWith(`${REPORT_ROOT}/rep_0000000001/`));
  const zipEntry = files.get(repDoc.zipPath);
  assert.ok(zipEntry);
  const zip = readZip(zipEntry.data);
  const names = [...zip.keys()].sort();
  console.log('    zip entries:', names);

  const chatJson = JSON.parse(zip.get('chat.json').toString('utf8'));
  assert.strictEqual(chatJson.messages.length, 105);
  assert.ok(!JSON.stringify(chatJson).includes('Secret with C'));

  const refAB = JSON.parse(zip.get('referrals/share_ab_000001/referral.json').toString('utf8'));
  assert.strictEqual(refAB.patient.name, 'Ravi Kumar');
  assert.strictEqual(zip.has('referrals/share_ba_000001/referral.json'), true);
  assert.strictEqual(zip.has('referrals/share_ac_000001/referral.json'), false);

  const manifest = JSON.parse(zip.get('manifest.json').toString('utf8'));
  assert.strictEqual(manifest.files.length, 2);
  const expectedHash = crypto.createHash('sha256').update(Buffer.from('fake-xray')).digest('hex');
  assert.strictEqual(manifest.files[0].sha256, expectedHash);
  assert.ok(zip.get('summary.txt').toString('utf8').includes('Rude message'));
});

test('duplicate reportId returns success; open duplicate refused; daily limit enforced; upload failure cleans up', async () => {
  seedDoctors();
  connectAccepted(A, B);
  connectAccepted(A, C);

  await call(A, {
    action: 'report', uid: B, reason: 'spam', note: '', reportId: 'rep_0000000001', block: false,
  });
  // Same reportId repeats cleanly.
  const retry = await call(A, {
    action: 'report', uid: B, reason: 'spam', note: '', reportId: 'rep_0000000001', block: false,
  });
  assert.strictEqual(retry.status, 'open');

  // New reportId while open report exists.
  await rejects('already-exists', call(A, {
    action: 'report', uid: B, reason: 'spam', note: '', reportId: 'rep_0000000002', block: false,
  }));

  // Upload failure leaves no doc and no zip.
  failNextUpload = true;
  let failed = false;
  try {
    await call(A, {
      action: 'report', uid: C, reason: 'other', note: '', reportId: 'rep_0000000003', block: false,
    });
  } catch (_) {
    failed = true;
  }
  assert.ok(failed);
  assert.strictEqual(db.peek(`${REPORTS}/rep_0000000003`), undefined);
  assert.ok(![...files.keys()].some(
    (p) => p.startsWith(`${REPORT_ROOT}/rep_0000000003/`)));

  // Daily limit (5/day): already spent 1 for rep_0000000001 + 1 for failed rep_0000000003 = 2.
  for (let i = 4; i <= 6; i++) {
    const target = `doc-${i}`;
    db.seed(`users/${target}`, {name: `Doc ${i}`});
    db.seed(`referrer_requests/${A}_${target}`, {fromUid: A, toUid: target, status: 'accepted'});
    await call(A, {
      action: 'report', uid: target, reason: 'other', note: '', reportId: `rep_000000000${i}`, block: false,
    });
  }
  db.seed('users/doc-7', {name: 'Doc 7'});
  db.seed(`referrer_requests/${A}_doc-7`, {fromUid: A, toUid: 'doc-7', status: 'accepted'});
  await rejects('resource-exhausted', call(A, {
    action: 'report', uid: 'doc-7', reason: 'other', note: '', reportId: 'rep_0000000007', block: false,
  }));
});

test('overlapping retries leave one report whose file is intact', async () => {
  seedDoctors();
  connectAccepted(A, B);
  const send = () => call(A, {
    action: 'report', uid: B, reason: 'spam', note: '', reportId: 'rep_0000000009', block: false,
  });
  await Promise.allSettled([send(), send()]);
  const doc = db.peek(`${REPORTS}/rep_0000000009`);
  assert.ok(doc);
  const kept = [...files.keys()].filter(
    (p) => p.startsWith(`${REPORT_ROOT}/rep_0000000009/`));
  assert.deepStrictEqual(kept, [doc.zipPath]);
  assert.strictEqual(
    crypto.createHash('sha256').update(files.get(doc.zipPath).data).digest('hex'),
    doc.zipSha256);
});

section('super admin reportDownload & reportResolve');

test('refused without Super Admin + 2FA claims; works with them', async () => {
  seedDoctors();
  connectAccepted(A, B);
  await call(A, {
    action: 'report', uid: B, reason: 'spam', note: '', reportId: 'rep_0000000001', block: false,
  });

  await rejects('permission-denied', call(A, {action: 'reportDownload', reportId: 'rep_0000000001'}));
  await rejects('permission-denied', call('sa', {action: 'reportDownload', reportId: 'rep_0000000001'}, {role: 'superAdmin'}));
  await rejects('permission-denied', call('sa', {action: 'reportResolve', reportId: 'rep_0000000001', outcome: 'valid'}));

  const saToken = {role: 'superAdmin', isTwoFAVerified: true, email: 'sa@svayatta.in',
    mfaAt: Math.floor(Date.now() / 1000), mfaExp: Math.floor(Date.now() / 1000) + 3600};
  db.seed('superAdminAllowlist/sa@svayatta.in', {note: 'test'});
  const {url} = await call('sa', {action: 'reportDownload', reportId: 'rep_0000000001'}, saToken);
  assert.ok(url.includes('report-rep_0000000001.zip'));

  const res = await call('sa', {
    action: 'reportResolve', reportId: 'rep_0000000001', outcome: 'valid', note: 'Confirmed',
  }, saToken);
  assert.strictEqual(res.status, 'valid');
  const doc = db.peek(`${REPORTS}/rep_0000000001`);
  assert.strictEqual(doc.status, 'valid');
  assert.strictEqual(doc.resolution, 'Confirmed');

  // Already resolved -> failed-precondition.
  await rejects('failed-precondition', call('sa', {
    action: 'reportResolve', reportId: 'rep_0000000001', outcome: 'dismissed',
  }, saToken));
});

(async () => {
  for (const t of queue) await t();
  console.log(`\n${passed} passed`);
})();
