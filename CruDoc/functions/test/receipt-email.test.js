/**
 * The receipt email: does the PDF actually survive the trip?
 *
 * A receipt is the one message in CruDoc whose whole point is the
 * attachment. These pin the parts of the MIME build that silently lose it:
 *
 *  1. Before this, buildMime emitted a single text/plain part. Passing a PDF
 *     would have been accepted and dropped -- the patient gets a note about
 *     a receipt with no receipt on it.
 *
 *  2. A filename comes off the device, so it can carry a quote or a line
 *     break. Either one closes the header early and corrupts every header
 *     after it.
 *
 *  3. The boundary must not appear inside a part, and two receipts sent in
 *     the same millisecond must not share one.
 */
const assert = require('assert');
const {buildMime, isPlausibleEmail} = require('../lib/reminders/gmail');

let passed = 0;
let failed = 0;

async function test(name, fn) {
  try {
    await fn();
    passed += 1;
    console.log(`  ok  ${name}`);
  } catch (err) {
    failed += 1;
    console.error(`FAIL  ${name}\n      ${err.message}`);
  }
}

/** The decoded bytes of the first attachment part. */
function attachmentBytes(mime) {
  const parts = mime.split(/--=_crudoc_[0-9a-f]+/);
  const file = parts.find((p) => p.includes('Content-Disposition: attachment'));
  assert.ok(file, 'no attachment part found');
  const body = file.split('\r\n\r\n').slice(1).join('\r\n\r\n');
  return Buffer.from(body.replace(/\r\n/g, ''), 'base64');
}

const PDF = Buffer.from('%PDF-1.4\nreceipt bytes\n%%EOF\n', 'utf8');

const base = {
  to: 'patient@example.com',
  subject: 'Payment received by Parab Clinic',
  body: 'Hi Vinit,\n\nWe have received Rs. 22.',
  fromAddress: 'clinic@example.com',
};

(async () => {
  console.log('\nReceipt email\n');

  await test('with no attachment it stays a plain-text message', async () => {
    const mime = buildMime(base);
    assert.ok(mime.includes('Content-Type: text/plain; charset="UTF-8"'));
    assert.ok(!mime.includes('multipart/mixed'));
  });

  await test('the PDF arrives byte for byte', async () => {
    const mime = buildMime({
      ...base,
      attachments: [
        {filename: 'receipt-A1.pdf', mimeType: 'application/pdf', bytes: PDF},
      ],
    });
    assert.ok(mime.includes('multipart/mixed'), 'not multipart');
    assert.deepStrictEqual(attachmentBytes(mime), PDF);
  });

  await test('the note still comes before the file', async () => {
    const mime = buildMime({
      ...base,
      attachments: [
        {filename: 'receipt.pdf', mimeType: 'application/pdf', bytes: PDF},
      ],
    });
    assert.ok(
      mime.indexOf('text/plain') < mime.indexOf('Content-Disposition'),
      'the file part came first',
    );
  });

  await test('the filename is carried, and is on both headers', async () => {
    const mime = buildMime({
      ...base,
      attachments: [
        {filename: 'receipt-A1.pdf', mimeType: 'application/pdf', bytes: PDF},
      ],
    });
    assert.ok(mime.includes('name="receipt-A1.pdf"'));
    assert.ok(mime.includes('filename="receipt-A1.pdf"'));
  });

  await test('a quote or newline in the filename cannot break a header', async () => {
    const mime = buildMime({
      ...base,
      attachments: [{
        filename: 'ev"il\r\nBcc: attacker@example.com\r\n.pdf',
        mimeType: 'application/pdf',
        bytes: PDF,
      }],
    });
    // The danger is a NEW header line, not the words themselves: inside a
    // quoted filename "Bcc:" is just text. So assert no line begins one.
    const lines = mime.split('\r\n');
    assert.ok(
      !lines.some((line) => /^Bcc:/i.test(line)),
      'a header was injected',
    );
    const disposition = lines
      .find((line) => line.startsWith('Content-Disposition:'));
    assert.ok(disposition, 'no disposition header');
    assert.strictEqual(
      (disposition.match(/"/g) || []).length, 2,
      'the filename did not stay inside one quoted value',
    );
  });

  await test('a newline in the subject cannot inject a header', async () => {
    const mime = buildMime({
      ...base,
      subject: 'Paid\r\nBcc: attacker@example.com',
    });
    assert.ok(!mime.includes('Bcc:'));
  });

  await test('the message is closed off', async () => {
    const mime = buildMime({
      ...base,
      attachments: [
        {filename: 'receipt.pdf', mimeType: 'application/pdf', bytes: PDF},
      ],
    });
    const boundary = mime.match(/boundary="(=_crudoc_[0-9a-f]+)"/)[1];
    assert.ok(mime.includes(`--${boundary}--`), 'no closing boundary');
  });

  await test('two messages never share a boundary', async () => {
    const of = () => buildMime({
      ...base,
      attachments: [
        {filename: 'r.pdf', mimeType: 'application/pdf', bytes: PDF},
      ],
    }).match(/boundary="(=_crudoc_[0-9a-f]+)"/)[1];
    assert.notStrictEqual(of(), of());
  });

  await test('a blank filename falls back rather than emitting name=""', async () => {
    const mime = buildMime({
      ...base,
      attachments: [
        {filename: '   ', mimeType: 'application/pdf', bytes: PDF},
      ],
    });
    assert.ok(mime.includes('filename="attachment-1"'));
  });

  await test('addresses are still checked', async () => {
    assert.ok(isPlausibleEmail('patient@example.com'));
    assert.ok(!isPlausibleEmail('not-an-address'));
    assert.ok(!isPlausibleEmail(''));
    assert.ok(!isPlausibleEmail(null));
  });

  console.log(`\n${passed} passed, ${failed} failed\n`);
  process.exit(failed ? 1 : 0);
})();
