"""
Voice privacy layer (app/voice/privacy.py): what the LLM may see, what the
caller hears, and the streaming restore. Pure logic: no Pipecat needed.

Names are caught by cue, by capital letter (any capitalised word that is not
clinic vocabulary), by being spelled out, and by the clinic's known-people
list. Blind spots, asserted below so they stay visible: a name the STT wrote
without a capital letter, and a sentence-opening name with nothing around it.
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

    def test_blind_spot_lowercase_name_without_cue_reaches_the_llm(self, privacy):
        assert privacy.mask_user_turn("vikram rathore") == "vikram rathore"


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
        assert privacy.mask_user_turn("vikram rathore") == "vikram rathore"  # no longer expected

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


class TestCapitalisedWords:
    """Sarvam STT is properly cased: a capitalised word that is not clinic
    vocabulary is a name or a place, cue or no cue."""

    @pytest.mark.parametrize(
        "said, secret",
        [
            ("Yes the patient is coming with Vikram Rathore", "Rathore"),
            ("Thank you. Vikram Rathore.", "Vikram"),
            ("Vikram Rathore", "Rathore"),
            ("Vikram.", "Vikram"),
            ("Rahul is coming at ten", "Rahul"),
            ("Please call Suresh back", "Suresh"),
            ("Namaste Meena ji, I need a slot", "Meena"),
            ("Dr. Rathod referred me", "Rathod"),  # not this clinic's doctor
        ],
    )
    def test_unknown_capitalised_names_are_masked_without_a_cue(self, privacy, said, secret):
        out = privacy.mask_user_turn(said)
        assert secret not in out and "[[person:" in out, out

    @pytest.mark.parametrize(
        "said, secret",
        [
            ("I am coming from Kothrud tomorrow", "Kothrud"),
            ("I work near Shivaji Nagar", "Shivaji"),
            ("We are in Pune", "Pune"),
        ],
    )
    def test_places_are_masked_as_places(self, privacy, said, secret):
        out = privacy.mask_user_turn(said)
        assert secret not in out and "[[place:" in out, out

    def test_places_and_names_round_trip_to_what_was_said(self, privacy):
        said = "Namaste, I am coming from Kothrud with Vikram Rathore"
        assert privacy.restore(privacy.mask_user_turn(said)) == said

    def test_the_rest_of_the_sentence_is_kept(self, privacy):
        out = privacy.mask_user_turn("Yes it is Suresh Kamat on Monday at 10 30")
        assert out.startswith("Yes it is [[person:") and out.endswith("on Monday at 10 30")

    def test_later_lowercase_mention_of_the_same_name_is_masked(self, privacy):
        privacy.mask_user_turn("It is for Vikram Rathore")
        assert "vikram" not in privacy.mask_user_turn("vikram will come at four")

    @pytest.mark.parametrize(
        "said",
        [
            "I would like an Appointment on Monday",
            "Can I see the Doctor on Tuesday or Wednesday",
            "I need Scaling and Polishing in March",
            "I have Toothache and Swelling since Friday",
            "Hindi is fine, or English",
            "Tomorrow morning, OK",
            "I want a Root Canal with Dr. Sharma",
            "Is Dr. Anjali available on Saturday?",
            "I need an RCT and an OPG at 4 PM",
            "Thank you, Goodbye",
            "Yes. Tomorrow. Evening.",
            "Namaste, I want to book an Appointment",
            "Pay by UPI or Cash",
            "Sunday is fine, 5th October",
            "Whitening and Braces please",
            "Haan, kal Subah chalega",
        ],
    )
    def test_ordinary_capitalised_words_stay_readable(self, privacy, said):
        assert privacy.mask_user_turn(said) == said

    def test_clinic_and_speciality_words_are_allowed_per_call(self):
        p = CallPrivacy()
        p.allow_words(["Smile Clinic", "Orthodontist", "Pune Branch"])
        said = "Is the Smile Clinic Orthodontist free in the Pune Branch"
        assert p.mask_user_turn(said) == said

    def test_staff_surname_stays_visible_even_after_the_caller_shares_it(self, privacy):
        privacy.mask_user_turn("my name is Amit Sharma")
        assert privacy.mask_user_turn("Can I see Dr. Sharma") == "Can I see Dr. Sharma"

    def test_assistant_text_is_never_capital_masked(self, privacy):
        assert privacy.mask("Sure, Kothrud it is", full=False) == "Sure, Kothrud it is"
        assert privacy.mask_service_text("Slot Taken at Kothrud") == "Slot Taken at Kothrud"


class TestSpelledOutNames:
    @pytest.mark.parametrize(
        "said",
        ["R A M E S H", "r-a-m-e-s-h", "it is R. A. M. E. S. H.", "my name is R A M E S H", "r, a, m, e, s, h"],
    )
    def test_letter_by_letter_names_are_masked_as_one_name(self, privacy, said):
        out = privacy.mask_user_turn(said)
        assert "R A" not in out and "r-a" not in out and "r, a" not in out
        assert len(_markers(out)) == 1 and _markers(out)[0].startswith("[[person:")
        assert "Ramesh" in privacy.restore(out)

    def test_later_mentions_of_the_joined_word_are_masked(self, privacy):
        privacy.mask_user_turn("spelling R A M E S H")
        assert "[[person:" in privacy.mask_user_turn("ok ramesh will come")

    def test_two_letters_or_ordinary_text_are_left_alone(self, privacy):
        for said in ("at 4 p m tomorrow", "it is an X ray", "I need a b"):
            assert privacy.mask_user_turn(said) == said


ROWS = [
    ("Ramesh Patil", "+919812345678"),
    ("Sunita Patil", "+919812345678"),
    ("Meena Joshi", "+919000000001"),
    ("Dr. Anjali Sharma", "+919000000002"),  # booked under staff: ignored
]


class TestKnownPeople:
    def test_known_names_are_masked_with_no_cue_and_no_capital(self):
        p = CallPrivacy()
        p.know_patients(ROWS)
        out = p.mask_user_turn("ramesh patil said meena will come, tell joshi")
        for secret in ("ramesh", "patil", "meena", "joshi"):
            assert secret not in out.lower()
        assert p.restore(p.mask_user_turn("it is ramesh patil")).lower().endswith("ramesh patil")

    def test_caller_is_found_by_phone_in_any_format(self):
        for phone in ("+919812345678", "09812345678", "98123 45678", "919812345678"):
            p = CallPrivacy()
            markers = p.know_patients(ROWS, phone)
            assert [p.restore(m) for m in markers] == ["Ramesh Patil", "Sunita Patil"]

    def test_unknown_or_missing_caller_phone_matches_nobody(self):
        for phone in ("local-browser", "unknown", None, "+919999999999"):
            assert CallPrivacy().know_patients(ROWS, phone) == []

    def test_family_sharing_the_callers_surname_is_masked_from_the_first_word(self):
        p = CallPrivacy()
        p.know_patients(ROWS, "+919812345678")
        out = p.mask_user_turn("my brother is Suresh patil, he also needs a visit")
        assert "patil" not in out.lower()

    def test_markers_are_patient_markers_the_model_may_use(self):
        p = CallPrivacy()
        (marker,) = p.know_patients([("Meena Joshi", "+919000000001")], "+919000000001")
        assert marker.startswith("[[patient:k")
        assert p.resolve({"patient_name": marker}) == {"patient_name": "Meena Joshi"}
        assert p.mask_user_turn("Meena Joshi") == marker

    def test_staff_names_stay_visible_and_are_not_patients(self, privacy):
        privacy.know_patients(ROWS)
        assert privacy.mask_user_turn("I want Dr. Anjali Sharma") == "I want Dr. Anjali Sharma"

    def test_a_patient_sharing_a_surname_with_staff_does_not_mask_the_doctor(self, privacy):
        privacy.know_patients([("Amit Sharma", "+911111111111")])
        assert privacy.mask_user_turn("Amit Sharma wants Dr. Sharma") == (
            privacy.mask_user_turn("Amit Sharma wants") + " Dr. Sharma"
        )
        assert "Dr. Sharma" in privacy.mask_user_turn("Amit Sharma wants Dr. Sharma")

    def test_bad_rows_are_skipped(self):
        p = CallPrivacy()
        assert p.know_patients([(None, "x"), ("", "y"), ("A", "z"), ("[[person:1]]", "w")]) == []
        assert not p.directory.people

    def test_titles_are_not_part_of_the_name(self):
        p = CallPrivacy()
        p.know_patients([("Mr. Vikram Rathore", "+911")])
        assert "[[patient:" in p.mask_user_turn("vikram")
