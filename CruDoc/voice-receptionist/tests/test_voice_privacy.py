"""
Voice privacy layer (app/voice/privacy.py): what the LLM may see, what the
caller hears, and the streaming restore. Pure logic: no Pipecat needed.

Known blind spot, asserted below so it stays visible: a name the STT heard
that has no cue ("my name is", "this is", "son of", ...) and is not the
answer to a "what is your name" question reaches the LLM unmasked.
"""
import pytest

from app.voice.privacy import MARKER, CallPrivacy


@pytest.fixture
def privacy():
    p = CallPrivacy()
    p.protect_words(["Dr. Anjali Sharma"])
    return p


def _markers(text):
    return [m.group(0) for m in MARKER.finditer(text)]


class TestNamesByCue:
    @pytest.mark.parametrize(
        "said, secret",
        [
            ("Hi, my name is Rahul Sharma and I want an appointment", "Rahul"),
            ("This is Priya Nair calling about a cleaning", "Priya"),
            ("I'm Kavita Joshi", "Kavita"),
            ("I'm calling for my son Aarav, he has a toothache", "Aarav"),
            ("my wife is Sunita Deshmukh", "Sunita"),
            ("book an appointment for Rahul Verma on Monday", "Verma"),
            ("it is for Mrs. Kulkarni", "Kulkarni"),
            ("patient is son of Ramesh Patil", "Patil"),
            ("please book it under Neha Gupta", "Gupta"),
        ],
    )
    def test_english_cues(self, privacy, said, secret):
        out = privacy.mask_user_turn(said)
        assert secret not in out and "[[person:" in out

    @pytest.mark.parametrize(
        "said, secret",
        [
            ("मेरा नाम राहुल शर्मा है और मुझे कल का समय चाहिए", "राहुल"),
            ("माझं नाव सिया पाटील आहे", "सिया"),
            ("मेरी बेटी आर्या के लिए अपॉइंटमेंट चाहिए", "आर्या"),
            ("mera naam Amit Kumar hai", "Amit"),
            ("main Rahul bol raha hoon", "Rahul"),
            ("मी सिया बोलतेय", "सिया"),
            ("श्रीमती कुलकर्णी का अपॉइंटमेंट", "कुलकर्णी"),
        ],
    )
    def test_hindi_and_marathi_cues(self, privacy, said, secret):
        out = privacy.mask_user_turn(said)
        assert secret not in out and "[[person:" in out

    def test_the_request_around_the_name_is_kept(self, privacy):
        out = privacy.mask_user_turn("my name is Rahul Sharma and I want an appointment tomorrow")
        assert out.startswith("my name is [[person:") and out.endswith("and I want an appointment tomorrow")

    @pytest.mark.parametrize(
        "said",
        [
            "I am calling to book an appointment",
            "this is regarding my tooth",
            "I am in a lot of pain",
            "I'm looking for a slot on Monday",
            "I want to see Dr. Sharma tomorrow at 10 30",
            "book it for tomorrow morning",
        ],
    )
    def test_ordinary_sentences_are_left_alone(self, privacy, said):
        assert privacy.mask_user_turn(said) == said

    def test_same_person_gets_the_same_marker(self, privacy):
        first = privacy.mask_user_turn("my name is Rahul")
        second = privacy.mask_user_turn("my name is Rahul Sharma")
        third = privacy.mask_user_turn("Rahul will come at ten")
        assert _markers(first) == _markers(second) == [_markers(third)[0]]
        assert privacy.restore(first) == "my name is Rahul Sharma"  # longer form kept

    def test_staff_name_words_are_not_masked_after_a_caller_shares_a_surname(self, privacy):
        privacy.mask_user_turn("my name is Amit Sharma")
        assert privacy.mask_user_turn("I want Dr. Sharma") == "I want Dr. Sharma"

    def test_blind_spot_bare_name_without_cue_or_question_reaches_the_llm(self, privacy):
        assert privacy.mask_user_turn("Vikram Rathore") == "Vikram Rathore"


class TestBareAnswerToANameQuestion:
    def test_masked_after_the_assistant_asked(self, privacy):
        privacy.note_assistant_text("Sure. May I have your name, please?")
        out = privacy.mask_user_turn("Vikram Rathore")
        assert out.startswith("[[person:") and "Vikram" not in out
        assert privacy.restore(out) == "Vikram Rathore"

    def test_fillers_stay_and_the_name_goes(self, privacy):
        privacy.note_assistant_text("What is your name?")
        out = privacy.mask_user_turn("it's Neha Kulkarni ji")
        assert out.startswith("it's [[person:") and out.endswith("ji") and "Neha" not in out

    def test_devanagari_answer(self, privacy):
        privacy.note_assistant_text("आपका नाम बताइए?")
        out = privacy.mask_user_turn("नमस्ते मैं सुरेश")
        assert "सुरेश" not in out and "[[person:" in out

    def test_a_non_name_answer_is_not_masked_and_clears_the_expectation(self, privacy):
        privacy.note_assistant_text("What is your name?")
        assert privacy.mask_user_turn("yes tomorrow") == "yes tomorrow"
        assert privacy.mask_user_turn("Vikram Rathore") == "Vikram Rathore"  # no longer expected

    def test_no_question_no_assumption(self, privacy):
        privacy.note_assistant_text("Which doctor would you like to see?")
        assert privacy.mask_user_turn("Anjali") == "Anjali"


class TestNumbersAndIds:
    @pytest.mark.parametrize(
        "said",
        [
            "my number is 9876543210",
            "call 98765 43210",
            "call +91 98765 43210",
            "call 098765-43210",
            "mera number 98765-43210 hai",
            "मेरा नंबर ९८७६५४३२१० है",
            "nine eight seven six five four three two one zero",
            "9 8 7 6 5 4 3 2 1 0",
        ],
    )
    def test_phone_formats(self, privacy, said):
        out = privacy.mask_user_turn(said)
        assert "[[phone:" in out
        assert "98765" not in out and "९८७६५" not in out and "nine eight" not in out

    def test_phone_round_trips_to_what_the_caller_said(self, privacy):
        out = privacy.mask_user_turn("my number is 98765 43210 please")
        assert privacy.restore(out) == "my number is 98765 43210 please"

    def test_aadhaar_abha_pan(self, privacy):
        out = privacy.mask_user_turn(
            "aadhaar 1234 5678 9012, abha 91-1234-5678-9012, pan ABCDE1234F, abha id rahul@abdm"
        )
        assert "1234" not in out and "ABCDE" not in out and "abdm" not in out
        assert _markers(out) and all(m.startswith("[[id:") or m.startswith("[[email:") for m in _markers(out))

    def test_email_plain_and_spoken(self, privacy):
        assert "rahul" not in privacy.mask_user_turn("it is rahul.s@gmail.com")
        assert "gmail" not in privacy.mask_user_turn("rahul at gmail dot com")

    @pytest.mark.parametrize(
        "said",
        ["my date of birth is 5th March 1990", "I was born on 12/03/1985", "DOB 12-03-1985", "जन्मतिथि 12/03/1985 है"],
    )
    def test_date_of_birth(self, privacy, said):
        out = privacy.mask_user_turn(said)
        assert "[[dob:" in out and "1990" not in out and "1985" not in out

    def test_appointment_dates_and_times_are_kept(self, privacy):
        said = "I need 10 30 on 03/10/2026 or the 4th of October"
        assert privacy.mask_user_turn(said) == said

    def test_address_and_pin(self, privacy):
        out = privacy.mask_user_turn("I live at 12 MG Road, Pune 411001 and I need a root canal")
        assert "MG Road" not in out and out.endswith("and I need a root canal")
        assert "411001" not in privacy.mask_user_turn("my pincode is 411 001").replace(" ", "")

    def test_caller_own_number_is_known_from_the_start(self, privacy):
        marker = privacy.know_phone("+919876543210")
        assert marker == "[[phone:1]]" and privacy.restore(marker) == "+919876543210"
        assert privacy.mask_user_turn("use +919876543210") == "use [[phone:1]]"
        assert privacy.know_phone("local-browser") is None


class TestRestore:
    def test_round_trip_for_every_kind(self, privacy):
        said = "I'm Rahul Sharma, 9876543210, rahul@x.com, born 5th March 1990, aadhaar 1234 5678 9012"
        masked = privacy.mask_user_turn(said)
        for secret in ("Rahul", "9876543210", "rahul@x.com", "1990", "1234"):
            assert secret not in masked
        assert privacy.restore(masked) == said

    def test_unknown_marker_is_spoken_generically_not_as_brackets(self, privacy):
        out = privacy.restore("Hello [[person:99]], your number is [[phone:7]] and [[bogus]] ok [[dangling")
        assert "[[" not in out and "]]" not in out
        assert "the patient" in out and "the number" in out

    def test_directory_people_restore_to_display_names(self):
        from app.curo.privacy import Directory

        p = CallPrivacy(Directory.from_curo({"patients": [{"uid": "pX7k2Lr", "first": "Ramesh", "last": "Patil"}]}))
        assert p.mask_user_turn("this is Ramesh Patil") == "this is [[patient:pX7k2Lr]]"
        assert p.restore("Hello [[patient:pX7k2Lr]]") == "Hello Ramesh Patil"
        assert p.restore("Hello [[patient:nope]]") == "Hello the patient"

    def test_resolve_for_tool_arguments(self, privacy):
        name = _markers(privacy.mask_user_turn("my name is Rahul Sharma"))[0]
        assert privacy.resolve({"patient_name": name, "doctor_id": "abc-123"}) == {
            "patient_name": "Rahul Sharma",
            "doctor_id": "abc-123",
        }
        assert privacy.resolve("[[person:42]]") == ""  # unknown: the tool sees nothing

    def test_generic_replaces_markers_for_logs_and_labels(self, privacy):
        out = privacy.mask_user_turn("my name is Rahul Sharma")
        assert privacy.generic(out) == "my name is the patient"

    def test_counts_contain_no_values(self, privacy):
        privacy.mask_user_turn("my name is Rahul Sharma, number 9876543210")
        counts = privacy.counts()
        assert counts == {"person": 1, "phone": 1}


class TestStreaming:
    def _stream(self, privacy, chunks):
        r = privacy.new_stream_restorer()
        out = [r.feed(c) for c in chunks]
        out.append(r.flush())
        return out

    def test_marker_split_across_chunks(self, privacy):
        marker = _markers(privacy.mask_user_turn("my name is Rahul Sharma"))[0]
        for cut in range(1, len(marker)):
            parts = self._stream(privacy, ["Thank you ", marker[:cut], marker[cut:], ", noted."])
            assert "".join(parts) == "Thank you Rahul Sharma, noted."
            assert all("[" not in p for p in parts)  # brackets never reach the TTS

    def test_text_without_markers_streams_through_unchanged_and_immediately(self, privacy):
        parts = self._stream(privacy, ["Hello ", "there, ", "how can I help?"])
        assert parts[:3] == ["Hello ", "there, ", "how can I help?"]

    def test_lone_bracket_is_released_when_it_is_not_a_marker(self, privacy):
        assert "".join(self._stream(privacy, ["a [", "b"])) == "a [b"

    def test_unterminated_marker_is_dropped_at_the_end_of_the_response(self, privacy):
        assert "".join(self._stream(privacy, ["See [[person:", "3"])) == "See "

    def test_unknown_marker_while_streaming(self, privacy):
        assert "".join(self._stream(privacy, ["Hi [[per", "son:77]]!"])) == "Hi the patient!"

    def test_discard_forgets_a_half_marker(self, privacy):
        r = privacy.new_stream_restorer()
        r.feed("Hi [[pers")
        r.discard()
        assert r.feed("fresh") == "fresh"


class TestContextScrub:
    def test_spoken_real_names_are_masked_again_before_the_next_llm_call(self, privacy):
        masked = privacy.mask_user_turn("my name is Rahul Sharma, number 98765 43210")
        messages = [
            {"role": "user", "content": masked},
            {"role": "assistant", "content": "Thanks Rahul Sharma, we will call 98765 43210."},
            {"role": "assistant", "content": [{"type": "text", "text": "Rahul, one moment"}]},
            {"role": "tool", "content": '{"appointment_id": "1234-5678-9012-3456"}'},
        ]
        assert privacy.scrub_messages(messages) == 2
        flat = str(messages)
        assert "Rahul" not in flat and "98765" not in flat
        assert messages[3]["content"] == '{"appointment_id": "1234-5678-9012-3456"}'  # tool ids are exact
