import { EmptyState, EmptyAction, LoadFailed } from "@/components/shared/EmptyState";
import Link from "next/link";
import { requireSalesperson } from "@/lib/auth";
import { supabaseServer } from "@/lib/supabase";
import { formatINR, fromDb } from "@/lib/money";
import { todayIST } from "@/lib/dates";
import { isoWeekdayFromDate, weekdayLabel } from "@/lib/routes";
import QueryError from "@/components/QueryError";
import { PageHeader } from "@/components/shared/PageHeader";
export const dynamic = "force-dynamic";
type Row = { route_id: string; name: string; visit_weekday: number; is_active: boolean; unpaid_bills: number; outstanding: string; pending: string };
export default async function MyRoutes() {
  await requireSalesperson();
  const { data, error } = await supabaseServer().rpc("sp_route_summary");   // aggregated in the database, only the caller's bills
  const rows = (data ?? []) as Row[];
  const weekday = isoWeekdayFromDate(todayIST());
  return <div className="space-y-5"><PageHeader title="My routes" description="Your currently assigned unpaid bills, grouped by weekly route." /><QueryError errors={[error]} what="your routes" />
    {error && <div className="card"><LoadFailed what="your routes" className="py-2" /></div>}
    <div className="grid gap-3 sm:grid-cols-2">{rows.map(r => { const today = r.is_active && r.visit_weekday === weekday; return <Link key={r.route_id} href={`/my/routes/${r.route_id}`} prefetch={false} className={`card ${today ? "border-primary/50 bg-primary/5" : ""}`}>
      <div className="flex items-start justify-between gap-2"><div><h2 className="font-semibold">{r.name}</h2><p className="mt-1 text-sm text-muted-foreground">{weekdayLabel(r.visit_weekday)}{today ? " · Today's route" : ""}{r.is_active ? "" : " · Inactive"}</p></div>{today && <span className="rounded-full bg-primary/10 px-2 py-1 text-xs font-semibold text-primary">Today</span>}</div>
      <div className="mt-4 flex justify-between text-sm"><span>{Number(r.unpaid_bills)} unpaid bills</span><b className="num">{formatINR(fromDb(r.outstanding))}</b></div>
      {fromDb(r.pending) > 0 && <p className="num mt-1 text-xs text-muted-foreground">Pending verification {formatINR(fromDb(r.pending))}</p>}</Link>; })}</div>
    {!error && rows.length === 0 && <div className="card"><EmptyState title="No routes to visit" description="A route shows up once you hold an unpaid bill on it." action={<EmptyAction href="/my">View my bills</EmptyAction>} className="py-2" /></div>}
  </div>;
}
