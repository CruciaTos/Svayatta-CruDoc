"""
Keeps names, phone numbers, emails and ID numbers out of everything the
model sees, and puts the names back for the person reading the reply.

The model works only with markers:

    [[patient:<uid>]]   a patient (resolved from the clinic directory)
    [[doctor:<uid>]]    a doctor of the clinic
    [[person:N]]        a name that matches more than one person; the
                        `resolve_person` tool lists the candidates by id
    [[phone:N]] [[email:N]] [[id:N]]
                        contact details and ID numbers the user typed

The directory (who is who) comes from CruDoc's `curoData` function as the
signed-in user, so it holds only the patients that person may see. It and
the vault of typed values live in this process's memory for the
conversation, and are never put in a prompt, a log line or the stored
conversation.
"""
import json
import re
from dataclasses import dataclass, field
from typing import Any

MARKER = re.compile(r"\[\[(patient|doctor|person|phone|email|id):([A-Za-z0-9_-]{1,128})\]\]")

_PHONE = re.compile(r"(?<![\d+])(?:\+?91[\s-]?|0)?[6-9]\d{4}[\s-]?\d{5}(?!\d)")
_EMAIL = re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+")
# Aadhaar (12 digits, often 4-4-4) and ABHA numbers (14 digits, 2-4-4-4).
_ID_NUMBER = re.compile(r"(?<!\d)(?:\d{2}[\s-]?\d{4}[\s-]?\d{4}[\s-]?\d{4}|\d{4}[\s-]?\d{4}[\s-]?\d{4})(?!\d)")

# Single words too common to treat as a first name on their own. Being wrong
# the other way (a name left unmasked) is what matters; over-masking only
# costs the model a word.
_COMMON_WORDS = {
    "the", "and", "for", "with", "you", "are", "can", "all", "any", "new", "see", "may",
    "will", "book", "show", "list", "find", "today", "tomorrow", "doctor", "patient",
    "clinic", "please", "next", "last", "first", "time", "date", "free", "slot",
}


@dataclass(frozen=True)
class Person:
    uid: str
    kind: str  # "patient" | "doctor"
    display: str  # what the user is shown


@dataclass
class Directory:
    people: dict[str, Person] = field(default_factory=dict)
    # lowercased name form -> uids it may mean
    _forms: dict[str, set[str]] = field(default_factory=dict)

    @classmethod
    def from_curo(cls, data: dict[str, Any]) -> "Directory":
        d = cls()
        for p in data.get("patients") or []:
            first, last = str(p.get("first") or "").strip(), str(p.get("last") or "").strip()
            full = " ".join(x for x in (first, last) if x)
            if full:
                d._add(Person(str(p["uid"]), "patient", full), [full, first, last])
        for doc in data.get("doctors") or []:
            name = re.sub(r"^dr\.?\s+", "", str(doc.get("name") or "").strip(), flags=re.I)
            if name:
                base = [name, *name.split()]
                # "Dr Sharma" is one mention: the title goes with the name.
                titled = [f"{t} {f}" for f in base for t in ("dr", "dr.")]
                d._add(Person(str(doc["uid"]), "doctor", f"Dr. {name}"), [*titled, *base])
        return d

    def _add(self, person: Person, forms: list[str]) -> None:
        self.people[person.uid] = person
        for form in forms:
            form = form.strip().lower()
            # Short or common single words would swallow ordinary text.
            if len(form) < 3 or (" " not in form and form in _COMMON_WORDS):
                continue
            self._forms.setdefault(form, set()).add(person.uid)

    def forms_longest_first(self) -> list[tuple[str, set[str]]]:
        return sorted(self._forms.items(), key=lambda kv: -len(kv[0]))

    def identifying_strings(self) -> list[str]:
        """Every name form, for the final leak check."""
        return [f for f in self._forms if len(f) >= 3]


@dataclass
class VaultEntry:
    kind: str  # person | phone | email | id
    text: str  # what the user typed, shown back to them
    candidates: list[str] = field(default_factory=list)  # uids, for person


@dataclass
class Vault:
    """What the user typed that the model may refer to but never see."""

    entries: dict[str, VaultEntry] = field(default_factory=dict)

    def add(self, kind: str, text: str, candidates: list[str] | None = None) -> str:
        for ref, e in self.entries.items():
            if e.kind == kind and e.text.lower() == text.lower():
                return ref
        ref = str(len(self.entries) + 1)
        self.entries[ref] = VaultEntry(kind, text, sorted(candidates or []))
        return ref

    def get(self, kind: str, ref: str) -> VaultEntry | None:
        e = self.entries.get(ref.split(":")[-1])
        return e if e and e.kind == kind else None


class PrivacyViolation(Exception):
    """A request to the model still held a name or contact detail; it was not sent."""


class Redactor:
    def __init__(self, directory: Directory, vault: Vault):
        self.directory = directory
        self.vault = vault

    # ---------------------------------------------------------------- outbound

    def redact(self, text: str) -> str:
        """Text the model may see: every known person and contact detail masked."""
        if not text:
            return text
        out: list[str] = []
        pos = 0
        # Markers already in the text (from the model, or a picked patient in
        # the app) pass through untouched.
        for m in MARKER.finditer(text):
            out.append(self._redact_plain(text[pos:m.start()]))
            out.append(m.group(0))
            pos = m.end()
        out.append(self._redact_plain(text[pos:]))
        return "".join(out)

    def _redact_plain(self, text: str) -> str:
        if not text:
            return text
        text = _EMAIL.sub(lambda m: f"[[email:{self.vault.add('email', m.group(0))}]]", text)
        text = _PHONE.sub(lambda m: f"[[phone:{self.vault.add('phone', m.group(0))}]]", text)
        text = _ID_NUMBER.sub(lambda m: f"[[id:{self.vault.add('id', m.group(0))}]]", text)
        for form, uids in self.directory.forms_longest_first():
            pattern = re.compile(rf"(?<![\w\[:]){re.escape(form)}(?![\w\]])", re.IGNORECASE)
            text = self._sub_outside_markers(pattern, text, lambda m, uids=uids: self._marker_for(m.group(0), uids))
        return text

    @staticmethod
    def _sub_outside_markers(pattern: re.Pattern, text: str, repl) -> str:
        out, pos = [], 0
        for m in MARKER.finditer(text):
            out.append(pattern.sub(repl, text[pos:m.start()]))
            out.append(m.group(0))
            pos = m.end()
        out.append(pattern.sub(repl, text[pos:]))
        return "".join(out)

    def _marker_for(self, typed: str, uids: set[str]) -> str:
        if len(uids) == 1:
            uid = next(iter(uids))
            return f"[[{self.directory.people[uid].kind}:{uid}]]"
        return f"[[person:{self.vault.add('person', typed, sorted(uids))}]]"

    def redact_data(self, value: Any) -> Any:
        """A tool result for the model: every string field masked."""
        if isinstance(value, str):
            return self.redact(value)
        if isinstance(value, dict):
            return {k: self.redact_data(v) for k, v in value.items()}
        if isinstance(value, list):
            return [self.redact_data(v) for v in value]
        return value

    def assert_clean(self, payload: str) -> None:
        """Last check before anything is sent to the model."""
        stripped = MARKER.sub(" ", payload)
        if _EMAIL.search(stripped) or _PHONE.search(stripped):
            raise PrivacyViolation("contact detail")
        lowered = stripped.lower()
        for form in self.directory.identifying_strings():
            if re.search(rf"(?<![\w]){re.escape(form)}(?![\w])", lowered):
                raise PrivacyViolation("name")

    # ---------------------------------------------------------------- inbound

    def render(self, text: str) -> str:
        """The model's text for the user: markers (and bare known ids) back to names."""
        if not text:
            return text

        def one(m: re.Match) -> str:
            kind, ref = m.group(1), m.group(2)
            if kind in ("patient", "doctor"):
                person = self.directory.people.get(ref)
                return person.display if person else ("a patient" if kind == "patient" else "a doctor")
            entry = self.vault.get(kind, ref)
            return entry.text if entry else "[unknown]"

        text = MARKER.sub(one, text)
        # Any other [[...]] the model invented is never shown as is.
        text = re.sub(r"\[\[[^\]]{0,140}\]\]", "[unknown]", text)
        for uid, person in self.directory.people.items():
            if len(uid) >= 6 and uid in text:
                text = re.sub(rf"(?<![\w-]){re.escape(uid)}(?![\w-])", person.display, text)
        return text

    def candidates(self, ref: str) -> list[Person]:
        entry = self.vault.get("person", ref)
        if not entry:
            return []
        return [self.directory.people[u] for u in entry.candidates if u in self.directory.people]


def dumps_for_model(value: Any) -> str:
    return json.dumps(value, ensure_ascii=False, default=str)
