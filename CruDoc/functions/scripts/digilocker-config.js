/**
 * Saves our DigiLocker credentials and switches "Fill from DigiLocker" on or
 * off. Writes server_config/digilocker (server only) and
 * app_config/digilocker (the flag the app reads).
 *
 * Usage, from functions/ (needs `gcloud auth application-default login` once).
 * The client secret comes from the environment, so it stays out of the
 * command history:
 *
 *   # once approved
 *   DIGILOCKER_CLIENT_SECRET=... node scripts/digilocker-config.js \
 *     --project svayatta-crudoc-dev --client-id <id> \
 *     --redirect-uri https://asia-south1-svayatta-crudoc-dev.cloudfunctions.net/digilockerCallback \
 *     --on
 *
 *   node scripts/digilocker-config.js --project svayatta-crudoc-dev --off
 *   node scripts/digilocker-config.js --project svayatta-crudoc-dev --show
 *
 * --redirect-uri must be exactly the one registered in the partner portal.
 */
const admin = require('firebase-admin');

function arg(name) {
  const i = process.argv.indexOf(`--${name}`);
  return i >= 0 ? process.argv[i + 1] : undefined;
}
const has = (name) => process.argv.includes(`--${name}`);

function fail(message) {
  console.error(message);
  process.exit(1);
}

async function main() {
  const project = arg('project');
  if (!project) fail('--project is required.');
  if (has('on') && has('off')) fail('Pass --on or --off, not both.');
  admin.initializeApp({projectId: project});
  const db = admin.firestore();
  const secretRef = db.doc('server_config/digilocker');
  const flagRef = db.doc('app_config/digilocker');

  const changes = {};
  const clientId = arg('client-id');
  const redirectUri = arg('redirect-uri');
  const clientSecret = process.env.DIGILOCKER_CLIENT_SECRET;
  if (clientId) changes.clientId = clientId;
  if (redirectUri) {
    if (!redirectUri.startsWith('https://')) fail('--redirect-uri must be https.');
    changes.redirectUri = redirectUri;
  }
  if (clientSecret) changes.clientSecret = clientSecret;
  if (has('on')) changes.enabled = true;
  if (has('off')) changes.enabled = false;

  const saved = {...(await secretRef.get()).data(), ...changes};
  if (Object.keys(changes).length) {
    if (changes.enabled === true &&
        !(saved.clientId && saved.clientSecret && saved.redirectUri)) {
      fail('Can\'t switch on: client id, secret and redirect URI are all needed.');
    }
    const batch = db.batch();
    batch.set(secretRef, changes, {merge: true});
    if ('enabled' in changes) batch.set(flagRef, {enabled: changes.enabled});
    await batch.commit();
  } else if (!has('show')) {
    fail('Nothing to change. See the usage at the top of this file.');
  }

  console.log({
    enabled: saved.enabled === true,
    clientId: saved.clientId ?? null,
    redirectUri: saved.redirectUri ?? null,
    clientSecret: saved.clientSecret ? 'set' : 'missing',
    appFlag: (await flagRef.get()).data()?.enabled === true,
  });
}

main().catch((err) => fail(err.message));
