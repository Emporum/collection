import { supabaseServer } from "@/lib/supabase";
import { csvRow } from "@/lib/csv";
import { getCtx } from "@/lib/auth";
import { likePattern } from "@/lib/search";
import { isIsoDate } from "@/lib/validate";
import { loggableCode } from "@/lib/errors";
export const dynamic = "force-dynamic";
export async function GET(req: Request) {
  const sp = new URL(req.url).searchParams; const sb = supabaseServer();
  const { data: { user } } = await sb.auth.getUser();
  if (!user) return new Response("Unauthorized", { status: 401 });
  const ctx = await getCtx();                              // role from the database; salespeople and inactive accounts get 403
  if (!ctx || !ctx.active || ctx.role !== "owner") return new Response("Forbidden", { status: 403 });
  for (const k of ["pf", "pt", "bf", "bt"]) { const v = sp.get(k); if (v && !isIsoDate(v)) return new Response("Invalid date filter", { status: 400 }); }
  const lines = [csvRow(["Bill number", "Bill date", "Amount", "Paid on", "Retain until"])];
  // All matching rows. The server may cap a response below what was asked, so advance by what actually arrived and stop
  // only at the exact count; anything else fails instead of producing a short file that looks complete.
  for (let from = 0, total = 1; from < total;) {
    let q = sb.from("bill_balances").select("bill_number,bill_date,amount,paid_date,retention_until", { count: "exact" }).eq("is_archived", true).order("bill_number").range(from, from + 999);
    const s = likePattern(sp.get("q")); if (s) q = q.ilike("bill_number", s);
    if (sp.get("pf")) q = q.gte("paid_date", sp.get("pf")!); if (sp.get("pt")) q = q.lte("paid_date", sp.get("pt")!);
    if (sp.get("bf")) q = q.gte("bill_date", sp.get("bf")!); if (sp.get("bt")) q = q.lte("bill_date", sp.get("bt")!);
    const { data, count, error } = await q;
    if (error || count === null) { console.error("export_error", error ? loggableCode(error.message, error.code) : "NO_COUNT"); return new Response("Export failed", { status: 500 }); }
    total = count;
    const rows = data ?? [];
    if (!rows.length && from < total) { console.error("export_error", "SHORT_PAGE"); return new Response("Export failed", { status: 500 }); }
    rows.forEach(r => lines.push(csvRow([r.bill_number, r.bill_date, r.amount, r.paid_date, r.retention_until], [0])));
    from += rows.length;
  }
  return new Response("\uFEFF" + lines.join("\r\n"), { headers: { "Content-Type": "text/csv; charset=utf-8", "Content-Disposition": 'attachment; filename="paid-bills.csv"' } });
}
