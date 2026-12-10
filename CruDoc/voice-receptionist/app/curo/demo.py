"""
A demo clinic for trying Curo locally before `curoData` is deployed.

Development only (APP_ENV=development and CURO_DEMO_DATA=true): it stands in
for CruDoc's `curoData` function with the same operations and answer shapes,
over three made-up patients and two made-up doctors. Everything else -- the
Firebase sign-in check, Gemini, the LangGraph flow, the guardrails and the
masking -- runs for real. Bookings and cancellations last until restart.
"""
from datetime import date, datetime, timedelta
from typing import Any
from zoneinfo import ZoneInfo

from app.curo.auth import CuroUser
from app.curo.data import CuroDataError

_IST = ZoneInfo("Asia/Kolkata")
_HOURS = [("10:00", "13:00"), ("17:00", "21:00")]
_WEEKDAYS = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]


def _today() -> date:
    return datetime.now(_IST).date()


class DemoData:
    def __init__(self):
        today = _today()
        self.patients = {
            "demoP7k2Lr": {"first": "Ramesh", "last": "Patil", "age": 46, "gender": "Male",
                           "phone": "9890155555", "diagnoses": ["Migraine"]},
            "demoQ9m4Wz": {"first": "Sunita", "last": "Deshmukh", "age": 34, "gender": "Female",
                           "phone": "9822011111", "diagnoses": ["Lower back pain"]},
            "demoL3s8Tn": {"first": "Asha", "last": "Kulkarni", "age": 61, "gender": "Female",
                           "phone": "9822033333", "diagnoses": ["Type 2 diabetes"]},
        }
        self.doctors = {"demoDrA1": "Anjali Sharma", "demoDrB2": "Vikram Joshi"}
        self.appointments: dict[str, dict[str, Any]] = {
            "demoAppt1": {"patient": "demoP7k2Lr", "doctor": "demoDrA1", "date": today.isoformat(),
                          "time": "17:30", "status": "scheduled", "reason": "Migraine follow-up"},
            "demoAppt2": {"patient": "demoQ9m4Wz", "doctor": "demoDrB2", "date": (today + timedelta(days=1)).isoformat(),
                          "time": "11:00", "status": "scheduled", "reason": "Back pain review"},
        }
        self.notes = {
            "demoP7k2Lr": [{
                "note_id": "demoN1", "kind": "session_note", "date": (today - timedelta(days=14)).isoformat(),
                "doctor_uid": "demoDrA1", "title": "Left-sided migraine",
                "notes": "Presenting complaint\nThrobbing left-sided headache, 3 episodes a week.\n\n"
                         "Advice\n- Sleep on time\n- Headache diary",
                "advice": "Follow up in 2 weeks",
                "medicines": [{"name": "Naproxen", "dosage": "250 mg", "instructions": "SOS, after food"}],
                "remedy": None, "potency": None, "repetition": None,
            }],
            "demoL3s8Tn": [{
                "note_id": "demoN2", "kind": "session_note", "date": (today - timedelta(days=30)).isoformat(),
                "doctor_uid": "demoDrB2", "title": "Diabetes review",
                "notes": "HbA1c 7.4%. Fasting sugar 142 mg/dL.", "advice": "Diet chart given",
                "medicines": [{"name": "Metformin", "dosage": "500 mg", "instructions": "twice daily after meals"}],
                "remedy": None, "potency": None, "repetition": None,
            }],
        }

    # ------------------------------------------------------------------ helpers

    def _resolve(self, raw: Any) -> str:
        text = str(raw or "").strip().lower()
        today = _today()
        if text in ("", "today"):
            return today.isoformat()
        if text == "tomorrow":
            return (today + timedelta(days=1)).isoformat()
        try:
            return date.fromisoformat(text).isoformat()
        except ValueError:
            raise CuroDataError("INVALID_ARGUMENT", "date must be YYYY-MM-DD, today or tomorrow.") from None

    def _appt_out(self, aid: str, a: dict) -> dict:
        return {
            "appointment_id": aid, "patient_uid": a["patient"], "doctor_uid": a["doctor"],
            "date": a["date"], "weekday": _WEEKDAYS[date.fromisoformat(a["date"]).weekday()],
            "time": a["time"], "duration_minutes": 30, "status": a["status"], "visit_type": "clinic",
            "reason": a["reason"],
        }

    def _patient(self, args: dict) -> str:
        uid = str(args.get("patientUid") or "")
        if uid not in self.patients:
            raise CuroDataError("NOT_FOUND", "No such patient.")
        return uid

    def _free(self, doctor: str, day: str) -> list[str]:
        if date.fromisoformat(day).weekday() == 6:
            return []
        taken = {a["time"] for a in self.appointments.values()
                 if a["doctor"] == doctor and a["date"] == day and a["status"] == "scheduled"}
        now = datetime.now(_IST)
        out = []
        for open_, close in _HOURS:
            t = datetime.fromisoformat(f"{day}T{open_}")
            end = datetime.fromisoformat(f"{day}T{close}")
            while t + timedelta(minutes=30) <= end:
                hhmm = t.strftime("%H:%M")
                if hhmm not in taken and t.replace(tzinfo=_IST) > now + timedelta(minutes=30):
                    out.append(hhmm)
                t += timedelta(minutes=30)
        return out

    # ------------------------------------------------------------------ curoData

    async def call(self, user: CuroUser, clinic_id: str, op: str, args: dict | None = None) -> dict:
        args = args or {}
        today = _today()
        if op == "context":
            return {"today": today.isoformat(), "weekday": _WEEKDAYS[today.weekday()],
                    "timezone": "Asia/Kolkata", "doctor_uids": list(self.doctors),
                    "user": {"uid": user.uid, "is_owner": True, "permissions": ["ai", "schedule", "patients.view",
                                                                               "clinical.view", "team"]}}
        if op == "directory":
            return {"patients": [{"uid": u, "first": p["first"], "last": p["last"]} for u, p in self.patients.items()],
                    "doctors": [{"uid": u, "name": n} for u, n in self.doctors.items()]}
        if op == "findByPhone":
            digits = "".join(ch for ch in str(args.get("phone")) if ch.isdigit())[-10:]
            return {"patient_uids": [u for u, p in self.patients.items() if p["phone"] == digits]}
        if op == "patientSummary":
            uid = self._patient(args)
            p = self.patients[uid]
            mine = sorted(((aid, a) for aid, a in self.appointments.items() if a["patient"] == uid),
                          key=lambda x: (x[1]["date"], x[1]["time"]))
            return {"patient_uid": uid, "age": p["age"], "gender": p["gender"], "diagnoses": p["diagnoses"],
                    "upcoming_appointments": [self._appt_out(aid, a) for aid, a in mine
                                              if a["date"] >= today.isoformat() and a["status"] == "scheduled"],
                    "recent_visits": [{"date": n["date"], "doctor_uid": n["doctor_uid"], "status": "completed"}
                                      for n in self.notes.get(uid, [])]}
        if op == "clinicalNotes":
            uid = self._patient(args)
            return {"patient_uid": uid, "notes": self.notes.get(uid, [])}
        if op == "prescriptions":
            uid = self._patient(args)
            return {"patient_uid": uid, "prescriptions": [
                {"date": n["date"], "source": n["kind"], "medicines": n["medicines"],
                 "remedy": n["remedy"], "potency": n["potency"], "repetition": n["repetition"]}
                for n in self.notes.get(uid, []) if n["medicines"] or n["remedy"]]}
        if op in ("availability", "book"):
            doctor = str(args.get("doctorUid") or "")
            if doctor not in self.doctors:
                raise CuroDataError("NOT_FOUND", "No such doctor.")
            day = self._resolve(args.get("date"))
            free = self._free(doctor, day)
            if op == "availability":
                return {"doctor_uid": doctor, "date": day, "weekday": _WEEKDAYS[date.fromisoformat(day).weekday()],
                        "working": date.fromisoformat(day).weekday() != 6,
                        "hours": "Mon to Sat 10:00 am to 1:00 pm, 5:00 pm to 9:00 pm. Sun closed.",
                        "slot_minutes": 30, "free_slots": free}
            aid = f"curo_{args.get('requestId')}"
            if aid in self.appointments:
                return {"outcome": "already_booked", **self._appt_out(aid, self.appointments[aid])}
            if str(args.get("time")) not in free:
                raise CuroDataError("ALREADY_EXISTS", "That slot is taken.")
            self.appointments[aid] = {"patient": self._patient(args), "doctor": doctor, "date": day,
                                      "time": str(args.get("time")), "status": "scheduled",
                                      "reason": str(args.get("reason") or "")}
            return {"outcome": "booked", **self._appt_out(aid, self.appointments[aid])}
        if op == "appointmentsOn":
            day = self._resolve(args.get("date"))
            doctor = args.get("doctorUid")
            return {"date": day, "weekday": _WEEKDAYS[date.fromisoformat(day).weekday()], "appointments": [
                self._appt_out(aid, a) for aid, a in sorted(self.appointments.items(), key=lambda x: x[1]["time"])
                if a["date"] == day and a["status"] == "scheduled" and (not doctor or a["doctor"] == doctor)]}
        if op in ("appointment", "cancel"):
            aid = str(args.get("appointmentId") or "")
            if aid not in self.appointments:
                raise CuroDataError("NOT_FOUND", "No such appointment.")
            a = self.appointments[aid]
            if op == "cancel":
                if a["status"] == "cancelled":
                    return {"outcome": "already_cancelled", "appointment_id": aid}
                a["status"] = "cancelled"
                return {"outcome": "cancelled", **self._appt_out(aid, a)}
            return self._appt_out(aid, a)
        if op == "clinicHours":
            return {"doctors": [{"doctor_uid": u, "hours": "Mon to Sat 10:00 am to 1:00 pm, 5:00 pm to 9:00 pm. "
                                 "Sun closed.", "slot_minutes": 30, "days_off": []} for u in self.doctors]}
        if op == "team":
            return {"owner_uid": "demoDrA1", "members": [
                {"member_uid": "demoDrB2", "role": "doctor", "kind": "doctor", "active": True,
                 "permissions": ["schedule", "patients.view", "clinical.view", "ai"]},
                {"member_uid": "demoDesk1", "role": "receptionist", "kind": "staff", "active": True,
                 "permissions": ["schedule", "patients.view", "billing"]}]}
        raise CuroDataError("INVALID_ARGUMENT", "Unknown op.")
