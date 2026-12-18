"""
The people this clinic already knows, loaded once at the start of a call so
the privacy layer can mask their names from the first word, with no cue.

Source: the receptionist's own `appointments` table (patient name + the number
the booking was made from), newest first. It is one indexed query on the
clinic and returns only a short list, so it is cheap enough to run per call.
It does NOT hold patients who have never booked through the receptionist:
CruDoc's own patient list is behind user-authenticated functions that the
phone line has no credentials for. Those names are still caught by the
capital-letter and cue rules in app/voice/privacy.py.

Failure never fails the call: no list just means the other rules do the work.
"""
from app.core.logging import get_logger
from app.voice.call_session import CallSession

logger = get_logger(component="voice_known_people")

# Most recent bookings to read. A clinic with more distinct patients than
# this still has its recent ones masked; the rest fall back to the other rules.
_LIMIT = 2000


async def load_known_people(db, session: CallSession, limit: int = _LIMIT) -> None:
    try:
        from sqlalchemy import select

        from app.models.appointment import Appointment

        rows = (
            await db.execute(
                select(Appointment.patient_name, Appointment.caller_number)
                .where(
                    Appointment.clinic_id == session.clinic.clinic_id,
                    Appointment.patient_name.is_not(None),
                )
                .order_by(Appointment.created_at.desc())
                .limit(limit)
            )
        ).all()
        session.know_people([(r[0], r[1]) for r in rows])
        # Counts only: names never go to a log.
        logger.info(
            "known_people_loaded",
            call_id=str(session.call_id),
            rows=len(rows),
            caller_patients=len(session.caller_patients),
        )
    except Exception as exc:  # noqa: BLE001 -- the call goes on without the list
        logger.warning("known_people_unavailable", call_id=str(session.call_id), error=type(exc).__name__)
