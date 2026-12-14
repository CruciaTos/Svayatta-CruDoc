/**
 * Unit tests for pure helpers in src/gateway-secrets.ts.
 *
 * Run with:  npm run build && node test/gateway-secrets.test.js
 */
const assert = require('assert');
const {
  GATEWAY_SECRET_NAMES,
  LEGACY_KEY_MAP,
  validateSecretName,
  validateSecretValue,
  extractLegacyKeys,
} = require('../lib/gateway-secrets');

// --- Secret name allowlist ---
assert.strictEqual(GATEWAY_SECRET_NAMES.length, 22);
assert.ok(!GATEWAY_SECRET_NAMES.includes('PLACES_API_KEY'));

for (const name of GATEWAY_SECRET_NAMES) {
  assert.strictEqual(validateSecretName(name), name);
}

for (const badName of [
  'PLACES_API_KEY',
  'GOOGLE_MAPS_API_KEY',
  '',
  'GEMINI_API_KEY ',
  'gemini_api_key',
  'UNKNOWN_SECRET',
  null,
  undefined,
  123,
]) {
  assert.throws(
    () => validateSecretName(badName),
    (err) => err && err.code === 'invalid-argument',
    `expected invalid-argument for name ${JSON.stringify(badName)}`,
  );
}

// --- Secret value validation ---
assert.strictEqual(validateSecretValue('  sk-test-123  '), 'sk-test-123');
assert.strictEqual(validateSecretValue('a'.repeat(4096)), 'a'.repeat(4096));
assert.strictEqual(validateSecretValue('  line-ok\n  '), 'line-ok');

for (const badValue of [
  '',
  '   ',
  '\n\t ',
  'a'.repeat(4097),
  'first\nsecond',
  'first\rsecond',
  'first\r\nsecond',
  null,
  undefined,
  42,
  {},
]) {
  assert.throws(
    () => validateSecretValue(badValue),
    (err) => err && err.code === 'invalid-argument',
    'expected invalid-argument for invalid secret value',
  );
}

// --- Legacy key mapping ---
assert.deepStrictEqual(LEGACY_KEY_MAP, {
  chatbotGeminiApiKey: 'GEMINI_API_KEY',
  sarvamApiKey: 'SARVAM_API_KEY',
  whatsappAccessToken: 'WHATSAPP_ACCESS_TOKEN',
  whatsappVerifyToken: 'WHATSAPP_WEBHOOK_VERIFY_TOKEN',
  voiceBotApiKey: 'VOICE_BOT_API_KEY',
});

assert.deepStrictEqual(
  extractLegacyKeys({
    chatbotGeminiApiKey: '  gem-key  ',
    sarvamApiKey: '',
    whatsappAccessToken: '   ',
    whatsappVerifyToken: 'wa-verify',
    voiceBotApiKey: null,
    googleMapsApiKey: 'maps-key-stays',
    someOtherField: 'untouched',
  }),
  [
    {
      docField: 'chatbotGeminiApiKey',
      secretName: 'GEMINI_API_KEY',
      value: 'gem-key',
    },
    {
      docField: 'whatsappVerifyToken',
      secretName: 'WHATSAPP_WEBHOOK_VERIFY_TOKEN',
      value: 'wa-verify',
    },
  ],
);

assert.deepStrictEqual(
  extractLegacyKeys({googleMapsApiKey: 'maps-only', extra: true}),
  [],
);

assert.throws(
  () => extractLegacyKeys({sarvamApiKey: 'bad\nvalue'}),
  (err) => err && err.code === 'invalid-argument',
);

console.log('gateway-secrets tests passed');
