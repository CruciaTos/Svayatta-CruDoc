import * as admin from "firebase-admin";
import {bookFollowUpAppointment} from "../appointments";
import {WhatsAppConfig} from "../whatsapp/config";
import {isOptedOut} from "../whatsapp/optouts";
import {assessDoctor} from "../whatsapp/reminders";
import {
  ListRow, sendSessionInteractiveList, sendSessionText,
} from "../whatsapp/send";
import {getDb} from "../whatsapp/db";
import {localDateOf, localTimeOf} from "../voice/schedule";
import {loadFreeTimes} from "./availability";
import {
  CLINIC_WILL_CALL_TEXT, LIST_BUTTON_LABEL, LIST_ROWS, LIST_SECTION_TITLE,
  MAX_UNRESOLVED_REPLIES, NEAREST_ROWS, SESSION_WINDOW_MS,
} from "./config";
import {
  dateLabel, firstTimes, instantOf, nearestTimes, parseSlotReply, rowFor,
  timeLabel, timesInPart,
} from "./slots";
import {doctorLabel} from "./sweep";
import {
  deleteThreadsFor, markNeedsClinic, requestRef, stamp, threadRef,
} from "./store";

/**
 * Handles a patient's WhatsApp reply to a follow-up ask.
 *
 * Called by the webhook after STOP/START (opt-out always wins) and before the
 * generic auto-reply. Returns true when the message was consumed, i.e. the
 * sender has an open thread whose request is waiting for an answer, so the
 * webhook must not also send its "not monitored" notice.
 *
 * Replies are plain session messages, legal only inside the 24 hours the
 * patient's own message opens; that is checked against the message's own time.
 * No name, phone or message text is logged.
 */

export interface ReplyInput {
  /** The patient's phone, digits only. */
  from: string;
  text: string;
  /** `fu:<visitId>:<startMs>` when the patient picked from a list. */
  listReplyId?: string | null;
  /** Meta's id for the inbound message, to ignore a duplicate delivery. */
  messageId?: string;
  receivedAt?: Date;
  /** The clinic's own number when it received the message; else the shared one. */
  config?: WhatsAppConfig | null;
}

export interface ReplyDeps {
  now?: Date;
  sendText?: typeof sendSessionText;
  sendList?: typeof sendSessionInteractiveList;
  loadFreeTimes?: typeof loadFreeTimes;
}

/** Statuses after which an open thread is just leftover. */
const FINISHED = new Set(["booked", "needs_clinic", "expired", "cancelled"]);

export async function handleFollowUpReply(
  input: ReplyInput,
  deps: ReplyDeps = {},
): Promise<boolean> {
  const now = deps.now ?? new Date();
  const db = getDb();

  const thread = await threadRef(input.from).get();
  if (!thread.exists) return false;
  const requestId = String(thread.data()?.requestId || "");
  const ref = requestRef(requestId);
  const first = requestId ? await ref.get() : null;
  if (!first || !first.exists) {
    await threadRef(input.from).delete();
    return false;
  }
  const status = String(first.data()?.status || "");
  if (status === "booking") return true; // another delivery is mid-booking
  if (status !== "asked") {
    if (FINISHED.has(status)) await deleteThreadsFor(requestId);
    return false;
  }

  // Never message someone who opted out, whatever else is open for them.
  if (await isOptedOut(input.from)) return true;

  // Step 1: ignore a duplicate delivery of the same message, and stamp the
  // thread with when the patient last wrote (the 24-hour session window).
  const receivedAt = input.receivedAt ?? now;
  const outcome = await db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    const d = snap.data();
    if (!snap.exists || !d || d.status !== "asked") return null;
    if (input.messageId && d.lastHandledMessageId === input.messageId) {
      return "duplicate" as const;
    }
    tx.update(ref, {
      lastHandledMessageId: input.messageId || admin.firestore.FieldValue.delete(),
    });
    tx.set(threadRef(input.from), {
      lastInboundAt: admin.firestore.Timestamp.fromDate(receivedAt),
    }, {merge: true});
    return "ok" as const;
  });
  if (outcome === null) return false;
  if (outcome === "duplicate") return true;

  const req = first.data() as admin.firestore.DocumentData;
  const clinicId = String(req.doctorId);
  const attending = String(req.attendingDoctorUid || clinicId);
  const target = String(req.targetDate);
  const patientId = String(req.patientId);
  const inWindow = now.getTime() - receivedAt.getTime() <= SESSION_WINDOW_MS;
  const config = input.config ?? undefined;
  const sendText = deps.sendText ?? sendSessionText;
  const sendList = deps.sendList ?? sendSessionInteractiveList;
  const freeTimesOf = deps.loadFreeTimes ?? loadFreeTimes;

  const say = async (text: string) => {
    if (!inWindow) {
      console.error(`[followups] ${requestId}: outside the 24h window, no reply sent`);
      return;
    }
    try {
      await sendText({to: input.from, text, config});
    } catch (err) {
      console.error(`[followups] ${requestId}: reply failed (${(err as {code?: unknown}).code ?? "error"})`);
    }
  };

  const menu = async (times: string[], intro: string) => {
    if (!inWindow) return;
    const rows: ListRow[] = times.slice(0, LIST_ROWS)
      .map((t) => rowFor(requestId, target, t));
    try {
      await sendList({
        to: input.from,
        body: `${intro} Free times on ${dateLabel(target)}: tap "${LIST_BUTTON_LABEL}" and pick one.`,
        buttonLabel: LIST_BUTTON_LABEL,
        sectionTitle: LIST_SECTION_TITLE,
        rows,
        config,
      });
    } catch (err) {
      console.error(`[followups] ${requestId}: list failed (${(err as {code?: unknown}).code ?? "error"})`);
    }
  };

  const handOver = async (reason: string) => {
    await markNeedsClinic(requestId, reason);
    await say(CLINIC_WILL_CALL_TEXT);
  };

  const parsed = parseSlotReply(input.text, input.listReplyId);

  if (parsed.kind === "refuse") {
    await handOver("patient_declined");
    return true;
  }

  const free = (await freeTimesOf(clinicId, attending, target, now));
  if (!free.times.length) {
    await handOver("no_free_slot");
    return true;
  }

  /** Books `time` on the target day; falls back to a menu if it just went. */
  const book = async (time: string): Promise<void> => {
    // Step 2: asked -> booking, so a concurrent delivery cannot also book.
    const claimed = await db.runTransaction(async (tx) => {
      const snap = await tx.get(ref);
      if (!snap.exists || snap.data()?.status !== "asked") return false;
      tx.update(ref, {status: "booking", bookingAtMs: now.getTime(), updatedAt: stamp()});
      return true;
    });
    if (!claimed) return;

    const start = instantOf(target, time);
    let appointmentId: string | null;
    try {
      // The id is derived from the request, so a retry after a crash finds
      // the appointment instead of booking a second one.
      appointmentId = await bookFollowUpAppointment({
        clinicId,
        attendingDoctorUid: attending,
        patientId,
        start,
        durationMinutes: free.slotMinutes,
        reason: "Follow-up",
        source: "whatsapp_followup",
        id: `fu_${requestId}`,
      });
    } catch (err) {
      await ref.update({
        status: "asked",
        lastHandledMessageId: admin.firestore.FieldValue.delete(),
      });
      throw err;
    }

    if (!appointmentId) {
      await ref.update({status: "asked", updatedAt: stamp()});
      const again = await freeTimesOf(clinicId, attending, target, now);
      if (!again.times.length) {
        await handOver("no_free_slot");
        return;
      }
      await menu(
        nearestTimes(again.times, time, NEAREST_ROWS),
        `Sorry, ${timeLabel(target, time)} was just taken.`,
      );
      return;
    }

    await ref.update({
      status: "booked",
      bookedAppointmentId: appointmentId,
      bookedStartMs: start.getTime(),
      updatedAt: stamp(),
    });
    await deleteThreadsFor(requestId);

    const clinic = assessDoctor(
      clinicId, (await db.collection("users").doc(clinicId).get()).data(), false,
    );
    let doctorName = clinic.doctorName;
    if (attending !== clinicId) {
      const a = await db.collection("users").doc(attending).get();
      const ap = assessDoctor(attending, a.exists ? a.data() : undefined, false);
      if (ap.doctorName) doctorName = ap.doctorName;
    }
    await say(
      `Booked: ${dateLabel(target)}, ${timeLabel(target, time)} with ` +
      `${doctorLabel(doctorName)} at ${clinic.clinicName || "the clinic"}. ` +
      "See you then! Reply STOP to stop messages.",
    );
  };

  switch (parsed.kind) {
  case "slot": {
    const start = new Date(parsed.startMs);
    const time = localTimeOf(start);
    const sameDay = parsed.visitId === requestId && localDateOf(start) === target;
    if (sameDay && free.times.includes(time)) {
      await book(time);
    } else if (sameDay) {
      await menu(
        nearestTimes(free.times, time, NEAREST_ROWS),
        `Sorry, ${timeLabel(target, time)} is no longer free.`,
      );
    } else {
      // A pick from an old list for another visit: ask afresh.
      await menu(firstTimes(free.times), "Please pick a time.");
    }
    break;
  }
  case "time":
    if (free.times.includes(parsed.time)) {
      await book(parsed.time);
    } else {
      await menu(
        nearestTimes(free.times, parsed.time, NEAREST_ROWS),
        `Sorry, ${timeLabel(target, parsed.time)} is not available.`,
      );
    }
    break;
  case "part": {
    const {times, inWindow: inside} = timesInPart(free.times, parsed.part);
    await menu(
      times,
      inside ?
        `Here are the free times this ${parsed.part}.` :
        `Nothing is free this ${parsed.part}; here are the nearest times.`,
    );
    break;
  }
  case "any":
    await menu(firstTimes(free.times), "Here are the first free times.");
    break;
  default: {
    const unresolved = Number(req.unresolvedReplies || 0) + 1;
    if (unresolved >= MAX_UNRESOLVED_REPLIES) {
      await ref.update({unresolvedReplies: unresolved});
      await handOver("unresolved_replies");
    } else {
      await ref.update({unresolvedReplies: unresolved, updatedAt: stamp()});
      await menu(
        firstTimes(free.times),
        "Sorry, I did not catch that. Please pick a time, or reply with one such as 5 PM.",
      );
    }
  }
  }
  return true;
}
