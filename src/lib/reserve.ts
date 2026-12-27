// Pure mirrors of the database rules, in integer paise (the database remains the source of truth).
export type BillMoney = { amountPaise: number; verifiedPaise: number; pendingPaise: number };
export const balancePaise = (b: BillMoney) => b.amountPaise - b.verifiedPaise;                 // derived from the verified ledger only
export const availablePaise = (b: BillMoney) => Math.max(balancePaise(b) - b.pendingPaise, 0); // pending submissions reserve balance
export function canSubmit(b: BillMoney, amountPaise: number): { ok: true } | { ok: false; reason: "INVALID" | "NO_BALANCE" | "OVERPAYMENT" } {
  if (!Number.isInteger(amountPaise) || amountPaise <= 0) return { ok: false, reason: "INVALID" };
  if (balancePaise(b) <= 0) return { ok: false, reason: "NO_BALANCE" };
  if (amountPaise > availablePaise(b)) return { ok: false, reason: "OVERPAYMENT" };
  return { ok: true };
}
export type DisplayState = "unpaid" | "partial" | "pending_verification" | "paid";
export function displayState(b: BillMoney): DisplayState {
  if (balancePaise(b) <= 0) return "paid";
  if (b.pendingPaise >= balancePaise(b)) return "pending_verification";   // full remaining balance reported, awaiting owner
  return b.verifiedPaise > 0 ? "partial" : "unpaid";
}
