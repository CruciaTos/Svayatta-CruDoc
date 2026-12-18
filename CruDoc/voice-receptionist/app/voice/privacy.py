"""
Per-call privacy layer for the voice receptionist.

The caller must hear real names and numbers, but Gemini must not receive the
whole record. So the model works only with markers, the same idea as Curo's
chat layer (app/curo/privacy.py, whose Directory / Vault / Redactor are
reused here):

    [[patient:<uid>]]  [[doctor:<uid>]]   people from a clinic directory
    [[person:N]]       a name the caller said (found by cue, see below)
    [[phone:N]] [[email:N]] [[id:N]]      contact details and ID numbers
    [[dob:N]] [[address:N]]               date of birth, address / PIN

Two directions:

  * `mask_user_turn` / `mask`   caller transcript -> text the LLM may see.
  * `restore` / StreamRestorer  LLM text -> text the TTS speaks. Streamed
    chunks are handled: a marker split across chunks is held back until it
    closes, so brackets are never read aloud.

The vault (marker -> real value) lives only in this object, i.e. in the
call's memory. It is never logged or stored; `counts()` is what may be
logged. Nothing in this module imports Pipecat, so it is unit-testable.

What is NOT covered (see tests/test_voice_privacy.py): a name the STT heard
that is neither introduced by a cue nor the answer to a "what is your name"
question reaches the LLM unmasked. STT and TTS vendors necessarily hear and
speak the words themselves; this layer only keeps the record away from the
LLM vendor.
"""
from __future__ import annotations

import re
from collections import Counter
from typing import Any

from app.curo.privacy import Directory, Redactor as _DirectoryRedactor, Vault

# ------------------------------------------------------------------ markers

KINDS = ("patient", "doctor", "person", "phone", "email", "id", "dob", "address")

# Tolerant of the stray spaces a model sometimes adds: [[ person : 3 ]].
MARKER = re.compile(
    r"\[\[\s*(" + "|".join(KINDS) + r")\s*:\s*([A-Za-z0-9_-]{1,128})\s*\]\]"
)
# Anything bracket-shaped the model made up.
_ANY_BRACKETS = re.compile(r"\[\[[^\[\]]{0,160}\]\]")
_UNFINISHED = re.compile(r"\[\[[^\]]*$")
# How long an unfinished "[[..." may be held back while streaming.
_MAX_PARTIAL_MARKER = 160

# What the caller hears when a marker cannot be resolved.
GENERIC = {
    "patient": "the patient",
    "doctor": "the doctor",
    "person": "the patient",
    "phone": "the number",
    "email": "the email",
    "id": "the ID",
    "dob": "the date of birth",
    "address": "the address",
}

# --------------------------------------------------------------- name cues

# Latin letters and the Devanagari block (letters + vowel signs, minus the
# danda and Devanagari digits). Python's \w drops Devanagari vowel signs, so
# word boundaries are written out with this class instead.
_NC = "A-Za-zऀ-ॣॱ-ॿ"
_TOKEN = re.compile(rf"[{_NC}](?:[{_NC}'’]*[{_NC}])?")
_SPACES = re.compile(r"[ \t]+")
_DEV_DIGITS = str.maketrans("०१२३४५६७८९", "0123456789")


def _words(s: str) -> frozenset[str]:
    return frozenset(w for w in re.split(r"[\s,]+", s) if w)


# Words that end a name (or are never the start of one).
_STOP = _words(
    """
    is am are was were be been and or but to for the a an i my me we you he she it this that
    here there speaking calling from at on in with want wants need needs would like have has had
    can could please hello hi sir madam mam maam ji jee not so because since as who which what
    when where how regarding about looking booking trying just also actually okay ok yes no
    hai hain hoon hun hu ho tha thi hein ahe aahe ahet aho mala mera meri mere ko ka ki ke se
    me mein ne par bol bola bolte bolti bolta boltoy boltey bolat raha rahi rahe aur ya lekin
    theek thik bimar bimaar dr doctor dentist appointment clinic urgent emergency
    today tomorrow tonight yesterday morning evening afternoon night noon
    monday tuesday wednesday thursday friday saturday sunday
    january february march april may june july august september october november december
    next last this coming dental cleaning root canal checkup consultation scaling braces
    whitening extraction filling crown implant tooth teeth pain general follow
    है हैं हूँ हूं हु था थी थे आहे आहेत आहात और या को का की के से में मैं मै मी मला माझा माझी
    माझे मेरा मेरी मेरे बोल बोलता बोलती बोलत बोलतोय बोलतेय बोलते रहा रही रहे जी साहब सर मैडम ने
    पर लिए साठी ला चा ची चे आणि व आज कल परसों सुबह शाम दोपहर बताइए बताओ बताइये क्या कौन कृपया
    नमस्ते हेलो हाँ हां नहीं नाही होय अपॉइंटमेंट डॉक्टर क्लिनिक ठीक बीमार
    """
)

# Weak cues ("I am X") must also not be followed by these, which are
# descriptions, not names.
_WEAK_STOP = _STOP | _words(
    """
    fine good well sick ill unwell new old interested planning wondering needing getting going
    coming already still really very too sorry afraid sure glad happy available ready free busy
    late early due pregnant diabetic allergic suffering experiencing having feeling
    """
)


def _is_cased(word: str) -> bool:
    return word[0].isupper() or "ऀ" <= word[0] <= "ॿ"


def _scan_name(text: str, pos: int, max_tokens: int, *, cased: bool = False, weak: bool = False):
    """The name that starts at `pos` (after optional spaces): up to
    `max_tokens` words, ended by a stop word. Returns (start, end) or None."""
    stop = _WEAK_STOP if weak else _STOP
    start, end, n, i = None, pos, 0, pos
    while n < max_tokens:
        m = _SPACES.match(text, i)
        j = m.end() if m else i
        t = _TOKEN.match(text, j)
        if not t:
            break
        word = t.group(0)
        if word.lower() in stop or (weak and word.lower().endswith("ing")):
            break
        if cased and not _is_cased(word):
            break
        if start is None:
            start = j
        end = t.end()
        n += 1
        i = end
    return (start, end) if start is not None else None


def _cue(pattern: str) -> re.Pattern:
    # Optional "is / hai / : / -" between the cue and the name.
    tail = r"(?:\s*[:=\-]\s*|\s+(?:is|hai|है|आहे|ahe)\s+|\s+)?"
    return re.compile(rf"(?<![{_NC}])(?:{pattern})(?![{_NC}]){tail}", re.IGNORECASE)


_REL_EN = (
    "wife|husband|son|daughter|mother|father|mom|dad|brother|sister|friend|uncle|aunt|aunty|"
    "grandmother|grandfather|grandson|granddaughter|nephew|niece|child|kid|baby|colleague|"
    "neighbour|neighbor|patient"
)
_REL_IN = (
    "पत्नी|पति|बेटा|बेटे|बेटी|माँ|मां|पिता|पापा|मम्मी|भाई|बहन|दोस्त|बच्चे|बच्चा|बच्ची|बीवी|सास|ससुर|"
    "बायको|नवरा|मुलगा|मुलगी|आई|वडील|बाबा|भाऊ|बहीण|मित्र|मैत्रीण|"
    "patni|pati|beta|beti|biwi|maa|papa|bhai|behen|bahen|dost|bacha|baccha|bayko|navra|mulga|mulgi|aai|vadil|bhau"
)

# (cue, max name words, name must look like a name: capitalised, weak list)
_RULES: list[tuple[re.Pattern, int, bool, bool]] = [
    # --- English, strong
    (_cue(r"my\s+(?:full\s+|first\s+|last\s+)?name(?:\s+is|'s|\s+was)?"), 4, False, False),
    (_cue(r"(?:the|his|her|their|patient'?s?|caller'?s?|child'?s?|son'?s?|daughter'?s?|wife'?s?|"
          r"husband'?s?|mother'?s?|father'?s?)\s+name(?:\s+is|'s|\s+was)?"), 4, False, False),
    (_cue(r"name\s*(?:is|'s)"), 4, False, False),
    (_cue(r"(?:call|called)\s+me|known\s+as|named|under\s+the\s+name(?:\s+of)?|in\s+the\s+name\s+of|"
          r"book(?:ed|ing)?\s+(?:it\s+)?under"), 4, False, False),
    (_cue(r"s/o|d/o|w/o|h/o|c/o|(?:son|daughter|wife|husband|mother|father)\s+of"), 4, False, False),
    # --- Hindi / Marathi, Devanagari and romanised
    (_cue(r"नाम|नाव|नावाने|naam|naav"), 4, False, False),
    # --- English, weak: only when the next word is capitalised
    (_cue(r"i\s+am|i'?m|this\s+is"), 3, True, True),
    # --- honorifics (English ones need a capitalised name)
    (_cue(r"(?:mr|mrs|ms|miss|mister|master|shri|shree|shrimati|smt|kumari)\.?"), 3, True, False),
    (_cue(r"श्री|श्रीमती|श्रीमान|सुश्री|कुमारी|श्रीयुत"), 3, False, False),
    # --- relationships: "my son Aarav", "meri beti Aarya", "माझी मुलगी सिया"
    (_cue(rf"(?:my|our|his|her|their)\s+(?:{_REL_EN})(?:'s)?"
          rf"(?:\s+(?:name\s+is|is|named|called))?"), 3, True, False),
    (_cue(rf"(?:मेरी|मेरे|मेरा|हमारी|हमारे|माझी|माझा|माझे|meri|mere|mera|majhi|majha|maza)?\s*(?:{_REL_IN})"),
     2, True, False),
    # --- "appointment for X"
    (_cue(r"(?:appointment|booking|book|visit|checkup|check-up|consultation|slot|time|cleaning|treatment)\s+for"),
     3, True, True),
]

# "main Rahul bol raha hoon", "मी सिया बोलतेय": the name sits before the verb.
_SELF_CUE = re.compile(rf"(?<![{_NC}])(?:मैं|मै|मी|main|mai|mi)\s+", re.IGNORECASE)
_SPEAK_VERB = re.compile(rf"\s*(?:बोल|bol|हूँ|हूं|hoon|hun|आहे|ahe)", re.IGNORECASE)

# ------------------------------------------------- other personal details

_SPOKEN_EMAIL = re.compile(
    r"\b[\w.]+\s+(?:at(?:\s+the\s+rate)?|@)\s*(?:gmail|yahoo|hotmail|outlook|icloud|rediffmail)"
    r"\s*(?:dot|\.)\s*(?:com|in|co\s+dot\s+in)\b",
    re.IGNORECASE,
)
_PLAIN_EMAIL = re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+")
_ABHA_ADDRESS = re.compile(r"\b[\w.]+@(?:abdm|sbx)\b", re.IGNORECASE)
_PAN = re.compile(r"(?<![A-Za-z0-9])[A-Z]{5}\d{4}[A-Z](?![A-Za-z0-9])", re.IGNORECASE)
# 9+ digits with only spaces or hyphens between them (so dates like 12/10/2026
# and prices like 1,500 are left alone). ASCII digits; Devanagari digits are
# translated to ASCII for matching, which keeps the offsets.
_DIGIT_RUN = re.compile(r"(?<![\d+])\+?\d(?:[ \-]?\d){8,}(?!\d)")
_DIGIT_WORDS = (
    "zero|oh|one|two|three|four|five|six|seven|eight|nine|double|triple|"
    "शून्य|एक|दो|तीन|चार|पांच|पाँच|पाच|छह|छः|सात|आठ|नौ|नऊ|सहा|"
    "ek|teen|char|paanch|panch|chhe|chhah|saat|aath|nau"
)
_DIGIT_WORD_RUN = re.compile(
    rf"(?<![{_NC}])(?:(?:{_DIGIT_WORDS})(?![{_NC}])[\s,.\-]*){{8,}}", re.IGNORECASE
)

_MONTHS = (
    r"(?:jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|"
    r"sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)"
)
_DATE_EXPR = (
    r"(?:\d{1,2}\s*[/\-.]\s*\d{1,2}\s*[/\-.]\s*\d{2,4}"
    rf"|\d{{1,2}}(?:st|nd|rd|th)?\s+(?:of\s+)?{_MONTHS}\.?,?\s*(?:\d{{2,4}})?"
    rf"|{_MONTHS}\.?\s+\d{{1,2}}(?:st|nd|rd|th)?,?\s*(?:\d{{2,4}})?)"
)
_DOB_CUE = (
    r"(?:date\s+of\s+birth|d\.?o\.?b\.?|born(?:\s+on)?|birth\s*date|birthday|"
    r"जन्मतिथि|जन्म\s*तारीख|जन्मदिनांक|जन्म|जनम)"
)
_DOB = re.compile(
    rf"(?<![{_NC}]){_DOB_CUE}(?![{_NC}])(?P<gap>[^.?!।\n]{{0,40}}?)(?P<date>{_DATE_EXPR})", re.IGNORECASE
)

_ADDRESS_CUE = (
    r"(?:(?:my|our|his|her)\s+(?:home\s+|current\s+|residential\s+|permanent\s+)?address(?:\s+is)?|"
    r"address\s*(?:is|:)|i\s+(?:live|stay|reside)\s+(?:at|in|on)|(?:living|staying|residing)\s+(?:at|in)|"
    r"मेरा\s+पता(?:\s+है)?|पता\s*(?:है|:)|mera\s+pata(?:\s+hai)?|pata\s+hai|माझा\s+पत्ता(?:\s+आहे)?)"
)
_ADDRESS = re.compile(
    rf"(?<![{_NC}]){_ADDRESS_CUE}[\s:,\-]*"
    rf"(?P<addr>[^.?!।\n]{{3,120}}?)"
    rf"(?=\s+(?:and|but|so|because|also|aur|lekin|और|पण|आणि)\s|[.?!।\n]|$)",
    re.IGNORECASE,
)
_PIN = re.compile(
    r"(?<![A-Za-z])(?:pin\s*code|pincode|pin|postal\s+code|zip|पिन\s*कोड|पिनकोड)(?:\s+is)?\W{0,4}"
    r"(?P<pin>(?<!\d)[1-9]\d{2}\s?\d{3}(?!\d))",
    re.IGNORECASE,
)

# A name the caller gives as the bare answer to "what is your name?".
_ASKS_NAME = re.compile(
    r"(?:\bname\b|नाम|नाव|\bnaam\b|\bnaav\b)", re.IGNORECASE
)
_ASKS_VERB = re.compile(
    r"(?:\?|tell|give|share|provide|may\s+i\s+have|could\s+i\s+get|confirm|बताइए|बताइये|बताओ|बताएं|सांगा|सांगाल|"
    r"bataiye|batao|sangaa?)",
    re.IGNORECASE,
)
_LEAD_FILLER = _words(
    "it's its it is i am i'm this my name the yes yeah yep haan han ha ji sure okay ok so um uh well hi "
    "hello namaste नमस्ते जी हाँ हां होय main mai मैं मी mera meri naam hai"
)
_TRAIL_FILLER = _words(
    "ji hai hoon hun sir madam speaking here please thanks thank you जी है हूँ हूं आहे ahe"
)
_NOT_A_NAME = _words(
    "yes no yeah yep nope ok okay sure thanks thank please sorry hello hi hmm uh um what why how when "
    "haan nahi nahin नहीं हाँ हां नाही होय अच्छा ठीक theek thik "
) | _STOP


# ----------------------------------------------------------------- the call

class CallPrivacy:
    """Everything the privacy layer knows about one call."""

    def __init__(self, directory: Directory | None = None, vault: Vault | None = None):
        self.directory = directory or Directory()
        self.vault = vault or Vault()
        # The curo Redactor does directory names plus plain email/phone/ID.
        self._curo = _DirectoryRedactor(self.directory, self.vault)
        self._expect_name = False
        # Words of staff names: a caller's "Sharma" must not turn the doctor's
        # name into a marker later in the call.
        self._staff_words: set[str] = set()

    def protect_words(self, names: list[str]) -> None:
        """Clinic staff names the model is allowed to see and use as they are."""
        for name in names:
            self._staff_words.update(w.lower() for w in re.split(r"[\s.]+", name or "") if w)

    # ------------------------------------------------------------ seeding

    def know_phone(self, number: str | None) -> str | None:
        """Pre-register a number the system already knows (the caller's own),
        so the model can say it by marker. Returns the marker or None."""
        digits = re.sub(r"\D", "", number or "")
        if len(digits) < 7:
            return None
        return self._marker("phone", number.strip())

    def _marker(self, kind: str, text: str) -> str:
        return f"[[{kind}:{self.vault.add(kind, text)}]]"

    def person_marker(self, name: str) -> str:
        return self._person_marker(name)

    def generic(self, text: str) -> str:
        """Markers replaced by generic words ("the patient"): text that may be
        logged or stored but must not carry a real name."""
        text = MARKER.sub(lambda m: GENERIC[m.group(1)], text or "")
        return _ANY_BRACKETS.sub("", text)

    def _person_marker(self, name: str) -> str:
        """A person marker; "Rahul" then "Rahul Sharma" stay the same person."""
        tokens = {t.lower() for t in name.split()}
        for ref, e in self.vault.entries.items():
            if e.kind != "person":
                continue
            known = {t.lower() for t in e.text.split()}
            if tokens <= known:
                return f"[[person:{ref}]]"
            if known <= tokens:
                e.text = name  # the longer form is the better thing to say
                return f"[[person:{ref}]]"
        return self._marker("person", name)

    # -------------------------------------------------------- caller -> LLM

    def mask_user_turn(self, text: str) -> str:
        """A final caller transcript for the LLM. If the assistant just asked
        for a name, a short bare answer is treated as one even without a cue."""
        if not text or not text.strip():
            return text
        expecting, self._expect_name = self._expect_name, False
        out = self.mask(text)
        if expecting and "[[person:" not in out:
            out = self._mask_bare_name(text, out)
        return out

    def mask(self, text: str, *, full: bool = True, cues: bool = True) -> str:
        """Text the LLM may see. Existing markers pass through untouched.

        `full=False` only re-masks values already in the vault (and the clinic
        directory): used on our own restored text, where cue and pattern
        detection would only produce false positives. `cues=False` keeps the
        pattern checks (emails, numbers) but not the "my name is" style ones:
        for text a service wrote ("the name is required"), which can still
        echo a number or a vault value."""
        if not text:
            return text
        out, pos = [], 0
        for m in MARKER.finditer(text):
            out.append(self._mask_plain(text[pos:m.start()], full, cues))
            out.append(m.group(0))
            pos = m.end()
        out.append(self._mask_plain(text[pos:], full, cues))
        return "".join(out)

    def _mask_plain(self, text: str, full: bool, cues: bool = True) -> str:
        if not text:
            return text
        if full:
            if self.directory.people:
                # People the clinic knows come first: a patient marker beats a guess.
                text = self._split_apply(text, self._curo.redact)
            text = self._replace(text, self._no_overlap([
                (m.start(), m.end(), self._marker("email", m.group(0)))
                for r in (_PLAIN_EMAIL, _SPOKEN_EMAIL, _ABHA_ADDRESS) for m in r.finditer(text)
            ]))
            if cues:
                text = self._mask_names(text)
                text = self._mask_dob(text)
                text = self._mask_address(text)
            text = self._mask_ids(text)
        text = self._mask_known(text)
        if full or self.directory.people:
            # curo: clinic directory names, plain emails / phones / ID numbers.
            text = self._split_apply(text, self._curo.redact)
        return text

    def _split_apply(self, text: str, fn) -> str:
        out, pos = [], 0
        for m in MARKER.finditer(text):
            out.append(fn(text[pos:m.start()]))
            out.append(m.group(0))
            pos = m.end()
        out.append(fn(text[pos:]))
        return "".join(out)

    # Each step below works on plain text and inserts markers; later steps
    # re-split on markers so one never rewrites another's output.

    def _replace(self, text: str, spans: list[tuple[int, int, str]]) -> str:
        """Replace (start, end, marker) spans, which must not overlap."""
        for start, end, marker in sorted(spans, reverse=True):
            text = text[:start] + marker + text[end:]
        return text

    def _no_overlap(self, spans: list[tuple[int, int, str]]) -> list[tuple[int, int, str]]:
        kept: list[tuple[int, int, str]] = []
        for s in sorted(spans, key=lambda s: (s[0], -(s[1] - s[0]))):
            if not kept or s[0] >= kept[-1][1]:
                kept.append(s)
        return kept

    # --- names by cue

    def _mask_names(self, text: str) -> str:
        spans: list[tuple[int, int, str]] = []
        for cue, max_tokens, cased, weak in _RULES:
            for m in cue.finditer(text):
                found = _scan_name(text, m.end(), max_tokens, cased=cased, weak=weak)
                if found:
                    spans.append((found[0], found[1], text[found[0]:found[1]]))
        for m in _SELF_CUE.finditer(text):
            found = _scan_name(text, m.end(), 3)
            if found and _SPEAK_VERB.match(text, found[1]):
                spans.append((found[0], found[1], text[found[0]:found[1]]))
        return self._replace(
            text, [(s, e, self._person_marker(name)) for s, e, name in self._no_overlap(spans)]
        )

    # --- DOB, address, PIN

    def _mask_dob(self, text: str) -> str:
        spans = [
            (m.start("date"), m.end("date"), self._marker("dob", m.group("date").strip()))
            for m in _DOB.finditer(text)
        ]
        return self._replace(text, spans)

    def _mask_address(self, text: str) -> str:
        spans = []
        for m in _ADDRESS.finditer(text):
            # Resolve markers inside so the vault holds what was really said.
            spans.append((m.start("addr"), m.end("addr"),
                          self._marker("address", self.resolve(m.group("addr")).strip())))
        text = self._replace(text, spans)
        spans = [
            (m.start("pin"), m.end("pin"), self._marker("address", m.group("pin")))
            for m in _PIN.finditer(text)
        ]
        return self._replace(text, spans)

    # --- numbers

    def _mask_ids(self, text: str) -> str:
        spans: list[tuple[int, int, str]] = []
        ascii_view = text.translate(_DEV_DIGITS)  # same offsets as `text`
        for m in _DIGIT_RUN.finditer(ascii_view):
            kind = self._digit_kind(re.sub(r"\D", "", m.group(0)))
            spans.append((m.start(), m.end(), self._marker(kind, text[m.start():m.end()].strip())))
        for m in _DIGIT_WORD_RUN.finditer(text):
            run = m.group(0).rstrip(" ,.-\t")
            tokens = len(re.findall(rf"[{_NC}]+", run))
            spans.append((m.start(), m.start() + len(run),
                          self._marker("phone" if tokens >= 10 else "id", run)))
        for m in _PAN.finditer(text):
            spans.append((m.start(), m.end(), self._marker("id", m.group(0))))
        return self._replace(text, self._no_overlap(spans))

    @staticmethod
    def _digit_kind(digits: str) -> str:
        if len(digits) == 10 and digits[0] in "6789":
            return "phone"
        if len(digits) in (11, 12, 13):
            tail = digits[-10:]
            if tail[0] in "6789" and (digits.startswith(("0", "91", "091"))):
                return "phone"
        return "id"

    # --- values already in the vault, wherever they turn up again

    def _mask_known(self, text: str) -> str:
        forms: dict[str, str] = {}  # lowercased form -> marker
        for ref, e in self.vault.entries.items():
            if e.kind not in KINDS or e.kind in ("patient", "doctor"):
                continue
            marker = f"[[{e.kind}:{ref}]]"
            forms.setdefault(e.text.lower(), marker)
            if e.kind == "person":
                for tok in e.text.split():
                    if len(tok) >= 3 and tok.lower() not in _STOP | self._staff_words:
                        forms.setdefault(tok.lower(), marker)
        if not forms:
            return text
        pattern = re.compile(
            rf"(?<![{_NC}0-9])(?:"
            + "|".join(re.escape(f) for f in sorted(forms, key=len, reverse=True))
            + rf")(?![{_NC}0-9])",
            re.IGNORECASE,
        )
        return self._split_apply(text, lambda seg: pattern.sub(lambda m: forms[m.group(0).lower()], seg))

    # --- bare answer to "what is your name?"

    def note_assistant_text(self, raw_text: str) -> None:
        """Called with the assistant's full reply (still in marker form)."""
        asked = bool(_ASKS_NAME.search(raw_text) and _ASKS_VERB.search(raw_text))
        self._expect_name = asked

    def _mask_bare_name(self, original: str, masked: str) -> str:
        words = [w for w in re.split(r"\s+", masked.strip()) if w]
        lo, hi = 0, len(words)
        while lo < hi and words[lo].lower().strip(".,!") in _LEAD_FILLER:
            lo += 1
        while hi > lo and words[hi - 1].lower().strip(".,!") in _TRAIL_FILLER:
            hi -= 1
        core = [w.strip(".,!") for w in words[lo:hi]]
        if not 1 <= len(core) <= 4:
            return masked
        if any(not _TOKEN.fullmatch(w) or w.lower() in _NOT_A_NAME for w in core):
            return masked
        marker = self._person_marker(" ".join(core))
        return " ".join(words[:lo] + [marker] + words[hi:])

    # -------------------------------------------------------- LLM -> speech

    def restore(self, text: str) -> str:
        """The LLM's text for the caller: markers back to the real values.
        An unknown marker becomes a generic word, never brackets."""
        if not text:
            return text

        def one(m: re.Match) -> str:
            kind, ref = m.group(1), m.group(2)
            if kind in ("patient", "doctor"):
                person = self.directory.people.get(ref)
                return person.display if person else GENERIC[kind]
            entry = self.vault.get(kind, ref)
            return entry.text if entry else GENERIC[kind]

        text = MARKER.sub(one, text)
        text = _ANY_BRACKETS.sub("", text)  # invented markers are dropped
        text = _UNFINISHED.sub("", text)  # a marker cut off by the end of the reply
        return text.replace("[[", "").replace("]]", "")

    def resolve(self, value: Any) -> Any:
        """Tool arguments from the LLM: markers back to real values (an
        unknown marker becomes empty, so the tool sees a missing value)."""
        if isinstance(value, str):
            def one(m: re.Match) -> str:
                kind, ref = m.group(1), m.group(2)
                if kind in ("patient", "doctor"):
                    p = self.directory.people.get(ref)
                    return p.display if p else ""
                e = self.vault.get(kind, ref)
                return e.text if e else ""

            return MARKER.sub(one, value)
        if isinstance(value, dict):
            return {k: self.resolve(v) for k, v in value.items()}
        if isinstance(value, list):
            return [self.resolve(v) for v in value]
        return value

    def mask_service_text(self, text: str | None) -> str | None:
        """Free text a service wrote (an error reason) on its way to the LLM."""
        return self.mask(text, cues=False) if isinstance(text, str) else text

    def scrub_messages(self, messages: list) -> int:
        """Re-mask an LLM context in place. The assistant's spoken turns are
        recorded after restoration (real names), and must not go back to the
        model. Tool messages are left alone: they are already minimal and
        hold ids that must stay exact. Returns the number of strings changed."""
        changed = 0

        def fix(node, key):
            nonlocal changed
            val = node[key]
            if isinstance(val, str):
                new = self.mask(val, full=False)
                if new != val:
                    node[key] = new
                    changed += 1
            elif isinstance(val, list):
                for part in val:
                    if isinstance(part, dict) and isinstance(part.get("text"), str):
                        fix(part, "text")

        for msg in messages or []:
            if isinstance(msg, dict) and msg.get("role") in ("user", "assistant", "model"):
                if "content" in msg:
                    fix(msg, "content")
        return changed

    def new_stream_restorer(self) -> "StreamRestorer":
        return StreamRestorer(self)

    # ---------------------------------------------------------------- logs

    def counts(self) -> dict[str, int]:
        """How many values of each kind were masked. Safe to log: no values."""
        return dict(Counter(e.kind for e in self.vault.entries.values()))


class StreamRestorer:
    """Restores markers in streamed LLM text. A marker split over chunks
    ("[[pers" + "on:3]]") is held back until it is complete; `flush()` at
    the end of the response releases or drops whatever is left."""

    def __init__(self, privacy: CallPrivacy):
        self._privacy = privacy
        self._buf = ""

    def feed(self, chunk: str) -> str:
        self._buf += chunk or ""
        cut = self._safe_end(self._buf)
        ready, self._buf = self._buf[:cut], self._buf[cut:]
        return self._privacy.restore(ready)

    def flush(self) -> str:
        ready, self._buf = self._buf, ""
        return self._privacy.restore(ready)

    def discard(self) -> None:
        self._buf = ""

    @staticmethod
    def _safe_end(buf: str) -> int:
        i = buf.rfind("[[")
        if i != -1 and "]]" not in buf[i:] and len(buf) - i <= _MAX_PARTIAL_MARKER:
            return i
        # A lone "[" at the end might be the start of "[[".
        if buf.endswith("[") and not buf.endswith("[["):
            return len(buf) - 1
        return len(buf)


# The sentence added to the system prompt. Kept here so the wording and the
# marker syntax cannot drift apart.
MARKER_PROMPT = """Privacy markers: to protect the caller, names, phone numbers and similar details in
what you receive are replaced by markers such as [[person:1]], [[phone:2]], [[id:3]],
[[dob:4]] or [[address:5]]. They stand for real values you must not know. Rules:
- When you want to say a name or number back to the caller, write the marker exactly as
  you received it, character for character. It is replaced by the real words before the
  caller hears you. Never spell it out, guess it, or make up a marker.
- When a tool takes a name, pass the marker as the value, e.g. patient_name: "[[person:1]]".
- Never read the double brackets aloud or explain them. If you have no marker for a detail,
  ask the caller to repeat it."""
