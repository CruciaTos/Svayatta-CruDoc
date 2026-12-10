"""
The tools Curo's model may call, and how each one runs.

Reads go to CruDoc's `curoData` function as the signed-in user and come
back masked (privacy.Redactor) before the model sees them. Writes are never
done by the model: `propose_booking` and `propose_cancellation` check what
they can, then leave a PendingAction that runs only when the user presses
Confirm in the app (service.CuroService.confirm), without the model.
"""
import re
import time
import uuid
from dataclasses import dataclass, field
from typing import Any

from google.genai import types

from app.curo import knowledge
from app.curo.auth import CuroUser
from app.curo.data import CuroData, CuroDataError
from app.curo.privacy import Redactor

ACTION_TTL_SECONDS = 15 * 60
_ID = re.compile(r"^[A-Za-z0-9_-]{1,128}$")
_MARKER_ID = re.compile(r"\[\[(?:patient|doctor):([A-Za-z0-9_-]{1,128})\]\]")


@dataclass
class PendingAction:
    id: str
    op: str  # "book" | "cancel"
    args: dict[str, Any]
    summary: str  # with markers; rendered for the user
    thread_id: str
    created: float = field(default_factory=time.time)
    used: bool = False

    @property
    def expired(self) -> bool:
        return time.time() - self.created > ACTION_TTL_SECONDS


def _s(**props: types.Schema) -> types.Schema | None:
    """A tool's parameters; none at all for a tool that takes none (Gemini
    rejects an OBJECT schema with no properties)."""
    if not props:
        return None
    return types.Schema(type=types.Type.OBJECT, properties=props, required=[
        k for k, v in props.items() if not (v.description or "").startswith("Optional")
    ])


_STR = types.Type.STRING
_INT = types.Type.INTEGER


def _str(description: str) -> types.Schema:
    return types.Schema(type=_STR, description=description)


DECLARATIONS = [
    types.FunctionDeclaration(
        name="get_clinic_context",
        description="Today's date, the user's permissions, and the clinic's doctors by id.",
        parameters=_s(),
    ),
    types.FunctionDeclaration(
        name="crudoc_help",
        description="How CruDoc's features work: for 'how do I…' and clinic-operations questions.",
        parameters=_s(question=_str("The question, in a few words.")),
    ),
    types.FunctionDeclaration(
        name="resolve_person",
        description="Who a [[person:N]] marker may be: candidate patients/doctors by id.",
        parameters=_s(ref=_str("The marker's ref, e.g. person:2")),
    ),
    types.FunctionDeclaration(
        name="find_patient_by_phone",
        description="Patients whose number is a [[phone:N]] the user typed.",
        parameters=_s(ref=_str("The marker's ref, e.g. phone:1")),
    ),
    types.FunctionDeclaration(
        name="get_patient_summary",
        description="A patient's age, sex, upcoming appointments and recent visits (and diagnoses for clinical roles).",
        parameters=_s(patient_uid=_str("The patient's id.")),
    ),
    types.FunctionDeclaration(
        name="get_clinical_notes",
        description="A patient's recent confirmed session notes and homeopathy follow-ups. Clinical roles only.",
        parameters=_s(
            patient_uid=_str("The patient's id."),
            limit=types.Schema(type=_INT, description="Optional: how many, 1-10 (default 5)."),
        ),
    ),
    types.FunctionDeclaration(
        name="get_prescriptions",
        description="Medicines and remedies recorded for a patient, newest first. Clinical roles only.",
        parameters=_s(patient_uid=_str("The patient's id.")),
    ),
    types.FunctionDeclaration(
        name="check_availability",
        description="A doctor's free appointment times on a date.",
        parameters=_s(
            doctor_uid=_str("The doctor's id."),
            date=_str("YYYY-MM-DD, or today / tomorrow."),
        ),
    ),
    types.FunctionDeclaration(
        name="list_appointments",
        description="The appointments on a date, optionally for one doctor.",
        parameters=_s(
            date=_str("YYYY-MM-DD, or today / tomorrow."),
            doctor_uid=_str("Optional: only this doctor's."),
        ),
    ),
    types.FunctionDeclaration(
        name="get_clinic_hours",
        description="Each doctor's working hours and days off.",
        parameters=_s(),
    ),
    types.FunctionDeclaration(
        name="get_team",
        description="The clinic's team members, roles and permissions, by id. Needs the team permission.",
        parameters=_s(),
    ),
    types.FunctionDeclaration(
        name="propose_booking",
        description=(
            "Prepares an appointment for an existing patient. Nothing is booked until the user "
            "presses Confirm; tell them to confirm."
        ),
        parameters=_s(
            patient_uid=_str("The patient's id."),
            doctor_uid=_str("The doctor's id."),
            date=_str("YYYY-MM-DD, or today / tomorrow."),
            time=_str("HH:MM, 24-hour."),
            reason=_str("Optional: the reason for the visit, in a few words."),
        ),
    ),
    types.FunctionDeclaration(
        name="propose_cancellation",
        description="Prepares cancelling an appointment. Nothing changes until the user presses Confirm.",
        parameters=_s(appointment_id=_str("The appointment's id.")),
    ),
    types.FunctionDeclaration(
        name="refuse_out_of_scope",
        description=(
            "Call this only when the request has nothing to do with CruDoc, the clinic, its "
            "patients or health information. Explaining a lab value, report, medical term or "
            "medicine in general terms is in scope: do not refuse it."
        ),
        parameters=_s(),
    ),
]

TOOLS = [types.Tool(function_declarations=DECLARATIONS)]


def _uid(value: Any) -> str | None:
    """An id, also accepted in marker form ([[patient:x]])."""
    text = str(value or "").strip()
    m = _MARKER_ID.search(text)
    if m:
        text = m.group(1)
    return text if _ID.match(text) else None


class ToolRunner:
    def __init__(
        self,
        *,
        data: CuroData,
        user: CuroUser,
        clinic_id: str,
        redactor: Redactor,
        actions: dict[str, PendingAction],
        thread_id: str,
    ):
        self.data = data
        self.user = user
        self.clinic_id = clinic_id
        self.redactor = redactor
        self.actions = actions
        self.thread_id = thread_id
        self.proposed: list[PendingAction] = []
        self.refused = False
        self.used: list[str] = []

    async def run(self, name: str, args: dict[str, Any]) -> dict[str, Any]:
        """The tool's result, masked for the model."""
        self.used.append(name)
        handler = getattr(self, f"_t_{name}", None)
        if handler is None:
            return {"error": "unknown_tool"}
        try:
            result = await handler(args or {})
        except CuroDataError as exc:
            result = {"error": exc.code, "message": exc.explanation}
        return self.redactor.redact_data(result)

    async def _call(self, op: str, **args: Any) -> dict[str, Any]:
        return await self.data.call(self.user, self.clinic_id, op, args)

    # ---- reads ----

    async def _t_get_clinic_context(self, _args):
        return await self._call("context")

    async def _t_crudoc_help(self, args):
        return {"sections": knowledge.search(str(args.get("question") or ""))}

    async def _t_resolve_person(self, args):
        people = self.redactor.candidates(str(args.get("ref") or ""))
        if not people:
            return {"error": "no_match", "message": "Nobody in the clinic matches that name."}
        return {"candidates": [{"kind": p.kind, "uid": p.uid, "marker": f"[[{p.kind}:{p.uid}]]"} for p in people]}

    async def _t_find_patient_by_phone(self, args):
        entry = self.redactor.vault.get("phone", str(args.get("ref") or ""))
        if not entry:
            return {"error": "no_such_ref"}
        found = await self._call("findByPhone", phone=entry.text)
        return {"patients": [f"[[patient:{u}]]" for u in found.get("patient_uids", [])]}

    async def _t_get_patient_summary(self, args):
        uid = _uid(args.get("patient_uid"))
        return await self._call("patientSummary", patientUid=uid) if uid else {"error": "patient_uid_required"}

    async def _t_get_clinical_notes(self, args):
        uid = _uid(args.get("patient_uid"))
        if not uid:
            return {"error": "patient_uid_required"}
        return await self._call("clinicalNotes", patientUid=uid, limit=args.get("limit") or 5)

    async def _t_get_prescriptions(self, args):
        uid = _uid(args.get("patient_uid"))
        return await self._call("prescriptions", patientUid=uid) if uid else {"error": "patient_uid_required"}

    async def _t_check_availability(self, args):
        uid = _uid(args.get("doctor_uid"))
        if not uid:
            return {"error": "doctor_uid_required"}
        return await self._call("availability", doctorUid=uid, date=str(args.get("date") or ""))

    async def _t_list_appointments(self, args):
        extra = {"doctorUid": _uid(args.get("doctor_uid"))} if args.get("doctor_uid") else {}
        return await self._call("appointmentsOn", date=str(args.get("date") or ""), **extra)

    async def _t_get_clinic_hours(self, _args):
        return await self._call("clinicHours")

    async def _t_get_team(self, _args):
        return await self._call("team")

    # ---- writes: proposed only ----

    def _propose(self, op: str, args: dict[str, Any], summary: str) -> dict[str, Any]:
        action = PendingAction(id=uuid.uuid4().hex, op=op, args=args, summary=summary, thread_id=self.thread_id)
        self.actions[action.id] = action
        self.proposed.append(action)
        return {
            "status": "awaiting_user_confirmation",
            "summary": summary,
            "note": "Not done yet. The user must press Confirm in the app.",
        }

    async def _t_propose_booking(self, args):
        patient, doctor = _uid(args.get("patient_uid")), _uid(args.get("doctor_uid"))
        time_ = str(args.get("time") or "").strip()
        if not patient or not doctor or not re.match(r"^\d{1,2}:\d{2}$", time_):
            return {"error": "patient_uid, doctor_uid and time (HH:MM) are required"}
        time_ = time_.zfill(5)
        free = await self._call("availability", doctorUid=doctor, date=str(args.get("date") or ""))
        if time_ not in free.get("free_slots", []):
            return {
                "error": "not_free",
                "message": f"{time_} isn't free on {free.get('date')}.",
                "free_slots": free.get("free_slots", [])[:12],
            }
        # The reason is stored as typed (names back in place), not as markers.
        reason = self.redactor.render(str(args.get("reason") or ""))[:200]
        return self._propose(
            "book",
            {"patientUid": patient, "doctorUid": doctor, "date": free["date"], "time": time_, "reason": reason},
            f"Book [[patient:{patient}]] with [[doctor:{doctor}]] on {free.get('weekday')} {free['date']} at {time_}.",
        )

    async def _t_propose_cancellation(self, args):
        appointment_id = str(args.get("appointment_id") or "").strip()
        if not re.match(r"^[A-Za-z0-9_-]{1,400}$", appointment_id):
            return {"error": "appointment_id_required"}
        a = await self._call("appointment", appointmentId=appointment_id)
        if a.get("status") == "cancelled":
            return {"error": "already_cancelled"}
        who = f"[[patient:{a['patient_uid']}]]'s appointment" if a.get("patient_uid") else "The appointment"
        return self._propose(
            "cancel",
            {"appointmentId": appointment_id},
            f"Cancel {who} with [[doctor:{a['doctor_uid']}]] on {a['weekday']} {a['date']} at {a['time']}.",
        )

    async def _t_refuse_out_of_scope(self, _args):
        self.refused = True
        return {"refused": True}
