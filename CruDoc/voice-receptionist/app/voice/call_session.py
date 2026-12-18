"""
CallSession: the unit of isolation for a single phone call.

One instance is created per inbound call and holds every piece of
call-specific state (see spec section 3). It is never stored in a global
variable and never shared between calls -- it lives for exactly the
lifetime of one WebSocket connection from Twilio, owned by that
connection's asyncio task. Concurrency comes from many independent
CallSession + Pipecat Pipeline instances running as separate asyncio
tasks under one (or many, horizontally-scaled) FastAPI worker process --
never from OS threads per call and never from a single shared
conversation object.
"""
import uuid
from dataclasses import dataclass, field
from datetime import datetime, timezone
from enum import Enum

from app.schemas.clinic import ResolvedClinic
from app.voice.privacy import CallPrivacy


class CallStatus(str, Enum):
    IN_PROGRESS = "in_progress"
    TRANSFERRED = "transferred"
    COMPLETED = "completed"
    FAILED = "failed"


@dataclass
class CallSession:
    call_id: uuid.UUID
    clinic: ResolvedClinic  # loaded once at call start; never re-fetched or mutated
    twilio_call_sid: str | None
    caller_phone: str

    status: CallStatus = CallStatus.IN_PROGRESS
    selected_doctor_id: str | None = None

    # Appointment-in-progress scratch state (not yet committed).
    pending_slot_start: datetime | None = None
    pending_slot_end: datetime | None = None

    # Consecutive empty/unintelligible STT results -- drives the hard
    # fallback in voice/pipeline.py, independent of what Gemini decides.
    consecutive_stt_failures: int = 0

    # Successful book_appointment calls; drives the call record's outcome.
    appointments_booked: int = 0

    db_call_record_id: uuid.UUID | None = None

    started_at: datetime = field(default_factory=lambda: datetime.now(timezone.utc))

    # Marker <-> real value for this call only (see app/voice/privacy.py). It
    # lives in memory for the call and is never logged or stored.
    privacy: CallPrivacy = field(default_factory=CallPrivacy, repr=False)

    caller_marker: str | None = field(default=None, init=False, repr=False)
    # Markers of patients previously booked from this caller number.
    caller_patients: list[str] = field(default_factory=list, init=False, repr=False)

    def __post_init__(self) -> None:
        # Doctors are clinic staff: their names stay visible to the model.
        self.privacy.protect_words([d.get("name", "") for d in self.clinic.doctors])
        # Clinic vocabulary is not a name: "Smile Clinic", "Dentist".
        self.privacy.allow_words(
            [self.clinic.name or "", self.clinic.line_label or ""]
            + [d.get("specialization") or "" for d in self.clinic.doctors]
        )
        # The caller's own number, so the model can say it back by marker.
        self.caller_marker = self.privacy.know_phone(self.caller_phone)

    def know_people(self, rows) -> None:
        """People the clinic already knows, as (name, phone) pairs: masked from
        the first word, and the ones booked from this caller's number noted."""
        self.caller_patients = self.privacy.know_patients(rows, self.caller_phone)

    def register_stt_result(self, transcript: str | None) -> None:
        if transcript and transcript.strip():
            self.consecutive_stt_failures = 0
        else:
            self.consecutive_stt_failures += 1

    def select_doctor(self, doctor_id: str) -> None:
        self.selected_doctor_id = doctor_id
