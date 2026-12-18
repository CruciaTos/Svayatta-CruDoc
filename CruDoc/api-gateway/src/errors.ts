/**
 * The one error shape every caller gets back:
 *   {error: "<code>", message: "<for a person>", retryable: true|false}
 */
export class GatewayError extends Error {
  constructor(
    public readonly status: number,
    public readonly code: string,
    message: string,
    public readonly retryable = false,
  ) {
    super(message);
  }

  toBody(): {error: string; message: string; retryable: boolean} {
    return {error: this.code, message: this.message, retryable: this.retryable};
  }
}

export const unauthenticated = (message = "Sign in first.") =>
  new GatewayError(401, "unauthenticated", message);

export const forbidden = (message: string) => new GatewayError(403, "forbidden", message);

export const disabled = (vendor: string, op: string) =>
  new GatewayError(503, "disabled", `${vendor} ${op} is switched off in Super Admin.`, true);

export const tooLarge = (limit: number) =>
  new GatewayError(413, "too_large", `The request is larger than ${limit} bytes.`);

export const rateLimited = (scope: string) =>
  new GatewayError(429, "rate_limited", `Too many requests for this ${scope}; try again in a minute.`, true);

export const badRequest = (message: string) => new GatewayError(400, "bad_request", message);

export const notConfigured = (what: string) =>
  new GatewayError(503, "not_configured", `${what} is not configured on the gateway.`, false);

/** A vendor's own failure. Its body is never passed on: it can echo patient data. */
export function vendorError(vendor: string, status: number): GatewayError {
  const retryable = status === 429 || status >= 500 || status === 0;
  const what = status === 0 ? "could not be reached" : `answered ${status}`;
  return new GatewayError(502, "vendor_error", `${vendor} ${what}.`, retryable);
}

export const timedOut = (vendor: string) =>
  new GatewayError(504, "timeout", `${vendor} took too long to answer.`, true);
