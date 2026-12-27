import { z } from "zod";

export const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export const isUuid = (s: unknown): s is string => typeof s === "string" && UUID_RE.test(s);
// Real calendar date, not just the right shape ("2026-02-31" is refused).
export function isIsoDate(s: unknown): s is string {
  if (typeof s !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(s)) return false;
  const [y, m, d] = s.split("-").map(Number) as [number, number, number];
  const t = new Date(Date.UTC(y, m - 1, d));
  return t.getUTCFullYear() === y && t.getUTCMonth() === m - 1 && t.getUTCDate() === d;
}
// Query-string helpers: an invalid value is dropped instead of being sent to the database (which would reject the whole query).
export const uuidOrUndef = (s: string | undefined) => (isUuid(s) ? s : undefined);
export const dateOrUndef = (s: string | undefined) => (isIsoDate(s) ? s : undefined);

export const METHODS = ["cash", "upi", "bank_transfer", "cheque", "other"] as const;
const uuid = z.string().regex(UUID_RE, "Reload the page and try again.");
const optionalDate = z.string().refine(s => s === "" || isIsoDate(s), "Enter a valid date.");
const key = z.string().min(8, "Reload the page and try again.").max(100, "Reload the page and try again.");

// Object-shaped server-action inputs come from the browser and can be anything: validate before using them.
export const collectionInput = z.object({
  items: z.array(z.object({ billId: uuid, amount: z.string().max(40, "That amount is too long.") })).max(200, "At most 200 bills per entry."),
  method: z.enum(METHODS, { errorMap: () => ({ message: "Choose a payment method." }) }),
  reportedBy: z.string().max(100, "Reported-by is too long (100 characters)."),
  date: optionalDate, key,
});
export const submitInput = z.object({
  billId: uuid, amount: z.string().max(40, "That amount is too long."),
  method: z.enum(METHODS, { errorMap: () => ({ message: "Choose a payment method." }) }),
  date: optionalDate, ref: z.string().max(100, "Reference is too long (100 characters)."), notes: z.string().max(500, "Notes are too long (500 characters)."), key,
});
export const addBillInput = z.object({
  billNumber: z.string().trim().min(1, "Enter a bill number").max(60, "That bill number is too long."),
  amount: z.string().max(40, "That amount is too long."), routeId: uuid, billDate: optionalDate.optional(), dueDate: optionalDate.optional(), notes: z.string().max(500, "Notes are too long (500 characters).").optional(),
});
export const EMAIL_RE = /^[^@\s]+@[^@\s]+\.[^@\s]+$/;
export const isEmail = (s: string) => s.length <= 254 && EMAIL_RE.test(s.trim());
export const firstIssue = (e: z.ZodError) => e.issues[0]?.message ?? "Check the form and try again.";
