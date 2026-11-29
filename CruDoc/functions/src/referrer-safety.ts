import {CallableRequest, HttpsError} from "firebase-functions/v2/https";
import * as admin from "firebase-admin";
import {FieldValue, Timestamp} from "firebase-admin/firestore";
import * as crypto from "crypto";
import {Readable} from "stream";
import type * as Archiver from "archiver";
import {decryptField, getPepper} from "./crypto/patientCipher";
import {ensureCrudocId, formatCrudocId, spend} from "./crudoc-id";
import {
  CHATS,
  SHARES,
  chatKey,
  cleanFileName,
  cleanText,
  loadDoctor,
  shareKey,
} from "./referrals";

export const BLOCKS = "referrer_blocks";
export const REPORTS = "referrer_reports";
export const REPORT_ROOT = "referrer_reports";
export const REPORTS_PER_DAY = 5;
export const REPORT_RETENTION_DAYS = 180;
export const MAX_REPORT_ATTACHMENT_BYTES = 200 * 1024 * 1024;
export const REPORT_URL_MINUTES = 10;

const REQUESTS = "referrer_requests";
const ID_RE = /^[A-Za-z0-9_-]{10,64}$/;
const REPORT_REASONS = new Set([
  "spam",
  "abuse",
  "patient_info",
  "impersonation",
  "other",
]);

function requireUid(request: CallableRequest): string {
  const uid = request.auth?.uid;
  if (!uid) throw new HttpsError("unauthenticated", "Authentication required.");
  return uid;
}

function requireSuperAdmin(request: CallableRequest): string {
  const uid = requireUid(request);
  const token = request.auth?.token;
  if (token?.role !== "superAdmin" || token?.isTwoFAVerified !== true) {
    throw new HttpsError("permission-denied", "Super Admin access required.");
  }
  return uid;
}

export interface BlockState {
  aBlockedB: boolean;
  bBlockedA: boolean;
}

/** Returns whether [a] blocked [b] and/or [b] blocked [a]. */
export async function blockState(a: string, b: string): Promise<BlockState> {
  const db = admin.firestore();
  const [ab, ba] = await Promise.all([
    db.collection(BLOCKS).doc(`${a}_${b}`).get(),
    db.collection(BLOCKS).doc(`${b}_${a}`).get(),
  ]);
  return {aBlockedB: ab.exists, bBlockedA: ba.exists};
}

/** True when [a] and [b] share a referrer request, referral share, or chat. */
export async function areConnected(a: string, b: string): Promise<boolean> {
  const db = admin.firestore();
  const chatId = [a, b].sort().join("_");
  const [reqAB, reqBA, chat, shareOut, shareIn] = await Promise.all([
    db.collection(REQUESTS).doc(`${a}_${b}`).get(),
    db.collection(REQUESTS).doc(`${b}_${a}`).get(),
    db.collection(CHATS).doc(chatId).get(),
    db.collection(SHARES)
      .where("senderUid", "==", a)
      .where("recipientUid", "==", b)
      .limit(1)
      .get(),
    db.collection(SHARES)
      .where("senderUid", "==", b)
      .where("recipientUid", "==", a)
      .limit(1)
      .get(),
  ]);
  return reqAB.exists ||
    reqBA.exists ||
    chat.exists ||
    !shareOut.empty ||
    !shareIn.empty;
}

/** Applies or removes a block and declines any pending request between them. */
export async function applyBlock(
  callerUid: string,
  targetUid: string,
  blocked: boolean,
): Promise<void> {
  const db = admin.firestore();
  const blockRef = db.collection(BLOCKS).doc(`${callerUid}_${targetUid}`);
  if (blocked) {
    await blockRef.set({
      blockerUid: callerUid,
      blockedUid: targetUid,
      createdAt: FieldValue.serverTimestamp(),
    });
    const [reqAB, reqBA] = await Promise.all([
      db.collection(REQUESTS).doc(`${callerUid}_${targetUid}`).get(),
      db.collection(REQUESTS).doc(`${targetUid}_${callerUid}`).get(),
    ]);
    const updates: Promise<unknown>[] = [];
    for (const snap of [reqAB, reqBA]) {
      if (snap.exists && snap.data()?.status === "pending") {
        updates.push(snap.ref.update({
          status: "declined",
          answeredAt: FieldValue.serverTimestamp(),
        }));
      }
    }
    if (updates.length) await Promise.all(updates);
  } else {
    await blockRef.delete();
  }
}

/** setBlock {uid, blocked}: block or unblock a connected doctor. */
export async function setBlock(request: CallableRequest) {
  const callerUid = requireUid(request);
  const data = request.data || {};
  const targetUid = typeof data.uid === "string" ? data.uid.trim() : "";
  if (!targetUid) throw new HttpsError("invalid-argument", "Choose a doctor.");
  if (targetUid === callerUid) {
    throw new HttpsError("invalid-argument", "That's you.");
  }
  if (typeof data.blocked !== "boolean") {
    throw new HttpsError("invalid-argument", "blocked must be a boolean.");
  }
  const blocked = data.blocked;

  if (blocked && !(await areConnected(callerUid, targetUid))) {
    throw new HttpsError("failed-precondition",
      "You can only block a doctor you're connected with.");
  }

  await applyBlock(callerUid, targetUid, blocked);
  await admin.firestore().collection("access_logs").add({
    doctorId: callerUid,
    actorUid: callerUid,
    action: blocked ? "referrer.block" : "referrer.unblock",
    target: targetUid,
    platform: "server",
    at: FieldValue.serverTimestamp(),
  });
  return {blocked};
}

function appendStream(
  archive: Archiver.Archiver,
  stream: NodeJS.ReadableStream,
  entryName: string,
): Promise<{size: number; sha256: string}> {
  const hash = crypto.createHash("sha256");
  let size = 0;
  stream.on("data", (chunk: Buffer) => {
    hash.update(chunk);
    size += chunk.length;
  });
  return new Promise((resolve, reject) => {
    const cleanup = () => {
      archive.off("entry", onEntry);
      archive.off("error", onErr);
      stream.off("error", onErr);
    };
    const onEntry = (entry: {name?: string}) => {
      if (entry.name === entryName) {
        cleanup();
        resolve({size, sha256: hash.digest("hex")});
      }
    };
    const onErr = (err: Error) => {
      cleanup();
      reject(err);
    };
    archive.on("entry", onEntry);
    archive.on("error", onErr);
    stream.on("error", onErr);
    archive.append(stream as unknown as Readable, {name: entryName});
  });
}

function toIso(v: unknown): string {
  if (v && typeof (v as Timestamp).toMillis === "function") {
    return new Date((v as Timestamp).toMillis()).toISOString();
  }
  if (typeof v === "number" && Number.isFinite(v)) {
    return new Date(v).toISOString();
  }
  return "";
}

function toMs(v: unknown): number {
  if (v && typeof (v as Timestamp).toMillis === "function") {
    return (v as Timestamp).toMillis();
  }
  return typeof v === "number" && Number.isFinite(v) ? v : 0;
}

/** report {uid, reason, note, reportId, block}: package evidence zip for Super Admin. */
export async function reportReferrer(request: CallableRequest) {
  const callerUid = requireUid(request);
  const data = request.data || {};
  const reportedUid = typeof data.uid === "string" ? data.uid.trim() : "";
  if (!reportedUid) throw new HttpsError("invalid-argument", "Choose a doctor.");
  if (reportedUid === callerUid) {
    throw new HttpsError("invalid-argument", "That's you.");
  }

  const reason = typeof data.reason === "string" ? data.reason.trim() : "";
  if (!REPORT_REASONS.has(reason)) {
    throw new HttpsError("invalid-argument", "Choose a valid reason.");
  }
  const note = cleanText(data.note, 500, "Note");
  const reportId = typeof data.reportId === "string" ? data.reportId : "";
  if (!ID_RE.test(reportId)) {
    throw new HttpsError("invalid-argument", "Invalid report id.");
  }
  if (typeof data.block !== "boolean") {
    throw new HttpsError("invalid-argument", "block must be a boolean.");
  }
  const alsoBlock = data.block;

  const db = admin.firestore();
  const reportRef = db.collection(REPORTS).doc(reportId);
  const existing = await reportRef.get();
  if (existing.exists) {
    if (existing.data()?.reporterUid !== callerUid) {
      throw new HttpsError("already-exists", "Try reporting again.");
    }
    // The block may be the part that failed the first time.
    if (alsoBlock) {
      await applyBlock(callerUid, String(existing.data()?.reportedUid), true);
    }
    return {reportId, status: String(existing.data()?.status ?? "open")};
  }

  if (!(await areConnected(callerUid, reportedUid))) {
    throw new HttpsError("failed-precondition",
      "You can only report a doctor you're connected with.");
  }

  const openDup = await db.collection(REPORTS)
    .where("reporterUid", "==", callerUid)
    .where("reportedUid", "==", reportedUid)
    .where("status", "==", "open")
    .limit(1)
    .get();
  if (!openDup.empty) {
    throw new HttpsError("already-exists",
      "You've already reported them. We're looking at it.");
  }

  await spend(callerUid, "referrerReports", 1, REPORTS_PER_DAY, 24 * 3600_000,
    "You've sent too many reports today. Try again tomorrow.");

  const pepper = getPepper();
  const chatId = [callerUid, reportedUid].sort().join("_");
  const cKey = chatKey(chatId, pepper);

  const [
    reporterDoc,
    reportedDoc,
    reporterCid,
    reportedCid,
    reqAB,
    reqBA,
    blocks,
    chatSnap,
    msgSnap,
    sharesOut,
    sharesIn,
  ] = await Promise.all([
    loadDoctor(callerUid),
    loadDoctor(reportedUid),
    ensureCrudocId(callerUid),
    ensureCrudocId(reportedUid),
    db.collection(REQUESTS).doc(`${callerUid}_${reportedUid}`).get(),
    db.collection(REQUESTS).doc(`${reportedUid}_${callerUid}`).get(),
    blockState(callerUid, reportedUid),
    db.collection(CHATS).doc(chatId).get(),
    db.collection(CHATS).doc(chatId).collection("messages")
      .orderBy("createdAt", "asc").get(),
    db.collection(SHARES)
      .where("senderUid", "==", callerUid)
      .where("recipientUid", "==", reportedUid).get(),
    db.collection(SHARES)
      .where("senderUid", "==", reportedUid)
      .where("recipientUid", "==", callerUid).get(),
  ]);

  const reporterCrudocId = formatCrudocId(reporterCid);
  const reportedCrudocId = formatCrudocId(reportedCid);
  const reporterName = reporterDoc?.displayName ?? "Doctor";
  const reportedName = reportedDoc?.displayName ?? "Doctor";

  const timeline: {atMs: number; line: string}[] = [];
  const messages = msgSnap.docs.map((d) => {
    const m = d.data();
    const text = decryptField(m.text, cKey);
    const atMs = toMs(m.createdAt);
    const who = m.fromUid === callerUid ? reporterName : reportedName;
    timeline.push({
      atMs,
      line: `${toIso(m.createdAt)} | MESSAGE (${who}): ${text}`,
    });
    return {
      id: d.id,
      fromUid: String(m.fromUid ?? ""),
      text,
      createdAt: toIso(m.createdAt),
    };
  });

  const allShares = [...sharesOut.docs, ...sharesIn.docs];
  // A file of its own for every attempt: a retry that overlaps the first
  // one must never overwrite or delete the file a saved report points to.
  const attempt = crypto.randomBytes(8).toString("hex");
  const zipPath = `${REPORT_ROOT}/${reportId}/${attempt}.zip`;
  const bucket = admin.storage().bucket();
  const zipFile = bucket.file(zipPath);

  // Loaded here, not at the top: archiver is an ES module, and a runtime
  // that can't require() one must not take every other function down with it.
  const {ZipArchive} = await import("archiver");
  const archive = new ZipArchive({zlib: {level: 6}});
  const zipHash = crypto.createHash("sha256");
  let zipSize = 0;
  archive.on("data", (chunk: Buffer) => {
    zipHash.update(chunk);
    zipSize += chunk.length;
  });

  const writeStream = zipFile.createWriteStream({contentType: "application/zip"});
  const uploadDone = new Promise<void>((resolve, reject) => {
    writeStream.on("finish", resolve);
    writeStream.on("error", reject);
    archive.on("error", reject);
  });
  // Rejects only: stops the wait on a file when the upload has already died.
  const uploadFailed = new Promise<never>((_, reject) => {
    writeStream.on("error", reject);
    archive.on("error", reject);
  });
  uploadDone.catch(() => undefined);
  uploadFailed.catch(() => undefined);
  archive.pipe(writeStream);

  try {
    archive.append(JSON.stringify({
      reporter: {
        uid: callerUid,
        crudocId: reporterCrudocId,
        name: reporterName,
        specialty: reporterDoc?.specialty ?? "",
        clinic: reporterDoc?.clinicName ?? "",
        city: reporterDoc?.city ?? "",
      },
      reported: {
        uid: reportedUid,
        crudocId: reportedCrudocId,
        name: reportedName,
        specialty: reportedDoc?.specialty ?? "",
        clinic: reportedDoc?.clinicName ?? "",
        city: reportedDoc?.city ?? "",
      },
      requests: [
        reqAB.exists ? {id: reqAB.id, ...reqAB.data()} : null,
        reqBA.exists ? {id: reqBA.id, ...reqBA.data()} : null,
      ].filter(Boolean),
      block: {
        reporterBlockedReported: blocks.aBlockedB,
        reportedBlockedReporter: blocks.bBlockedA,
      },
    }, null, 2), {name: "data.json"});

    archive.append(JSON.stringify({
      chatId,
      readAt: chatSnap.data()?.readAt ?? {},
      messages,
    }, null, 2), {name: "chat.json"});

    const manifestFiles: {
      shareId: string;
      name: string;
      zipPath: string;
      size: number;
      sha256: string;
    }[] = [];
    const omitted: {shareId: string; name: string; reason: string}[] = [];
    let totalAttachmentBytes = 0;
    let limitReached = false;

    for (const sDoc of allShares) {
      const s = sDoc.data();
      const sKey = shareKey(sDoc.id, pepper);
      const pat = (s.patient && typeof s.patient === "object") ?
        s.patient as Record<string, unknown> : {};
      const patientName = decryptField(pat.name, sKey);
      const patientPhone = decryptField(pat.phone, sKey);
      const reasonText = decryptField(s.reason, sKey);
      const findingsText = decryptField(s.findings, sKey);
      const questionText = decryptField(s.question, sKey);
      const replyText = decryptField(s.reply, sKey);
      const history = Array.isArray(s.history) ?
        s.history.map((h: Record<string, unknown>) => ({
          status: String(h.status ?? ""),
          at: toIso(h.at),
          by: String(h.by ?? ""),
          note: decryptField(h.note, sKey),
        })) : [];

      const senderLabel = s.senderUid === callerUid ? reporterName : reportedName;
      timeline.push({
        atMs: toMs(s.createdAt),
        line: `${toIso(s.createdAt)} | REFERRAL ${sDoc.id} (${senderLabel} -> ${patientName}): ${reasonText}`,
      });
      for (const h of history) {
        const hMs = h.at ? Date.parse(h.at) : 0;
        timeline.push({
          atMs: Number.isFinite(hMs) ? hMs : 0,
          line: `${h.at} | REFERRAL ${sDoc.id} STATUS=${h.status}${h.note ? ` (${h.note})` : ""}`,
        });
      }
      if (replyText) {
        const lastMs = history.length ? Date.parse(history[history.length - 1].at) : toMs(s.createdAt);
        timeline.push({
          atMs: Number.isFinite(lastMs) ? lastMs : 0,
          line: `${toIso(lastMs)} | REFERRAL ${sDoc.id} REPLY: ${replyText}`,
        });
      }

      archive.append(JSON.stringify({
        id: sDoc.id,
        senderUid: String(s.senderUid ?? ""),
        recipientUid: String(s.recipientUid ?? ""),
        status: String(s.status ?? ""),
        urgency: String(s.urgency ?? ""),
        teeth: Array.isArray(s.teeth) ? s.teeth : [],
        patient: {
          name: patientName,
          phone: patientPhone,
          gender: String(pat.gender ?? ""),
          age: pat.age ?? null,
        },
        reason: reasonText,
        findings: findingsText,
        question: questionText,
        reply: replyText,
        history,
        createdAt: toIso(s.createdAt),
      }, null, 2), {name: `referrals/${sDoc.id}/referral.json`});

      const attachments = Array.isArray(s.attachments) ? s.attachments : [];
      for (const att of attachments) {
        const safeName = cleanFileName(att?.name);
        const storagePath = String(att?.path ?? "");
        if (!storagePath) {
          omitted.push({shareId: sDoc.id, name: safeName, reason: "missing"});
          continue;
        }
        if (limitReached) {
          omitted.push({shareId: sDoc.id, name: safeName, reason: "exceeds_200mb_limit"});
          continue;
        }
        const fRef = bucket.file(storagePath);
        const [exists] = await fRef.exists();
        if (!exists) {
          omitted.push({shareId: sDoc.id, name: safeName, reason: "missing"});
          continue;
        }
        const [meta] = await fRef.getMetadata();
        const fileSize = Number(meta?.size ?? 0);
        if (totalAttachmentBytes + fileSize > MAX_REPORT_ATTACHMENT_BYTES) {
          limitReached = true;
          omitted.push({shareId: sDoc.id, name: safeName, reason: "exceeds_200mb_limit"});
          continue;
        }
        const entryPath = `referrals/${sDoc.id}/files/${safeName}`;
        const info = await Promise.race([
          appendStream(archive, fRef.createReadStream(), entryPath),
          uploadFailed,
        ]);
        totalAttachmentBytes += info.size;
        manifestFiles.push({
          shareId: sDoc.id,
          name: safeName,
          zipPath: entryPath,
          size: info.size,
          sha256: info.sha256,
        });
      }
    }

    archive.append(JSON.stringify({
      files: manifestFiles,
      omitted,
    }, null, 2), {name: "manifest.json"});

    timeline.sort((a, b) => a.atMs - b.atMs);
    const nowIso = new Date().toISOString();
    const summaryLines = [
      `CruDoc Referrer Report (${reportId})`,
      `Date: ${nowIso}`,
      `Reporter: ${reporterName} (${reporterCrudocId}, uid=${callerUid})`,
      `Reported: ${reportedName} (${reportedCrudocId}, uid=${reportedUid})`,
      `Reason: ${reason}`,
      `Note: ${note || "(none)"}`,
      "",
      "--- Timeline ---",
      ...timeline.map((t) => t.line),
      "",
    ];
    archive.append(summaryLines.join("\n"), {name: "summary.txt"});

    await Promise.all([archive.finalize(), uploadDone]);

    const nowMs = Date.now();
    const zipSha256 = zipHash.digest("hex");
    const report = {
      reporterUid: callerUid,
      reporterName,
      reporterCrudocId,
      reportedUid,
      reportedName,
      reportedCrudocId,
      reason,
      status: "open",
      createdAt: FieldValue.serverTimestamp(),
      expiresAt: Timestamp.fromMillis(nowMs + REPORT_RETENTION_DAYS * 86400_000),
      zipPath,
      zipSha256,
      zipSize,
      messageCount: messages.length,
      referralCount: allShares.length,
      fileCount: manifestFiles.length,
    };
    const saved = await db.runTransaction(async (tx) => {
      const now = await tx.get(reportRef);
      if (!now.exists) {
        tx.set(reportRef, report);
        return true;
      }
      if (now.data()?.reporterUid !== callerUid) {
        throw new HttpsError("already-exists", "Try reporting again.");
      }
      return false;
    });
    // An overlapping retry saved the report first; its file is the record.
    if (!saved) await zipFile.delete().catch(() => undefined);
  } catch (err) {
    archive.abort();
    writeStream.destroy();
    await zipFile.delete().catch(() => undefined);
    throw err;
  }

  if (alsoBlock) {
    await applyBlock(callerUid, reportedUid, true);
  }

  await db.collection("access_logs").add({
    doctorId: callerUid,
    actorUid: callerUid,
    action: "referrer.report",
    target: reportId,
    reportedUid,
    platform: "server",
    at: FieldValue.serverTimestamp(),
  });

  return {reportId, status: "open"};
}

/** reportDownload {reportId}: signed URL for Super Admin only. */
export async function reportDownload(request: CallableRequest) {
  const uid = requireSuperAdmin(request);
  const reportId = typeof request.data?.reportId === "string" ?
    request.data.reportId.trim() : "";
  if (!reportId) throw new HttpsError("invalid-argument", "reportId is required.");

  const db = admin.firestore();
  const snap = await db.collection(REPORTS).doc(reportId).get();
  const d = snap.data();
  if (!snap.exists || !d?.zipPath) {
    throw new HttpsError("not-found", "Report not found.");
  }

  const file = admin.storage().bucket().file(String(d.zipPath));
  const [exists] = await file.exists();
  if (!exists) {
    throw new HttpsError("not-found", "That report file has been deleted.");
  }
  const [url] = await file.getSignedUrl({
    version: "v4",
    action: "read",
    expires: Date.now() + REPORT_URL_MINUTES * 60_000,
    responseDisposition: `attachment; filename="report-${reportId}.zip"`,
  });

  await db.collection("access_logs").add({
    doctorId: uid,
    actorUid: uid,
    action: "report.download",
    target: reportId,
    platform: "server",
    at: FieldValue.serverTimestamp(),
  });

  return {url};
}

/** reportResolve {reportId, outcome, note}: resolve an open report (Super Admin only). */
export async function reportResolve(request: CallableRequest) {
  const uid = requireSuperAdmin(request);
  const data = request.data || {};
  const reportId = typeof data.reportId === "string" ? data.reportId.trim() : "";
  if (!reportId) throw new HttpsError("invalid-argument", "reportId is required.");
  const outcome = typeof data.outcome === "string" ? data.outcome.trim() : "";
  if (outcome !== "valid" && outcome !== "dismissed") {
    throw new HttpsError("invalid-argument", "Outcome must be valid or dismissed.");
  }
  const note = cleanText(data.note, 500, "Note");

  const db = admin.firestore();
  const reportRef = db.collection(REPORTS).doc(reportId);
  await db.runTransaction(async (tx) => {
    const snap = await tx.get(reportRef);
    const d = snap.data();
    if (!snap.exists || !d) {
      throw new HttpsError("not-found", "Report not found.");
    }
    if (d.status !== "open") {
      throw new HttpsError("failed-precondition", "Report is already resolved.");
    }
    tx.update(reportRef, {
      status: outcome,
      resolvedAt: FieldValue.serverTimestamp(),
      resolvedBy: uid,
      resolution: note,
    });
  });

  await db.collection("access_logs").add({
    doctorId: uid,
    actorUid: uid,
    action: "report.resolve",
    target: reportId,
    outcome,
    platform: "server",
    at: FieldValue.serverTimestamp(),
  });

  return {status: outcome};
}
