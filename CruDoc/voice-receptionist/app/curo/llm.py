"""
The Gemini calls Curo makes, behind a small interface so tests can script
the model and inspect exactly what would have been sent.

Gemini answers 503 "high demand" (and 429) in bursts, so each call tries
the configured model, then lighter fallbacks; only when all are busy does
Curo say it's unavailable (ModelUnavailable), rather than failing the turn
with a server error.
"""
import asyncio
import json
import os
import time
from typing import Any, Awaitable, Callable, Protocol, TypeVar

import httpx
from google import genai
from google.genai import errors, types

from app.core.logging import get_logger
from app.gateway import GatewayError, call_gateway, gateway_enabled

logger = get_logger(component="curo_llm")

FALLBACK_MODELS = ("gemini-3.5-flash-lite", "gemini-3.8-flash")
T = TypeVar("T")


class ModelUnavailable(Exception):
    """Every model was busy or failed; nothing was answered."""


class CuroModel(Protocol):
    async def generate(
        self, *, system: str, contents: list[types.Content], tools: list[types.Tool],
        effort: str = "deep",
    ) -> types.Content: ...

    async def classify(self, *, system: str, prompt: str, schema: types.Schema) -> dict[str, Any]: ...


def _retryable(exc: Exception) -> bool:
    # A slow model shows up as our own timeout, not as an error from Google.
    if isinstance(exc, (errors.ServerError, httpx.TimeoutException, asyncio.TimeoutError)):
        return True
    if isinstance(exc, GatewayError):
        return exc.retryable or exc.status in (408, 429, 500, 502, 503, 504)
    return isinstance(exc, errors.ClientError) and getattr(exc, "code", None) in (408, 429)


# A model that just failed is skipped for this long, so the next messages go
# straight to one that answers instead of waiting out the same timeout.
COOL_DOWN_SECONDS = 300
# Per call: the scope check must be quick; an answer may take longer.
CLASSIFY_TIMEOUT_MS = 8_000
# A model Google is struggling with tends to hang, then answer 504, at about
# 30 s; giving up at 15 s moves on to a fallback while the person is still
# waiting, inside the app's 60 s limit even after a cold start.
GENERATE_TIMEOUT_MS = 15_000
# Curo thinks before it answers or calls a tool (plan the steps, work out
# what the person means), like a careful assistant. Thinking tokens count
# against the output limit, so the limit leaves room for both.
THINKING_LEVEL = "medium"
MAX_OUTPUT_TOKENS = 8192
# The scope check is a one-word classification: the light model does it well
# and fast, so it goes first there.
CLASSIFY_MODEL = "gemini-3.5-flash-lite"
# Light turns (a greeting, one lookup, one simple action) go to a fast, cheap
# model that thinks briefly; everything else to the configured full model.
LIGHT_MODEL = os.environ.get("CURO_LIGHT_MODEL", "").strip() or "gemini-3.5-flash-lite"
LIGHT_THINKING_LEVEL = "low"


class GeminiModel:
    def __init__(self, api_key: str, model: str, fallbacks: tuple[str, ...] = FALLBACK_MODELS):
        self._api_key = api_key
        self._client = None if gateway_enabled() else self._build_client(api_key)
        self._models = [model, *(m for m in fallbacks if m != model)]
        self._cooling: dict[str, float] = {}

    @staticmethod
    def _build_client(api_key: str) -> genai.Client:
        return genai.Client(
            api_key=api_key,
            # One try per model: falling back to the next model is faster than
            # the SDK retrying a busy one.
            http_options=types.HttpOptions(retry_options=types.HttpRetryOptions(attempts=1)),
        )

    def _sdk_client(self) -> genai.Client:
        if self._client is None:
            self._client = self._build_client(self._api_key)
        return self._client

    def _order(self, prefer: str | None = None) -> list[str]:
        """Models not cooling down first, in preference order; cooling ones
        last, so if every model failed recently they are still tried."""
        models = [prefer, *(m for m in self._models if m != prefer)] if prefer else self._models
        now = time.monotonic()
        ready = [m for m in models if self._cooling.get(m, 0) <= now]
        return ready + [m for m in models if m not in ready]

    async def _first_available(self, call: Callable[[str], Awaitable[T]], prefer: str | None = None) -> T:
        for model in self._order(prefer):
            try:
                result = await call(model)
            except Exception as exc:  # noqa: BLE001 -- classified below
                if not _retryable(exc):
                    raise
                self._cooling[model] = time.monotonic() + COOL_DOWN_SECONDS
                logger.warning(
                    "curo_model_busy",
                    model=model,
                    status=getattr(exc, "code", None) or getattr(exc, "status", None),
                )
                continue
            self._cooling.pop(model, None)
            return result
        raise ModelUnavailable()

    async def generate(
        self, *, system: str, contents: list[types.Content], tools: list[types.Tool],
        effort: str = "deep",
    ) -> types.Content:
        light = effort == "light"
        thinking = LIGHT_THINKING_LEVEL if light else THINKING_LEVEL

        async def once(model: str) -> types.Content:
            if gateway_enabled():
                payload: dict[str, Any] = {
                    "model": model,
                    "contents": [
                        c.model_dump(mode="json", by_alias=True, exclude_none=True)
                        for c in contents
                    ],
                    "systemInstruction": {"parts": [{"text": system}]},
                    "generationConfig": {
                        "temperature": 0.2,
                        "maxOutputTokens": MAX_OUTPUT_TOKENS,
                        "thinkingConfig": {"thinkingLevel": thinking},
                    },
                    # Curo already redacts PII via privacy.Redactor.
                    "mask": {"off": True},
                }
                if tools:
                    payload["tools"] = [
                        t.model_dump(mode="json", by_alias=True, exclude_none=True)
                        for t in tools
                    ]
                data = await call_gateway(
                    "/v1/gemini/generate",
                    payload,
                    timeout=GENERATE_TIMEOUT_MS / 1000,
                )
                candidates = data.get("candidates") or []
                first = candidates[0] if candidates else None
                raw_content = first.get("content") if isinstance(first, dict) else None
                if not raw_content:
                    return types.Content(role="model", parts=[])
                return types.Content.model_validate(raw_content)

            response = await self._sdk_client().aio.models.generate_content(
                model=model,
                contents=contents,
                config=types.GenerateContentConfig(
                    system_instruction=system,
                    tools=tools,
                    temperature=0.2,
                    max_output_tokens=MAX_OUTPUT_TOKENS,
                    thinking_config=types.ThinkingConfig(thinking_level=thinking),
                    http_options=types.HttpOptions(timeout=GENERATE_TIMEOUT_MS),
                    # Curo runs every tool itself, through its own checks.
                    automatic_function_calling=types.AutomaticFunctionCallingConfig(disable=True),
                ),
            )
            candidate = (response.candidates or [None])[0]
            if candidate is None or candidate.content is None:
                return types.Content(role="model", parts=[])
            return candidate.content

        # Light turns try the fast model first; if it is busy the usual
        # order (full model, then fallbacks) takes over.
        return await self._first_available(once, prefer=LIGHT_MODEL if light else None)

    async def classify(self, *, system: str, prompt: str, schema: types.Schema) -> dict[str, Any]:
        async def once(model: str) -> dict[str, Any]:
            if gateway_enabled():
                payload: dict[str, Any] = {
                    "model": model,
                    "contents": [{"role": "user", "parts": [{"text": prompt}]}],
                    "systemInstruction": {"parts": [{"text": system}]},
                    "generationConfig": {
                        "temperature": 0,
                        "maxOutputTokens": 64,
                        "responseMimeType": "application/json",
                        "responseSchema": schema.model_dump(
                            mode="json", by_alias=True, exclude_none=True
                        ),
                    },
                    # Curo already redacts PII via privacy.Redactor.
                    "mask": {"off": True},
                }
                data = await call_gateway(
                    "/v1/gemini/generate",
                    payload,
                    timeout=CLASSIFY_TIMEOUT_MS / 1000,
                )
                candidates = data.get("candidates") or []
                first = candidates[0] if candidates else None
                raw_content = first.get("content") if isinstance(first, dict) else None
                parts = raw_content.get("parts") if isinstance(raw_content, dict) else []
                text = "".join(
                    p.get("text", "")
                    for p in (parts or [])
                    if isinstance(p, dict) and p.get("text") and not p.get("thought")
                )
                return json.loads(text or "{}")

            response = await self._sdk_client().aio.models.generate_content(
                model=model,
                contents=[types.Content(role="user", parts=[types.Part(text=prompt)])],
                config=types.GenerateContentConfig(
                    system_instruction=system,
                    temperature=0,
                    max_output_tokens=64,
                    http_options=types.HttpOptions(timeout=CLASSIFY_TIMEOUT_MS),
                    response_mime_type="application/json",
                    response_schema=schema,
                ),
            )
            return json.loads(response.text or "{}")

        return await self._first_available(once, prefer=CLASSIFY_MODEL)
