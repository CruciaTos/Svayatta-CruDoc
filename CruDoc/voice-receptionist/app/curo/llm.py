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


def _google_id_token(audience: str) -> str:
    """This service's Google-signed ID token for the gateway (metadata server
    on Cloud Run, or the local gcloud credentials)."""
    import google.auth.transport.requests
    import google.oauth2.id_token

    return google.oauth2.id_token.fetch_id_token(google.auth.transport.requests.Request(), audience)


# ID tokens last an hour; refresh well before.
GATEWAY_TOKEN_SECONDS = 50 * 60


class GeminiModel:
    def __init__(
        self,
        api_key: str,
        model: str,
        fallbacks: tuple[str, ...] = FALLBACK_MODELS,
        *,
        gateway_url: str = "",
        gateway_audience: str = "",
        token_source: Callable[[str], str] | None = None,
    ):
        # One try per model: falling back to the next model is faster than the
        # SDK retrying a busy one.
        retry = types.HttpRetryOptions(attempts=1)
        self._gateway = gateway_url.rstrip("/")
        if self._gateway:
            # Through the Svayatta API gateway: Google's own REST shape on its
            # native route. The gateway holds the Gemini key; the SDK's key
            # header is ignored there, so this placeholder never reaches Google.
            self._client = genai.Client(
                api_key="via-gateway",
                http_options=types.HttpOptions(
                    base_url=f"{self._gateway}/v1/gemini/native/", retry_options=retry
                ),
            )
        else:
            self._client = genai.Client(api_key=api_key, http_options=types.HttpOptions(retry_options=retry))
        self._audience = gateway_audience or self._gateway
        self._token_source = token_source or _google_id_token
        self._token: tuple[str, float] | None = None
        self._models = [model, *(m for m in fallbacks if m != model)]
        self._cooling: dict[str, float] = {}

    async def _gateway_headers(self) -> dict[str, str] | None:
        """Authorization for the gateway (cached ID token), or None when direct."""
        if not self._gateway:
            return None
        now = time.monotonic()
        if self._token is None or self._token[1] <= now:
            token = await asyncio.to_thread(self._token_source, self._audience)
            self._token = (token, now + GATEWAY_TOKEN_SECONDS)
        return {"Authorization": f"Bearer {self._token[0]}"}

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
        headers = await self._gateway_headers()

        async def once(model: str) -> types.Content:
            response = await self._client.aio.models.generate_content(
                model=model,
                contents=contents,
                config=types.GenerateContentConfig(
                    system_instruction=system,
                    tools=tools,
                    temperature=0.2,
                    max_output_tokens=MAX_OUTPUT_TOKENS,
                    thinking_config=types.ThinkingConfig(thinking_level=thinking),
                    http_options=types.HttpOptions(timeout=GENERATE_TIMEOUT_MS, headers=headers),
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
        headers = await self._gateway_headers()

        async def once(model: str) -> dict[str, Any]:
            response = await self._client.aio.models.generate_content(
                model=model,
                contents=[types.Content(role="user", parts=[types.Part(text=prompt)])],
                config=types.GenerateContentConfig(
                    system_instruction=system,
                    temperature=0,
                    max_output_tokens=64,
                    http_options=types.HttpOptions(timeout=CLASSIFY_TIMEOUT_MS, headers=headers),
                    response_mime_type="application/json",
                    response_schema=schema,
                ),
            )
            return json.loads(response.text or "{}")

        return await self._first_available(once, prefer=CLASSIFY_MODEL)
