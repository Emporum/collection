// Money is handled as integer paise (bigint-safe for realistic values) — never floats.
export function parseRupees(input: string): number | null {
  const s = input.replace(/[₹,\s]/g, "");
  const m = /^(\d+)(?:\.(\d{1,2}))?$/.exec(s);
  if (!m) return null;
  const paise = Number(m[1]) * 100 + Number((m[2] ?? "").padEnd(2, "0") || 0);
  return Number.isSafeInteger(paise) ? paise : null;          // beyond 2^53 paise the arithmetic would silently lose precision
}
export function toDecimalString(paise: number): string {
  const neg = paise < 0; const a = Math.abs(paise);
  return `${neg ? "-" : ""}${Math.floor(a / 100)}.${String(a % 100).padStart(2, "0")}`;
}
// Indian digit grouping: 125000 -> 1,25,000
export function formatINR(paise: number): string {
  const neg = paise < 0; const a = Math.abs(paise);
  const whole = String(Math.floor(a / 100)); const frac = a % 100;
  const last3 = whole.slice(-3); const rest = whole.slice(0, -3);
  const grouped = rest ? rest.replace(/\B(?=(\d{2})+(?!\d))/g, ",") + "," + last3 : last3;
  return `${neg ? "-" : ""}₹${grouped}${frac ? "." + String(frac).padStart(2, "0") : ""}`;
}
// Accepts DB decimals ("1200.50", 1200.5) including negatives (e.g. a handover surplus). Invalid input is 0, never NaN.
export const fromDb = (v: string | number | null | undefined): number => {
  const s = String(v ?? "0");
  if (s.startsWith("-")) { const p = parseRupees(s.slice(1)); return p === null ? 0 : -p; }
  return parseRupees(s) ?? 0;
};
