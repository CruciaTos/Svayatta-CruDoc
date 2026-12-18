"""
Gemini tool definitions + handlers.

Tools perform real backend operations only -- no tool handler ever
fabricates availability, a confirmation, or an appointment ID. Every
handler is bound to the CallSession it was created for, so it can only
ever act on that call's clinic_id / selected doctor, never another
tenant's or another caller's.
"""
import json
import uuid
from datetime import date, datetime

from pipecat.adapters.schemas.function_schema import FunctionSchema
from pipecat.adapters.schemas.tools_schema import ToolsSchema
from pipecat.services.llm_service import FunctionCallParams
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.logging import get_logger
from app.providers.base import AppointmentProviderError
from app.services import appointment_service, transfer_service
from app.services.transfer_service import TransferFailedError
from app.voice.call_session import CallSession
from app.voice.privacy import CallPrivacy

logger = get_logger(component="voice_tools")

TOOL_SCHEMAS = [
    FunctionSchema(
        name="list_doctors",
        description="List doctors available at this clinic, with specialization.",
        properties={},
        required=[],
    ),
    FunctionSchema(
        name="check_availability",
        description=(
            "Check real open appointment slots for a doctor on a given date. "
            "Never assume availability without calling this."
        ),
        properties={
            "doctor_id": {"type": "string", "description": "Doctor id from list_doctors."},
            "date": {"type": "string", "description": "ISO date, e.g. 2026-10-03"},
        },
        required=["doctor_id", "date"],
    ),
    FunctionSchema(
        name="book_appointment",
        description=(
            "Book an appointment. Only tell the caller it's confirmed after this "
            "tool returns success=true."
        ),
        properties={
            "doctor_id": {"type": "string", "description": "Doctor id from list_doctors."},
            "patient_name": {
                "type": "string",
                "description": (
                    "The caller's name exactly as you received it, normally a "
                    "marker such as [[person:1]]. Required -- the clinic books the "
                    "appointment under this name."
                ),
            },
            "slot_start": {"type": "string", "description": "ISO 8601 datetime"},
            "slot_end": {"type": "string", "description": "ISO 8601 datetime"},
            "reason": {
                "type": "string",
                "description": "Optional reason for the visit, if the caller gave one.",
            },
        },
        required=["doctor_id", "patient_name", "slot_start", "slot_end"],
    ),
    FunctionSchema(
        name="transfer_to_receptionist",
        description="Transfer the caller to a human receptionist at this clinic.",
        properties={
            "reason": {"type": "string", "description": "Why the transfer is needed."},
        },
        required=["reason"],
    ),
]

# Pipecat converts this to each provider's native tool format via its LLM
# adapter (Gemini's function_declarations here), so the declarations above
# stay provider-agnostic.
TOOL_DECLARATIONS = ToolsSchema(standard_tools=TOOL_SCHEMAS)

TOOL_NAMES = tuple(schema.name for schema in TOOL_SCHEMAS)

# What the model gets back from a tool is only what it needs to act: ids,
# statuses and slots, with any person as a marker (see app/voice/privacy.py).
# Arguments it sends may hold markers; these are the string arguments that are
# resolved to the real value before a service is called. Everything else
# (doctor ids, ISO dates) is passed through exactly as sent.
_RESOLVED_ARGS = {"book_appointment": ("patient_name", "reason")}

_DOCTOR_FIELDS = ("id", "name", "specialization")  # never external_provider_id
_MAX_REASON_CHARS = 200


def minimal_doctors(doctors: list[dict]) -> list[dict]:
    """Doctors for the model: clinic staff, so names stay; no provider ids."""
    return [{k: d[k] for k in _DOCTOR_FIELDS if k in d} for d in doctors]


def minimal_booking(result: dict, privacy: CallPrivacy, patient_name: str = "") -> dict:
    """A BookingResult for the model. Drops the provider's appointment id,
    masks the free-text `reason` (provider errors can echo input), and names
    the patient by marker so the model can say it back."""
    out: dict = {"success": bool(result.get("success"))}
    if result.get("appointment_id"):
        out["appointment_id"] = str(result["appointment_id"])
    if result.get("reason"):
        out["reason"] = privacy.mask_service_text(str(result["reason"]))[:_MAX_REASON_CHARS]
    if result.get("alternative_slots"):
        out["alternative_slots"] = [
            {"start": str(s.get("start")), "end": str(s.get("end"))}
            for s in result["alternative_slots"]
        ]
    if patient_name.strip():
        out["patient"] = privacy.person_marker(patient_name.strip())
    return out


class ToolExecutor:
    """One instance per CallSession -- holds the DB session and the
    session's clinic context so handlers can't drift to another tenant."""

    def __init__(
        self, db: AsyncSession, session: CallSession, allow_external_actions: bool = True
    ):
        self._db = db
        self._session = session
        self._allow_external_actions = allow_external_actions
        self._privacy = getattr(session, "privacy", None) or CallPrivacy()

    async def handle_function_call(self, params: FunctionCallParams) -> None:
        """Pipecat tool-call entrypoint.

        Pipecat (>=0.0.59) invokes handlers with a single FunctionCallParams
        and takes the result via `params.result_callback` -- returning a dict
        here would be discarded and the LLM would wait forever for its tool
        result.
        """
        result = await self.dispatch(params.function_name, params.arguments or {})
        await params.result_callback(result)

    async def dispatch(self, tool_name: str, args: dict) -> dict:
        handler = getattr(self, f"_handle_{tool_name}", None)
        if handler is None:
            logger.warning("unknown_tool_call", tool=tool_name, clinic_id=str(self._session.clinic.clinic_id))
            return {"error": f"Unknown tool: {tool_name}"}
        # The model sends markers for names; the services get the real values.
        args = dict(args)
        for key in _RESOLVED_ARGS.get(tool_name, ()):
            if isinstance(args.get(key), str):
                args[key] = self._privacy.resolve(args[key]).strip()
        try:
            return await handler(args)
        except Exception as exc:  # noqa: BLE001 -- tool boundary must never crash the call
            logger.error(
                "tool_execution_failed",
                tool=tool_name,
                clinic_id=str(self._session.clinic.clinic_id),
                call_id=str(self._session.call_id),
                error=self._privacy.mask(str(exc), full=False),
            )
            return {"error": "This action could not be completed right now."}

    async def _handle_list_doctors(self, args: dict) -> dict:
        return {"doctors": minimal_doctors(self._session.clinic.doctors)}

    async def _handle_check_availability(self, args: dict) -> dict:
        if not self._allow_external_actions:
            return {"slots": [], "error": "Appointment-provider access is disabled in local voice tests."}
        doctor_id = args["doctor_id"]
        on_date = date.fromisoformat(args["date"])
        try:
            slots = await appointment_service.check_availability(
                self._session.clinic, doctor_id, on_date
            )
        except AppointmentProviderError as exc:
            # "Unreachable" and "fully booked" both look like zero slots to
            # the model, so they are reported differently: telling a caller
            # the day is full when we never found out is a fabricated answer.
            logger.warning(
                "availability_unknown",
                clinic_id=str(self._session.clinic.clinic_id),
                doctor_id=doctor_id,
                error=self._privacy.mask(str(exc), full=False),
            )
            return {
                "availability_known": False,
                "slots": [],
                "error": (
                    "The clinic calendar could not be reached, so availability is "
                    "unknown. Do not tell the caller the day is full -- offer to "
                    "transfer them to a receptionist instead."
                ),
            }
        self._session.select_doctor(doctor_id)
        return {
            "availability_known": True,
            "slots": [
                {"start": s.start.isoformat(), "end": s.end.isoformat()} for s in slots
            ],
        }

    async def _handle_book_appointment(self, args: dict) -> dict:
        if not self._allow_external_actions:
            return {"success": False, "reason": "Booking is disabled in local voice tests."}
        result = await appointment_service.book_appointment(
            db=self._db,
            clinic=self._session.clinic,
            doctor_id=args["doctor_id"],
            caller_number=self._session.caller_phone,
            patient_name=args.get("patient_name", ""),
            slot_start=datetime.fromisoformat(args["slot_start"]),
            slot_end=datetime.fromisoformat(args["slot_end"]),
            call_id=self._session.call_id,
            reason=args.get("reason"),
        )
        if result.success:
            self._session.appointments_booked += 1
        return minimal_booking(
            json.loads(result.model_dump_json()), self._privacy, args.get("patient_name", "")
        )

    async def _handle_transfer_to_receptionist(self, args: dict) -> dict:
        if not self._allow_external_actions:
            return {"success": False, "error": "Phone transfers are disabled in local voice tests."}
        try:
            # The reason is a label that ends up in logs: no real names in it.
            reason = self._privacy.generic(str(args.get("reason") or "requested"))
            await transfer_service.transfer_call(
                self._session.twilio_call_sid, self._session.clinic, reason=reason
            )
            self._session.status = self._session.status.__class__.TRANSFERRED
            return {"success": True}  # the receptionist's number is not the model's business
        except TransferFailedError as exc:
            return {"success": False, "error": self._privacy.mask_service_text(str(exc))[:_MAX_REASON_CHARS]}
