"""
The tools Curo's model may call, and how each one runs.

Reads go to CruDoc's `curoData` function as the signed-in user and come
back masked (privacy.Redactor) before the model sees them. Writes are never
done by the model: `propose_booking` and `propose_cancellation` check what
they can, then leave a PendingAction that runs only when the user presses
Confirm in the app (service.CuroService.confirm), without the model.
"""
import json
import re
import time
import uuid
from dataclasses import dataclass, field
from typing import Any

from google.genai import types

from app.curo import knowledge
from app.curo.auth import CuroUser
from app.curo.data import CuroData, CuroDataError
from app.curo.privacy import MARKER, Redactor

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
        name="find_app_tools",
        description=(
            "Searches the app's other tools by what you want to do (e.g. 'charge visit', "
            "'clinic hours', 'letterhead') and adds the best matches to your tool list."
        ),
        parameters=_s(query=_str("What you want to do, in a few words.")),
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


# ---- tools the phone runs (the app's on-device toolbox) ----
#
# The phone sends a manifest of the tools it can run with each chat request.
# The model may call them like its own; the call pauses the turn (graph.tools)
# and the phone runs it, as the signed-in user, through its own permission and
# confirm checks. The server only passes names, arguments and results along.

CLIENT_TOOL_NAME = re.compile(r"^[a-z_]{2,48}$")
MAX_CLIENT_TOOLS = 400
FEATURED_FALLBACK = 40  # featured tools when the phone marks none
FIND_APP_TOOLS = "find_app_tools"
MAX_SEARCH_RESULTS = 8
MAX_CLIENT_CALLS_PER_TURN = 24
MAX_RESULT_CHARS = 12_000
_RISKS = ("read", "write", "confirm")
_SERVER_TOOL_NAMES = {d.name for d in DECLARATIONS}
_SCREEN = re.compile(r"^[A-Za-z0-9_ :/.-]{1,40}$")


def clean_screen(screen: Any) -> str:
    """The screen name goes into the system prompt, so only a plain label passes."""
    text = str(screen or "").strip()
    return text if _SCREEN.match(text) else ""


def sanitize_client_tools(raw: Any) -> dict[str, dict[str, Any]]:
    """The manifest as {name: {description, parameters, risk, featured}}. A tool
    that is badly named, repeated, or has a server tool's name (the server's
    wins) is left out; at most MAX_CLIENT_TOOLS are kept. `featured` tools are
    shown to the model up front; the rest are found with find_app_tools. If the
    phone marks none, the first FEATURED_FALLBACK count as featured."""
    tools: dict[str, dict[str, Any]] = {}
    for item in raw if isinstance(raw, list) else []:
        if len(tools) >= MAX_CLIENT_TOOLS:
            break
        if not isinstance(item, dict):
            continue
        name = item.get("name")
        if (not isinstance(name, str) or not CLIENT_TOOL_NAME.match(name)
                or name in _SERVER_TOOL_NAMES or name in tools):
            continue
        params = item.get("parameters")
        risk = item.get("risk")
        tools[name] = {
            "description": str(item.get("description") or "")[:600],
            "parameters": params if isinstance(params, dict) else {},
            "risk": risk if risk in _RISKS else "confirm",
            "featured": item.get("featured") is True,
        }
    if tools and not any(t["featured"] for t in tools.values()):
        for name in list(tools)[:FEATURED_FALLBACK]:
            tools[name]["featured"] = True
    return tools


def _words(text: str) -> set[str]:
    return {w for w in re.findall(r"[a-z0-9]+", text.lower()) if len(w) >= 3}


def search_client_tools(
    tools: dict[str, dict[str, Any]], query: Any, limit: int = MAX_SEARCH_RESULTS,
) -> list[dict[str, str]]:
    """The tools that best match the query's words, as [{name, description}].
    A word found in the tool's name counts double one found in its description;
    words under 3 characters are ignored; a tool with no hit is never returned."""
    words = _words(str(query or ""))
    scored = []
    for order, (name, t) in enumerate(tools.items()):
        name_words = _words(name.replace("_", " "))
        desc_words = _words(t["description"])
        score = sum(2 for w in words if w in name_words) + sum(1 for w in words if w in desc_words)
        # Plain substring hits too, so "bill" finds "billing" / "invoice".
        score += sum(1 for w in words if w not in name_words and w in name)
        if score:
            scored.append((-score, order, name))
    scored.sort()
    return [{"name": n, "description": tools[n]["description"]} for _, _, n in scored[:limit]]


def visible_client_tools(
    tools: dict[str, dict[str, Any]], active: list[str] | None,
) -> dict[str, dict[str, Any]]:
    """The phone's tools the model is shown: the featured ones, then any it
    activated with find_app_tools (or by calling them)."""
    wanted = set(active or [])
    shown = {n: t for n, t in tools.items() if t.get("featured")}
    shown.update({n: t for n, t in tools.items() if n in wanted and n not in shown})
    return shown


def client_declarations(tools: dict[str, dict[str, Any]]) -> list[types.FunctionDeclaration]:
    out = []
    for name, t in tools.items():
        description = t["description"]
        if t["risk"] == "confirm":
            description += " (The user must approve this in the app before it runs.)"
        schema = dict(t["parameters"])
        if not schema.get("properties"):
            schema = {}  # Gemini rejects an object with no properties
        elif not schema.get("required"):
            schema.pop("required", None)
        out.append(types.FunctionDeclaration(
            name=name, description=description, parameters_json_schema=schema or None,
        ))
    return out


def validate_args(schema: dict[str, Any], args: Any, path: str = "arguments") -> str | None:
    """A short problem with the model's arguments against the manifest's JSON
    schema (required fields, containers, enums, number bounds), or None. Lenient
    about scalars: the phone coerces and checks them again."""
    kind = schema.get("type")
    if kind == "object" or "properties" in schema:
        if not isinstance(args, dict):
            return f"{path} must be an object"
        for key in schema.get("required") or []:
            if args.get(key) in (None, ""):
                return f"Missing {key}"
        for key, sub in (schema.get("properties") or {}).items():
            if key in args and args[key] is not None and isinstance(sub, dict):
                problem = validate_args(sub, args[key], key)
                if problem:
                    return problem
        return None
    if kind == "array":
        if not isinstance(args, list):
            return f"{path} must be a list"
        item = schema.get("items")
        for v in args:
            problem = validate_args(item, v, path) if isinstance(item, dict) else None
            if problem:
                return problem
        return None
    if "enum" in schema and args not in schema["enum"]:
        return f"{path} must be one of {', '.join(map(str, schema['enum']))}"
    if kind in ("integer", "number") and not isinstance(args, bool):
        try:
            n = float(args)
        except (TypeError, ValueError):
            return f"{path} must be a number"
        if "minimum" in schema and n < schema["minimum"]:
            return f"{path} below {schema['minimum']}"
        if "maximum" in schema and n > schema["maximum"]:
            return f"{path} above {schema['maximum']}"
    return None


def unredact_args(redactor: Redactor, value: Any) -> Any:
    """Arguments for the phone: real values instead of tokens. A whole-string
    [[patient:x]] / [[doctor:x]] marker (or a bare directory id) becomes the
    bare id the app's tools take; any other text gets names, phones and emails
    put back."""
    if isinstance(value, str):
        text = value.strip()
        m = MARKER.fullmatch(text)
        if m and m.group(1) in ("patient", "doctor"):
            return _uid(text) or text
        if text in redactor.directory.people:
            return text
        return redactor.render(value)
    if isinstance(value, dict):
        return {k: unredact_args(redactor, v) for k, v in value.items()}
    if isinstance(value, list):
        return [unredact_args(redactor, v) for v in value]
    return value


def client_response(redactor: Redactor, result: dict[str, Any] | None) -> dict[str, Any]:
    """What the model is told about a phone tool's result: masked, and capped."""
    if not result:
        return {"ok": False, "error": "The app gave no result."}
    ok = bool(result.get("ok"))
    body = redactor.redact_data(result.get("result"))
    response: dict[str, Any] = {"ok": ok}
    if isinstance(body, dict):
        response.update({k: v for k, v in body.items() if k != "ok"})
    elif body is not None:
        response["result"] = body
    if not ok:
        response["error"] = redactor.redact(str(result.get("error") or "It failed."))[:500]
    if len(json.dumps(response, ensure_ascii=False, default=str)) > MAX_RESULT_CHARS:
        response = {"ok": ok, "truncated": True, "note": "The result was too large to show; ask for less."}
        if not ok:
            response["error"] = redactor.redact(str(result.get("error") or "It failed."))[:500]
    return response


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
