import type {DocumentReference, Firestore} from "firebase-admin/firestore";
import {SarvamClient, SarvamError, SarvamSettings, DeploymentSummary} from "./sarvam-client";
import {gatewayEnabled} from "./gateway";

/**
 * The Sarvam AI receptionist control plane behind Super Admin's
 * "AI phone lines" page.
 *
 * One shared CruDoc agent on Sarvam answers every clinic's number; the
 * number that was dialled tells CruDoc's voiceApi which clinic it is
 * (voice_lines/{aiNumber}, the document that voiceApi reads). This module
 * keeps those documents and their Sarvam inbound deployments in step:
 *
 *   voice_numbers/{digits}   numbers bought on Sarvam, waiting for a clinic
 *   voice_lines/{digits}     a number given to a clinic (read by voiceApi)
 *   platform_settings/voice_receptionist   which Sarvam agent/workspace to use
 *
 * Numbers are digits with the country code ("918064261740"), as voiceApi
 * stores them; Sarvam gets them as "+918064261740".
 */

export const AI_RECEPTIONIST_MODULE = "ai_agentic_calling";
export const SETTINGS_DOC = "platform_settings/voice_receptionist";
/** Numbers clinics bought in the app (written by planPayments once paid). */
export const VOICE_REQUESTS = "voice_requests";
/** What a clinic pays for its number unless Super Admin sets another fee. */
export const DEFAULT_NUMBER_FEE_INR = 60;

export function numberFeeInr(data: Json | undefined): number {
  const v = data?.numberFeeInr;
  return typeof v === "number" && Number.isInteger(v) && v >= 1 && v <= 100_000 ? v : DEFAULT_NUMBER_FEE_INR;
}

const NO_FREE_NUMBER = "There are no free numbers in the pool.";

function millis(v: unknown): number {
  const t = v as {toMillis?: () => number} | undefined;
  if (t && typeof t.toMillis === "function") return t.toMillis();
  return typeof v === "string" ? Date.parse(v) || 0 : 0;
}

type Json = Record<string, unknown>;

export class VoiceLineError extends Error {
  constructor(
    readonly code: "invalid-argument" | "not-found" | "already-exists" | "failed-precondition" | "unavailable",
    message: string,
  ) {
    super(message);
  }
}

/** "+91 98220 22222", "09822022222" or "9822022222" -> "919822022222", else null. */
export function indianDigits(raw: unknown): string | null {
  if (typeof raw !== "string" && typeof raw !== "number") return null;
  let d = String(raw).replace(/\D/g, "").replace(/^0+/, "");
  if (d.length === 10) d = `91${d}`;
  return d.length === 12 && d.startsWith("91") ? d : null;
}

export const e164 = (digits: string): string => `+${digits}`;

function requireDigits(raw: unknown, label: string): string {
  const d = indianDigits(raw);
  if (!d) throw new VoiceLineError("invalid-argument", `${label} must be an Indian phone number`);
  return d;
}

function optionalDigits(raw: unknown, label: string): string | null {
  if (raw === undefined || raw === null || raw === "") return null;
  return requireDigits(raw, label);
}

/** Other doctors' own numbers that also forward to a line, deduplicated, without the published number. */
function numberList(value: unknown, published: string): string[] {
  if (value === undefined || value === null || value === "") return [];
  if (!Array.isArray(value)) {
    throw new VoiceLineError("invalid-argument", "Other doctors' numbers must be a list of phone numbers");
  }
  const out = value.map((v) => requireDigits(v, `Other doctor's number ${String(v)}`));
  return [...new Set(out)].filter((n) => n !== published);
}

function stringList(value: unknown, label: string): string[] {
  if (value === undefined || value === null) return [];
  if (!Array.isArray(value) || value.some((v) => typeof v !== "string" || !v.trim())) {
    throw new VoiceLineError("invalid-argument", `${label} must be a list of ids`);
  }
  return [...new Set((value as string[]).map((v) => v.trim()))];
}

function text(value: unknown, max: number): string | null {
  return typeof value === "string" && value.trim() ? value.trim().slice(0, max) : null;
}

function asSettings(data: Json | undefined): SarvamSettings {
  return {
    orgId: String(data?.orgId ?? ""),
    workspaceId: String(data?.workspaceId ?? ""),
    connectionId: String(data?.connectionId ?? ""),
    appId: String(data?.appId ?? ""),
    appVersion: typeof data?.appVersion === "number" ? data.appVersion : 0,
  };
}

export function missingSettings(s: SarvamSettings): string[] {
  const missing: string[] = [];
  if (!s.orgId) missing.push("orgId");
  if (!s.workspaceId) missing.push("workspaceId");
  if (!s.connectionId) missing.push("connectionId");
  if (!s.appId) missing.push("appId");
  if (!(s.appVersion >= 1)) missing.push("appVersion");
  return missing;
}

export interface VoiceLinesDeps {
  db: Firestore;
  /** Workspace API key for Sarvam, or "" when the secret is not set. */
  sarvamApiKey: string;
  /** voiceApi's call-ended URL including its token, or "" to skip the webhook. */
  webhookUrl: string;
  /** Server timestamp sentinel (FieldValue.serverTimestamp()); a value in tests. */
  now: () => unknown;
  /** Builds the Sarvam client; replaced in tests. */
  sarvamFactory?: (apiKey: string, settings: SarvamSettings) => SarvamClient;
}

/** The transaction calls this module makes (a subset of Firestore's). */
interface Tx {
  get(ref: DocumentReference): Promise<{exists: boolean; data(): Json | undefined}>;
  update(ref: DocumentReference, data: Json): unknown;
}

/** Same rules as voiceApi's own line status. */
type LineStatus = "pending_test" | "active" | "paused";

export class VoiceLines {
  constructor(private readonly deps: VoiceLinesDeps) {}

  private get db() {
    return this.deps.db;
  }

  private settingsRef() {
    return this.db.doc(SETTINGS_DOC);
  }

  async settings(): Promise<SarvamSettings> {
    const snap = await this.settingsRef().get();
    return asSettings(snap.data());
  }

  private async client(requireComplete = true): Promise<{sarvam: SarvamClient; settings: SarvamSettings}> {
    const settings = await this.settings();
    // Through the API gateway the key is the gateway's.
    if (!this.deps.sarvamApiKey && !gatewayEnabled()) {
      throw new VoiceLineError("failed-precondition",
        "The SARVAM_AGENTS_API_KEY secret (a Sarvam Voice Agents workspace key) is not set for the admin functions.");
    }
    const missing = requireComplete ? missingSettings(settings) :
      missingSettings(settings).filter((m) => m === "orgId" || m === "workspaceId");
    if (missing.length) {
      throw new VoiceLineError("failed-precondition", `Sarvam settings are incomplete: ${missing.join(", ")}`);
    }
    const factory = this.deps.sarvamFactory ?? ((key, s) => new SarvamClient(key, s));
    return {sarvam: factory(this.deps.sarvamApiKey, settings), settings};
  }

  private wrapSarvam(error: unknown): never {
    if (error instanceof SarvamError) throw new VoiceLineError("unavailable", error.message);
    throw error;
  }

  // ------------------------------------------------------------ settings

  async saveSettings(input: Json): Promise<SarvamSettings> {
    const current = await this.settings();
    const next: SarvamSettings = {
      orgId: text(input.orgId, 100) ?? current.orgId,
      workspaceId: text(input.workspaceId, 100) ?? current.workspaceId,
      connectionId: text(input.connectionId, 100) ?? current.connectionId,
      appId: text(input.appId, 100) ?? current.appId,
      appVersion: typeof input.appVersion === "number" && input.appVersion >= 1 ?
        Math.floor(input.appVersion) : current.appVersion,
    };
    const fee = input.numberFeeInr;
    const extra: Json = typeof fee === "number" && Number.isInteger(fee) && fee >= 1 && fee <= 100_000 ?
      {numberFeeInr: fee} : {};
    await this.settingsRef().set({...next, ...extra, updatedAt: this.deps.now()}, {merge: true});
    return next;
  }

  /**
   * Proves the key, org and workspace work, lists every deployment in the
   * workspace (including ones CruDoc does not manage) and suggests the
   * telephony connection id from them.
   */
  async testConnection(): Promise<Json> {
    const {sarvam} = await this.client(false);
    let deployments: DeploymentSummary[];
    try {
      deployments = await sarvam.listDeployments();
      // The list omits connection ids; read details until one turns up.
      for (const d of deployments.slice(0, 5)) {
        if (d.connectionIds.length) break;
        const full = await sarvam.getDeployment(d.deploymentId);
        d.connectionIds = full.connectionIds;
      }
    } catch (error) {
      this.wrapSarvam(error);
    }
    const managed = new Set((await this.db.collection("voice_lines").get()).docs
      .map((doc) => (doc.data().sarvam as Json | undefined)?.deploymentId)
      .filter((id): id is string => typeof id === "string"));
    const suggested = deployments.flatMap((d) => d.connectionIds)[0] ?? null;
    return {
      ok: true,
      suggestedConnectionId: suggested,
      deployments: deployments.map((d) => ({...d, managedByCruDoc: managed.has(d.deploymentId)})),
    };
  }

  // ------------------------------------------------------------ number pool

  /** Numbers bought on Sarvam, ready to give to a clinic. */
  async addNumbers(raw: unknown): Promise<Json> {
    const list = Array.isArray(raw) ? raw : [raw];
    const added: string[] = [];
    const skipped: Json[] = [];
    let free = 0;
    for (const entry of list) {
      const d = indianDigits(entry);
      if (!d) {
        skipped.push({number: String(entry), reason: "not an Indian phone number"});
        continue;
      }
      const ref = this.db.collection("voice_numbers").doc(d);
      const [pool, line] = await Promise.all([ref.get(), this.db.collection("voice_lines").doc(d).get()]);
      if (pool.exists) {
        skipped.push({number: d, reason: "already in the pool"});
        continue;
      }
      const lineData = line.data();
      const inUse = line.exists && lineData?.released !== true;
      await ref.set({
        status: inUse ? "assigned" : "available",
        addedAt: this.deps.now(),
        ...(inUse ? {lineId: d} : {}),
      });
      added.push(d);
      if (!inUse) free++;
    }
    // Clinics that paid while the pool was empty get these numbers first.
    const woken = free ? await this.wakeWaitingRequests(free) : [];
    return {added, skipped, woken};
  }

  async removeNumber(raw: unknown): Promise<Json> {
    const d = requireDigits(raw, "number");
    const ref = this.db.collection("voice_numbers").doc(d);
    const snap = await ref.get();
    if (!snap.exists) throw new VoiceLineError("not-found", `${d} is not in the pool`);
    if (snap.data()?.status === "assigned") {
      throw new VoiceLineError("failed-precondition", `${d} is given to a clinic. Release the line first.`);
    }
    await ref.delete();
    return {removed: d};
  }

  // ------------------------------------------------------------ overview

  async overview(): Promise<Json> {
    const [settingsSnap, pool, lines, doctors, requests] = await Promise.all([
      this.settingsRef().get(),
      this.db.collection("voice_numbers").get(),
      this.db.collection("voice_lines").get(),
      this.db.collection("users").where("enabledModules", "array-contains", AI_RECEPTIONIST_MODULE).get(),
      this.db.collection(VOICE_REQUESTS).get(),
    ]);
    const settings = asSettings(settingsSnap.data());
    return {
      settings,
      missingSettings: missingSettings(settings),
      apiKeyConfigured: !!this.deps.sarvamApiKey || gatewayEnabled(),
      webhookConfigured: !!this.deps.webhookUrl,
      numbers: pool.docs.map((doc) => ({number: doc.id, ...serialize(doc.data())})),
      lines: lines.docs.map((doc) => ({aiNumber: doc.id, ...serialize(doc.data())})),
      // Premium doctors; names are decrypted by the console, so only ids here.
      eligibleDoctorIds: doctors.docs.map((doc) => doc.id),
      numberFeeInr: numberFeeInr(settingsSnap.data()),
      // Numbers clinics bought in the app, newest first.
      requests: requests.docs
        .sort((a, b) => millis(b.data().createdAt) - millis(a.data().createdAt))
        .map((doc) => ({id: doc.id, ...serialize(doc.data())})),
    };
  }

  // ------------------------------------------------------------ lines

  private async validateDoctors(clinicId: string, doctorIds: string[]): Promise<void> {
    const owner = await this.db.collection("users").doc(clinicId).get();
    if (!owner.exists) throw new VoiceLineError("not-found", `Doctor ${clinicId} not found`);
    const modules = Array.isArray(owner.data()?.enabledModules) ?
      (owner.data()?.enabledModules as unknown[]).map((m) => String(m).toLowerCase()) : [];
    if (!modules.includes(AI_RECEPTIONIST_MODULE)) {
      throw new VoiceLineError("failed-precondition",
        "This doctor does not have the AI receptionist (ai_agentic_calling) module. Turn it on first.");
    }
    for (const id of doctorIds) {
      if (id === clinicId) continue;
      const snap = await this.db.collection("users").doc(id).get();
      if (!snap.exists) throw new VoiceLineError("not-found", `Doctor ${id} not found`);
      if ((snap.data()?.clinicId || id) !== clinicId) {
        throw new VoiceLineError("invalid-argument", `Doctor ${id} is not part of clinic ${clinicId}`);
      }
    }
  }

  /**
   * The numbers that forward to a line (the doctor's own number and the
   * other doctors' numbers) must not be the AI number, must not forward to
   * another line already, and must not be the transfer number: each of them
   * rings the AI, so a transfer there would loop.
   */
  private async checkNumbers(
    aiNumber: string, published: string, forwarding: string[], transfer: string | null,
  ): Promise<void> {
    const doctorNumbers = [published, ...forwarding];
    if (doctorNumbers.includes(aiNumber)) {
      throw new VoiceLineError("invalid-argument", "A doctor's own number cannot be the AI number.");
    }
    if (transfer && (transfer === aiNumber || doctorNumbers.includes(transfer))) {
      throw new VoiceLineError("invalid-argument",
        `The transfer number is ${transfer === aiNumber ? "the AI number" : "a doctor's number that forwards to the AI"}, ` +
        "so a transfer would loop. Use the receptionist's own number.");
    }
    const lines = await this.db.collection("voice_lines").get();
    for (const doc of lines.docs) {
      const d = doc.data();
      if (doc.id === aiNumber || d.released === true) continue;
      const theirs = [d.publishedNumber, ...(Array.isArray(d.forwardingNumbers) ? d.forwardingNumbers : [])]
        .map(indianDigits);
      const shared = doctorNumbers.find((n) => theirs.includes(n));
      if (shared) {
        throw new VoiceLineError("already-exists", `${shared} already forwards to line ${doc.id}.`);
      }
    }
  }

  /** The lowest pool number that is free and has no live line on it. */
  private async nextFreeNumber(): Promise<string> {
    const free = await this.db.collection("voice_numbers").where("status", "==", "available").get();
    for (const id of free.docs.map((doc) => doc.id).sort()) {
      const line = await this.db.collection("voice_lines").doc(id).get();
      if (!line.exists || line.data()?.released === true) return id;
    }
    throw new VoiceLineError("failed-precondition",
      `${NO_FREE_NUMBER} Buy a number on Sarvam and add it to the pool first.`);
  }

  /**
   * Gives a pool number to a clinic: writes voice_lines/{aiNumber} and puts
   * the number on the shared Sarvam agent. The line starts as pending_test;
   * voiceApi marks it active when the doctor calls it from their own number.
   */
  async createLine(input: Json): Promise<Json> {
    // No number chosen: take the next free one from the pool.
    const aiNumber = input.aiNumber === undefined || input.aiNumber === null || input.aiNumber === "" ?
      await this.nextFreeNumber() :
      requireDigits(input.aiNumber, "AI number");
    const doctorIds = stringList(input.doctorIds, "doctorIds");
    if (!doctorIds.length) throw new VoiceLineError("invalid-argument", "Pick at least one doctor.");
    const clinicId = text(input.clinicId, 128) ?? doctorIds[0];
    if (!doctorIds.includes(clinicId)) doctorIds.unshift(clinicId);
    const published = requireDigits(input.publishedNumber, "The doctor's own number");
    const forwarding = numberList(input.forwardingNumbers, published);
    const transfer = optionalDigits(input.transferNumber, "The transfer number");
    const includedCalls = typeof input.includedCalls === "number" && input.includedCalls >= 0 ?
      Math.floor(input.includedCalls) : null;

    const poolRef = this.db.collection("voice_numbers").doc(aiNumber);
    const lineRef = this.db.collection("voice_lines").doc(aiNumber);
    const [pool, existing] = await Promise.all([poolRef.get(), lineRef.get()]);
    if (!pool.exists) {
      throw new VoiceLineError("failed-precondition", `${aiNumber} is not in the number pool. Add it first.`);
    }
    if (existing.exists && existing.data()?.released !== true) {
      throw new VoiceLineError("already-exists", `${aiNumber} is already a line. Edit it instead.`);
    }
    await this.validateDoctors(clinicId, doctorIds);
    await this.checkNumbers(aiNumber, published, forwarding, transfer);

    const {sarvam, settings} = await this.client();
    let deployment: DeploymentSummary;
    try {
      deployment = await sarvam.createDeployment({
        name: `CruDoc ${aiNumber}`,
        description: `CruDoc line for clinic ${clinicId}`,
        appId: settings.appId,
        appVersion: settings.appVersion,
        connectionId: settings.connectionId,
        phoneE164: e164(aiNumber),
        webhookUrl: this.deps.webhookUrl || undefined,
        metadata: {line_id: aiNumber, clinic_id: clinicId},
      });
    } catch (error) {
      this.wrapSarvam(error);
    }

    const line: Json = {
      doctorId: clinicId,
      doctorIds,
      publishedNumber: published,
      forwardingNumbers: forwarding,
      transferNumber: transfer,
      status: "pending_test",
      includedCalls,
      released: false,
      releasedAt: null,
      verifiedAt: null,
      sarvam: {
        deploymentId: deployment.deploymentId,
        appId: settings.appId,
        appVersion: settings.appVersion,
        status: deployment.status === "paused" ? "paused" : "active",
        lastError: null,
        syncedAt: this.deps.now(),
      },
      createdAt: this.deps.now(),
      updatedAt: this.deps.now(),
    };
    const label = text(input.label, 120);
    if (label) line.label = label;
    const requestId = text(input.requestId, 64);
    if (requestId) line.requestId = requestId;
    try {
      await lineRef.set(line);
      await poolRef.set({status: "assigned", lineId: aiNumber, assignedAt: this.deps.now()}, {merge: true});
    } catch (error) {
      // Don't leave a number answering with no CruDoc line behind it.
      await sarvam.deleteDeployment(deployment.deploymentId).catch(() => undefined);
      throw error;
    }
    return {aiNumber, ...serialize(line)};
  }

  private async liveLine(raw: unknown): Promise<{aiNumber: string; data: Json; ref: DocumentReference}> {
    const aiNumber = requireDigits(raw, "AI number");
    const ref = this.db.collection("voice_lines").doc(aiNumber);
    const snap = await ref.get();
    if (!snap.exists || snap.data()?.released === true) {
      throw new VoiceLineError("not-found", `There is no line on ${aiNumber}.`);
    }
    return {aiNumber, data: snap.data() as Json, ref};
  }

  /** Changes who a line books for and its numbers. Sarvam is not involved. */
  async updateLine(input: Json): Promise<Json> {
    const {aiNumber, data, ref} = await this.liveLine(input.aiNumber);
    const clinicId = String(data.doctorId);
    const doctorIds = input.doctorIds === undefined ? (data.doctorIds as string[] ?? [clinicId]) :
      stringList(input.doctorIds, "doctorIds");
    if (!doctorIds.includes(clinicId)) doctorIds.unshift(clinicId);
    const published = input.publishedNumber === undefined ? String(data.publishedNumber) :
      requireDigits(input.publishedNumber, "The doctor's own number");
    const forwarding = input.forwardingNumbers === undefined ?
      numberList(Array.isArray(data.forwardingNumbers) ? data.forwardingNumbers : [], published) :
      numberList(input.forwardingNumbers, published);
    const transfer = input.transferNumber === undefined ? (data.transferNumber as string | null ?? null) :
      optionalDigits(input.transferNumber, "The transfer number");

    await this.validateDoctors(clinicId, doctorIds);
    await this.checkNumbers(aiNumber, published, forwarding, transfer);

    const update: Json = {
      doctorIds, publishedNumber: published, forwardingNumbers: forwarding, transferNumber: transfer,
      updatedAt: this.deps.now(),
    };
    if (input.includedCalls !== undefined) {
      update.includedCalls = typeof input.includedCalls === "number" && input.includedCalls >= 0 ?
        Math.floor(input.includedCalls) : null;
    }
    if (input.label !== undefined) update.label = text(input.label, 120);
    // A new doctor's number has to be proven again with a test call.
    if (published !== data.publishedNumber && data.status === "active") update.status = "pending_test";
    await ref.update(update);
    return {aiNumber, ...serialize({...data, ...update})};
  }

  /** Pauses or resumes a line on Sarvam and in CruDoc together. */
  async setPaused(input: Json): Promise<Json> {
    const {aiNumber, data, ref} = await this.liveLine(input.aiNumber);
    const paused = input.paused === true;
    const sarvamInfo = (data.sarvam ?? {}) as Json;
    const deploymentId = typeof sarvamInfo.deploymentId === "string" ? sarvamInfo.deploymentId : "";
    if (deploymentId) {
      const {sarvam} = await this.client(false);
      try {
        await sarvam.setPaused(deploymentId, paused);
      } catch (error) {
        this.wrapSarvam(error);
      }
    }
    const status: LineStatus = paused ? "paused" : data.verifiedAt ? "active" : "pending_test";
    await ref.update({
      "status": status,
      "sarvam.status": paused ? "paused" : "active",
      "updatedAt": this.deps.now(),
    });
    return {aiNumber, status};
  }

  /**
   * Takes a number away from a clinic: deletes its Sarvam deployment and
   * returns the number to the pool. The line document stays (marked
   * released) so call history keeps pointing at something.
   */
  async releaseLine(input: Json): Promise<Json> {
    const {aiNumber, data, ref} = await this.liveLine(input.aiNumber);
    const sarvamInfo = (data.sarvam ?? {}) as Json;
    const deploymentId = typeof sarvamInfo.deploymentId === "string" ? sarvamInfo.deploymentId : "";
    if (deploymentId) {
      const {sarvam} = await this.client(false);
      try {
        await sarvam.deleteDeployment(deploymentId);
      } catch (error) {
        if (!(error instanceof SarvamError && error.status === 404)) this.wrapSarvam(error);
      }
    }
    await ref.update({
      "status": "paused",
      "released": true,
      "releasedAt": this.deps.now(),
      "sarvam.deploymentId": null,
      "sarvam.status": "deleted",
      "updatedAt": this.deps.now(),
    });
    await this.db.collection("voice_numbers").doc(aiNumber)
      .set({status: "available", lineId: null, releasedAt: this.deps.now()}, {merge: true});
    return {aiNumber, released: true};
  }

  /**
   * Moves every line to a new committed version of the shared agent, so a
   * prompt change reaches all clinics in one step.
   */
  async rolloutVersion(input: Json): Promise<Json> {
    const version = typeof input.appVersion === "number" ? Math.floor(input.appVersion) : 0;
    if (version < 1) throw new VoiceLineError("invalid-argument", "appVersion must be a committed version number");
    const {sarvam, settings} = await this.client();
    const lines = await this.db.collection("voice_lines").where("released", "==", false).get();
    const results: Json[] = [];
    for (const doc of lines.docs) {
      const info = (doc.data().sarvam ?? {}) as Json;
      if (typeof info.deploymentId !== "string" || !info.deploymentId) continue;
      // A linked deployment can run another agent (e.g. an old test agent);
      // its version numbers mean something else, so leave it alone.
      if (info.appId && info.appId !== settings.appId) {
        results.push({aiNumber: doc.id, ok: false, skipped: true, error: `runs agent ${info.appId}, not ${settings.appId}`});
        continue;
      }
      try {
        await sarvam.updateDeployment(info.deploymentId, {app_version: version});
        await doc.ref.update({"sarvam.appVersion": version, "sarvam.lastError": null, "sarvam.syncedAt": this.deps.now()});
        results.push({aiNumber: doc.id, ok: true});
      } catch (error) {
        const message = error instanceof Error ? error.message : String(error);
        await doc.ref.update({"sarvam.lastError": message.slice(0, 300)});
        results.push({aiNumber: doc.id, ok: false, error: message});
      }
    }
    await this.settingsRef().set({appVersion: version, updatedAt: this.deps.now()}, {merge: true});
    return {appVersion: version, results};
  }

  /**
   * Adopts a line made before this page existed (scripts/voice-line.js plus
   * a deployment created on the Sarvam website): records which deployment
   * answers it, so pause, sync and release work from Super Admin too.
   */
  async linkDeployment(input: Json): Promise<Json> {
    const {aiNumber, ref} = await this.liveLine(input.aiNumber);
    const deploymentId = text(input.deploymentId, 200);
    if (!deploymentId) throw new VoiceLineError("invalid-argument", "deploymentId is required");
    const {sarvam} = await this.client(false);
    let d: DeploymentSummary;
    try {
      d = await sarvam.getDeployment(deploymentId);
    } catch (error) {
      this.wrapSarvam(error);
    }
    if (!d.phoneNumbers.some((n) => indianDigits(n) === aiNumber)) {
      throw new VoiceLineError("invalid-argument", `Deployment ${deploymentId} does not answer ${aiNumber}.`);
    }
    await ref.update({
      released: false,
      sarvam: {
        deploymentId,
        appId: d.appId,
        appVersion: d.appVersion,
        status: d.status,
        lastError: null,
        syncedAt: this.deps.now(),
      },
      updatedAt: this.deps.now(),
    });
    await this.db.collection("voice_numbers").doc(aiNumber)
      .set({status: "assigned", lineId: aiNumber, assignedAt: this.deps.now()}, {merge: true});
    return {aiNumber, deploymentId, appId: d.appId, appVersion: d.appVersion, status: d.status};
  }

  /** Re-reads every line's deployment from Sarvam and records what it says. */
  // ------------------------------------------------------------ requests from the app

  /**
   * Turns a paid request into a line: the next free pool number, on the
   * shared Sarvam agent, for the clinic and the numbers it gave. Claimed in
   * a transaction first, so a trigger that fires twice provisions once.
   * With no free number the request waits; addNumbers wakes it.
   */
  async provisionRequest(id: string): Promise<Json> {
    const ref = this.db.collection(VOICE_REQUESTS).doc(id);
    const req = await this.db.runTransaction(async (tx: Tx) => {
      const d = (await tx.get(ref)).data();
      if (!d || d.status !== "paid") return null;
      tx.update(ref, {
        status: "provisioning",
        attempts: (Number(d.attempts) || 0) + 1,
        updatedAt: this.deps.now(),
      });
      return d;
    });
    if (!req) return {id, skipped: true};

    const clinicId = String(req.clinicId || req.doctorId);
    try {
      // A line Super Admin already made for this clinic counts.
      const theirs = await this.db.collection("voice_lines").where("doctorId", "==", clinicId).get();
      const live = theirs.docs.find((doc) => doc.data().released !== true);
      const aiNumber = live ? live.id : String((await this.createLine({
        clinicId,
        doctorIds: [clinicId],
        publishedNumber: req.publishedNumber,
        transferNumber: req.transferNumber ?? null,
        label: "Bought in the app",
        requestId: id,
      })).aiNumber);
      await ref.update({
        status: "provisioned", aiNumber, error: null,
        provisionedAt: this.deps.now(), updatedAt: this.deps.now(),
      });
      return {id, status: "provisioned", aiNumber};
    } catch (error) {
      const message = error instanceof Error ? error.message : String(error);
      const waiting = error instanceof VoiceLineError && message.startsWith(NO_FREE_NUMBER);
      await ref.update({
        status: waiting ? "waiting_number" : "failed",
        error: waiting ? null : message.slice(0, 300),
        updatedAt: this.deps.now(),
      });
      return {id, status: waiting ? "waiting_number" : "failed", error: message};
    }
  }

  /** Super Admin: send a failed or waiting request through again. */
  async retryRequest(input: Json): Promise<Json> {
    const id = text(input.id, 64);
    if (!id || id.includes("/")) throw new VoiceLineError("invalid-argument", "Which request?");
    const ref = this.db.collection(VOICE_REQUESTS).doc(id);
    const snap = await ref.get();
    if (!snap.exists) throw new VoiceLineError("not-found", "That request doesn't exist.");
    const status = snap.data()?.status;
    if (status !== "failed" && status !== "waiting_number") {
      throw new VoiceLineError("failed-precondition", `This request is ${String(status)}; only failed or waiting ones can be retried.`);
    }
    await ref.update({status: "paid", error: null, updatedAt: this.deps.now()});
    return {id, status: "paid"};
  }

  /** Sends the oldest [limit] waiting requests through again. */
  async wakeWaitingRequests(limit: number): Promise<string[]> {
    const waiting = await this.db.collection(VOICE_REQUESTS).where("status", "==", "waiting_number").get();
    const ids = waiting.docs
      .sort((a, b) => millis(a.data().createdAt) - millis(b.data().createdAt))
      .slice(0, limit)
      .map((doc) => doc.id);
    for (const id of ids) {
      await this.db.collection(VOICE_REQUESTS).doc(id).update({status: "paid", updatedAt: this.deps.now()});
    }
    return ids;
  }

  async syncLines(): Promise<Json> {
    const {sarvam, settings} = await this.client(false);
    const lines = await this.db.collection("voice_lines").where("released", "==", false).get();
    const results: Json[] = [];
    for (const doc of lines.docs) {
      const info = (doc.data().sarvam ?? {}) as Json;
      if (typeof info.deploymentId !== "string" || !info.deploymentId) {
        results.push({aiNumber: doc.id, ok: false, error: "no Sarvam deployment"});
        continue;
      }
      try {
        const d = await sarvam.getDeployment(info.deploymentId);
        const problems: string[] = [];
        if (!d.phoneNumbers.some((n) => indianDigits(n) === doc.id)) problems.push("number is not on this deployment");
        if (settings.appId && d.appId && d.appId !== settings.appId) problems.push(`runs agent ${d.appId}`);
        await doc.ref.update({
          "sarvam.status": d.status,
          "sarvam.appId": d.appId,
          "sarvam.appVersion": d.appVersion,
          "sarvam.lastError": problems.length ? problems.join("; ") : null,
          "sarvam.syncedAt": this.deps.now(),
        });
        results.push({aiNumber: doc.id, ok: problems.length === 0, status: d.status, problems});
      } catch (error) {
        const message = error instanceof SarvamError && error.status === 404 ?
          "deployment no longer exists on Sarvam" : error instanceof Error ? error.message : String(error);
        await doc.ref.update({"sarvam.lastError": message.slice(0, 300), "sarvam.syncedAt": this.deps.now()});
        results.push({aiNumber: doc.id, ok: false, error: message});
      }
    }
    return {results};
  }
}

/** Firestore Timestamps -> ISO strings so the callable can return them. */
export function serialize(value: unknown): Json {
  const walk = (v: unknown): unknown => {
    if (v && typeof v === "object") {
      const maybe = v as {toDate?: () => Date};
      if (typeof maybe.toDate === "function") return maybe.toDate().toISOString();
      if (Array.isArray(v)) return v.map(walk);
      return Object.fromEntries(Object.entries(v as Json).map(([k, x]) => [k, walk(x)]));
    }
    return v;
  };
  return walk(value) as Json;
}
