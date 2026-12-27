// Quotes fields; columns listed in textCols are written as ="..." so spreadsheets keep leading zeros (BILL-002001, 0099).
export function csvRow(cells: (string | number | null | undefined)[], textCols: number[] = []): string {
  return cells.map((c, i) => {
    const s = String(c ?? "").replace(/"/g, '""');
    return textCols.includes(i) ? `="${s}"` : /[",\r\n]/.test(s) ? `"${s}"` : s;
  }).join(",");
}
