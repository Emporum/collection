export type ParsedNumber = { prefix: string; number: number; width: number };

// Splits "INV 2002" -> {prefix:"INV ", number:2002, width:0}; "BILL-002001" -> width 6.
// Returns null when there is no trailing number, so the UI asks for explicit configuration.
export function parseBillNumber(s: string): ParsedNumber | null {
  const m = /^(.*?)(\d+)$/.exec(s.trim());
  if (!m || m[1] === undefined) return null;
  const digits = m[2]!;
  if (digits.length > 15 || m[1].length > 20) return null;            // same limits the database enforces
  const width = digits.startsWith("0") ? digits.length : 0;            // width 0 = no padding (the database formats it without lpad truncation)
  if (width > 12) return null;
  return { prefix: m[1], number: Number(digits), width };
}
export function formatBillNumber(p: ParsedNumber): string {
  return p.prefix + String(p.number).padStart(p.width, "0");
}
export function nextBillNumber(s: string, exists: (n: string) => boolean = () => false): string | null {
  const p = parseBillNumber(s);
  if (!p) return null;
  let cur = { ...p, number: p.number + 1 };
  for (let i = 0; exists(formatBillNumber(cur)); i++) {
    if (i >= 100000) return null;                                      // bounded: never loops forever
    cur = { ...cur, number: cur.number + 1 };
  }
  return formatBillNumber(cur);
}
// "INV 2004" with new prefix "PAV " -> "PAV 2005" (numeric sequence preserved).
export function switchPrefix(current: string, newPrefix: string): string | null {
  const p = parseBillNumber(current);
  return p ? formatBillNumber({ ...p, prefix: newPrefix, number: p.number + 1 }) : null;
}
