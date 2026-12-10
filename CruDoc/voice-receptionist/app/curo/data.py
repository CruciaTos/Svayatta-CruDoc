"""
Curo's only route to clinic data: CruDoc's `curoData` callable Cloud Function
(functions/src/curo/data.ts), called *as the signed-in user*.

The function is a Firebase callable, so it is reached with the callable
protocol over plain HTTPS -- `POST {"data": ...}` with the user's ID token as
the bearer -- and Firebase verifies the token before the function runs. The
function then applies the clinic app's own checks (membership, role
permissions, the ai_assistant plan module, patient assignment scope), so
Curo can never read or change more than the person using it could in the app.
"""
from typing import Any

import httpx

from app.curo.auth import CuroUser

_TIMEOUT = httpx.Timeout(connect=5.0, read=25.0, write=5.0, pool=5.0)

# Callable error statuses -> what the model may tell the user.
_EXPLAINED = {
    "PERMISSION_DENIED": "You don't have permission for that in CruDoc.",
    "NOT_FOUND": "That record wasn't found, or isn't one you can open.",
    "ALREADY_EXISTS": "That slot is already taken.",
    "FAILED_PRECONDITION": "That can't be done as asked.",
    "INVALID_ARGUMENT": "Some details were missing or not valid.",
    "UNAUTHENTICATED": "Your sign-in has expired. Sign in again.",
}


class CuroDataError(Exception):
    def __init__(self, code: str, message: str):
        super().__init__(f"{code}: {message}")
        self.code = code
        self.message = message

    @property
    def explanation(self) -> str:
        """A safe sentence for the user; the function's own message adds detail."""
        base = _EXPLAINED.get(self.code, "CruDoc couldn't complete that right now.")
        return f"{base} ({self.message})" if self.message and self.code in _EXPLAINED else base


class CuroData:
    def __init__(self, functions_url: str, client: httpx.AsyncClient | None = None):
        self._url = functions_url.rstrip("/") + "/curoData"
        self._client = client or httpx.AsyncClient(timeout=_TIMEOUT)

    async def call(
        self,
        user: CuroUser,
        clinic_id: str,
        op: str,
        args: dict[str, Any] | None = None,
    ) -> dict[str, Any]:
        try:
            response = await self._client.post(
                self._url,
                json={"data": {"clinicId": clinic_id, "op": op, "args": args or {}}},
                headers={"Authorization": f"Bearer {user.id_token}"},
            )
        except httpx.HTTPError as exc:
            raise CuroDataError("UNAVAILABLE", type(exc).__name__) from None
        try:
            body = response.json()
        except ValueError:
            body = {}
        if response.status_code == 200 and isinstance(body.get("result"), dict):
            return body["result"]
        error = body.get("error") if isinstance(body.get("error"), dict) else {}
        raise CuroDataError(
            str(error.get("status") or f"HTTP_{response.status_code}"),
            str(error.get("message") or "")[:200],
        )

    async def aclose(self) -> None:
        await self._client.aclose()
