# Antigravity brief: instant phone voice + Curo can do every app action

Paste this whole file. It is the only brief for this job. Background specs
(read them when a task says so):
- `CruDoc/handoff/voice_phone_fast_lane.md`: voice design (where the two
  disagree, this brief wins)
- `CruDoc/handoff/curo_toolbox.md`: Curo bridge and toolbox design

## ▶ DO NOW
Part V is DONE and reviewed (GATE 1 passed). Do **C1 → C10**, then stop at
**GATE 2**. Some of Part C is half-done by an earlier worker that was cut
off: check `git diff` / `git status` on `lib/features/ai_tools`,
`lib/features/curo` and `voice-receptionist/app/curo` first, and continue from
there instead of redoing it. Don't touch `lib/features/advisor/**` (another
session is working there).

## Rules / How to work
- Work through every task in the DO NOW list without pausing. Run the checks
  once at the end of the section, not after each task. Run slow commands
  (`flutter analyze`, `pytest`, `npm run build`) in the background while you
  carry on.
- A task-level "STOP" means: skip that part, note it in your report, and
  carry on. Only **GATE** lines stop the run.
- Never `git commit`, deploy (`firebase deploy`, `gcloud run deploy`) or
  install on a phone. Claude and the user do those.
- Never run two `flutter test` processes at once (it crashes on
  sqlite3.dll).
- Leave these unrelated uncommitted files alone:
  `lib/features/dental/presentation/desktop/charting_records.dart`,
  `charting_screen.dart`, `lib/features/mobile/mobile_schedule.dart`,
  `handoff/antigravity_ios_emulator.md`, `test/tool/page_finder_bench/`.
- UI rules: `CruDoc/.claude/rules/crudoc-ui.md`. Design tokens only; violet
  only for AI content.
- Write the report at the end of a section as a short list: done, skipped
  (why), check results.

---

## Part V: phone voice (mostly built already)

What is **already written** (uncommitted, `flutter analyze` clean): phone
mic through the `record` package, a local sherpa-onnx fast lane
(`lib/features/voice/services/fast_lane.dart`, model in
`assets/voice/fast_en/`), the confidence gate
(`lib/features/voice/domain/fast_intent_gate.dart` + `voice_lexicon.dart`),
the gate test (`test/features/voice/fast_intent_gate_test.dart`), more
phrases in `voice_navigation.dart`, the fallback callable
`functions/src/voice-transcribe.ts`, `speech_to_text` removed. Missing: the
**live Sarvam stream on phones** (the user wants Sarvam to run *at the same
time* as the fast lane, not after release).

**V1. Check the gate wiring.** Open `lib/features/voice/voice_controller.dart`
and find `_onFastTranscript`. Confirm that `FastIntentGate` (or whatever
`fast_intent_gate.dart` exports) is called **before** any navigation or form
opening there, and that only these results can navigate on a fast
transcript: a navigate intent or an open-empty-form intent with score ≥ 0.85.
Check: if the wiring is missing or half-done, finish it using the "Confidence
layer" section of `voice_phone_fast_lane.md` (its "USER DECISION" bullet
wins: keyword-only fast lane, no multilingual word lists).

**V2. Check the fast lane runs off the UI isolate.** In `fast_lane.dart`,
the sherpa `OnlineRecognizer` must be created and decoded in a background
`Isolate` (chunks sent over a `SendPort`). If it runs on the main isolate,
move it. Check: no `sherpa.` call in a method that is called from the
widget tree.

**V3. Build the Cloud Run relay** in a new folder `CruDoc/tool/voice_relay/`:
- `package.json` (deps: `ws`, `firebase-admin`; dev: `typescript`,
  `@types/ws`, `@types/node`), `tsconfig.json`, `src/server.ts`,
  `Dockerfile` (node:20-slim, `npm ci`, `npm run build`, `node
  dist/server.js`, listens on `$PORT`), `README.md` with the deploy command:
  `gcloud run deploy voice-relay --source . --region asia-south1
  --set-secrets SARVAM_API_KEY=SARVAM_API_KEY:latest --allow-unauthenticated
  --timeout 3600`.
- Protocol: **copy exactly** what the PC relay in
  `CruDoc/tool/voice_server/server.py` does on port 8766 (read its WebSocket
  handler: the messages the app sends, the `partial` / final messages it
  sends back, and how it connects to
  `wss://api.sarvam.ai/speech-to-text-realtime/ws` with model, language and
  keyterms). The phone must be able to use the same Dart client code.
- One addition: the **first** client message must be
  `{"type":"auth","token":"<Firebase ID token>"}`. Verify it with
  `admin.auth().verifyIdToken`. If it doesn't arrive or is invalid within 5 s,
  close the socket with code 4401. Cap each session at 60 s. Log one line per
  session (uid hash, seconds of audio). Never log audio or text.
- Check: `npm run build` passes in `tool/voice_relay`.

**V4. Stream to the relay from the phone.** In `speech_engine.dart`, phones:
- Relay URL = `const String.fromEnvironment('VOICE_RELAY_URL')`. If it is
  empty, skip the relay and use the fallback callable after release (the code
  that's already there).
- At hold start, open the socket (reuse `_openStream`), send the auth message
  with `FirebaseAuth.instance.currentUser?.getIdToken()`, and then send **each
  mic chunk to both** the fast lane and the socket. Sarvam partials →
  `VoiceTranscript(isFinal: false, source: 'accurate')`. Final on release →
  `isFinal: true`.
- Socket fails at any point → fall back to the callable on release with the
  buffered PCM (already built). Never block the fast lane on the socket.
- Check: with no `VOICE_RELAY_URL`, behaviour is the same as now.

**V5. Run the checks** (once): `flutter analyze lib/features/voice
test/features/voice`, `flutter test test/features/voice/fast_intent_gate_test.dart`,
`npm run build` in `functions/` and in `tool/voice_relay/`.

**V6. Write the report** (see Rules).

**GATE 1: stop here. Claude reviews Part V.**

---

## Part C: Curo chat can do every app action (do after GATE 1)

Design: `curo_toolbox.md` Part A. Curo stays on the server
(`CruDoc/voice-receptionist/app/curo`, LangGraph + Gemini). The model only
ever sees redacted tokens. When it wants an app action, the **phone runs the
tool** from `lib/features/ai_tools` and sends the result back.

**C1. Tool manifest (Dart).** In `lib/features/ai_tools/core/ai_tool.dart`
add `Map<String, Object?> toManifest()` → `{name, description, parameters
(JSON schema built from the tool's existing parameter Schema), risk:
'read'|'write'|'confirm'}`. In `ai_tool_registry.dart` add
`manifestFor(...)`. Use the same role and screen-group filter the agent uses
today (see `ai_agent.dart` and `ai_tool_executor.dart`).

**C2. Send it.** `lib/features/curo/data/curo_client.dart`: the chat request
body gets `client_tools: [manifest…]` and `screen: <current tab/route
name>`. Add `CuroReply.clientCalls` (`[{call_id, name, args}]`) parsed from
`client_calls`. Add `sendToolResults(conversationId, results)` →
`POST /api/curo/conversations/{id}/tool_results`, body `{clinic_id, results:
[{call_id, ok, result?, error?}]}`, which returns a normal `CuroReply`.

**C3. Server: accept client tools.** `routes.py` `ChatIn` gets optional
`client_tools` and `screen`. `service.chat` passes them into `TurnDeps`
(new fields). `graph.agent` sends `TOOLS` + the client tools as Gemini
function declarations; on a name clash the server tool wins. Max 60 client
tools. Reject names that aren't `^[a-z_]{2,48}$`.

**C4. Server: pause for the phone.** In `graph.tools`: for each call whose
name is a client tool, don't run it on the server. Collect `{call_id: call.id,
name, args}`, where each string arg goes through `redactor.render()` (turns
tokens back into the real value) and marker ids like `[[patient:x]]` become
the bare id (use `tools._uid`). Then call LangGraph's
`interrupt({"client_calls": [...]})`. On resume the value is the results
list. Pass each result through `redactor.redact_data()` and append them as
`FunctionResponse`s exactly the way server tool results are added now.
Server-side tool calls in the same turn run as before. `service.chat`: when
`ainvoke` returns with an interrupt (`result.get("__interrupt__")`), return a
`ChatReply` with `reply=""` and `client_calls=[…]`. Count client calls per
turn; more than 8 → answer the rest with `{"skipped": true}`.

**C5. Server: resume.** New route `POST
/api/curo/conversations/{conversation_id}/tool_results` → new
`service.tool_results(user, clinic_id, conversation_id, results)`. Check that
the call_ids match the pending interrupt (else 409). Resume with
`self.graph.ainvoke(Command(resume=results), config, context=deps)`, building
`deps` exactly like `chat` does. Same timeout and logging. It can return
another `client_calls` (loop) or the final reply.

**C6. Phone loop.** `lib/features/curo/presentation/curo_controller.dart`: on
a reply with `clientCalls`, run each through `AiToolExecutor`:
- `read` → run it and collect the result.
- `write` → run it, collect the result, and add an **Undo** chip under that
  turn in `curo_chat_panel.dart` that calls `AiToolResult.undo`.
- `confirm` → show a confirm card in the chat (the tool's `confirmText`,
  Confirm + Dismiss). Confirm → run it. Dismiss → `{ok:false, error:"user
  declined"}`. Never run a confirm tool without the tap.
- After `open_screen` / `open_patient` / `open_file`, collapse the chat panel.
While calls run, show one quiet "Working… <tool label>" line. Then call
`sendToolResults` and handle the new reply the same way (loop).

**C7. Server test.** In `voice-receptionist/tests/test_curo.py` (copy the
fake-model setup already there), add tests for:
(a) chat → `client_calls` returned → `tool_results` → final reply;
(b) a tool result containing a patient name from the directory → the next
model request contains only the token, never the name (assert on what the
fake model received);
(c) unknown call_id → 409.

**C8. Fill the toolbox.** Already started: `expense_tools.dart`,
`file_admin_tools.dart`, `team_admin_tools.dart` in
`lib/features/ai_tools/tools/`. Finish them and register them in
`all_tools.dart`. Then add tools for the remaining gaps listed in
`curo_toolbox.md` Part B, one file per area, copying the style of
`patient_tools.dart`. Each tool calls the **same repository or provider the
screen uses**. If no repository method exists for an action, skip it and
list it in the report. Risk: anything that sends, deals with money, deletes,
prescribes or shares outside the clinic = `confirm`; changes with undo =
`write`.

**C9. Run the checks** (once): `flutter analyze lib/features/ai_tools
lib/features/curo`, `pytest tests/test_curo.py` in `voice-receptionist`.

**C10. Write the report**, including the new tool list (name + risk) and the
total tool count.

**GATE 2: stop. Claude reviews Part C.**
