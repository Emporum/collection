import { supabaseServer } from "@/lib/supabase";
import { csvRow } from "@/lib/csv";
import { getCtx } from "@/lib/auth";
import { isIsoDate } from "@/lib/validate";
export const dynamic = "force-dynamic";
export async function GET(req: Request) {
  const sp = new URL(req.url).searchParams; const sb = supabaseServer();
  const { data: { user } } = await sb.auth.getUser();
  if (!user) return new Response("Unauthorized", { status: 401 });
  const ctx = await getCtx();                              // role from the database; salespeople and inactive accounts get 403
  if (!ctx || !ctx.active || ctx.role !== "owner") return new Response("Forbidden", { status: 403 });
  for (const k of ["pf", "pt", "bf", "bt"]) { const v = sp.get(k); if (v && !isIsoDate(v)) return new Response("Invalid date filter", { status: 400 }); }
  const lines = [csvRow(["Bill number", "Bill date", "Amount", "Paid on", "Retain until"])];
  for (let from = 0; ; from += 1000) {   // all matching rows, 1000 at a time (not limited to one screen)
    let q = sb.from("bill_balances").select("bill_number,bill_date,amount,paid_date,retention_until").eq("is_archived", true).order("bill_number").range(from, from + 999);
    const s = sp.get("q"); if (s) q = q.ilike("bill_number", `%${s.replace(/[%_]/g, "")}%`);
    if (sp.get("pf")) q = q.gte("paid_date", sp.get("pf")!); if (sp.get("pt")) q = q.lte("paid_date", sp.get("pt")!);
    if (sp.get("bf")) q = q.gte("bill_date", sp.get("bf")!); if (sp.get("bt")) q = q.lte("bill_date", sp.get("bt")!);
    const { data, error } = await q; if (error) return new Response("Export failed", { status: 500 });
    (data ?? []).forEach(r => lines.push(csvRow([r.bill_number, r.bill_date, r.amount, r.paid_date, r.retention_until], [0])));
    if ((data ?? []).length < 1000) break;
  }
  return new Response("\uFEFF" + lines.join("\r\n"), { headers: { "Content-Type": "text/csv; charset=utf-8", "Content-Disposition": 'attachment; filename="paid-bills.csv"' } });
}
