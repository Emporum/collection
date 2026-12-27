// Pure mirror of the handover arithmetic (paise). Cash and digital are never combined.
export type Scope = { cashVerified: number; cashPending: number; digitalVerified: number; digitalPending: number };
export const expectedCash = (s: Scope) => s.cashVerified + s.cashPending;
export const expectedDigital = (s: Scope) => s.digitalVerified + s.digitalPending;
export type Outcome = { status: "confirmed" | "disputed"; cashDiscrepancy: number; digitalDiscrepancy: number; reasonRequired: boolean };
export function confirmOutcome(s: Scope, confirmedCash: number, confirmedDigital: number): Outcome {
  const cashDiscrepancy = expectedCash(s) - confirmedCash, digitalDiscrepancy = expectedDigital(s) - confirmedDigital;
  const any = cashDiscrepancy !== 0 || digitalDiscrepancy !== 0;
  return { status: any ? "disputed" : "confirmed", cashDiscrepancy, digitalDiscrepancy, reasonRequired: any };
}
// Cash held by a salesperson: everything they reported collecting in cash (verified + pending) less cash the owner confirmed receiving.
export const cashHeld = (reportedCash: number, confirmedCash: number) => reportedCash - confirmedCash;
// A reversal needs reconciliation if the payment was part of a completed (confirmed/disputed/resolved) handover created after it existed.
export function needsReconciliation(h: { confirmed: boolean; createdAt: number }, paymentKnownAt: number) { return h.confirmed && paymentKnownAt <= h.createdAt; }
