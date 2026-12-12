/**
 * Tests for scanExtract's session-note reading (kind "session_note"), with a
 * stand-in for Sarvam and for Firestore. Nothing leaves this machine.
 *
 * Run with:  npm run build && node test/session-note-scan.test.js
 */
const assert = require('node:assert/strict');
const {describe, it, beforeEach, afterEach} = require('node:test');
const {NestedFakeDb, installNestedFake} = require('./fake-firestore-nested');

const {
  handleScanExtract,
  cleanSessionNote,
  SESSION_NOTE_SCHEMA,
  SESSION_WRITEUP_SCHEMA,
  sessionNoteText,
  INDIC,
} = require('../lib/scan-extract');

const OWNER = 'doctor1';
const JPEG = Buffer.from([0xff, 0xd8, 0xff, 0xe0, 1, 2, 3, 4]);
const NOW = Date.parse('2026-12-10T06:00:00Z');

const FACTS = {
  visit_date: '10/12/26',
  vitals: {
    blood_pressure: '138/88',
    heart_rate: '96/min',
    temperature: '100.4 F',
    spo2: null,
    respiratory_rate: '',
    weight: '72 kg',
  },
  other_vitals: ['BP - 138/88', 'Pain score: 6/10'],
  complaints: ['fever for 3 days', ' ', 'no vomiting', 7],
  examination: ['throat congested'],
  diagnosis: ['? viral fever'],
  medicines: ['Tab PCM 650 1-0-1 x 3d'],
  tests: ['CBC'],
  advice: ['plenty of fluids'],
  follow_up: 'after 3 days',
  page_text: 'c/o fever x 3d',
  extra: 'must not come back',
};

const WRITEUP = {
  note: '• Patient has fever for 3 days.\n• Patient has no vomiting.',
  summary: 'The patient complains of fever for three days.',
};

const reply = (status, body) => new Response(JSON.stringify(body), {
  status,
  headers: {'Content-Type': 'application/json'},
});

/** Marathi as Sarvam Translate would turn it into English. */
const ENGLISH = {
  'घसा लाल, छाती साफ': 'Red throat, clear chest',
  'भरपूर पाणी प्या': 'Drink plenty of water',
  '३ दिवसांनी परत या': 'Come back after 3 days',
};

const MARATHI_FACTS = {
  ...FACTS,
  examination: ['घसा लाल, छाती साफ'],
  advice: ['भरपूर पाणी प्या'],
  follow_up: '३ दिवसांनी परत या',
};

/** The write-up of the English text document. */
const TEXT_WRITEUP = {note: '• Patient has fever for 3 days.\n• Throat is red.', summary: null};

/**
 * Sarvam, answering each job by the schema and file it was sent.
 * [facts] and [writeUp] answer the photo; [translate] maps text to English
 * (a missing entry fails); [textWriteUp] answers the text document.
 */
function sarvam({
  failWriteUp = false,
  failFacts = false,
  facts = FACTS,
  writeUp = WRITEUP,
  textWriteUp = TEXT_WRITEUP,
  translate = ENGLISH,
} = {}) {
  const jobs = new Map();
  const submitted = [];
  const translated = [];
  let clock = NOW;
  let next = 0;
  return {
    submitted,
    translated,
    deps: {
      apiKey: () => 'test-key-not-real',
      now: () => clock,
      sleep: async (ms) => {
        clock += ms;
      },
      fetch: async (url, init = {}) => {
        if (url === 'https://api.sarvam.ai/translate') {
          const body = JSON.parse(init.body);
          translated.push(body);
          assert.equal(body.source_language_code, 'auto');
          assert.equal(body.target_language_code, 'en-IN');
          const en = translate[body.input];
          if (!en) return reply(500, {});
          return reply(200, {translated_text: en, source_language_code: 'mr-IN'});
        }
        if (url.endsWith('/job/extract')) {
          const schema = JSON.parse(init.body.get('schema'));
          const file = init.body.get('file');
          const isWriteUp = 'summary' in schema.properties;
          const text = file.type === 'text/plain';
          submitted.push({writeUp: isWriteUp, text, key: init.headers['Idempotency-Key'],
            body: text ? await file.text() : null});
          if ((isWriteUp && !text && failWriteUp) || (!isWriteUp && failFacts)) return reply(400, {});
          const id = `job-${++next}`;
          jobs.set(id, text ? textWriteUp : isWriteUp ? writeUp : facts);
          return reply(201, {job_id: id, status: 'pending'});
        }
        const id = decodeURIComponent(url.split('/job/')[1].split('/')[0]);
        if (url.endsWith('/status')) return reply(200, {status: 'completed'});
        if (url.endsWith('/results')) return reply(200, {result: jobs.get(id)});
        throw new Error(`unexpected url ${url}`);
      },
    },
  };
}

const request = (data = {}, uid = OWNER) => ({
  auth: uid ? {uid, token: {}} : undefined,
  data: {clinicId: OWNER, imageBase64: JPEG.toString('base64'), kind: 'session_note', ...data},
});

let db;
const originals = {};

beforeEach(() => {
  db = new NestedFakeDb();
  installNestedFake(db);
  db.seed(`users/${OWNER}`, {enabledModules: ['patients', 'ai_assistant']});
  db.seed(`scan_credits/${OWNER}`, {balance: 50, purchased: 50, used: 0});
  for (const level of ['log', 'warn', 'error', 'info']) {
    originals[level] = console[level];
    console[level] = () => {};
  }
});

afterEach(() => {
  Object.assign(console, originals);
});

const balance = () => db.peek(`scan_credits/${OWNER}`).balance;
const ledger = () => db.all('scan_credit_ledger');

describe('session note scan', () => {
  it('reads the facts and the write-up as two Sarvam jobs', async () => {
    const s = sarvam();
    const r = await handleScanExtract(request(), s.deps);
    assert.equal(s.submitted.length, 2);
    assert.deepEqual(s.submitted.map((j) => j.writeUp).sort(), [false, true]);
    // Each schema is its own job to Sarvam, so neither answers for the other.
    assert.notEqual(s.submitted[0].key, s.submitted[1].key);
    // Two Sarvam jobs, but one page: one credit.
    assert.equal(balance(), 49);
    assert.deepEqual(ledger().map((l) => [l.reason, l.delta, l.feature]), [['use', -1, 'session_note_scan']]);
    assert.equal(r.kind, 'session_note');
    assert.equal(r.visit_date, '10/12/26');
    assert.deepEqual(r.vitals, [
      {name: 'Blood pressure', value: '138/88'},
      {name: 'Heart rate', value: '96/min'},
      {name: 'Temperature', value: '100.4 F'},
      {name: 'Weight', value: '72 kg'},
      // "BP - 138/88" repeats the blood pressure and is left out.
      {name: 'Pain score', value: '6/10'},
    ]);
    assert.deepEqual(r.complaints, ['Fever for 3 days', 'No vomiting', '7']);
    assert.deepEqual(r.diagnosis, ['? viral fever']);
    assert.equal(r.follow_up, 'After 3 days');
    assert.equal(r.note, WRITEUP.note);
    assert.equal(r.explanation, WRITEUP.summary);
    assert.equal(r.extra, undefined);
  });

  it('still answers when the explanation failed, writing it from the facts', async () => {
    const r = await handleScanExtract(request(), sarvam({failWriteUp: true}).deps);
    assert.equal(r.medicines[0], 'Tab PCM 650 1-0-1 x 3d');
    assert.equal(r.explanation, 'Patient has fever for 3 days. Throat is red.');
  });

  it('answers without an explanation when none could be written', async () => {
    const r = await handleScanExtract(request(),
      sarvam({failWriteUp: true, textWriteUp: {note: null, summary: null}}).deps);
    assert.equal(r.explanation, '');
    assert.equal(r.medicines[0], 'Tab PCM 650 1-0-1 x 3d');
  });

  it('fails when the facts could not be read, and gives the credit back', async () => {
    await assert.rejects(
      handleScanExtract(request(), sarvam({failFacts: true}).deps),
      (err) => err.code === 'invalid-argument',
    );
    assert.equal(balance(), 50);
    assert.deepEqual(ledger().map((l) => l.reason).sort(), ['refund', 'use']);
  });

  it('a repeat of the same requestId and photo is free; another photo or no requestId is charged; 4th repeat is charged', async () => {
    const other = Buffer.from([0xff, 0xd8, 0xff, 0xe0, 9, 9, 9, 9]).toString('base64');
    await handleScanExtract(request({requestId: 'n1'}), sarvam().deps);
    await handleScanExtract(request({requestId: 'n1'}), sarvam().deps);
    assert.equal(balance(), 49);
    await handleScanExtract(request({requestId: 'n1', imageBase64: other}), sarvam().deps);
    assert.equal(balance(), 48);
    await handleScanExtract(request(), sarvam().deps);
    await handleScanExtract(request(), sarvam().deps);
    assert.equal(balance(), 46);
    // Already repeated once; two more are free, the third repeat after that is charged.
    await handleScanExtract(request({requestId: 'n1'}), sarvam().deps);
    await handleScanExtract(request({requestId: 'n1'}), sarvam().deps);
    assert.equal(balance(), 46);
    await handleScanExtract(request({requestId: 'n1'}), sarvam().deps);
    assert.equal(balance(), 45);
  });

  it('keeps the credit when only the explanation failed', async () => {
    await handleScanExtract(request(), sarvam({failWriteUp: true}).deps);
    assert.equal(balance(), 49);
  });

  it('charges a third job (the text write-up) nothing more', async () => {
    await handleScanExtract(request(),
      sarvam({facts: MARATHI_FACTS, writeUp: {note: null, summary: null}}).deps);
    assert.equal(balance(), 49);
  });

  it('refuses an unknown kind', async () => {
    await assert.rejects(
      handleScanExtract(request({kind: 'bill'}), sarvam().deps),
      (err) => err.code === 'invalid-argument',
    );
  });

  it('needs clinical edit permission like every Sarvam reading', async () => {
    await assert.rejects(
      handleScanExtract(request({}, 'stranger'), sarvam().deps),
      (err) => err.code === 'permission-denied',
    );
  });

  it('the page reading keeps its original job key', async () => {
    const s = sarvam();
    await handleScanExtract(request({kind: undefined}), s.deps).catch(() => {});
    const {createHash} = require('crypto');
    const original = createHash('sha256').update(OWNER).update(JPEG).digest('hex');
    assert.equal(s.submitted[0].key, original);
  });

  it('cleans anything Sarvam sends back', () => {
    const r = cleanSessionNote({vitals: 'nonsense', complaints: 'not a list'}, 'nope');
    assert.deepEqual(r.vitals, []);
    assert.deepEqual(r.complaints, []);
    assert.equal(r.explanation, '');
    assert.throws(() => cleanSessionNote(null, null));
  });

  it('an English note needs no translation', async () => {
    const s = sarvam();
    const r = await handleScanExtract(request(), s.deps);
    assert.equal(s.translated.length, 0);
    assert.deepEqual(r.translated_from, []);
    assert.equal(r.translation_incomplete, false);
  });

  it('translates what is still in Marathi, and writes the explanation from the English', async () => {
    // Sarvam writes no explanation for a page not in English.
    const s = sarvam({facts: MARATHI_FACTS, writeUp: {note: null, summary: null}});
    const r = await handleScanExtract(request(), s.deps);
    assert.deepEqual(r.examination, ['Red throat, clear chest']);
    assert.deepEqual(r.advice, ['Drink plenty of water']);
    assert.equal(r.follow_up, 'Come back after 3 days');
    assert.deepEqual(r.translated_from, ['mr-IN']);
    assert.equal(r.translation_incomplete, false);
    // A third job: the write-up of the English facts as a text document.
    const text = s.submitted.find((j) => j.text);
    assert.ok(text, 'a text write-up was asked for');
    assert.match(text.body, /Examination: Red throat, clear chest\./);
    assert.ok(!INDIC.test(text.body));
    assert.equal(r.explanation, 'Patient has fever for 3 days. Throat is red.');
  });

  it('keeps a line Sarvam could not translate, and says so', async () => {
    const r = await handleScanExtract(request(),
      sarvam({facts: MARATHI_FACTS, translate: {'भरपूर पाणी प्या': 'Drink plenty of water'}}).deps);
    assert.deepEqual(r.advice, ['Drink plenty of water']);
    assert.deepEqual(r.examination, ['घसा लाल, छाती साफ']);
    assert.equal(r.translation_incomplete, true);
  });

  it('an explanation not in English is translated, not written again', async () => {
    const s = sarvam({
      writeUp: {note: '', summary: 'घसा लाल, छाती साफ'},
    });
    const r = await handleScanExtract(request(), s.deps);
    assert.equal(r.explanation, 'Red throat, clear chest');
    assert.ok(!s.submitted.some((j) => j.text));
  });

  it('the English facts read as a plain document', () => {
    const n = cleanSessionNote(FACTS, null);
    const text = sessionNoteText(n);
    assert.match(text, /^Session note, 10\/12\/26\n/);
    assert.match(text, /Vitals: Blood pressure 138\/88\. Heart rate 96\/min\./);
    assert.match(text, /Medicines: Tab PCM 650 1-0-1 x 3d\./);
  });

  it('spots Indian scripts', () => {
    assert.ok(INDIC.test('घसा लाल'));
    assert.ok(INDIC.test('காய்ச்சல்'));
    assert.ok(!INDIC.test('Fever 3 days, BP 120/80'));
  });

  it('asks for prose only beside a note field', () => {
    assert.deepEqual(Object.keys(SESSION_WRITEUP_SCHEMA.properties), ['note', 'summary']);
    assert.ok(!('summary' in SESSION_NOTE_SCHEMA.properties));
  });
});
