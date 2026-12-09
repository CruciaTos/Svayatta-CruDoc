import * as admin from "firebase-admin";
import {onSchedule} from "firebase-functions/v2/scheduler";
import {notify} from "./guard";
import {istDayRange} from "../whatsapp/format";
import {
  daysBetween, localDateOf, localTimeOf, rangesOn, scheduleFrom,
} from "../voice/schedule";

/**
 * The one notification a doctor gets each morning.
 *
 * It exists to replace about twenty-five separate notifications. Everything
 * that is worth knowing but not worth interrupting anyone for is gathered
 * here and said once, just before the clinic opens, so the doctor reads it
 * on the way in rather than between patients.
 *
 * Rules it follows:
 *   - Nothing to say means nothing is sent. There is no "good morning,
 *     all quiet" notification.
 *   - It does not spend one of the day's four buzz slots, because it is
 *     not an interruption.
 *   - It lands before the doors open, so it passes `ignoreHours`.
 *   - A day off gets no summary at all.
 *
 * It sweeps hourly and sends to each doctor in the 90 minutes before that
 * doctor's own first session, so a clinic opening at noon is not told about
 * its day at six in the morning. The key is the clinic-local date, so only
 * the first matching run of a day actually sends.
 *
 * Who it considers: users whose plan has not expired. A clinic owner's uid
 * is the clinic id, which is why the invites lookup below can use it
 * directly.
 */

/** Where visits live. Both are swept, as the reminder sweeps do. */
const VISIT_COLLECTIONS = ["appointments", "visitations"] as const;

/** How long before opening the summary may go out. */
const LEAD_MINUTES = 90;

/** A medicine is "expiring" if it runs out within this many days. */
const EXPIRY_DAYS = 30;

/**
 * Invoices read per doctor. A clinic past this many gets "30+ unpaid"
 * rather than a wrong number; no index exists for filtering unpaid
 * server-side, and inventing a precise figure we cannot verify would be
 * worse than an honest "more than".
 */
const INVOICE_SCAN_LIMIT = 1000;

/** Statuses that mean the bill is settled, in whatever case they were saved. */
const SETTLED = ["paid", "cancelled", "void", "refunded"];

export interface SummaryCounts {
  considered: number;
  sent: number;
  empty: number;
}

/** One visit, reduced to what the summary needs. */
export interface VisitLite {
  doctorId: string;
  startsAt: Date;
}

/**
 * Today's scheduled visits for every clinic, in one pass. Grouped by
 * doctor, because reading them per doctor would be the same data fetched
 * once for each person in the window.
 */
export async function visitsToday(
  now: Date,
): Promise<Map<string, VisitLite[]>> {
  const db = admin.firestore();
  const day = istDayRange(now, 0);
  const out = new Map<string, VisitLite[]>();

  for (const collection of VISIT_COLLECTIONS) {
    const snap = await db.collection(collection)
      .where("status", "==", "scheduled")
      .where("scheduledStart", ">=",
        admin.firestore.Timestamp.fromDate(day.start))
      .where("scheduledStart", "<",
        admin.firestore.Timestamp.fromDate(day.end))
      .get();

    for (const doc of snap.docs) {
      const data = doc.data();
      if (data.isDeleted === true) continue;
      const startsAt = data.scheduledStart?.toDate?.();
      const doctorId = String(data.doctorId || "");
      if (!doctorId || !(startsAt instanceof Date)) continue;
      const list = out.get(doctorId);
      if (list) list.push({doctorId, startsAt});
      else out.set(doctorId, [{doctorId, startsAt}]);
    }
  }

  return out;
}

/** "3 bills" / "1 bill". */
function plural(n: number, one: string, many = `${one}s`): string {
  return `${n} ${n === 1 ? one : many}`;
}

/**
 * One of several ways of saying the same thing, chosen by the date.
 *
 * A line a doctor reads once is friendly; the identical line every morning
 * for a month is wallpaper, and he stops seeing it. Rotating the wording
 * keeps the summary feeling written rather than generated.
 *
 * Driven by the clinic-local date so a given morning always reads the
 * same, however many times the sweep runs, and so tests can pin it.
 */
export function pick<T>(variants: T[], now: Date): T {
  const [y, m, d] = localDateOf(now).split("-").map(Number);
  // Days since an arbitrary epoch: enough to step through the variants.
  const day = Math.floor(Date.UTC(y, m - 1, d) / 86_400_000);
  return variants[day % variants.length];
}

/**
 * One thing worth saying: a short hook, and a line of detail under it.
 *
 * Android clips a notification title at roughly forty characters but gives
 * the body far more room, so the hook stays tight and the detail carries
 * the rest. Only one of these is ever sent.
 */
export interface Line {
  title: string;
  body: string;
}

/** The lines about money owed to the clinic. Never quotes an amount. */
async function unpaidLine(uid: string, now: Date): Promise<Line | null> {
  const snap = await admin.firestore().collection("invoices")
    .where("doctorId", "==", uid)
    .limit(INVOICE_SCAN_LIMIT)
    .get();

  let count = 0;
  let oldest: Date | null = null;
  for (const doc of snap.docs) {
    const data = doc.data();
    const status = String(data.status ?? "").trim().toLowerCase();
    if (SETTLED.includes(status)) continue;
    count += 1;
    const raw = data.date;
    const at = typeof raw === "number" ? new Date(raw) : raw?.toDate?.();
    if (at instanceof Date && (oldest === null || at < oldest)) oldest = at;
  }

  if (count === 0) return null;
  // Amounts are encrypted on the doctor's own device, so the server can
  // see that a bill is unpaid but never how much. Saying the count and the
  // age is the honest version, and keeps money off a lock screen.
  const more = snap.size === INVOICE_SCAN_LIMIT ? "+" : "";
  const bills = `${count}${more} ${count === 1 ? "bill" : "bills"}`;
  const days = oldest ?
    Math.max(0, Math.round(
      (now.getTime() - oldest.getTime()) / 86_400_000)) :
    null;

  if (days === null) {
    return {title: `🧾 ${bills} still unpaid`, body: "Worth a follow-up."};
  }
  const age = plural(days, "day");
  if (count === 1) {
    return pick([
      {title: "🩺 A bill is still awaiting treatment",
        body: `It has been pending ${age}. Time for a quick follow-up.`},
      {title: `🧾 ${age} and counting`,
        body: "1 invoice is still open. A gentle nudge might do it."},
      {title: "🧾 That's money already yours",
        body: `1 bill unpaid for ${age}. Shall we chase it?`},
    ], now);
  }
  return pick([
    {title: `🩺 ${bills} are still awaiting treatment`,
      body: `The oldest has been pending ${age}. Time for a follow-up.`},
    {title: `🧾 ${age}? That oldest bill needs a check-up`,
      body: `${bills} still open on your books.`},
    {title: "🧾 That's money already yours",
      body: `${bills} unpaid, one of them for ${age}.`},
  ], now);
}

/** Stock running out, and stock going off. */
async function stockLines(uid: string, now: Date): Promise<Line[]> {
  const snap = await admin.firestore().collection("medicines")
    .where("doctorId", "==", uid)
    .get();

  const low: string[] = [];
  let expiring = 0;
  for (const doc of snap.docs) {
    const data = doc.data();
    if (data.isActive === false) continue;
    const stock = Number(data.currentStock ?? 0);
    const threshold = Number(data.reorderThreshold ?? 0);
    const name = String(data.name ?? "").trim();
    if (threshold > 0 && stock <= threshold && name) low.push(name);

    const raw = data.expiryDate;
    const at = typeof raw === "number" ? new Date(raw) : raw?.toDate?.();
    if (at instanceof Date) {
      const days = (at.getTime() - now.getTime()) / 86_400_000;
      if (days >= 0 && days <= EXPIRY_DAYS) expiring += 1;
    }
  }

  const lines: Line[] = [];
  const also = low.length > 1 ? ` and ${low.length - 1} more` : "";
  if (low.length > 0) {
    lines.push(pick([
      {title: "📦 Running on fumes",
        body: `${low[0]}${also} is nearly out. Restock before a ` +
          "mid-procedure scramble."},
      {title: `📦 Stock check: ${low[0]} is low`,
        body: `${low[0]}${also} needs reordering. Worth doing today.`},
      {title: "📦 Your shelf is looking thin",
        body: `${low[0]}${also} is almost out. Time to place an order.`},
    ], now));
  }
  if (expiring > 0) {
    const what = plural(expiring, "medicine");
    lines.push(pick([
      {title: "⏳ Shelf-life check",
        body: `${what} expires this month. Swap it out before the ` +
          "calendar flips."},
      {title: "⏳ Tick-tock",
        body: `${what} in your cabinet is hitting its date this month.`},
      {title: `⏳ ${what} goes off this month`,
        body: "Worth clearing it off the shelf before it does."},
    ], now));
  }
  return lines;
}

/**
 * To-dos that want doing today, counted the way the app counts them: the
 * ones this person made, plus the ones they were given.
 *
 * Only tasks already due are mentioned. A task due next month is not
 * morning news, and a clinic that keeps twenty open to-dos would otherwise
 * see the same line every single day until it meant nothing.
 */
async function tasksLine(uid: string, now: Date): Promise<Line | null> {
  const col = admin.firestore()
    .collection("clinics").doc(uid).collection("todos");
  const [made, given] = await Promise.all([
    col.where("createdBy", "==", uid).get(),
    col.where("assignedTo", "==", uid).get(),
  ]);

  // By id, so a task someone made and gave to themselves counts once.
  const todos = new Map<string, admin.firestore.DocumentData>();
  for (const doc of [...made.docs, ...given.docs]) todos.set(doc.id, doc.data());

  const day = istDayRange(now, 0);
  let overdue = 0;
  let today = 0;
  for (const data of todos.values()) {
    if (data.done === true) continue;
    const raw = data.dueAt;
    const due = typeof raw === "number" ? new Date(raw) : raw?.toDate?.();
    if (!(due instanceof Date)) continue;
    if (due < day.start) overdue += 1;
    else if (due < day.end) today += 1;
  }

  if (overdue > 0 && today > 0) {
    return pick([
      {title: `📋 ${plural(today, "task")} ` +
        `${today === 1 ? "needs" : "need"} you today`,
      body: `And ${overdue} ${overdue === 1 ? "is" : "are"} ` +
        "already overdue a check-up."},
      {title: `📋 ${plural(overdue, "task")} overdue, ${today} due today`,
        body: "Shall we clear a couple before the first patient?"},
      {title: "📋 Your list is building up",
        body: `${plural(today, "task")} for today, and ${overdue} from before.`},
    ], now);
  }
  if (overdue > 0) {
    return pick([
      {title: `📋 ${plural(overdue, "task")} overdue a check-up`,
        body: "It has been sitting in the waiting room a while."},
      {title: "📋 Something slipped past its date",
        body: `${plural(overdue, "task")} is overdue. Worth two minutes today.`},
      {title: `📋 ${plural(overdue, "task")} still waiting on you`,
        body: "No rush, but it has not forgotten."},
    ], now);
  }
  if (today > 0) {
    return pick([
      {title: `📋 ${plural(today, "task")} on today's list`,
        body: "Tick them off before the day fills up."},
      {title: "📋 Today's list is ready",
        body: `${plural(today, "task")} waiting for a free minute.`},
      {title: `📋 ${plural(today, "task")} to clear today`,
        body: "Nothing overdue yet. Good place to be."},
    ], now);
  }
  return null;
}

/**
 * A channel the clinic connected that has since stopped working.
 *
 * This is the quietest failure in the product: when Gmail is revoked or a
 * clinic's WhatsApp number disconnects, patient reminders simply stop. No
 * error is shown anywhere, and the first sign is a week of empty chairs.
 *
 * Only a channel the clinic actually set up is reported — never "you have
 * not connected Gmail", which is a choice, not a fault. The line repeats
 * every morning until it is fixed, which is right for something that is
 * costing them patients daily, and costs no buzz because the summary
 * never spends one.
 */
async function messagingLine(
  uid: string,
  profile: admin.firestore.DocumentData,
): Promise<Line | null> {
  // A clinic that turned reminders off is not losing anything.
  if (profile.whatsappRemindersEnabled === false) return null;

  const db = admin.firestore();
  const clinic = db.collection("clinics").doc(uid);
  const [gmailPrivate, gmailStatus, tenant] = await Promise.all([
    clinic.collection("private").doc("gmail").get(),
    clinic.collection("messaging_status").doc("gmail").get(),
    db.collection("whatsapp_tenants").doc(uid).get(),
  ]);

  const broken: string[] = [];
  // Connected once (the token is stored) but no longer in good standing.
  if (gmailPrivate.exists && gmailStatus.get("state") !== "connected") {
    broken.push("Gmail");
  }
  // Only a clinic on its own number can lose it; clinics on the shared
  // CruDoc number have no tenant document and nothing to disconnect.
  if (tenant.exists && tenant.get("status") !== "connected") {
    broken.push("WhatsApp");
  }

  if (broken.length === 0) return null;
  // No hook and no emoji: this one is a failure, not a nudge.
  return {
    title: `${broken.join(" and ")} disconnected`,
    body: "Patient reminders are not going out until it is reconnected.",
  };
}

/** People invited to the clinic who are still waiting. */
async function invitesLine(
  uid: string,
  now: Date,
): Promise<Line | null> {
  const snap = await admin.firestore()
    .collection("clinics").doc(uid).collection("invites")
    .where("status", "==", "pending")
    .get();
  if (snap.empty) return null;
  const who = plural(snap.size, "person", "people");
  const they = snap.size === 1 ? "is" : "are";
  return pick([
    {title: "👋 Someone's at the front desk",
      body: `${who} ${they} waiting to join your clinic.`},
    {title: `👋 ${who} in the waiting room`,
      body: "They are waiting for you to let them in."},
    {title: "👋 Waiting on your yes",
      body: `${who} ${they} still waiting to join the clinic.`},
  ], now);
}

/** The quiet half of the plan reminders: seven days out, and three. */
export function planLine(
  profile: admin.firestore.DocumentData,
  now: Date,
): Line | null {
  const expiresAt = profile.expiresDate?.toDate?.();
  if (!(expiresAt instanceof Date)) return null;
  const days = daysBetween(localDateOf(now), localDateOf(expiresAt));
  if (days !== 7 && days !== 3) return null;
  const what = profile.status === "trial" ? "free trial" : "plan";
  return pick([
    {title: `📅 ${days} days left on your ${what}`,
      body: "Worth sorting before it lapses."},
    {title: `📅 Your ${what} ends in ${days} days`,
      body: "Renew any time from More › Manage."},
  ], now);
}

/**
 * Everything worth saying to one doctor this morning, most important
 * first. Empty means say nothing at all.
 */
export async function summaryLines(
  uid: string,
  profile: admin.firestore.DocumentData,
  visits: VisitLite[],
  now: Date,
): Promise<Line[]> {
  const lines: Line[] = [];

  if (visits.length > 0) {
    const first = visits.reduce((a, b) => (a.startsAt < b.startsAt ? a : b));
    const at = localTimeOf(first.startsAt);
    const n = plural(visits.length, "patient");
    lines.push(pick([
      {title: `🗓️ ${n} on the list today`,
        body: `First one walks in at ${at}.`},
      {title: `🗓️ Your day starts at ${at}`,
        body: `${n} in the book today.`},
      {title: `🗓️ ${n} booked today`,
        body: `${at} is your first. Deep breath.`},
    ], now));
  }

  const [messaging, tasks, invites, unpaid, stock] = await Promise.all([
    messagingLine(uid, profile),
    tasksLine(uid, now),
    invitesLine(uid, now),
    unpaidLine(uid, now),
    stockLines(uid, now),
  ]);

  // Above everything but the day's own shape: while this is broken, every
  // patient reminder the clinic thinks it is sending is going nowhere.
  if (messaging) lines.push(messaging);

  // Tasks sit next to the appointments because both are today's work.
  if (tasks) lines.push(tasks);

  const plan = planLine(profile, now);
  if (plan) lines.push(plan);

  if (invites) lines.push(invites);
  if (unpaid) lines.push(unpaid);
  lines.push(...stock);

  return lines;
}

/**
 * Whether [now] falls in the window just before this doctor's first
 * session today. False on a day off, and false once the clinic is open.
 */
export function inMorningWindow(
  profile: admin.firestore.DocumentData | undefined,
  now: Date,
): boolean {
  const schedule = scheduleFrom(profile?.aiReceptionist);
  const ranges = rangesOn(schedule, localDateOf(now));
  if (ranges.length === 0) return false;
  const opens = ranges
    .map(([start]) => start)
    .reduce((a, b) => (a < b ? a : b));
  const lead = opens.getTime() - LEAD_MINUTES * 60_000;
  return now.getTime() >= lead && now.getTime() < opens.getTime();
}

/** Runs the sweep. `now` is overridable so a test can pick the hour. */
export async function sendMorningSummaries(
  now: Date = new Date(),
): Promise<SummaryCounts> {
  const db = admin.firestore();
  const counts: SummaryCounts = {considered: 0, sent: 0, empty: 0};

  // A plan that has not expired is the cheapest definition of "a doctor
  // still using CruDoc", and it is one indexed range read.
  const doctors = await db.collection("users")
    .where("expiresDate", ">", admin.firestore.Timestamp.fromDate(now))
    .get();

  const due = doctors.docs.filter((doc) => {
    const data = doc.data();
    if (data.isDeleted === true) return false;
    if (data.status === "suspended") return false;
    return inMorningWindow(data, now);
  });

  if (due.length === 0) return counts;

  const visits = await visitsToday(now);
  const dayKey = localDateOf(now);

  for (const doc of due) {
    counts.considered += 1;
    const lines = await summaryLines(
      doc.id, doc.data(), visits.get(doc.id) ?? [], now,
    );
    if (lines.length === 0) {
      // Silence is a feature: there is no "nothing to report" notification.
      counts.empty += 1;
      continue;
    }

    const result = await notify({
      uid: doc.id,
      key: `summary_${dayKey}`,
      type: "morning_summary",
      // One thing, said whole: a hook and a line of detail, the way a
      // consumer app sends one. Four items joined by a dot read as a
      // database dump, and the hook was the part Android clipped.
      title: lines[0].title,
      // Anything else is a quiet count on the end, never a second topic.
      body: lines.length > 1 ?
        `${lines[0].body} +${lines.length - 1} more` :
        lines[0].body,
      data: {type: "morning_summary"},
      channelId: "tasks",
      // Before the doors open, and not one of the day's four buzzes.
      ignoreHours: true,
      countsTowardCap: false,
    }, now);

    if (result.outcome === "sent" || result.outcome === "dry_run") {
      counts.sent += 1;
    }
  }

  console.log("[summary]", JSON.stringify(counts));
  return counts;
}

export const sendMorningSummaryNotices = onSchedule(
  {
    // Hourly through the morning and the day, so each clinic is caught in
    // the window before its own first session.
    schedule: "0 4-21 * * *",
    timeZone: "Asia/Kolkata",
    region: "asia-south1",
    maxInstances: 1,
    timeoutSeconds: 540,
    memory: "512MiB",
    retryCount: 0,
  },
  async () => {
    await sendMorningSummaries();
  },
);
