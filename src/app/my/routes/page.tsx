import Link from "next/link";
import { requireSalesperson } from "@/lib/auth";
import { supabaseServer } from "@/lib/supabase";
import { formatINR, fromDb } from "@/lib/money";
import { todayIST } from "@/lib/dates";
import { isoWeekdayFromDate, weekdayLabel } from "@/lib/routes";
import QueryError from "@/components/QueryError";
import { PageHeader } from "@/components/shared/PageHeader";
export const dynamic = "force-dynamic";
export default async function MyRoutes() {
  await requireSalesperson();
  const sb = supabaseServer();
  const [{ data: bills, error: eb }, { data: routes, count: routeCount, error: er }] = await Promise.all([sb.rpc("sp_my_bills"), sb.from("routes").select("id,name,visit_weekday,is_active", { count: "exact" }).order("visit_weekday").range(0, 999)]);
  type RouteRow = { id: string; name: string; visit_weekday: number; is_active: boolean };
  type MyBillRow = { route_id: string | null; balance: number | string };
  const routeRows = (routes ?? []) as RouteRow[];
  const billRows = (bills ?? []) as MyBillRow[];
  const counts = new Map<string, { count: number; outstanding: number }>();
  for (const b of billRows) if (b.route_id && fromDb(b.balance) > 0) { const x = counts.get(b.route_id) ?? { count: 0, outstanding: 0 }; x.count++; x.outstanding += fromDb(b.balance); counts.set(b.route_id, x); }
  const weekday = isoWeekdayFromDate(todayIST());
  return <div className="space-y-5"><PageHeader title="My routes" description="Your currently assigned unpaid bills, grouped by weekly route." /><QueryError errors={[eb, er]} what="your routes" />
    {(routeCount ?? 0) > 1000 && <p role="status" className="rounded-xl border border-warning/40 bg-warning/5 p-3 text-sm">Showing the first 1,000 routes.</p>}
    {billRows.length >= 1000 && <p role="status" className="rounded-xl border border-warning/40 bg-warning/5 p-3 text-sm">The salesperson bill response reached 1,000 rows. Route totals may be incomplete; ask the owner to narrow the handout.</p>}
    <div className="grid gap-3 sm:grid-cols-2">{routeRows.filter(r => (counts.get(r.id)?.count ?? 0) > 0).map(r => { const x = counts.get(r.id)!; const today = r.is_active && r.visit_weekday === weekday; return <Link key={r.id} href={`/my/routes/${r.id}`} prefetch={false} className={`card ${today ? "border-primary/50 bg-primary/5" : ""}`}>
      <div className="flex items-start justify-between gap-2"><div><h2 className="font-semibold">{r.name}</h2><p className="mt-1 text-sm text-muted-foreground">{weekdayLabel(r.visit_weekday)}{today ? " · Today's route" : ""}</p></div>{today && <span className="rounded-full bg-primary/10 px-2 py-1 text-xs font-semibold text-primary">Today</span>}</div>
      <div className="mt-4 flex justify-between text-sm"><span>{x.count} unpaid bills</span><b className="num">{formatINR(x.outstanding)}</b></div></Link>; })}</div>
    {routeRows.filter(r => (counts.get(r.id)?.count ?? 0) > 0).length === 0 && !eb && !er && (routeCount ?? 0) <= 1000 && <p className="card text-sm text-muted-foreground">No route bills are currently assigned to you.</p>}
  </div>;
}
