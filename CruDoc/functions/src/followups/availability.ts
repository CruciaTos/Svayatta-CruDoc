import {loadBusyIntervals} from "../appointments";
import {getDb} from "../whatsapp/db";
import {freeSlots, rangesOn, scheduleFrom} from "../voice/schedule";
import {dayBounds} from "./slots";

/**
 * The doctor's free times on one clinic-local day: their own hours and slot
 * length (`users/{uid}.aiReceptionist`, default 09:00-18:00) minus everything
 * already on their calendar, as clinic-local "HH:MM" starts.
 */
export async function loadFreeTimes(
  clinicId: string,
  attendingUid: string,
  date: string,
  now: Date,
): Promise<{times: string[]; slotMinutes: number}> {
  const snap = await getDb().collection("users").doc(attendingUid).get();
  const schedule = scheduleFrom(snap.exists ? snap.data()?.aiReceptionist : undefined);
  if (!rangesOn(schedule, date).length) {
    return {times: [], slotMinutes: schedule.slotMinutes};
  }
  const {start, end} = dayBounds(date);
  const busy = await loadBusyIntervals(clinicId, attendingUid, start, end);
  return {
    times: freeSlots(schedule, date, busy, now.getTime(), 0),
    slotMinutes: schedule.slotMinutes,
  };
}
