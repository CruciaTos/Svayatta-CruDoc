import {idempotencyHeader, vendorFetch} from "../gateway";
import {getConfig, WhatsAppConfig} from "./config";
import {
  APPOINTMENT_REMINDER, buildMessageComponents, TemplateSpec,
} from "./templates";

/**
 * The Meta Cloud API client.
 *
 * Every path either returns a real message id from Meta or throws. There is no
 * simulated success and no substitute template: a message that did not go has
 * to be visible as one, because the whole point of the delivery log is that a
 * doctor can trust it.
 */

interface MetaResponse {
  messages?: Array<{id: string}>;
  error?: {
    message: string;
    type?: string;
    code: number;
    error_subcode?: number;
    error_data?: {details?: string};
    fbtrace_id?: string;
  };
}

export class MetaSendError extends Error {
  constructor(
    message: string,
    readonly code: number,
    readonly permanent: boolean,
    readonly detail?: string,
  ) {
    super(message);
    this.name = "MetaSendError";
  }
}

const MAX_ATTEMPTS = 3;

/**
 * Errors no retry can fix.
 *
 *   131026  the number cannot receive WhatsApp
 *   131047  re-engagement needed (outside any session, no template)
 *   132000  parameter count does not match the template
 *   132001  the template does not exist in this account
 *   132005  the template was paused or disabled
 *   190     the token is expired or revoked
 *   131049  Meta declined to deliver for quality reasons
 */
const PERMANENT_CODES = new Set([
  131026, 131047, 132000, 132001, 132005, 132007, 132012, 190, 131049, 368,
]);

function isPermanent(code: number, status: number): boolean {
  if (PERMANENT_CODES.has(code)) return true;
  // 4xx other than rate limiting is a request we built wrong; sending it again
  // unchanged will fail the same way.
  return status >= 400 && status < 500 && status !== 429;
}

/** Meta's own id for a sent message, used to match delivery receipts. */
export interface SendResult {
  messageId: string;
}

/**
 * The name a template is sent under.
 *
 * getConfig() always fills `templateName` (WHATSAPP_TEMPLATE_NAME, else
 * "appointment_reminder_v1"), so on the shared-number path `config.templateName
 * || spec.name` sent EVERY template, recalls and campaigns included, under the
 * appointment reminder's name, which Meta rejects (132000, wrong parameter
 * count). The env override exists for the reminder only, so it applies to that
 * template alone; every other template goes out under its own registered name.
 */
function registeredNameFor(spec: TemplateSpec, config: WhatsAppConfig): string {
  if (spec.key === APPOINTMENT_REMINDER.key) {
    return config.templateName || spec.name;
  }
  return spec.name;
}

/**
 * Uploads a file to Meta and returns its media id.
 *
 * The id is what a document header is filled with, so the file travels
 * inside WhatsApp and never has to sit at a URL a stranger could fetch. Meta
 * keeps an uploaded id for about 30 days, which is far longer than the
 * seconds between this call and the send that follows it.
 *
 * Note: /media has no gateway connector, so when GATEWAY_URL is set this
 * falls through to a direct call and the token is used here rather than at
 * the gateway. Add a `whatsapp.media` route before relying on the gateway
 * for credential isolation.
 *
 * @throws MetaSendError when Meta refuses or stays unreachable.
 */
export async function uploadMedia(params: {
  bytes: Buffer;
  filename: string;
  mimeType?: string;
  config?: WhatsAppConfig;
}): Promise<string> {
  const config = params.config ?? getConfig();

  if (config.mode === "dry_run") {
    throw new MetaSendError(
      "dry_run mode: nothing was uploaded",
      0,
      true,
      "WHATSAPP_MODE=dry_run",
    );
  }

  const url =
    `https://graph.facebook.com/${config.graphVersion}` +
    `/${config.phoneNumberId}/media`;
  const mimeType = params.mimeType || "application/pdf";

  let lastError: MetaSendError | null = null;

  for (let attempt = 1; attempt <= MAX_ATTEMPTS; attempt++) {
    try {
      // Rebuilt each attempt: a FormData carrying a Blob cannot be replayed.
      const form = new FormData();
      form.append("messaging_product", "whatsapp");
      form.append("type", mimeType);
      form.append(
        "file",
        new Blob([new Uint8Array(params.bytes)], {type: mimeType}),
        params.filename,
      );

      const response = await vendorFetch(url, {
        method: "POST",
        headers: {Authorization: `Bearer ${config.token}`},
        body: form,
      });

      const data = (await response.json()) as
        {id?: string} & Pick<MetaResponse, "error">;

      if (response.ok && data.id) return data.id;

      const code = data.error?.code ?? response.status;
      const permanent = isPermanent(code, response.status);
      lastError = new MetaSendError(
        data.error?.message ||
          `HTTP ${response.status} uploading to the WhatsApp API`,
        code,
        permanent,
        data.error?.error_data?.details,
      );
      if (permanent) throw lastError;
    } catch (err) {
      if (err instanceof MetaSendError) {
        if (err.permanent) throw err;
        lastError = err;
      } else {
        lastError = new MetaSendError(
          (err as Error)?.message || "Could not reach the WhatsApp API",
          0,
          false,
        );
      }
    }

    if (attempt < MAX_ATTEMPTS) {
      const delay = Math.pow(2, attempt) * 500 + Math.random() * 200;
      await new Promise((r) => setTimeout(r, delay));
    }
  }

  throw lastError ??
    new MetaSendError("The WhatsApp API could not be reached", 0, false);
}

/**
 * Sends one template message.
 *
 * @throws MetaSendError when Meta refuses or stays unreachable.
 */
export async function sendTemplateMessage(params: {
  to: string;
  spec: TemplateSpec;
  params: Record<string, string>;
  config?: WhatsAppConfig;
  idempotencyKey?: string;
  /** Meta media id, for a template whose header carries a file. */
  mediaId?: string;
}): Promise<SendResult> {
  const config = params.config ?? getConfig();

  // Throws before any network call when a parameter is missing, so a
  // half-filled reminder is never sent.
  const components = buildMessageComponents(
    params.spec,
    params.params,
    params.mediaId,
  );

  if (config.mode === "dry_run") {
    throw new MetaSendError(
      "dry_run mode: nothing was sent",
      0,
      true,
      "WHATSAPP_MODE=dry_run",
    );
  }

  const url =
    `https://graph.facebook.com/${config.graphVersion}` +
    `/${config.phoneNumberId}/messages`;

  const body = {
    messaging_product: "whatsapp",
    recipient_type: "individual",
    to: params.to,
    type: "template",
    template: {
      name: registeredNameFor(params.spec, config),
      language: {code: params.spec.language},
      components,
    },
  };

  let lastError: MetaSendError | null = null;

  for (let attempt = 1; attempt <= MAX_ATTEMPTS; attempt++) {
    try {
      const response = await vendorFetch(url, {
        method: "POST",
        headers: {
          "Authorization": `Bearer ${config.token}`,
          "Content-Type": "application/json",
          ...idempotencyHeader(params.idempotencyKey),
        },
        body: JSON.stringify(body),
      });

      const data = (await response.json()) as MetaResponse;

      if (response.ok && data.messages?.length) {
        return {messageId: data.messages[0].id};
      }

      const code = data.error?.code ?? response.status;
      const message =
        data.error?.message || `HTTP ${response.status} from the WhatsApp API`;
      const permanent = isPermanent(code, response.status);

      lastError = new MetaSendError(
        message,
        code,
        permanent,
        data.error?.error_data?.details,
      );

      if (permanent) throw lastError;
    } catch (err) {
      if (err instanceof MetaSendError) {
        if (err.permanent) throw err;
        lastError = err;
      } else {
        lastError = new MetaSendError(
          (err as Error)?.message || "Could not reach the WhatsApp API",
          0,
          false,
        );
      }
    }

    if (attempt < MAX_ATTEMPTS) {
      const delay = Math.pow(2, attempt) * 500 + Math.random() * 200;
      await new Promise((r) => setTimeout(r, delay));
    }
  }

  throw lastError ??
    new MetaSendError("The WhatsApp API could not be reached", 0, false);
}

/**
 * Sends a plain text message.
 *
 * Only legal inside the 24 hours a patient's own message opens, so this is for
 * replying to STOP and to anything else a patient writes — never for starting
 * a conversation.
 */
export async function sendSessionText(params: {
  to: string;
  text: string;
  config?: WhatsAppConfig;
  idempotencyKey?: string;
}): Promise<SendResult> {
  const config = params.config ?? getConfig();

  if (config.mode === "dry_run") {
    throw new MetaSendError("dry_run mode: nothing was sent", 0, true);
  }

  const payload = {
    messaging_product: "whatsapp",
    recipient_type: "individual",
    to: params.to,
    type: "text",
    text: {preview_url: false, body: params.text},
  };

  const url =
    `https://graph.facebook.com/${config.graphVersion}` +
    `/${config.phoneNumberId}/messages`;

  const response = await vendorFetch(url, {
    method: "POST",
    headers: {
      "Authorization": `Bearer ${config.token}`,
      "Content-Type": "application/json",
      ...idempotencyHeader(params.idempotencyKey),
    },
    body: JSON.stringify(payload),
  });

  const data = (await response.json()) as MetaResponse;
  if (response.ok && data.messages?.length) {
    return {messageId: data.messages[0].id};
  }

  const code = data.error?.code ?? response.status;
  throw new MetaSendError(
    data.error?.message || `HTTP ${response.status} from the WhatsApp API`,
    code,
    isPermanent(code, response.status),
  );
}

/** Meta's limits for an interactive list message. */
export const LIST_LIMITS = {
  body: 1024,
  button: 20,
  sectionTitle: 24,
  rowTitle: 24,
  rowDescription: 72,
  rows: 10,
} as const;

export interface ListRow {
  id: string;
  title: string;
  description?: string;
}

/**
 * Sends an interactive list ("Choose a time" and a tap-to-pick menu).
 *
 * Session-only, like sendSessionText: it is only legal inside the 24 hours a
 * patient's own message opens. Meta rejects an over-long field with an opaque
 * 400, so the limits are enforced here with a clear error instead.
 */
export async function sendSessionInteractiveList(params: {
  to: string;
  body: string;
  buttonLabel: string;
  sectionTitle: string;
  rows: ListRow[];
  config?: WhatsAppConfig;
  idempotencyKey?: string;
}): Promise<SendResult> {
  const config = params.config ?? getConfig();

  if (!params.rows.length || params.rows.length > LIST_LIMITS.rows) {
    throw new Error(`A list needs 1-${LIST_LIMITS.rows} rows.`);
  }
  if (params.body.length > LIST_LIMITS.body) {
    throw new Error(`List body is over ${LIST_LIMITS.body} characters.`);
  }
  if (params.buttonLabel.length > LIST_LIMITS.button) {
    throw new Error(`List button is over ${LIST_LIMITS.button} characters.`);
  }
  if (params.sectionTitle.length > LIST_LIMITS.sectionTitle) {
    throw new Error(
      `List section title is over ${LIST_LIMITS.sectionTitle} characters.`,
    );
  }
  for (const row of params.rows) {
    if (row.title.length > LIST_LIMITS.rowTitle) {
      throw new Error(`List row title is over ${LIST_LIMITS.rowTitle} characters.`);
    }
    if ((row.description || "").length > LIST_LIMITS.rowDescription) {
      throw new Error(
        `List row description is over ${LIST_LIMITS.rowDescription} characters.`,
      );
    }
  }

  if (config.mode === "dry_run") {
    throw new MetaSendError("dry_run mode: nothing was sent", 0, true);
  }

  const payload = {
    messaging_product: "whatsapp",
    recipient_type: "individual",
    to: params.to,
    type: "interactive",
    interactive: {
      type: "list",
      body: {text: params.body},
      action: {
        button: params.buttonLabel,
        sections: [{
          title: params.sectionTitle,
          rows: params.rows.map((r) => ({
            id: r.id,
            title: r.title,
            ...(r.description ? {description: r.description} : {}),
          })),
        }],
      },
    },
  };

  const url =
    `https://graph.facebook.com/${config.graphVersion}` +
    `/${config.phoneNumberId}/messages`;

  const response = await vendorFetch(url, {
    method: "POST",
    headers: {
      "Authorization": `Bearer ${config.token}`,
      "Content-Type": "application/json",
      ...idempotencyHeader(params.idempotencyKey),
    },
    body: JSON.stringify(payload),
  });

  const data = (await response.json()) as MetaResponse;
  if (response.ok && data.messages?.length) {
    return {messageId: data.messages[0].id};
  }

  const code = data.error?.code ?? response.status;
  throw new MetaSendError(
    data.error?.message || `HTTP ${response.status} from the WhatsApp API`,
    code,
    isPermanent(code, response.status),
  );
}
