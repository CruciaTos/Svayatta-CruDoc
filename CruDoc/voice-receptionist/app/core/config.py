"""
Application-level configuration.

Only application/service secrets live here (env vars). Tenant-specific
business data (clinic names, doctors, receptionist numbers, etc.) lives in
the configured database and is loaded per-call via ClinicService. See
app/services/clinic_service.py.
"""
from functools import lru_cache
from uuid import UUID

from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env", extra="ignore")

    app_env: str = "development"
    log_level: str = "INFO"

    database_url: str = "sqlite+aiosqlite:///./voice_receptionist.db"
    redis_url: str = ""

    sarvam_api_key: str = ""
    google_api_key: str = ""
    gemini_model: str = "gemini-3.5-flash"
    sarvam_tts_model: str = "bulbul:v3"

    twilio_account_sid: str = ""
    twilio_auth_token: str = ""
    public_base_url: str = ""

    voice_bot_api_key: str = ""
    local_voice_test_clinic_id: UUID | None = None
    # Browser voice tests have no Twilio call leg, so phone transfers are always
    # off; set this true to also exercise real appointment-provider bookings.
    local_voice_test_allow_booking: bool = False

    stt_failure_threshold: int = 2

    # Kept in .env but not read by the service yet; declared so Super Admin's
    # settings view lists them (GET /api/admin/config).
    sarvam_webhook_secret: str = ""
    crudoc_voice_api_url: str = ""

    # --- Curo AI (the in-app chatbot, app/curo) ---
    # The Firebase project whose ID tokens the app sends.
    firebase_project_id: str = ""
    # CruDoc's Cloud Functions region host; Curo reads and writes clinic data
    # only through its `curoData` function, as the signed-in user.
    # e.g. https://asia-south1-svayatta-crudoc-dev.cloudfunctions.net
    curo_functions_url: str = ""
    # Defaults to gemini_model when empty.
    curo_model: str = ""
    # The Svayatta API gateway (CruDoc/api-gateway). When set, Gemini is
    # called through it with this service's Google ID token, and
    # google_api_key isn't needed. The audience defaults to the URL.
    api_gateway_url: str = ""
    api_gateway_audience: str = ""
    # Comma-separated origins allowed to call /api/curo from a browser (web app).
    curo_allowed_origins: str = ""
    curo_messages_per_minute: int = 20
    # Development only: a made-up demo clinic (app/curo/demo.py) instead of
    # CruDoc's curoData function, to try Curo before that is deployed.
    curo_demo_data: bool = False

    # Connection pool sizing -- production defaults, override via env if needed.
    db_pool_size: int = 10
    db_max_overflow: int = 20


@lru_cache
def get_settings() -> Settings:
    return Settings()
