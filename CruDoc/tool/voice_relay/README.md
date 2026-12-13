# CruDoc Voice Relay

Cloud Run WebSocket relay for phone voice streaming to Sarvam's realtime STT API (`saaras:v4`), using the same client protocol as `tool/voice_server/server.py` (port 8766) with Firebase ID token authentication.

## Deploy

```bash
gcloud run deploy voice-relay --source . --region asia-south1 --set-secrets SARVAM_API_KEY=SARVAM_API_KEY:latest --allow-unauthenticated --timeout 3600
```

Pass the deployed `wss://...` URL to mobile builds via `--dart-define=VOICE_RELAY_URL=wss://...`.

## Protocol

1. Client sends `{"type":"auth","token":"<Firebase ID token>"}` within 5 s (else closed with `4401`).
2. Client sends `{"hints":"...","mode":"dictation"|"","context":"..."}`.
3. Client streams binary 16 kHz mono PCM16 frames, then `{"event":"end"}`.
4. Relay streams `{"type":"partial","text":"..."}` and `{"type":"final","text":"...","ms":123}` (or `{"type":"error","message":"..."}`).

Sessions are capped at 60 s. One summary line (`uid` hash and audio seconds) is logged per session; audio and transcript text are never logged.
