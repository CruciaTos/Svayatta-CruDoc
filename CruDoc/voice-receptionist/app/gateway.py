"""Client for the Svayatta API gateway (used when API_GATEWAY_URL is set)."""
import asyncio
import os
from typing import Any

import httpx
from google.auth.transport.requests import Request as GoogleAuthRequest
from google.oauth2 import id_token

DEFAULT_AUDIENCE = "https://api.svayatta.in"


class GatewayError(Exception):
    """Error returned by the Svayatta API gateway ({error, message, retryable})."""

    def __init__(self, error: str, message: str, retryable: bool, status: int) -> None:
        super().__init__(message)
        self.error = error
        self.message = message
        self.retryable = retryable
        self.status = status


def _base_url() -> str:
    return os.environ.get("API_GATEWAY_URL", "").strip().rstrip("/")


def _audience() -> str:
    return os.environ.get("API_GATEWAY_AUDIENCE", "").strip() or DEFAULT_AUDIENCE


def gateway_enabled() -> bool:
    """True when API_GATEWAY_URL is configured; false keeps direct vendor calls."""
    return bool(_base_url())


async def call_gateway(
    route: str,
    body: Any,
    *,
    timeout: float | None = 30.0,
) -> dict[str, Any]:
    """POST JSON to a gateway route authenticated with a Google ID token."""
    base_url = _base_url()
    if not base_url:
        raise RuntimeError("API_GATEWAY_URL is not configured.")

    normalized_route = route if route.startswith("/") else f"/{route}"
    url = f"{base_url}{normalized_route}"
    audience = _audience()

    token = await asyncio.to_thread(id_token.fetch_id_token, GoogleAuthRequest(), audience)

    async with httpx.AsyncClient(timeout=timeout) as client:
        response = await client.post(
            url,
            json=body if body is not None else {},
            headers={"Authorization": f"Bearer {token}"},
        )

    if not response.is_success:
        parsed: dict[str, Any] = {}
        try:
            data = response.json()
            if isinstance(data, dict):
                parsed = data
        except Exception:  # noqa: BLE001 -- non-JSON error body falls back to status
            pass
        error = str(parsed.get("error") or f"http_{response.status_code}")
        message = str(
            parsed.get("message")
            or response.text[:300]
            or f"Gateway request failed with HTTP {response.status_code}"
        )
        retryable = parsed.get("retryable")
        if not isinstance(retryable, bool):
            retryable = response.status_code == 429 or response.status_code >= 500
        raise GatewayError(error, message, retryable, response.status_code)

    result = response.json()
    return result if isinstance(result, dict) else {"data": result}
