import { createHash, randomBytes, timingSafeEqual } from "node:crypto";

// 256-bit random token, URL-safe. Only its SHA-256 is stored; the raw token exists only in the e-mailed link.
export function generateToken(): string { return randomBytes(32).toString("base64url"); }
export function hashToken(token: string): string { return createHash("sha256").update(token, "utf8").digest("hex"); }
export function isWellFormedToken(t: string): boolean { return /^[A-Za-z0-9_-]{43}$/.test(t); }
export function hashesEqual(a: string, b: string): boolean {
  const x = Buffer.from(a, "hex"), y = Buffer.from(b, "hex");
  return x.length === y.length && x.length > 0 && timingSafeEqual(x, y);
}
export const INVITE_DAYS = 7;
export function passwordProblem(pw: string, confirm: string): string | null {
  if (pw.length < 10) return "Use at least 10 characters.";
  if (pw.length > 72) return "Use at most 72 characters.";
  if (pw !== confirm) return "The two passwords do not match.";
  return null;
}
export function inviteLink(appUrl: string, token: string): string { return `${appUrl.replace(/\/+$/, "")}/invite/${token}`; }
