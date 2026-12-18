/**
 * Requests per minute, per user, per clinic and overall, counted in fixed
 * one-minute windows on each gateway instance. With several instances the
 * real ceiling is the limit times the instance count; that is fine for
 * stopping a runaway client, which is what this is for.
 */
import {RatePerMinute} from "./policy";
import {rateLimited} from "./errors";

export class RateLimiter {
  private windows = new Map<string, {minute: number; count: number}>();

  constructor(private now: () => number = Date.now) {}

  /** Counts one request, or throws rate_limited without counting it. */
  take(op: string, uid: string, clinicId: string | null, rate: RatePerMinute): void {
    const minute = Math.floor(this.now() / 60_000);
    const keys: [string, number, string][] = [
      [`${op}|u|${uid}`, rate.user, "user"],
      [`${op}|g`, rate.global, "service"],
    ];
    if (clinicId) keys.push([`${op}|c|${clinicId}`, rate.clinic, "clinic"]);

    for (const [key, limit, scope] of keys) {
      const w = this.windows.get(key);
      if (w && w.minute === minute && w.count >= limit) throw rateLimited(scope);
    }
    for (const [key] of keys) {
      const w = this.windows.get(key);
      if (w && w.minute === minute) w.count++;
      else this.windows.set(key, {minute, count: 1});
    }
    if (this.windows.size > 50_000) this.sweep(minute);
  }

  private sweep(minute: number): void {
    for (const [key, w] of this.windows) if (w.minute !== minute) this.windows.delete(key);
  }
}
