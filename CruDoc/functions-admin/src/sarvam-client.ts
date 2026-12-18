/**
 * Minimal client for Sarvam Voice Agents' deployment API.
 *
 *   https://apps.sarvam.ai/api/app-authoring/v1/orgs/{org}/workspaces/{ws}/deployments
 *
 * Only what Super Admin needs to put a clinic's number on the shared CruDoc
 * agent without opening the Sarvam website: create, change, pause/resume,
 * delete and read inbound deployments. Renting numbers has no API (it is a
 * dashboard purchase after KYC), so numbers are bought on Sarvam and then
 * added to CruDoc's pool.
 */
import {vendorFetch} from "./gateway";

export const SARVAM_BASE = "https://apps.sarvam.ai/api/app-authoring/v1";

export interface SarvamSettings {
  orgId: string;
  workspaceId: string;
  /** The "Sarvam Vobiz" telephony connection that owns rented numbers. */
  connectionId: string;
  /** The shared CruDoc receptionist agent, e.g. "CruDoc-Rece-a25a4151-f045". */
  appId: string;
  appVersion: number;
}

export interface DeploymentSummary {
  deploymentId: string;
  name: string;
  appId: string;
  appVersion: number | null;
  status: string;
  phoneNumbers: string[];
  connectionIds: string[];
}

export class SarvamError extends Error {
  constructor(readonly status: number, message: string) {
    super(message);
  }
}

type FetchFn = typeof fetch;
type Json = Record<string, unknown>;

/** Deployment names allow letters, digits, spaces, "-" and "_", at most 50. */
export function deploymentName(raw: string): string {
  return raw.replace(/[^A-Za-z0-9 _-]/g, "").replace(/\s+/g, " ").trim().slice(0, 50) || "CruDoc line";
}

function toStringList(value: unknown): string[] {
  return Array.isArray(value) ? value.filter((v): v is string => typeof v === "string") : [];
}

export function summarize(raw: Json): DeploymentSummary {
  const configs = Array.isArray(raw.connection_configs) ? raw.connection_configs as Json[] : [];
  const numbers = new Set<string>(toStringList(raw.phone_numbers));
  for (const c of configs) {
    if (typeof c.agent_phone_number === "string") numbers.add(c.agent_phone_number);
    for (const n of toStringList(c.phone_numbers)) numbers.add(n);
  }
  return {
    deploymentId: String(raw.deployment_id ?? ""),
    name: String(raw.name ?? ""),
    appId: String(raw.app_id ?? ""),
    appVersion: typeof raw.app_version === "number" ? raw.app_version : null,
    status: String(raw.status ?? "unknown"),
    phoneNumbers: [...numbers],
    connectionIds: configs
      .map((c) => c.connection_id)
      .filter((v): v is string => typeof v === "string" && !!v),
  };
}

export class SarvamClient {
  constructor(
    private readonly apiKey: string,
    private readonly settings: Pick<SarvamSettings, "orgId" | "workspaceId">,
    // Direct, or through the API gateway once GATEWAY_URL is set.
    private readonly fetchFn: FetchFn = (url, init) => vendorFetch(url, init),
  ) {}

  private get root(): string {
    const org = encodeURIComponent(this.settings.orgId);
    const ws = encodeURIComponent(this.settings.workspaceId);
    return `${SARVAM_BASE}/orgs/${org}/workspaces/${ws}/deployments`;
  }

  private async request(method: string, path: string, body?: Json): Promise<Json> {
    const response = await this.fetchFn(`${this.root}${path}`, {
      method,
      headers: {"X-API-Key": this.apiKey, "Content-Type": "application/json"},
      body: body ? JSON.stringify(body) : undefined,
    });
    const text = await response.text();
    let parsed: Json = {};
    try {
      parsed = text ? JSON.parse(text) : {};
    } catch (_) {
      parsed = {raw: text.slice(0, 300)};
    }
    if (!response.ok) {
      const error = (parsed.error ?? {}) as Json;
      // Sarvam puts the specifics in error.data.details ("Invalid API key
      // format.", which field is invalid, ...): keep them, they say what to fix.
      const data = (error.data ?? {}) as Json;
      const more = data.details === undefined ? "" :
        ` - ${typeof data.details === "string" ? data.details : JSON.stringify(data.details)}`.slice(0, 400);
      const detail = typeof error.message === "string" ? `${error.message}${more}` :
        typeof parsed.detail === "string" ? parsed.detail :
          JSON.stringify(parsed.detail ?? parsed).slice(0, 300);
      throw new SarvamError(response.status, `Sarvam ${method} ${response.status}: ${detail}`);
    }
    return parsed;
  }

  /** Puts one number on the agent, answering around the clock. */
  async createDeployment(input: {
    name: string;
    description?: string;
    appId: string;
    appVersion: number;
    connectionId: string;
    phoneE164: string;
    webhookUrl?: string;
    metadata?: Json;
  }): Promise<DeploymentSummary> {
    const body: Json = {
      name: deploymentName(input.name),
      app_id: input.appId,
      app_version: input.appVersion,
      // Sarvam's API requires a phone_numbers list here (a request with
      // agent_phone_number, as its reference page shows, is refused with
      // 422 "connection_configs.0.phone_numbers: Field required").
      connection_configs: [{connection_id: input.connectionId, phone_numbers: [input.phoneE164]}],
      // The backend decides what the AI offers from each doctor's own hours,
      // so the line itself always answers (Sarvam's default is 09:00-18:00).
      inbound_config: {
        start_time: "00:00",
        end_time: "23:59",
        allowed_days: ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"],
        timezone: "Asia/Kolkata",
      },
    };
    if (input.description) body.description = input.description.slice(0, 150);
    if (input.webhookUrl) body.webhook_config = {url: input.webhookUrl, metadata: input.metadata ?? null};
    return summarize(await this.request("POST", "", body));
  }

  async updateDeployment(deploymentId: string, patch: Json): Promise<DeploymentSummary> {
    return summarize(await this.request("PATCH", `/${encodeURIComponent(deploymentId)}`, patch));
  }

  async setPaused(deploymentId: string, paused: boolean): Promise<void> {
    await this.request("PUT", `/${encodeURIComponent(deploymentId)}/status`, {action: paused ? "pause" : "resume"});
  }

  /** Permanent: the number stops answering at once. */
  async deleteDeployment(deploymentId: string): Promise<void> {
    await this.request("DELETE", `/${encodeURIComponent(deploymentId)}`);
  }

  async getDeployment(deploymentId: string): Promise<DeploymentSummary> {
    return summarize(await this.request("GET", `/${encodeURIComponent(deploymentId)}`));
  }

  async listDeployments(): Promise<DeploymentSummary[]> {
    const out: DeploymentSummary[] = [];
    for (let offset = 0; offset < 2000; offset += 100) {
      const page = await this.request("GET", `?limit=100&offset=${offset}`);
      const items = Array.isArray(page.items) ? page.items as Json[] : [];
      out.push(...items.map(summarize));
      const total = typeof page.total === "number" ? page.total : out.length;
      if (items.length < 100 || out.length >= total) break;
    }
    return out;
  }
}
