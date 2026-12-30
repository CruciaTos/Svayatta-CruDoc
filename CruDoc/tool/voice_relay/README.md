# CruDoc Voice Relay

Cloud Run WebSocket relay for phone voice streaming to Sarvam's realtime STT API (`saaras:v4`), using the same client protocol as `tool/voice_server/server.py` (port 8766) with Firebase ID token authentication.

## Deploy

```bash
gcloud run deploy voice-relay --source . --region asia-south1 --set-secrets SARVAM_API_KEY=SARVAM_API_KEY:latest --allow-unauthenticated --timeout 3600
```

The relay sleeps when unused, and the first command after a quiet spell then
waits for a cold start (over 30 s was seen on 2026-12-30). To keep one awake,
for a small monthly charge:

```bash
gcloud run services update voice-relay --region asia-south1 --min-instances 1
```

Pass the deployed `wss://...` URL to mobile builds via `--dart-define=VOICE_RELAY_URL=wss://...`.

## Forms

`POST /form` reads one spoken sentence into a form's fields with Sarvam's chat
model (`SARVAM_FORM_MODEL`, default `sarvam-105b-conversations`), using the same
key. Header `Authorization: Bearer <Firebase ID token>`, body
`{"system":"...","prompt":"...","maxTokens":1024}`, reply
`{"text":"{...}","inputTokens":1,"outputTokens":1}`. 48 KB and 30 sentences a
minute per person. Sentences and replies are never logged.

Deploy the relay before an app build that uses it: an older relay answers 404
and forms are then filled by the on-phone rules alone.

`npm ci && npm test` runs the tests.

## Protocol

1. Client sends `{"type":"auth","token":"<Firebase ID token>"}` within 5 s (else closed with `4401`).
2. Client sends `{"hints":"...","mode":"dictation"|"","context":"..."}`.
3. Client streams binary 16 kHz mono PCM16 frames, then `{"event":"end"}`.
4. Relay streams `{"type":"partial","text":"..."}` and `{"type":"final","text":"...","ms":123}` (or `{"type":"error","message":"..."}`).

Sessions are capped at 60 s. One summary line (`uid` hash and audio seconds) is logged per session; audio and transcript text are never logged.
