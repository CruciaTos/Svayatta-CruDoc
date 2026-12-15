"""
Curo AI (app/curo): privacy, scope, medical caution, confirmation and
isolation.

The model is scripted (ScriptedModel) and records every request it would
have sent to Gemini, so each test can assert that no name, phone number or
email ever left; clinic data comes from a fake of the `curoData` function.
"""
import json

import pytest
from fastapi import HTTPException
from fastapi.testclient import TestClient
from google.genai import types

from app.curo import auth as curo_auth
from app.curo import guardrails
from app.curo.auth import CuroUser, TokenVerifier
from app.curo.data import CuroDataError
from app.curo.privacy import Directory, PrivacyViolation, Redactor, Vault
from app.curo.service import CuroError, CuroService

ALICE = CuroUser(uid="uid_alice", id_token="token-alice")
BOB = CuroUser(uid="uid_bob", id_token="token-bob")
CLINIC = "clinic_1"
CONV = "conv_12345678"

DIRECTORY = {
    "patients": [
        {"uid": "pX7k2Lr", "first": "Ramesh", "last": "Patil"},
        {"uid": "pQ9m4Wz", "first": "Ramesh", "last": "Kulkarni"},
        {"uid": "pL3s8Tn", "first": "Sunita", "last": "Deshmukh"},
    ],
    "doctors": [{"uid": "dZ5r1Hq", "name": "Dr. Anjali Sharma"}],
}
SECRETS = ["Ramesh", "Patil", "Kulkarni", "Sunita", "Deshmukh", "Anjali", "Sharma", "98901", "ramesh@"]


class FakeData:
    def __init__(self, fail: dict[str, CuroDataError] | None = None):
        self.calls: list[tuple[str, str, dict]] = []
        self.fail = fail or {}

    async def call(self, user, clinic_id, op, args=None):
        self.calls.append((user.uid, op, dict(args or {})))
        if op in self.fail:
            raise self.fail[op]
        if op == "directory":
            return DIRECTORY
        if op == "availability":
            return {"doctor_uid": args["doctorUid"], "date": "2026-12-04", "weekday": "Friday",
                    "free_slots": ["10:00", "11:00", "11:30"]}
        if op == "book":
            return {"outcome": "booked", "appointment_id": f"curo_{args['requestId']}",
                    "patient_uid": args["patientUid"], "doctor_uid": args["doctorUid"],
                    "date": args["date"], "weekday": "Friday", "time": args["time"]}
        if op == "clinicalNotes":
            return {"patient_uid": args["patientUid"],
                    "notes": [{"date": "2026-11-20", "notes": "Ramesh Patil reports headache. Call 9890155555."}]}
        return {}


class ScriptedModel:
    """Plays back replies; records what would have been sent."""

    def __init__(self, replies=None, topic="appointments", effort="deep"):
        self.replies = list(replies or [])
        self.topic = topic
        self.effort = effort
        self.sent: list[str] = []
        self.generate_calls = 0
        self.classify_calls = 0
        self.efforts: list[str] = []

    async def classify(self, *, system, prompt, schema):
        self.classify_calls += 1
        self.sent.append(prompt)
        return {"topic": self.topic, "effort": self.effort}

    async def generate(self, *, system, contents, tools, effort="deep"):
        self.generate_calls += 1
        self.efforts.append(effort)
        self.sent.append(json.dumps([c.model_dump(mode="json", exclude_none=True) for c in contents]))
        reply = self.replies.pop(0) if self.replies else "OK."
        if callable(reply):
            reply = reply(contents)
        if isinstance(reply, types.Content):
            return reply
        return types.Content(role="model", parts=[types.Part(text=reply)])


def call(name, **args):
    return types.Content(role="model", parts=[
        types.Part(function_call=types.FunctionCall(id=f"c-{name}", name=name, args=args)),
    ])


def assert_private(model: ScriptedModel):
    for payload in model.sent:
        for secret in SECRETS:
            assert secret.lower() not in payload.lower(), f"{secret!r} was sent to the model"


def service(model, data=None):
    return CuroService(data=data or FakeData(), model=model, messages_per_minute=100)


# ------------------------------------------------------------------ privacy

def test_names_phones_emails_and_ids_become_markers_and_come_back():
    r = Redactor(Directory.from_curo(DIRECTORY), Vault())
    text = r.redact(
        "Book Ramesh Patil with dr sharma; Sunita's number is +91 98901 55555, "
        "mail ramesh@example.com, Aadhaar 1234 5678 9012."
    )
    assert "[[patient:pX7k2Lr]]" in text
    assert "[[doctor:dZ5r1Hq]]" in text
    assert "[[patient:pL3s8Tn]]" in text
    for secret in SECRETS:
        assert secret.lower() not in text.lower()
    assert r.render(text).startswith("Book Ramesh Patil with Dr. Anjali Sharma; Sunita Deshmukh")
    assert "+91 98901 55555" in r.render(text) and "1234 5678 9012" in r.render(text)


def test_a_name_that_fits_several_people_is_asked_about_not_guessed():
    r = Redactor(Directory.from_curo(DIRECTORY), Vault())
    text = r.redact("show ramesh's visits")
    assert text.startswith("show [[person:1]]")
    assert {p.uid for p in r.candidates("person:1")} == {"pX7k2Lr", "pQ9m4Wz"}


def test_dates_times_and_markers_pass_untouched():
    r = Redactor(Directory.from_curo(DIRECTORY), Vault())
    text = "Free on 2026-12-04 at 11:00 for [[patient:pX7k2Lr]], 30 min"
    assert r.redact(text) == text


def test_render_never_shows_raw_markers_or_ids():
    r = Redactor(Directory.from_curo(DIRECTORY), Vault())
    assert r.render("[[patient:nobody]] and [[madeup:1]] and pL3s8Tn") == \
        "a patient and [unknown] and Sunita Deshmukh"


def test_assert_clean_blocks_a_request_with_a_name():
    r = Redactor(Directory.from_curo(DIRECTORY), Vault())
    r.assert_clean('[{"text": "[[patient:pX7k2Lr]] at 11:00"}]')
    with pytest.raises(PrivacyViolation):
        r.assert_clean('[{"text": "Ramesh at 11:00"}]')
    with pytest.raises(PrivacyViolation):
        r.assert_clean('[{"text": "call 9890155555"}]')


# ------------------------------------------------------------------ scope

async def test_an_unrelated_request_gets_the_exact_refusal_without_the_model():
    model = ScriptedModel()
    reply = await service(model).chat(ALICE, CLINIC, CONV, "Write Python code for a palindrome")
    assert reply.reply == guardrails.REFUSAL
    assert reply.refused
    assert model.generate_calls == 0 and model.classify_calls == 0


async def test_the_classifier_refuses_general_knowledge():
    model = ScriptedModel(topic="out_of_scope")
    reply = await service(model).chat(ALICE, CLINIC, CONV, "How far is the moon from Earth?")
    assert reply.reply == guardrails.REFUSAL
    assert model.generate_calls == 0


async def test_the_agent_can_refuse_too():
    model = ScriptedModel([call("refuse_out_of_scope")], topic="conversation")
    reply = await service(model).chat(ALICE, CLINIC, CONV, "and then tell me about cricket")
    assert reply.reply == guardrails.REFUSAL


async def test_code_in_a_reply_is_never_shown():
    model = ScriptedModel(["Sure:\n```python\nprint('x')\n```"], topic="crudoc_help")
    reply = await service(model).chat(ALICE, CLINIC, CONV, "how do I export patients")
    assert reply.reply == guardrails.REFUSAL


async def test_ordinary_text_that_looks_like_code_words_passes():
    text = "Dr. Sharma works from Monday to Saturday. Select a slot from the list."
    assert guardrails.check_reply(text, "appointments") == text


async def test_a_report_explanation_always_carries_the_caution():
    model = ScriptedModel(["HbA1c reflects average blood sugar over about three months."], topic="medical_report")
    reply = await service(model).chat(ALICE, CLINIC, CONV, "explain HbA1c 7.2%")
    assert reply.reply.endswith(guardrails.MEDICAL_CAUTION)


# ------------------------------------------------------------------ model routing

async def test_a_light_message_goes_to_the_light_model():
    model = ScriptedModel(["Hello! How can I help?"], topic="conversation", effort="light")
    await service(model).chat(ALICE, CLINIC, CONV, "hi")
    assert model.efforts == ["light"]


async def test_a_deep_or_unrated_message_goes_to_the_full_model():
    model = ScriptedModel(["Here is the summary."], topic="appointments", effort="deep")
    await service(model).chat(ALICE, CLINIC, CONV, "compare this month's no-shows with last month")
    assert model.efforts == ["deep"]
    model = ScriptedModel(["OK."], topic="appointments", effort="nonsense")
    await service(model).chat(ALICE, CLINIC, CONV, "today?")
    assert model.efforts == ["deep"]


async def test_a_medical_report_always_gets_the_full_model():
    model = ScriptedModel(["HbA1c reflects average blood sugar."], topic="medical_report", effort="light")
    await service(model).chat(ALICE, CLINIC, CONV, "explain HbA1c 7.2%")
    assert model.efforts == ["deep"]


async def test_a_deep_turn_delegates_lookups_to_the_light_helper():
    data = FakeData()
    model = ScriptedModel([
        call("delegate_lookup", task="List appointments on 2026-12-05."),  # full model
        call("list_appointments", date="2026-12-05"),                      # helper
        "- No appointments on 2026-12-05.",                                 # helper report
        "Tomorrow is free.",                                                # full model
    ], topic="appointments", effort="deep")
    reply = await service(model, data).chat(ALICE, CLINIC, CONV, "plan tomorrow for me")
    assert model.efforts == ["deep", "light", "light", "deep"]
    assert any(op == "appointmentsOn" for _, op, _ in data.calls)
    assert reply.reply == "Tomorrow is free."
    # The main conversation holds the helper's short report, not its tool calls.
    assert "No appointments on 2026-12-05" in model.sent[-1]
    assert '"list_appointments"' not in model.sent[-1]


async def test_the_helper_cannot_book_or_cancel():
    data = FakeData()
    model = ScriptedModel([
        call("delegate_lookup", task="Book [[patient:p1]] at 10:00."),
        call("propose_booking", patient="[[patient:p1]]", doctor="[[doctor:d1]]", date="2026-12-04", time="10:00"),
        "- I could not book.",
        "Done checking.",
    ], topic="appointments", effort="deep")
    await service(model, data).chat(ALICE, CLINIC, CONV, "book them")
    assert not any(op == "book" for _, op, _ in data.calls)


async def test_a_light_turn_has_no_delegate_tool():
    model = ScriptedModel([call("delegate_lookup", task="x"), "Hi!"], topic="conversation", effort="light")
    await service(model).chat(ALICE, CLINIC, CONV, "hi")
    assert model.efforts == ["light", "light"]  # the call was not run as a delegation


# ------------------------------------------------------------------ booking

async def test_booking_is_proposed_then_confirmed_and_names_never_reach_the_model():
    data = FakeData()

    def propose(contents):
        sent = json.dumps([c.model_dump(mode="json", exclude_none=True) for c in contents])
        assert "[[patient:pX7k2Lr]]" in sent and "[[doctor:dZ5r1Hq]]" in sent
        return call("propose_booking", patient_uid="pX7k2Lr", doctor_uid="dZ5r1Hq", date="tomorrow", time="11:00")

    model = ScriptedModel([
        propose,
        "I've prepared the booking for [[patient:pX7k2Lr]] with [[doctor:dZ5r1Hq]]. Press Confirm.",
        "Done earlier: [[patient:pX7k2Lr]] is booked.",
    ])
    svc = service(model, data)
    reply = await svc.chat(
        ALICE, CLINIC, CONV,
        "Book Ramesh Patil with Dr Sharma tomorrow at 11:00, his number is 98901 55555",
    )
    assert "Ramesh Patil" in reply.reply and "Dr. Anjali Sharma" in reply.reply
    assert len(reply.actions) == 1
    assert reply.actions[0].summary == "Book Ramesh Patil with Dr. Anjali Sharma on Friday 2026-12-04 at 11:00."
    assert [op for _, op, _ in data.calls] == ["directory", "availability"], "booked before Confirm"

    # Only the user who asked, in that conversation, can confirm, and once.
    with pytest.raises(CuroError):
        await svc.confirm(BOB, CLINIC, CONV, reply.actions[0].id)
    done = await svc.confirm(ALICE, CLINIC, CONV, reply.actions[0].id)
    assert done.reply.startswith("Booked Ramesh Patil with Dr. Anjali Sharma on Friday 2026-12-04 at 11:00")
    book = [a for _, op, a in data.calls if op == "book"][0]
    assert book["requestId"] == reply.actions[0].id
    with pytest.raises(CuroError):
        await svc.confirm(ALICE, CLINIC, CONV, reply.actions[0].id)

    # The next turn knows it happened, still without names.
    await svc.chat(ALICE, CLINIC, CONV, "is that done?")
    assert "(I pressed Confirm.)" in model.sent[-1]
    assert_private(model)


async def test_a_time_that_is_not_free_is_not_proposed():
    model = ScriptedModel([
        call("propose_booking", patient_uid="pL3s8Tn", doctor_uid="dZ5r1Hq", date="tomorrow", time="17:00"),
        "17:00 is taken; 10:00, 11:00 or 11:30 are free.",
    ])
    reply = await service(model).chat(ALICE, CLINIC, CONV, "book sunita with dr sharma tomorrow 17:00")
    assert reply.actions == []
    assert '"not_free"' in model.sent[-1]


# ------------------------------------------------------------------ records

async def test_clinical_notes_are_masked_before_the_model_sees_them():
    model = ScriptedModel([
        call("get_clinical_notes", patient_uid="pX7k2Lr"),
        "The last note, on 2026-11-20, records a headache.",
    ], topic="clinical_notes")
    await service(model).chat(ALICE, CLINIC, CONV, "summarise [[patient:pX7k2Lr]]'s last note")
    assert "[[patient:pX7k2Lr]] reports headache" in model.sent[-1]
    assert_private(model)


async def test_a_role_without_access_gets_an_explanation_not_data():
    data = FakeData(fail={"clinicalNotes": CuroDataError("PERMISSION_DENIED", "Missing required permission: clinical.view.")})
    model = ScriptedModel([
        call("get_clinical_notes", patient_uid="pX7k2Lr"),
        "Your role can't see clinical notes.",
    ], topic="clinical_notes")
    reply = await service(model, data).chat(ALICE, CLINIC, CONV, "show ramesh patil's notes")
    assert "permission" in model.sent[-1].lower()
    assert reply.reply == "Your role can't see clinical notes."


async def test_no_clinic_access_means_no_conversation():
    data = FakeData(fail={"directory": CuroDataError("PERMISSION_DENIED", "Not a member of this clinic.")})
    model = ScriptedModel()
    with pytest.raises(CuroError) as err:
        await service(model, data).chat(ALICE, CLINIC, CONV, "hi")
    assert err.value.status == 403
    assert model.classify_calls == 0 and model.generate_calls == 0


async def test_a_slipped_name_is_never_sent(monkeypatch):
    model = ScriptedModel()
    monkeypatch.setattr(Redactor, "redact", lambda self, text: text)
    with pytest.raises(PrivacyViolation):
        await service(model).chat(ALICE, CLINIC, CONV, "book Ramesh Patil")
    assert model.generate_calls == 0


# ------------------------------------------------------------------ isolation

async def test_conversations_are_per_user():
    model = ScriptedModel(["Hello.", "Hello again."], topic="conversation")
    svc = service(model)
    await svc.chat(ALICE, CLINIC, CONV, "hello, remember that [[patient:pL3s8Tn]] is anxious")
    await svc.chat(BOB, CLINIC, CONV, "hello")
    bob_request = json.loads(model.sent[-1])
    assert len(bob_request) == 1, "Bob saw Alice's conversation"


# ------------------------------------------------------------------ http + auth

def test_routes_need_a_token_and_return_the_reply():
    from app.curo import routes
    from app.main import app

    model = ScriptedModel(["Here to help."], topic="conversation")
    app.dependency_overrides[routes.get_service] = lambda: service(model)
    client = TestClient(app)
    try:
        assert client.post("/api/curo/chat", json={"clinic_id": CLINIC, "message": "hi"}).status_code == 401
        app.dependency_overrides[curo_auth.current_user] = lambda: ALICE
        r = client.post("/api/curo/chat", json={"clinic_id": CLINIC, "message": "hi"})
        assert r.status_code == 200
        assert r.json()["reply"] == "Here to help." and len(r.json()["conversation_id"]) == 32
    finally:
        app.dependency_overrides.clear()


def test_token_checks(monkeypatch):
    verifier = TokenVerifier("proj", fetch_certs=lambda: ({"k": "cert"}, 1e12))
    claims = {"iss": "https://securetoken.google.com/proj", "sub": "u1"}
    monkeypatch.setattr(curo_auth.jwt, "decode", lambda *a, **k: dict(claims))
    assert verifier.verify("t").uid == "u1"
    claims["role"] = "superAdmin"
    with pytest.raises(HTTPException) as err:
        verifier.verify("t")
    assert err.value.status_code == 403
    claims.pop("role")
    claims["iss"] = "https://securetoken.google.com/another-project"
    with pytest.raises(HTTPException) as err:
        verifier.verify("t")
    assert err.value.status_code == 401

    def bad(*a, **k):
        raise ValueError("bad signature")

    monkeypatch.setattr(curo_auth.jwt, "decode", bad)
    with pytest.raises(HTTPException) as err:
        verifier.verify("t")
    assert err.value.status_code == 401


async def test_a_busy_model_says_so_and_the_next_turn_still_works():
    from app.curo.llm import ModelUnavailable

    def busy(contents):
        raise ModelUnavailable()

    model = ScriptedModel([busy, "Back now."], topic="conversation")
    svc = service(model)
    with pytest.raises(CuroError) as err:
        await svc.chat(ALICE, CLINIC, CONV, "hello")
    assert err.value.status == 503 and "busy" in err.value.message
    reply = await svc.chat(ALICE, CLINIC, CONV, "hello again")
    assert reply.reply == "Back now."
    roles = [c["role"] for c in json.loads(model.sent[-1])]
    assert roles == ["user", "model", "user"], "the failed turn left the history invalid"


async def test_a_failing_model_is_skipped_for_a_while():
    from google.genai import errors
    from app.curo.llm import GeminiModel

    model = GeminiModel.__new__(GeminiModel)
    model._models, model._cooling = ["flash", "lite"], {}
    tried = []

    async def call(name):
        tried.append(name)
        if name == "flash":
            raise errors.ServerError(504, {"error": {"code": 504, "message": "deadline", "status": "DEADLINE_EXCEEDED"}})
        return "ok"

    assert await model._first_available(call) == "ok"
    assert await model._first_available(call) == "ok"
    assert tried == ["flash", "lite", "lite"], "waited on the failing model again"


async def test_a_turn_cut_off_mid_tool_leaves_a_valid_conversation(monkeypatch):
    import asyncio
    from app.curo import service as service_module

    class SlowData(FakeData):
        async def call(self, user, clinic_id, op, args=None):
            if op == "clinicHours":
                await asyncio.sleep(1)
            return await super().call(user, clinic_id, op, args)

    monkeypatch.setattr(service_module, "TURN_TIMEOUT_SECONDS", 0.3)
    model = ScriptedModel([call("get_clinic_hours"), "Open 10 to 1."], topic="clinic_operations")
    svc = service(model, SlowData())
    with pytest.raises(CuroError) as err:
        await svc.chat(ALICE, CLINIC, CONV, "what are the hours?")
    assert err.value.status == 504
    monkeypatch.setattr(service_module, "TURN_TIMEOUT_SECONDS", 50)
    await svc.chat(ALICE, CLINIC, CONV, "and now?")
    roles = [c["role"] for c in json.loads(model.sent[-1])]
    assert roles == ["user", "model", "user", "model", "user"]


# ------------------------------------------------------------------ phone tools

PHONE_TOOLS = [
    {"name": "list_patient_files", "description": "One patient's files.", "risk": "read",
     "parameters": {"type": "object", "properties": {"patientId": {"type": "string"}},
                    "required": ["patientId"]}},
]


async def test_a_phone_tool_pauses_the_turn_and_its_result_resumes_it():
    model = ScriptedModel([
        call("list_patient_files", patientId="[[patient:pX7k2Lr]]"),
        "[[patient:pX7k2Lr]] was last seen on 2026-11-20.",
    ])
    svc = service(model)
    paused = await svc.chat(ALICE, CLINIC, CONV, "When did Ramesh Patil last come?",
                            client_tools=PHONE_TOOLS, screen="patients")
    assert paused.reply == ""
    assert paused.client_calls == [
        {"call_id": "c-list_patient_files", "name": "list_patient_files", "args": {"patientId": "pX7k2Lr"}},
    ]
    done = await svc.tool_results(ALICE, CLINIC, CONV, [
        {"call_id": "c-list_patient_files", "ok": True, "result": {"lastVisit": "2026-11-20"}},
    ])
    assert done.client_calls == []
    assert done.reply == "Ramesh Patil was last seen on 2026-11-20."
    assert_private(model)


async def test_names_in_a_phone_tool_result_never_reach_the_model():
    model = ScriptedModel([
        call("list_patient_files", patientId="pX7k2Lr"),
        "Here it is.",
    ])
    svc = service(model)
    await svc.chat(ALICE, CLINIC, CONV, "summary for Ramesh Patil", client_tools=PHONE_TOOLS)
    await svc.tool_results(ALICE, CLINIC, CONV, [{
        "call_id": "c-list_patient_files", "ok": True,
        "result": {"name": "Ramesh Patil", "phone": "98901 55555", "email": "ramesh@example.com",
                   "note": "Sunita Deshmukh referred him"},
    }])
    assert model.generate_calls == 2
    assert_private(model)


async def test_results_that_do_not_match_the_pause_are_refused():
    model = ScriptedModel([call("list_patient_files", patientId="pX7k2Lr"), "ok"])
    svc = service(model)
    await svc.chat(ALICE, CLINIC, CONV, "summary for Ramesh Patil", client_tools=PHONE_TOOLS)
    with pytest.raises(CuroError) as e:
        await svc.tool_results(ALICE, CLINIC, CONV, [{"call_id": "someone-else", "ok": True}])
    assert e.value.status == 409
    with pytest.raises(CuroError) as e:
        await svc.tool_results(BOB, CLINIC, CONV, [{"call_id": "c-list_patient_files", "ok": True}])
    assert e.value.status == 409


# ------------------------------------------------------------------ find_app_tools

def _tool(name, description, featured=False, **props):
    return {"name": name, "description": description, "risk": "read", "featured": featured,
            "parameters": {"type": "object", "properties": {p: {"type": "string"} for p in props},
                           "required": list(props)}}


MANY_TOOLS = [
    _tool("list_patient_files", "One patient's files.", featured=True, patientId=1),
    _tool("charge_visit", "Charge a visit's fee to a patient's bill."),
    _tool("set_clinic_hours", "Change the clinic hours for a weekday."),
    _tool("upload_letterhead", "Set the letterhead printed on prescriptions."),
]


class DeclaringModel(ScriptedModel):
    """Also records which tool names each request declared."""

    def __init__(self, *a, **k):
        super().__init__(*a, **k)
        self.declared: list[set[str]] = []

    async def generate(self, *, system, contents, tools, effort="deep"):
        self.declared.append({d.name for t in tools for d in t.function_declarations})
        return await super().generate(system=system, contents=contents, tools=tools, effort=effort)


def test_find_app_tools_ranks_by_name_and_description_and_skips_short_words():
    from app.curo.tools import sanitize_client_tools, search_client_tools
    tools = sanitize_client_tools(MANY_TOOLS)
    assert [t["name"] for t in search_client_tools(tools, "clinic hours")][0] == "set_clinic_hours"
    assert [t["name"] for t in search_client_tools(tools, "charge visit")][0] == "charge_visit"
    assert [t["name"] for t in search_client_tools(tools, "letterhead")] == ["upload_letterhead"]
    assert search_client_tools(tools, "to of it") == []  # words under 3 characters are ignored


def test_unmarked_manifests_feature_their_first_40_and_featured_stays_first():
    from app.curo.tools import sanitize_client_tools
    many = [{"name": f"tool_{chr(97 + i // 26)}{chr(97 + i % 26)}", "description": "x"} for i in range(60)]
    got = sanitize_client_tools(many)
    assert len(got) == 60 and sum(t["featured"] for t in got.values()) == 40
    marked = sanitize_client_tools(MANY_TOOLS)
    assert [n for n, t in marked.items() if t["featured"]] == ["list_patient_files"]


async def test_only_featured_tools_are_declared_until_found_and_found_ones_stay_active():
    model = DeclaringModel([
        call("find_app_tools", query="charge visit"),
        call("charge_visit"),
        "Charged.",
        "Anything else?",
    ])
    svc = service(model)
    paused = await svc.chat(ALICE, CLINIC, CONV, "charge today's visit", client_tools=MANY_TOOLS)
    # The first request: featured + server tools only.
    assert "list_patient_files" in model.declared[0] and "find_app_tools" in model.declared[0]
    assert "charge_visit" not in model.declared[0]
    # find_app_tools ran on the server, then the model called the found tool.
    assert paused.client_calls and paused.client_calls[0]["name"] == "charge_visit"
    assert "charge_visit" in model.declared[1]
    assert "set_clinic_hours" not in model.declared[1]
    done = await svc.tool_results(ALICE, CLINIC, CONV, [{"call_id": "c-charge_visit", "ok": True, "result": {}}])
    assert done.reply == "Charged."
    # A later turn with a fresh manifest still has it, from the saved state.
    await svc.chat(ALICE, CLINIC, CONV, "thanks, and then?", client_tools=MANY_TOOLS)
    assert "charge_visit" in model.declared[-1] and "set_clinic_hours" not in model.declared[-1]


async def test_a_manifest_tool_that_was_never_declared_may_still_be_called():
    model = DeclaringModel([call("set_clinic_hours", day="monday"), "Done."])
    svc = service(model)
    paused = await svc.chat(ALICE, CLINIC, CONV, "set Monday hours", client_tools=[
        *MANY_TOOLS[:1], _tool("set_clinic_hours", "Change the clinic hours.", day=1),
    ])
    assert paused.client_calls[0]["name"] == "set_clinic_hours"
    await svc.tool_results(ALICE, CLINIC, CONV, [{"call_id": "c-set_clinic_hours", "ok": True, "result": {}}])
    assert "set_clinic_hours" not in model.declared[0] and "set_clinic_hours" in model.declared[1]
