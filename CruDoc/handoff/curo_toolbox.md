# Curo toolbox: server Curo calls the phone's tools, for every app action

User decision (2026-12-13): Curo chat stays on the server
(`voice-receptionist/app/curo`, LangGraph + Gemini, AI sees only redacted
tokens). When the model wants an app action, the **phone runs the tool** from
the on-device toolbox (`lib/features/ai_tools`) and sends the result back. The
server redacts it before the model sees it. Voice keeps using the same
toolbox through `VoiceAiBridge`, unchanged.

## Part A: bridge (server + Curo client). Worker A
Files: `voice-receptionist/app/curo/*`, `lib/features/curo/**`,
`lib/features/ai_tools/core/*`. Don't touch `lib/features/voice/**` or
`lib/features/ai_tools/tools/*`.

1. **Manifest.** Add `AiTool.toManifest()` → `{name, description,
   parameters: <JSON schema>, risk: read|write|confirm}`, and
   `AiToolRegistry.manifestFor(context)`. Include only tools the signed-in
   person's clinic role may use (existing `ClinicPermission` checks) and the
   groups for the current screen plus `core`, the same filter the agent uses
   today. The Curo client sends the manifest with every `/api/curo/chat`
   request (`client_tools: [...]`, plus `screen: <current route/tab>`).
2. **Server.** In `graph.py`/`tools.py`/`service.py`: register the client
   tools as Gemini function declarations next to the server's own tools
   (server's own names win on a clash). When the model calls a client tool,
   use LangGraph `interrupt()` to pause the thread (the checkpointer already
   exists) and return `{conversation_id, reply: "", client_calls: [{call_id,
   name, args}]}`. Args must be **un-redacted** with the existing
   `Vault`/`Redactor` before they go to the phone, so the phone gets real ids.
   New route `POST /api/curo/conversations/{id}/tool_results` with
   `[{call_id, ok, result | error}]`. The server passes each result through
   `Redactor` (names, phones, emails → tokens; `PrivacyViolation` stays
   enforced) and resumes the graph. Max 8 client calls per turn. Unknown tool
   names are rejected. Validate the args against the manifest schema
   server-side. Keep `guardrails.py` screening as is.
3. **Phone loop.** `CuroController`: on `client_calls`, run each through
   `AiToolExecutor` (it already enforces permissions and risk):
   - `read` → run, send the result.
   - `write` → run, send the result, and show an **Undo** chip in the chat
     under that turn (`AiToolResult.undo`).
   - `confirm` → show a confirm card in the chat with the tool's
     `confirmText`. Confirm → run. Dismiss → send `{ok:false,
     error:"user declined"}`. Nothing confirm-level ever runs without the tap.
   - Tools that navigate (`open_screen`, `open_patient`, `open_file`) close or
     shrink the chat panel so the screen shows.
   Then post the results and continue until a text reply arrives. Show a quiet
   "Working…" line with the tool's friendly label while calls run (violet = AI
   content per `.claude/rules/crudoc-ui.md`; no new colours).
4. The existing book/cancel `CuroAction` flow keeps working (don't remove it),
   but if the same action exists as a phone tool, prefer the phone tool in the
   system prompt.
5. Tests: Python `pytest` for the interrupt → tool_results → resume loop
   (fake LLM, see existing tests in `voice-receptionist/tests`), incl. a
   redaction check that a patient name in a tool result never reaches the
   model input. Dart: none beyond analyze.

## Part B: fill the toolbox. Worker B
Files: new files in `lib/features/ai_tools/tools/` and `all_tools.dart` only.
Add new `AiToolGroup` values only by noting them in the report (Worker A owns
`core/`). Use existing groups where possible.

Goal: every user action in the app is reachable as a tool. Existing: 92 tools
(appointments, patients, queue, billing, dental, clinical, inventory, files,
messaging, tasks, team, core). Audit `lib/features/**` for user actions with no
tool, then add tools that call the **same repositories/providers the screens
use** (never duplicate business logic, never write to the DB directly). Likely
gaps, so check each one:
settings (clinic profile, letterhead, appearance/theme, notification prefs,
dental/radiology settings) · documents/PDF (create/send prescription PDF,
invoice PDF, certificates, letters) · referrals + referrer chat (send
referral, list, message a referrer) · team (invite by phone, change role,
remove) · campaigns (send/schedule a drafted campaign, confirm-level) ·
files (upload/attach a scanned file to a patient, rename, move, delete) ·
scan (start the document scanner) · perio/charting (open perio, chart
session) · physio (HEP, ROM, progress) · homeopathy (remedy, timeline) ·
reminders (WhatsApp/email reminder settings) · storage (usage, limit) ·
CruDoc ID (find a person by ID) · advisor suggestions (list, dismiss) ·
visits/sessions (start/end visit, add procedure) · inventory orders/vendors ·
expenses (record expense) · queue tokens.
Rules: risk levels as defined in `ai_tool.dart` (anything sending, money,
delete, prescription, sharing outside the clinic = `confirm`; data changes
with undo = `write`). Every write returns an undo when the repository allows
it. Descriptions: one short plain sentence, written for the model. Clinic
permissions on every tool. Report: the new tool list by file, the gaps you
couldn't cover and why, and the total tool count.

## Both
No deploy, no commit, no phone install. Finish with `flutter analyze` on the
touched files (A also runs pytest for the new test). Don't run concurrent
`flutter test` (sqlite3.dll crash). Leave unrelated uncommitted files alone.

## Every suggestion carries its buttons (user rule, 2026-12-13)
Whenever Curo suggests something to do, the same message shows a button for
it: do it (a tool call, keeping its risk level: `confirm` still asks) or open
the screen or file where it is done. Never a suggestion as text alone, and
never a one-tap button for money, delete, sending or prescriptions.
The advisor's rows already work this way
(`lib/features/advisor/domain/advisor_solutions.dart`).
