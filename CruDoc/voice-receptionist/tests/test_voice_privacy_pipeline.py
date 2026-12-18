"""
The voice privacy layer wired into Pipecat and the tool executor.

Needs the app's real dependencies (pipecat, sqlalchemy), so it is skipped
where they are not installed; the pure logic is covered in
test_voice_privacy.py.
"""
import json
import uuid
from datetime import datetime

import pytest

pytest.importorskip("pipecat")
pytest.importorskip("sqlalchemy")

from pipecat.frames.frames import (  # noqa: E402
    LLMContextFrame,
    LLMFullResponseEndFrame,
    LLMFullResponseStartFrame,
    LLMTextFrame,
    TranscriptionFrame,
    TTSSpeakFrame,
)
from pipecat.pipeline.pipeline import Pipeline  # noqa: E402
from pipecat.processors.aggregators.llm_context import LLMContext  # noqa: E402
from pipecat.processors.frame_processor import FrameDirection, FrameProcessor  # noqa: E402
from pipecat.tests.utils import SleepFrame, run_test  # noqa: E402

from app.schemas.appointment import BookingResult, SlotOut  # noqa: E402
from app.schemas.clinic import ResolvedClinic  # noqa: E402
from app.services import appointment_service, transfer_service  # noqa: E402
from app.voice import tools  # noqa: E402
from app.voice.call_session import CallSession  # noqa: E402
from app.voice.privacy import MARKER  # noqa: E402
from app.voice.privacy_processors import build_privacy_processors  # noqa: E402
from app.voice.prompts import build_system_prompt  # noqa: E402
from app.voice.tools import ToolExecutor  # noqa: E402

DOCTOR_ID = str(uuid.uuid4())
SECRETS = ["Rahul", "Sharma", "98765", "9876543210"]


def _clinic():
    return ResolvedClinic(
        clinic_id=uuid.uuid4(),
        name="Smile Clinic",
        timezone="Asia/Kolkata",
        greeting="Hello, welcome to Smile Clinic.",
        ai_instructions=None,
        voice_id=None,
        supported_languages=["en-IN"],
        appointment_provider="crudoc",
        appointment_provider_config={},
        doctors=[
            {
                "id": DOCTOR_ID,
                "name": "Dr. Anjali Mehta",
                "specialization": "Dentist",
                "external_provider_id": "ext-secret-1",
            }
        ],
        receptionist_numbers=["+912212345678"],
    )


def _first_marker(text):
    return MARKER.search(text).group(0)


def _session():
    return CallSession(
        call_id=uuid.uuid4(), clinic=_clinic(), twilio_call_sid="CA1", caller_phone="+919812345678"
    )


# --------------------------------------------------------------- processors


class FakeLLM(FrameProcessor):
    """Stands in for Gemini: records what it was sent and answers with a
    marker split over streamed chunks, like a real streamed reply."""

    def __init__(self, reply_chunks):
        super().__init__()
        self.seen: list[str] = []
        self.seen_context: list = []
        self._chunks = reply_chunks

    async def process_frame(self, frame, direction):
        await super().process_frame(frame, direction)
        if isinstance(frame, TranscriptionFrame):
            self.seen.append(frame.text)
            await self.push_frame(LLMFullResponseStartFrame(), direction)
            for chunk in self._chunks:
                await self.push_frame(LLMTextFrame(text=chunk), direction)
            await self.push_frame(LLMFullResponseEndFrame(), direction)
        elif isinstance(frame, LLMContextFrame):
            self.seen_context.append(json.dumps(frame.context.get_messages()))
        else:
            await self.push_frame(frame, direction)


class Recorder(FrameProcessor):
    """End of the test pipeline: keeps what reached the TTS."""

    def __init__(self):
        super().__init__()
        self.frames: list = []

    async def process_frame(self, frame, direction):
        await super().process_frame(frame, direction)
        if direction == FrameDirection.DOWNSTREAM:
            self.frames.append(frame)
        await self.push_frame(frame, direction)  # the EndFrame must reach the sink


async def _run(processors, frames):
    rec = Recorder()
    await run_test(Pipeline([*processors, rec]), frames_to_send=frames)
    return rec.frames


def _text(frames):
    return [f.text for f in frames if isinstance(f, LLMTextFrame)]


class TestPipelineOrdering:
    @pytest.mark.asyncio
    async def test_llm_sees_markers_and_the_tts_gets_real_words(self):
        privacy = _session().privacy
        mask, guard, restore = build_privacy_processors(privacy)
        llm = FakeLLM(["Thank you ", "[[per", "son:2]]. We will call ", "[[phone:", "3]] to confirm."])
        down = await _run(
            [mask, guard, llm, restore],
            [
                TranscriptionFrame(
                    text="my name is Rahul Sharma, call me on 98765 43210",
                    user_id="u",
                    timestamp="t",
                )
            ],
        )

        assert llm.seen == ["my name is [[person:2]], call me on [[phone:3]]"]
        for secret in SECRETS:
            assert secret not in llm.seen[0]
        spoken = "".join(_text(down))
        assert spoken == "Thank you Rahul Sharma. We will call 98765 43210 to confirm."
        assert all("[" not in t for t in _text(down))

    @pytest.mark.asyncio
    async def test_partial_marker_at_the_end_of_a_reply_is_dropped_not_spoken(self):
        privacy = _session().privacy
        mask, guard, restore = build_privacy_processors(privacy)
        llm = FakeLLM(["All done ", "[[person:"])
        down = await _run(
            [mask, guard, llm, restore],
            [TranscriptionFrame(text="thanks", user_id="u", timestamp="t")],
        )
        assert "".join(_text(down)) == "All done "

    @pytest.mark.asyncio
    async def test_greeting_and_nothing_to_mask_pass_through_unchanged(self):
        privacy = _session().privacy
        mask, guard, restore = build_privacy_processors(privacy)
        llm = FakeLLM(["Sure, ", "what day suits you?"])
        down = await _run(
            [mask, guard, llm, restore],
            [
                TTSSpeakFrame(text="Hello, welcome to Smile Clinic."),
                TranscriptionFrame(text="I would like to book for tomorrow", user_id="u", timestamp="t"),
            ],
        )
        assert llm.seen == ["I would like to book for tomorrow"]
        assert [f.text for f in down if isinstance(f, TTSSpeakFrame)] == ["Hello, welcome to Smile Clinic."]
        assert _text(down) == ["Sure, ", "what day suits you?"]

    @pytest.mark.asyncio
    async def test_name_asked_then_bare_answer_is_masked_end_to_end(self):
        privacy = _session().privacy
        mask, guard, restore = build_privacy_processors(privacy)
        llm = FakeLLM(["May I have your name, please?"])
        await _run(
            [mask, guard, llm, restore],
            [
                TranscriptionFrame(text="I want an appointment", user_id="u", timestamp="t"),
                SleepFrame(sleep=0.2),  # the caller answers after the question was asked
                TranscriptionFrame(text="Vikram Rathore", user_id="u", timestamp="t"),
            ],
        )
        assert llm.seen[0] == "I want an appointment"
        assert "Vikram" not in llm.seen[1] and "[[person:" in llm.seen[1]

    @pytest.mark.asyncio
    async def test_context_with_spoken_names_is_re_masked_before_the_llm(self):
        privacy = _session().privacy
        privacy.mask_user_turn("my name is Rahul Sharma")
        mask, guard, restore = build_privacy_processors(privacy)
        llm = FakeLLM([])
        context = LLMContext(
            messages=[
                {"role": "user", "content": "my name is [[person:2]]"},
                {"role": "assistant", "content": "Thanks Rahul Sharma!"},
            ]
        )
        await _run(
            [mask, guard, llm, restore],
            [LLMContextFrame(context=context)],
        )
        assert "Rahul" not in llm.seen_context[0] and "[[person:2]]" in llm.seen_context[0]

    @pytest.mark.asyncio
    async def test_context_frames_pushed_upstream_after_a_tool_call_are_scrubbed_too(self):
        """The assistant aggregator (end of the pipeline) pushes the context
        back upstream when a tool returns; it reaches the LLM through the
        restore processor, never through the guard."""
        privacy = _session().privacy
        privacy.mask_user_turn("my name is Rahul Sharma")
        _, _, restore = build_privacy_processors(privacy)
        context = LLMContext(messages=[{"role": "assistant", "content": "One moment, Rahul Sharma."}])

        class Aggregator(FrameProcessor):
            async def process_frame(self, frame, direction):
                await super().process_frame(frame, direction)
                await self.push_frame(frame, direction)
                if isinstance(frame, LLMFullResponseEndFrame):
                    await self.push_frame(LLMContextFrame(context=context), FrameDirection.UPSTREAM)

        llm = FakeLLM(["ok"])
        await _run(
            [llm, restore, Aggregator()],
            [TranscriptionFrame(text="hi", user_id="u", timestamp="t")],
        )
        assert "Rahul" not in json.dumps(context.get_messages())


# ------------------------------------------------------------------- prompt


class TestPrompt:
    def test_prompt_explains_markers_and_names_the_callers_number_marker(self):
        session = _session()
        prompt = build_system_prompt(session.clinic, caller_marker=session.caller_marker)
        assert "[[person:" in prompt and "character for character" in prompt
        assert "The caller's own phone number is [[phone:1]]." in prompt
        assert "+919812345678" not in prompt
        assert "Dr. Anjali Mehta" in prompt  # staff names stay


# -------------------------------------------------------------------- tools


class _Spy:
    def __init__(self):
        self.calls = []


@pytest.fixture
def executor(monkeypatch):
    session = _session()
    return ToolExecutor(db=None, session=session), session


class TestToolResultsAreMinimal:
    @pytest.mark.asyncio
    async def test_list_doctors_has_no_provider_ids(self, executor):
        ex, _ = executor
        result = await ex.dispatch("list_doctors", {})
        assert result == {
            "doctors": [{"id": DOCTOR_ID, "name": "Dr. Anjali Mehta", "specialization": "Dentist"}]
        }

    @pytest.mark.asyncio
    async def test_availability_is_slots_only(self, executor, monkeypatch):
        ex, _ = executor

        async def fake(clinic, doctor_id, on_date):
            return [SlotOut(start=datetime(2026, 10, 3, 10), end=datetime(2026, 10, 3, 10, 30))]

        monkeypatch.setattr(appointment_service, "check_availability", fake)
        result = await ex.dispatch("check_availability", {"doctor_id": DOCTOR_ID, "date": "2026-10-03"})
        assert result == {
            "availability_known": True,
            "slots": [{"start": "2026-10-03T10:00:00", "end": "2026-10-03T10:30:00"}],
        }

    @pytest.mark.asyncio
    async def test_booking_resolves_the_marker_for_the_service_and_returns_one_back(self, executor, monkeypatch):
        ex, session = executor
        name_marker = _first_marker(session.privacy.mask_user_turn("my name is Rahul Sharma"))
        seen = {}

        async def fake_book(**kwargs):
            seen.update(kwargs)
            return BookingResult(
                success=True, appointment_id=uuid.uuid4(), external_appointment_id="EXT-777"
            )

        monkeypatch.setattr(appointment_service, "book_appointment", fake_book)
        result = await ex.dispatch(
            "book_appointment",
            {
                "doctor_id": DOCTOR_ID,
                "patient_name": name_marker,
                "slot_start": "2026-10-03T10:00:00",
                "slot_end": "2026-10-03T10:30:00",
                "reason": "toothache",
            },
        )

        assert seen["patient_name"] == "Rahul Sharma"  # the service gets the real name
        assert seen["reason"] == "toothache" and seen["doctor_id"] == DOCTOR_ID
        assert set(result) == {"success", "appointment_id", "patient"}  # no provider id
        assert result["patient"] == name_marker
        assert "Rahul" not in json.dumps(result) and "EXT-777" not in json.dumps(result)
        assert session.appointments_booked == 1

    @pytest.mark.asyncio
    async def test_unknown_name_marker_does_not_book_under_a_made_up_name(self, executor, monkeypatch):
        ex, _ = executor
        seen = {}

        async def fake_book(**kwargs):
            seen.update(kwargs)
            return BookingResult(success=False, reason="The caller's name is required to book")

        monkeypatch.setattr(appointment_service, "book_appointment", fake_book)
        result = await ex.dispatch(
            "book_appointment",
            {
                "doctor_id": DOCTOR_ID,
                "patient_name": "[[person:99]]",
                "slot_start": "2026-10-03T10:00:00",
                "slot_end": "2026-10-03T10:30:00",
            },
        )
        assert seen["patient_name"] == ""
        assert result == {"success": False, "reason": "The caller's name is required to book"}

    @pytest.mark.asyncio
    async def test_failure_reason_that_echoes_the_caller_is_masked(self, executor, monkeypatch):
        ex, session = executor
        marker = _first_marker(session.privacy.mask_user_turn("my name is Rahul Sharma, 98765 43210"))

        async def fake_book(**kwargs):
            return BookingResult(
                success=False,
                reason="Rahul Sharma already booked, call 98765 43210",
                alternative_slots=[SlotOut(start=datetime(2026, 10, 3, 11), end=datetime(2026, 10, 3, 11, 30))],
            )

        monkeypatch.setattr(appointment_service, "book_appointment", fake_book)
        result = await ex.dispatch(
            "book_appointment",
            {"doctor_id": DOCTOR_ID, "patient_name": marker,
             "slot_start": "2026-10-03T10:00:00", "slot_end": "2026-10-03T10:30:00"},
        )
        flat = json.dumps(result)
        for secret in SECRETS:
            assert secret not in flat
        assert result["alternative_slots"] == [{"start": "2026-10-03T11:00:00", "end": "2026-10-03T11:30:00"}]

    @pytest.mark.asyncio
    async def test_transfer_hides_the_number_and_the_name_in_the_reason(self, executor, monkeypatch):
        ex, session = executor
        marker = _first_marker(session.privacy.mask_user_turn("my name is Rahul Sharma"))
        seen = {}

        async def fake_transfer(call_sid, clinic, reason):
            seen["reason"] = reason
            return "+912212345678"

        monkeypatch.setattr(transfer_service, "transfer_call", fake_transfer)
        result = await ex.dispatch("transfer_to_receptionist", {"reason": f"{marker} wants a human"})
        assert result == {"success": True}
        assert seen["reason"] == "the patient wants a human"

    @pytest.mark.asyncio
    async def test_failed_tool_logs_no_vault_values(self, executor, monkeypatch):
        ex, session = executor
        session.privacy.mask_user_turn("my name is Rahul Sharma")
        logged = []
        monkeypatch.setattr(tools.logger, "error", lambda event, **kw: logged.append((event, kw)))

        async def boom(**kwargs):
            raise RuntimeError("provider rejected Rahul Sharma")

        monkeypatch.setattr(appointment_service, "book_appointment", boom)
        result = await ex.dispatch(
            "book_appointment",
            {"doctor_id": DOCTOR_ID, "patient_name": "[[person:2]]",
             "slot_start": "2026-10-03T10:00:00", "slot_end": "2026-10-03T10:30:00"},
        )
        assert result == {"error": "This action could not be completed right now."}
        assert logged and "Rahul" not in json.dumps(logged, default=str)


# ------------------------------------------------------------- known people


class _FakeResult:
    def __init__(self, rows):
        self._rows = rows

    def all(self):
        return self._rows


class _FakeDb:
    def __init__(self, rows=None, fail=False):
        self._rows, self._fail, self.statements = rows or [], fail, []

    async def execute(self, stmt):
        if self._fail:
            raise RuntimeError("db down")
        self.statements.append(str(stmt))
        return _FakeResult(self._rows)


class TestKnownPeople:
    @pytest.mark.asyncio
    async def test_loader_masks_known_names_and_finds_the_caller_by_phone(self):
        from app.voice.known_people import load_known_people

        session = _session()
        db = _FakeDb([("Ramesh Patil", "+919812345678"), ("Meena Joshi", "+919000000001")])
        await load_known_people(db, session)
        assert "clinic_id" in db.statements[0] and "LIMIT" in db.statements[0].upper()
        assert [session.privacy.restore(m) for m in session.caller_patients] == ["Ramesh Patil"]
        assert "Joshi" not in session.privacy.mask_user_turn("it is for joshi")

    @pytest.mark.asyncio
    async def test_a_failing_database_does_not_fail_the_call(self):
        from app.voice.known_people import load_known_people

        session = _session()
        await load_known_people(_FakeDb(fail=True), session)
        assert session.caller_patients == []

    def test_prompt_names_the_callers_earlier_patients_by_marker_only(self):
        session = _session()
        session.know_people([("Ramesh Patil", "+919812345678")])
        prompt = build_system_prompt(
            session.clinic, caller_marker=session.caller_marker, caller_patients=session.caller_patients
        )
        assert "[[patient:k1]]" in prompt and "Ramesh" not in prompt and "Patil" not in prompt

    def test_clinic_name_and_speciality_words_are_not_read_as_names(self):
        session = _session()
        said = "Is the Smile Clinic Dentist free on Saturday"
        assert session.privacy.mask_user_turn(said) == said

    def test_prompt_asks_for_name_and_reason_as_separate_questions(self):
        prompt = build_system_prompt(_session().clinic)
        assert "its own short" in prompt and "separate question" in prompt
