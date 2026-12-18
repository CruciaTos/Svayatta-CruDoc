/**
 * Assigns, changes and releases AI receptionist numbers (`voice_lines/{aiNumber}`)
 * until Super Admin has a screen for it.
 *
 * One number, one clinic: each Sarvam number belongs to exactly one clinic
 * (the number is the document id), and each clinic has exactly one number.
 * The script refuses anything that would break either.
 *
 * Usage, from functions/ (needs `gcloud auth application-default login` once):
 *
 *   # every number and the clinic it belongs to
 *   node scripts/voice-line.js --project svayatta-crudoc-dev --list
 *
 *   # give a clinic its number
 *   node scripts/voice-line.js --project svayatta-crudoc-dev \
 *     --ai-number +918064261740 --clinic <clinic owner uid> \
 *     --published +919822011111 [--forwarding +919822022222,+919822033333] \
 *     [--doctors uid1,uid2] [--included-calls 20] [--name "Sharma Dental Clinic"] [--agent-id <sarvam app id>]
 *
 *   # change something on a number (pause, add a doctor's phone…)
 *   node scripts/voice-line.js --project svayatta-crudoc-dev --ai-number +918064261740 --status paused
 *   node scripts/voice-line.js --project svayatta-crudoc-dev --ai-number +918064261740 --show
 *
 *   # move a number to another clinic (starts over: new published number, test call)
 *   node scripts/voice-line.js --project svayatta-crudoc-dev --ai-number +918064261740 \
 *     --clinic <new clinic uid> --published <their number> --reassign
 *
 *   # take a number away from its clinic (callers then hear "not set up")
 *   node scripts/voice-line.js --project svayatta-crudoc-dev --ai-number +918064261740 --release
 *
 * --ai-number   the clinic's Sarvam number; also the `line_id` variable in its Sarvam agent copy
 * --clinic      the clinic id (the owner's uid in `users`)
 * --published   the main doctor's own number that patients call and that forwards to the AI
 * --forwarding  the clinic's other doctors' own numbers that also forward to it, comma separated
 *               (replaces the list; pass "" to clear)
 * --doctors     who the line books for; defaults to the clinic owner
 * --transfer-to where the AI hands a caller to a person (the receptionist's number). Must differ
 *               from --published, --forwarding and --ai-number, or the transfer would loop back to the AI.
 *               --clear-transfer removes it; the AI then takes a message instead.
 *
 * A new or reassigned line starts as pending_test; a test call from any of
 * its doctors' numbers makes it active (or pass --status active).
 */
const admin = require('firebase-admin');

function arg(name) {
  const i = process.argv.indexOf(`--${name}`);
  return i >= 0 ? process.argv[i + 1] : undefined;
}
const has = (name) => process.argv.includes(`--${name}`);

function digits(raw) {
  if (!raw) return null;
  let d = String(raw).replace(/\D/g, '').replace(/^0+/, '');
  if (d.length === 10) d = `91${d}`;
  return d.length === 12 && d.startsWith('91') ? d : null;
}

function fail(message) {
  console.error(message);
  process.exit(1);
}

/** The doctors' own numbers on a line: published first, then the others. */
function doctorNumbers(line) {
  return [line.publishedNumber, ...(line.forwardingNumbers || [])].filter(Boolean);
}

async function list(db) {
  const snap = await db.collection('voice_lines').get();
  if (snap.empty) {
    console.log('No AI numbers assigned yet.');
    return;
  }
  for (const doc of snap.docs.sort((a, b) => a.id.localeCompare(b.id))) {
    const d = doc.data();
    console.log([
      `+${doc.id}`,
      d.status || 'pending_test',
      `clinic ${d.doctorId}`,
      d.clinicName ? `"${d.clinicName}"` : '',
      `doctors' numbers: ${doctorNumbers(d).map((n) => `+${n}`).join(', ') || 'none'}`,
    ].filter(Boolean).join('  '));
  }
}

async function main() {
  const projectId = arg('project');
  if (!projectId) fail('Pass --project.');
  admin.initializeApp({projectId});
  const db = admin.firestore();

  if (has('list')) return list(db);

  const lineId = digits(arg('ai-number'));
  if (!lineId) fail('Pass --ai-number (an Indian number).');
  const ref = db.collection('voice_lines').doc(lineId);
  const snap = await ref.get();
  const existing = snap.data() || {};

  if (has('show')) {
    console.log(snap.exists ? {id: snap.id, ...existing} : `No line ${lineId}`);
    return;
  }

  if (has('release')) {
    if (!snap.exists) fail(`+${lineId} isn't assigned to any clinic.`);
    await ref.delete();
    console.log(`Released +${lineId} from clinic ${existing.doctorId}:`, existing);
    console.log('Calls to it now hear "this number is not set up". Its call history ' +
      'and usage stay with that clinic. Tell the clinic to turn off call forwarding.');
    return;
  }

  // ---- which clinic ----
  const askedClinic = arg('clinic');
  const moving = snap.exists && askedClinic && askedClinic !== existing.doctorId;
  if (moving && !has('reassign')) {
    fail(`+${lineId} belongs to clinic ${existing.doctorId}. To move it to ${askedClinic}, ` +
      'add --reassign (it starts over with a new test call), or --release it first.');
  }
  const clinicId = askedClinic || existing.doctorId;
  if (!clinicId) fail('A new line needs --clinic <clinic owner uid>.');

  const owner = await db.collection('users').doc(clinicId).get();
  if (!owner.exists) fail(`users/${clinicId} does not exist.`);
  const modules = (owner.data().enabledModules || []).map((m) => String(m).toLowerCase());
  if (!modules.includes('ai_agentic_calling')) {
    console.warn('WARNING: the clinic does not have the ai_agentic_calling module, so the AI ' +
      'will answer every call with the "not available" message. Enable it in Super Admin.');
  }

  // One number per clinic.
  const clinicLines = await db.collection('voice_lines').where('doctorId', '==', clinicId).get();
  const otherLine = clinicLines.docs.find((d) => d.id !== lineId);
  if (otherLine) {
    fail(`Clinic ${clinicId} already has AI number +${otherLine.id}; a clinic has one number. ` +
      `Change that one (--ai-number +${otherLine.id}), or --release it first.`);
  }

  // A moved number keeps nothing of its old clinic.
  const base = moving ? {} : existing;

  // ---- who it books for ----
  const doctorIds = arg('doctors') ?
    arg('doctors').split(',').map((s) => s.trim()).filter(Boolean) :
    (base.doctorIds || [clinicId]);
  for (const id of doctorIds) {
    const u = await db.collection('users').doc(id).get();
    if (!u.exists) fail(`Doctor users/${id} does not exist.`);
    if (id !== clinicId && (u.data().clinicId || id) !== clinicId) {
      fail(`Doctor ${id} is not in clinic ${clinicId}.`);
    }
  }

  // ---- the doctors' own numbers that forward here ----
  const published = arg('published') !== undefined ? digits(arg('published')) : base.publishedNumber;
  if (arg('published') && !published) fail('--published must be an Indian number.');
  if (moving && !published) fail('A reassigned number needs --published (the new clinic\'s number).');

  let forwarding = base.forwardingNumbers || [];
  if (arg('forwarding') !== undefined) {
    const raw = arg('forwarding').split(',').map((s) => s.trim()).filter(Boolean);
    forwarding = raw.map(digits);
    const bad = raw.filter((_, i) => !forwarding[i]);
    if (bad.length) fail(`--forwarding has numbers that aren't Indian numbers: ${bad.join(', ')}`);
  }
  forwarding = [...new Set(forwarding)].filter((n) => n !== published);

  // A doctor's phone forwards to one AI number only.
  const all = await db.collection('voice_lines').get();
  for (const n of [published, ...forwarding].filter(Boolean)) {
    const clash = all.docs.find((d) => d.id !== lineId && doctorNumbers(d.data()).includes(n));
    if (clash) fail(`+${n} already forwards to AI number +${clash.id} (clinic ${clash.data().doctorId}).`);
    if (n === lineId) fail(`+${n} is the AI number itself, not a doctor's phone.`);
  }

  // ---- transfer ----
  let transfer = existing.transferNumber || null;
  if (has('clear-transfer')) transfer = null;
  if (arg('transfer-to')) {
    transfer = digits(arg('transfer-to'));
    if (!transfer) fail('--transfer-to must be an Indian number.');
  }
  if (transfer && (transfer === lineId || transfer === published || forwarding.includes(transfer))) {
    fail(`--transfer-to +${transfer} is ${transfer === lineId ? 'the AI number' : "a doctor's number that forwards to the AI"}, ` +
      "so the call would loop. Use the receptionist's own number.");
  }

  // ---- status ----
  const status = arg('status') || (moving ? 'pending_test' : existing.status) || 'pending_test';
  if (!['pending_test', 'active', 'paused'].includes(status)) {
    fail('--status must be pending_test, active or paused.');
  }

  const update = {
    doctorId: clinicId,
    doctorIds,
    publishedNumber: published || null,
    forwardingNumbers: forwarding,
    transferNumber: transfer,
    status,
    updatedAt: admin.firestore.FieldValue.serverTimestamp(),
  };
  if (!snap.exists) update.createdAt = admin.firestore.FieldValue.serverTimestamp();
  if (moving) {
    update.reassignedAt = admin.firestore.FieldValue.serverTimestamp();
    update.previousClinicId = existing.doctorId;
    // Not the old clinic's: name, quota and verification start over.
    update.clinicName = admin.firestore.FieldValue.delete();
    update.includedCalls = admin.firestore.FieldValue.delete();
    update.verifiedAt = admin.firestore.FieldValue.delete();
  }
  if (arg('included-calls')) update.includedCalls = Number(arg('included-calls'));
  if (arg('name')) update.clinicName = arg('name');
  if (arg('agent-id')) update.sarvamAgentId = arg('agent-id');

  await ref.set(update, {merge: true});
  const saved = (await ref.get()).data();
  console.log(`Saved voice_lines/${lineId}:`, saved);
  if (!snap.exists || moving) {
    console.log(`\nNext: in Sarvam, set this number's agent copy's line_id to ${lineId}, then ` +
      `call +${lineId} from +${published || '<the doctor\'s number>'} to verify the line.`);
  }
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
