"""
What Curo knows about CruDoc itself, for "how do I…" questions and clinic
operations help. Static text, no clinic data. The `crudoc_help` tool returns
the sections that best match a question.

Keep these to features that exist in the app; when a feature changes, change
its section here too.
"""
import re

HELP: dict[str, str] = {
    "dashboard": (
        "The Dashboard shows today's schedule, the Up next patient (press Start to begin "
        "their consultation), the day at a glance and, at the end of the day, a Wrap up "
        "card listing what still needs attention, such as AI scribe notes waiting for review."
    ),
    "patients": (
        "Patients holds every patient's details, visits, files and session notes. Open a "
        "patient to see their overview; clinical information is visible only to roles with "
        "clinical access. A clinic can limit each doctor to their assigned patients."
    ),
    "appointments": (
        "Book, move and cancel appointments from Schedule, or ask Curo. Each doctor's "
        "working hours and slot length decide which times are free, and a slot taken by an "
        "appointment, a phone booking or a walk-in is never double-booked."
    ),
    "queue": (
        "The live queue (in Schedule) gives walk-ins and arrivals a token. Starting a "
        "consultation from the queue can open the AI scribe so the visit is recorded."
    ),
    "ai_scribe": (
        "The AI scribe turns the conversation in a consultation into a session note. The "
        "patient's consent is asked first. The note is a draft: it appears marked Needs "
        "review and joins the patient's record only after a clinician checks it and presses "
        "Add to record. Anything the AI was unsure of is shown at the top."
    ),
    "prescriptions": (
        "Write a prescription from a visit or a patient's page: add each medicine with its "
        "dose, frequency and duration, then Save and print, or share it on WhatsApp. "
        "Prescriptions start empty; nothing is prescribed unless the doctor writes it."
    ),
    "homeopathy": (
        "Homeopathy clinics get a case sheet (case taking), follow-up session notes with the "
        "remedy, potency and repetition, and a voice case scribe that fills only empty fields "
        "of the case sheet after the doctor reviews what it heard."
    ),
    "team_roles": (
        "Settings > Team is where the owner or an admin invites staff and doctors, picks "
        "their role and permissions (patients, clinical records, schedule, billing, revenue, "
        "inventory, messaging, AI, team, settings), and can limit doctors to assigned patients. "
        "Admins see clinical records only if the owner allows it."
    ),
    "ai_receptionist": (
        "The AI receptionist answers calls on the clinic's own AI number: it books, moves and "
        "cancels appointments and takes messages. To have it answer calls the clinic misses, "
        "open Settings > Call forwarding and turn on Missed calls forwarding on each phone; a "
        "test call from the doctor's number verifies the line."
    ),
    "reminders_messaging": (
        "CruDoc can send patients WhatsApp appointment reminders the day before, using the "
        "clinic's connected number or the shared CruDoc number, with email as a fallback "
        "where set up. Patients can reply STOP to stop reminders."
    ),
    "billing_revenue": (
        "Billing covers invoices and payments for visits; Revenue shows the clinic's income "
        "and is visible only to roles with the revenue permission."
    ),
    "inventory": (
        "Inventory tracks medicines and stock. Supplier bills can be scanned to add stock."
    ),
    "files": (
        "Files keeps each patient's documents, scans and reports, and per-person folders."
    ),
    "ai_settings": (
        "Settings > AI assistance controls whether CruDoc's AI features may be used. Curo "
        "never sends patient or doctor names, phone numbers or emails to the AI model: people "
        "are referred to by their CruDoc ids, and names are shown only on your screen."
    ),
    "curo": (
        "Curo can check doctors' free times, prepare bookings and cancellations (you confirm "
        "them), summarise a patient's visits, recent notes and prescriptions for roles allowed "
        "to see them, explain lab values in general terms, and answer questions about CruDoc. "
        "It does not diagnose or prescribe."
    ),
}

_WORDS = re.compile(r"[a-z]+")
_ALIASES = {
    "book": "appointments", "booking": "appointments", "slot": "appointments",
    "reschedule": "appointments", "cancel": "appointments", "schedule": "appointments",
    "token": "queue", "walk": "queue", "scribe": "ai_scribe", "note": "ai_scribe",
    "draft": "ai_scribe", "review": "ai_scribe", "rx": "prescriptions",
    "prescription": "prescriptions", "medicine": "prescriptions", "remedy": "homeopathy",
    "potency": "homeopathy", "case": "homeopathy", "staff": "team_roles", "role": "team_roles",
    "permission": "team_roles", "invite": "team_roles", "team": "team_roles",
    "receptionist": "ai_receptionist", "forwarding": "ai_receptionist", "call": "ai_receptionist",
    "number": "ai_receptionist", "whatsapp": "reminders_messaging", "reminder": "reminders_messaging",
    "invoice": "billing_revenue", "payment": "billing_revenue", "revenue": "billing_revenue",
    "stock": "inventory", "bill": "inventory", "file": "files", "report": "files",
    "consent": "ai_settings", "privacy": "ai_settings", "curo": "curo", "assistant": "curo",
}


def search(question: str, limit: int = 3) -> list[dict[str, str]]:
    words = set(_WORDS.findall(question.lower()))
    scores: dict[str, int] = {}
    for w in words:
        stem = w.rstrip("s")
        for key in {_ALIASES.get(w), _ALIASES.get(stem)} - {None}:
            scores[key] = scores.get(key, 0) + 3
        for key, text in HELP.items():
            if stem and len(stem) > 3 and stem in text.lower():
                scores[key] = scores.get(key, 0) + 1
    best = sorted(scores, key=lambda k: -scores[k])[:limit] or ["curo"]
    return [{"topic": k, "text": HELP[k]} for k in best]
