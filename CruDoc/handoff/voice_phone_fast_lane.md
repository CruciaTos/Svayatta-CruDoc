# Phone voice: split mic → local fast lane + Sarvam accurate lane

Goal: on Android/iOS, holding the bar to talk opens screens and empty forms
within ~0.5 s of the phrase being spoken, with no false hits. Sarvam still
gives the accurate text (names, values) after release.

## Today (read first)
- `lib/features/voice/services/speech_engine.dart`: phones use
  `speech_to_text` (Google/Apple) in `_beginOnPhone` / `_listenOnPhone` /
  `_endOnPhone`. It owns the mic and only emits `source: 'accurate'`.
- PC already has two lanes: `source: 'fast'` → `VoiceController._onFastTranscript`
  (navigation + opening forms), `'accurate'` → `_onAccurateTranscript`
  (values, saving). `lib/features/voice/voice_controller.dart` ~line 270–700.
- Sarvam REST call to port: `tool/voice_server/server.py` `_sarvam()` (~line
  262) incl. the keyterm hints (~line 214). Secret already exists:
  `sarvamApiKeySecret` in `functions/src/scan-extract.ts`. Usage logging:
  `functions/src/api-usage.ts` / `ApiUsage.record(ApiService.sarvam, …)`.

## Design
One mic stream (`record` package, `startStream`, PCM16, 16 kHz, mono), teed:

1. **Fast lane (local, offline)**: sherpa-onnx `OnlineRecognizer`, model
   `sherpa-onnx-streaming-zipformer-en-20M-2023-02-17` int8 (encoder/decoder/
   joiner int8 + tokens.txt + bpe.vocab), `decodingMethod: modified_beam_search`,
   **hotwords** = every navigation/intent phrase (from `voice_navigation.dart`
   spots + `voice_command.dart` intent words), plain text with
   `modelingUnit: 'bpe'` + `bpeVocab` (verify the sherpa_onnx 1.13.8 Dart API
   field names; if runtime hotword encoding isn't available, generate a
   tokenized hotwords file with a small script in `tool/voice_kws/` and ship it).
   Runs in a **background isolate** (FFI decode must never run on the UI
   isolate). Feed 100 ms chunks; emit a partial whenever the text changes.
   Model bundled under `assets/voice/fast_en/` (add to pubspec; report the
   size). Load it once when voice is first used and keep it warm.
2. **Accurate lane (Sarvam), STREAMED AT THE SAME TIME as the fast lane**
   (user requirement: not after release). New Cloud Run WebSocket relay in
   `tool/voice_relay/` (Node + TypeScript, `ws`, `firebase-admin`, Dockerfile,
   README with the `gcloud run deploy` command using `--set-secrets
   SARVAM_API_KEY=SARVAM_API_KEY:latest`). It must speak **exactly the same
   client protocol** as the PC relay in `tool/voice_server/server.py`
   (port 8766), so the phone reuses `SpeechEngine._openStream` /
   `_streamedFinal` / the existing pump code with only a different URL.
   Auth: the client's first message is `{"type":"auth","token":<Firebase ID
   token>}`; the relay verifies it with firebase-admin before opening the
   Sarvam realtime socket (`wss://api.sarvam.ai/speech-to-text-realtime/ws`,
   same params/keyterms as server.py), closes unauthenticated sockets after
   5 s, caps a session at 60 s, and logs usage like `api-usage.ts`. Relay URL
   comes from a `--dart-define=VOICE_RELAY_URL=wss://…` (no hard-coded host).
   Phone: open the socket at hold start (pre-warm on first voice use if
   cheap), stream each mic chunk to it while also feeding the fast lane;
   Sarvam partials go out as `source: 'accurate'`, `isFinal: false`, the final
   on release as `isFinal: true`.
   **Fallback only** (relay unreachable / no URL / error mid-stream): keep the
   utterance PCM in memory and on release send it to a new callable
   `voiceTranscribe` (region/patterns like the other callables; App Check/auth
   like `scanExtract`) that wraps it as WAV, calls Sarvam saaras REST with
   `en-IN` + keyterms, logs usage, returns `{text}`. Max 30 s / ~1 MB.
   The engine emits it as `VoiceTranscript(isFinal: true, source: 'accurate')`.
   **Offline or error** → emit the fast lane's last text as the final instead.
   Live partials on the island keep coming from the fast lane.

## Confidence layer (new file `lib/features/voice/domain/fast_intent_gate.dart`)
Pure Dart, no Flutter imports, < 1 ms per call.

**Stage 1: intent first (what the user wants to do).** Before any target
match, classify the utterance-so-far into one intent class, with a
confidence:
- `navigate`: a nav verb ("go to", "open", "show", "take me to") or a bare
  screen name as the whole utterance.
- `openForm`: an action word + form object ("add patient", "new
  appointment", "create invoice") with **no** patient name or values yet.
- `act`: an intent from `VoiceCommand` that needs a patient or values
  ("schedule Rahul tomorrow", "Rahul paid 500", "mark done").
- `question`: "how many / what / who / when / is there / any …"
  (`VoiceQuestion`).
- `notCommand`: the keyword appears mid-sentence with no command shape
  (dictation, talking to the patient).
Signals: the leading verb class, where the keyword sits (start of utterance vs
buried mid-sentence), whether a person name, number, date or time is present
(reuse `VoiceCommand.parse` / `name_matcher.dart`), and **screen context
priors**: the same word means different things on different screens. On a
patient's page, "payment" means record a payment for this patient (`act`).
On Home it means the revenue screen (`navigate`). "Schedule" followed by a
name or time is `act` (book), not the Schedule screen. Put the priors in one
small table keyed by the current tab/screen.

**Anchor = screen/place name, not the verb (multilingual rule).** Users
mix languages: the screen and place names (33 tabs, 26 places, see
`_synonyms` and the `VoiceSpot` list) stay English in every language, but
the verbs change ("schedule kholo", "inventory dikhao", "patients ughad",
"open karo settings"). So:
- The **screen/place noun is the main evidence** (≈70% of the score). A
  clean noun match by itself can reach `act` when it is the whole utterance,
  or the utterance is noun + any short verb-like word (≤ 2 words) before
  **or after** it. Hindi and Marathi put the verb last.
- The verb only adds confidence (≈ +0.1). An unknown word next to the noun
  must not lower the score. The local English model will mangle Hindi or
  Marathi verbs, and that's fine.
- Command shape for `notCommand` detection: the noun at the **start or
  the end** of a short utterance is a command. The noun buried in a long
  sentence (> 5 words around it) is not.
- **USER DECISION (latest, overrides the earlier multilingual lists):** the
  fast lane is keyword-only: screen/place name heard → navigate instantly.
  No multilingual verb, action or question lists. Sarvam understands 29
  Indian languages and handles full meaning and intent on its final. Keep
  `voice_lexicon.dart` small: the English nav/action/question words already
  in `voice_navigation.dart` (`_navVerbs`, `_actionWords`) plus the few
  English guards. There is NO `voice_lexicon_data.dart`; don't create one.
- The fast lane's only intent checks are the English ones the local model
  can actually hear: a person name, number, date or time in the text → wait
  for Sarvam; a question word (how many/what/who/when) → wait; the noun
  buried in a long sentence → ignore. Everything else with a clean
  screen/place-name match → navigate now.
- Sarvam lane: keep `en-IN` as in server.py, or `unknown` if that gives
  better code-mixed output. Its final runs through the existing parser and
  `closestMeaning`, and can correct the fast lane.

**More phrases (expand `voice_navigation.dart`).** Every tab and place should
have at least 6 phrases: singular and plural forms, short forms, common
Indian clinic words, and everyday Hindi/Marathi nouns where doctors really
use them. Examples to add, where the tab or place exists:
- Home/dashboard: home, today, main, dashboard, aaj ka, overview
- Schedule: schedule, appointments, appointment book, calendar, diary,
  bookings, OPD list, slots
- Queue/waiting: queue, waiting, waiting room, token, tokens, line
- Patients: patients, patient list, mareez, marij, rugna, records, case
  papers
- Inventory: inventory, stock, stocks, materials, supplies, medicines,
  dawai, dawaiyan, aushadh, store
- Revenue: revenue, accounts, hisaab, hisab, money, collection, earnings,
  payments, billing, bills, invoices
- Campaigns: campaigns, messages, whatsapp, reminders, broadcast
- Scribe: scribe, notes, dictation, consultation notes
- Settings: settings, setting, preferences, setup
- Places: low stock → kam stock, khatam hone wala; expiring → expiry,
  expire hone wale; balance → baaki, udhaar, dues, pending payments;
  orders → order, purchase; vendors → suppliers, dealers, distributor
Don't add one-syllable or very common English words (e.g. "line" alone,
"main" alone) as **standalone** triggers. They count only next to a nav
verb, to avoid false hits. Mark these in the lexicon as `needsVerb: true`.

**Stage 2: target match inside that intent.** Only `navigate` and `openForm`
look up spots/tabs. `act`, `question` and `notCommand` never trigger the fast
lane; they wait for the Sarvam final (the island can show the live text).
Tie-breaker only: a small local count of which targets this user opens most
(SharedPreferences), max +0.05.

Input to the gate: partial text, how many
consecutive partials showed the same resolved target, the current visible
spots/tab. Output: `act | suggest | ignore` + target.
- Score = intent confidence × match (exact phrase 1.0 · all words within edit distance 1 → 0.8 ·
  loose/partial 0.5) × context (target reachable on this screen 1.0, else 0.7)
  × stability (same target in ≥ 2 consecutive partials or at endpoint 1.0,
  once 0.8).
- `act` ≥ 0.85 · `suggest` 0.6–0.85 (island shows the guess, e.g. "Schedule?",
  and the Sarvam final decides) · `ignore` < 0.6.
- Single-word phrases need exact match **and** stability to `act`. Phrases
  that are a prefix of a longer known phrase wait one extra partial.
- The fast lane may only **navigate** or **open an empty form**. Saving,
  deleting, sending, confirming, switching patient, or anything with a
  patient name always waits for the Sarvam final (keep the existing rule in
  `_onFastTranscript`).
- If the Sarvam final resolves to a different navigation target than the one
  the fast lane took, follow Sarvam and `debugPrint('[FastGate] miss …')`.
- Wire it in `_onFastTranscript` before any navigation/open; keep the PC
  fast lane working (gate applies to both).

## Rules
- Remove the phone `speech_to_text` path from the hold flow (keep the package
  only if something else still uses it; otherwise remove the dependency).
  Mic permission prompt on first use stays the same.
- Keep hold/tap-to-stop behaviour, island glow and level meter (`level.value`
  from the PCM RMS).
- Don't change UI styling. Follow `.claude/rules/crudoc-ui.md`.
- Pure-Dart unit test for `fast_intent_gate.dart` only (a handful of cases,
  incl. false-positive cases: "schedule" said inside a longer sentence that
  isn't a command, "patients" vs "patient Rahul", "schedule Rahul tomorrow"
  must NOT navigate to Schedule, "payment" on a patient page vs Home,
  "how many appointments today" is a question, not navigation,
  "inventory dikhao" / "schedule kholo" / "patients ughad" navigate because
  of the noun alone (the unknown verb doesn't lower the score), "line" alone
  does nothing, "Rahul appointment schedule karo" waits (name present)).
- Don't deploy functions, don't install on the phone, don't commit.
- At the end: `flutter analyze` on touched files, `npm run build` in
  `functions/`, run the new test. Report: files changed, model size, any API
  name differences, anything skipped.
