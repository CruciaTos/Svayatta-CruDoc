import {getRemoteConfig} from "firebase-admin/remote-config";
import * as logger from "firebase-functions/logger";

/** Firebase console, Remote Config. The app reads the same one. */
const KEY = "home_reports";
const KEEP_MS = 60 * 1000;
const WAIT_MS = 2000;

let known: {on: boolean; at: number} | null = null;

/**
 * Whether patients may send back what they did at home. On unless Remote
 * Config says `home_reports` is false; looked up at most once a minute. When
 * it cannot be read, the last known answer stands, and the log says so.
 */
async function homeReports(now: number = Date.now()): Promise<boolean> {
  if (known && now - known.at < KEEP_MS) return known.on;
  let on = known?.on ?? true;
  let timer: NodeJS.Timeout | undefined;
  try {
    const template = await Promise.race([
      getRemoteConfig().getTemplate(),
      new Promise<never>((_, no) => {
        timer = setTimeout(() => no(new Error("timed out")), WAIT_MS);
      }),
    ]);
    const value = template.parameters[KEY]?.defaultValue;
    on = !(value && "value" in value && value.value.trim().toLowerCase() === "false");
  } catch (err) {
    logger.error("home_reports switch not read", {message: String((err as Error)?.message ?? err)});
  } finally {
    clearTimeout(timer);
  }
  known = {on, at: now};
  return on;
}

/** Read through here, so a test can flip it. */
export const switches = {homeReports};
