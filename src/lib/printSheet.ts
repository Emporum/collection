// The "Print all" document: plain static HTML, no app shell and no client framework. Chromium could not print 11,315 bills from
// the hydrated React page. One table per 500 bills keeps print layout manageable.
import { formatINR, fromDb } from "./money.ts";
import { ageDays, type SheetBill, type Totals } from "./routeSheet.ts";

const esc = (v: unknown) => String(v ?? "").replace(/[&<>"']/g, c => `&#${c.charCodeAt(0)};`);
const CSS = `body{font:9pt Arial,sans-serif;color:#000;background:#fff;margin:12px}table{width:100%;border-collapse:collapse;table-layout:fixed}
th,td{border-bottom:1px solid #777;padding:4pt;text-align:left;overflow-wrap:anywhere}th{background:#eee}tr{break-inside:avoid}
.wrap{overflow-x:auto}.wrap table{min-width:640px}@page{size:A4 portrait;margin:12mm}@media print{.screen{display:none}body{margin:0}.wrap{overflow:visible}.wrap table{min-width:0}}`;
const page = (title: string, body: string) => `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${esc(title)}</title><style>${CSS}</style></head><body>${body}</body></html>`;

export function printSheet(o: { title: string; subtitle: string; back: string; generated: string; today: string; owner: boolean; bills: SheetBill[]; totals: Totals }): string {
  const heads = ["Bill no.", "Bill date", "Age (days)", "Amount", "Collected", "Balance", "Pending verification", ...(o.owner ? ["Salesperson"] : [])];
  const head = `<thead><tr>${heads.map(h => `<th>${h}</th>`).join("")}</tr></thead>`;
  const money = (v: string) => formatINR(fromDb(v));
  const row = (b: SheetBill) => `<tr><td>${esc(b.bill_number)}</td><td>${esc(b.bill_date)}</td><td>${ageDays(b.bill_date, o.today)}</td><td>${money(b.amount)}</td><td>${money(b.collected)}</td><td>${money(b.balance)}</td><td>${money(b.pending)}</td>${o.owner ? `<td>${esc(b.salesperson_id ? b.salesperson_name ?? "-" : "Not assigned")}</td>` : ""}</tr>`;
  const t = o.totals;
  const foot = `<tfoot><tr><th colspan="3">Totals (${t.count} bills)</th><th>${formatINR(t.amount)}</th><th>${formatINR(t.collected)}</th><th>${formatINR(t.balance)}</th><th>${formatINR(t.pending)}</th>${o.owner ? "<th></th>" : ""}</tr></tfoot>`;
  const tables: string[] = [];
  for (let i = 0; i === 0 || i < o.bills.length; i += 500) {
    const rows = o.bills.slice(i, i + 500).map(row).join("") || `<tr><td colspan="${heads.length}">No unpaid bills.</td></tr>`;
    tables.push(`<table>${head}<tbody>${rows}</tbody>${i + 500 >= o.bills.length ? foot : ""}</table>`);
  }
  return page(o.title, `<p class="screen"><a href="${esc(o.back)}">Back</a> <button type="button" onclick="window.print()">Print</button></p><h1>${esc(o.title)}</h1><p>${esc(o.subtitle)} · Generated ${esc(o.generated)}</p><div class="wrap">${tables.join("")}</div>`);
}
export const printError = (back: string) => page("Sheet not ready", `<p role="alert">We could not load a complete, consistent route sheet, so nothing is shown. Reload to try again.</p><p><a href="${esc(back)}">Back</a></p>`);
