export type GatewayErrorCode =
  | "unauthenticated"
  | "forbidden"
  | "disabled"
  | "rate_limited"
  | "too_large"
  | "bad_request"
  | "vendor_error"
  | "timeout";

export const ERROR_STATUS: Record<GatewayErrorCode, number> = {
  unauthenticated: 401,
  forbidden: 403,
  disabled: 503,
  rate_limited: 429,
  too_large: 413,
  bad_request: 400,
  vendor_error: 502,
  timeout: 504,
};

const DEFAULT_RETRYABLE: Record<GatewayErrorCode, boolean> = {
  unauthenticated: false,
  forbidden: false,
  disabled: false,
  rate_limited: true,
  too_large: false,
  bad_request: false,
  vendor_error: true,
  timeout: true,
};

export interface GatewayErrorBody {
  error: GatewayErrorCode;
  message: string;
  retryable: boolean;
}

/** Typed gateway error that serialises to the contract's `{ error, message, retryable }` shape. */
export class GatewayError extends Error {
  readonly code: GatewayErrorCode;
  readonly statusCode: number;
  readonly retryable: boolean;

  constructor(code: GatewayErrorCode, message: string, retryable?: boolean) {
    super(message);
    this.name = "GatewayError";
    this.code = code;
    this.statusCode = ERROR_STATUS[code];
    this.retryable = retryable ?? DEFAULT_RETRYABLE[code];
  }

  toJSON(): GatewayErrorBody {
    return {
      error: this.code,
      message: this.message,
      retryable: this.retryable,
    };
  }
}

export function isGatewayError(err: unknown): err is GatewayError {
  return err instanceof GatewayError;
}

export function errorBody(
  code: GatewayErrorCode,
  message: string,
  retryable?: boolean,
): GatewayErrorBody {
  return {
    error: code,
    message,
    retryable: retryable ?? DEFAULT_RETRYABLE[code],
  };
}
