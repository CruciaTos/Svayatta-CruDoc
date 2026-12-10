"""
Who is calling Curo: the Firebase ID token the CruDoc app sends.

The token is verified here (signature against Google's published
certificates, audience, issuer, expiry) so a conversation is always bound to
a real user. It is then forwarded, unchanged, to CruDoc's `curoData`
function, which decides what that user may read or change. Curo never holds
a credential of its own that could reach clinic data.
"""
import time
from dataclasses import dataclass
from typing import Callable

import httpx
from fastapi import Header, HTTPException, status
from google.auth import jwt

from app.core.config import get_settings

_CERTS_URL = (
    "https://www.googleapis.com/robot/v1/metadata/x509/"
    "securetoken@system.gserviceaccount.com"
)


@dataclass(frozen=True)
class CuroUser:
    uid: str
    id_token: str


class TokenVerifier:
    """Verifies Firebase ID tokens, caching Google's certificates."""

    def __init__(
        self,
        project_id: str,
        fetch_certs: Callable[[], tuple[dict[str, str], float]] | None = None,
    ):
        self._project_id = project_id
        self._fetch_certs = fetch_certs or self._fetch_google_certs
        self._certs: dict[str, str] = {}
        self._certs_expire = 0.0

    @staticmethod
    def _fetch_google_certs() -> tuple[dict[str, str], float]:
        response = httpx.get(_CERTS_URL, timeout=10.0)
        response.raise_for_status()
        max_age = 3600
        for part in response.headers.get("cache-control", "").split(","):
            part = part.strip()
            if part.startswith("max-age="):
                max_age = int(part.split("=", 1)[1])
        return response.json(), time.time() + max_age

    def _certificates(self) -> dict[str, str]:
        if not self._certs or time.time() >= self._certs_expire:
            self._certs, self._certs_expire = self._fetch_certs()
        return self._certs

    def verify(self, token: str) -> CuroUser:
        if not self._project_id:
            raise HTTPException(status.HTTP_503_SERVICE_UNAVAILABLE, "Curo is not configured.")
        try:
            claims = jwt.decode(token, certs=self._certificates(), audience=self._project_id)
        except Exception:
            raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Sign in again.") from None
        uid = claims.get("sub") or claims.get("user_id")
        if claims.get("iss") != f"https://securetoken.google.com/{self._project_id}" or not uid:
            raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Sign in again.")
        # Same rule as the clinic app's functions: a Super Admin login never
        # acts inside a clinic.
        if claims.get("role") == "superAdmin":
            raise HTTPException(status.HTTP_403_FORBIDDEN, "Super Admin accounts can't use Curo.")
        return CuroUser(uid=str(uid), id_token=token)


_verifier: TokenVerifier | None = None


def get_verifier() -> TokenVerifier:
    global _verifier
    if _verifier is None:
        _verifier = TokenVerifier(get_settings().firebase_project_id)
    return _verifier


async def current_user(authorization: str = Header(default="")) -> CuroUser:
    """FastAPI dependency: the signed-in user, or 401."""
    scheme, _, token = authorization.partition(" ")
    if scheme.lower() != "bearer" or not token:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Sign in again.")
    return get_verifier().verify(token.strip())
