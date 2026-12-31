import { EmptyState, EmptyAction, LoadFailed } from "@/components/shared/EmptyState";
import Link from "next/link";
import { Suspense } from "react";
import { supabaseServer } from "@/lib/supabase";
import { formatINR, fromDb } from "@/lib/money";
import { todayIST } from "@/lib/dates";
import { isoWeekdayFromDate, weekdayLabel } from "@/lib/routes";
import { requireOwner } from "@/lib/auth";
import QueryError, { anyError } from "@/components/QueryError";
import { PageHeader, SectionTitle } from "@/components/shared/PageHeader";
import { KpiCard } from "@/components/shared/KpiCard";
import AddBillSheet from "@/app/bills/AddBillSheet";
export const dynamic = "force-dynamic";
export default async function Dashboard() {
  await requireOwner();
  const sb = supabaseServer();
  const businessDate = todayIST();
  const [{ data: totals, error: e1 }, { data: today, error: e2 }, { data: counts, error: e3 }, { data: report, error: e4 }, { data: audit, error: e5 }, { data: routeRows, error: e6 }, { data: allRoutes, count: routeCount, error: e7 }] = await Promise.all([
    sb.rpc("owner_bill_totals"),          // one aggregate row computed in the database (RLS applies); no row cap, no per-bill transfer
    sb.rpc("owner_payments_net", { p_date: businessDate }),   // summed in the database: no row cap
    sb.rpc("owner_pending_counts"),
    sb.rpc("owner_salesperson_report"),
    sb.from("audit_logs").select("entity_type,action,created_at").order("created_at", { ascending: false }).limit(10),
    sb.rpc("route_summary"), sb.from("routes").select("id,name,visit_weekday,is_active", { count: "exact" }).order("visit_weekday").range(0, 999)]);
  const activeRoutes = ((allRoutes ?? []) as { id: string; name: string; visit_weekday: number; is_active: boolean }[]).filter(r => r.is_active);
  const bt: any = totals ?? {};                       // sums are text (parsed exactly by fromDb); counts cover non-archived bills only
  const sum = (k: "collected" | "balance") => fromDb(bt[`total_${k}`]);
  const unassignedCount = Number(bt.active_unassigned ?? 0);
  const todayTotal = fromDb(today as string | null);
  const c: any = counts ?? {}, rep: any[] = report ?? [];
  const tot = (k: string) => rep.reduce((t, r) => t + fromDb(r[k]), 0);
  const NA = "—";   // a failed query is shown as unavailable, never as zero
  const bad = anyError([e1, e2, e3, e4]);
  const todaysRoutes = (routeRows ?? []).filter((r: any) => r.is_active && r.visit_weekday === isoWeekdayFromDate(businessDate));
  const v = (s: string) => (bad ? NA : s);
  const count = (k: string) => Number(c[k] ?? 0);
  const attention = (k: string): "warning" | "default" => (!bad && count(k) > 0 ? "warning" : "default");
  return (<div className="space-y-12"><PageHeader title="Dashboard" description="Where your money stands today and what needs your attention."
      action={<><Suspense fallback={null}><AddBillSheet routes={activeRoutes ?? []} /></Suspense><Link className="btn-ghost" href="/collections">Record collection</Link></>} />
    <QueryError errors={[e1, e2, e3, e4, e5, e6, e7]} what="the dashboard figures" />
    <section className="space-y-3"><SectionTitle>Money</SectionTitle>
      <div className="grid grid-cols-2 gap-3 lg:grid-cols-3 xl:grid-cols-5">
        <KpiCard lead className="col-span-2 lg:col-span-3 xl:col-span-2" label="Outstanding (customers owe)" value={v(formatINR(sum("balance")))} href="/bills" />
        <KpiCard label="Collected (verified ledger)" value={v(formatINR(sum("collected")))} href="/collections" tone="success" />
        <KpiCard label="Verified collected today" value={v(formatINR(todayTotal))} href="/collections" />
        <KpiCard className="col-span-2 lg:col-span-1" label="Cash held by salespeople (reported − confirmed)" value={v(formatINR(tot("cash_held")))} href="/reports" /></div></section>
    <section className="space-y-3"><SectionTitle>Needs your attention</SectionTitle>
      <div className="grid grid-cols-2 gap-3 lg:grid-cols-4">
        <KpiCard label="Pending your verification" value={v(String(c.submissions ?? 0))} href="/verification" tone={attention("submissions")} />
        <KpiCard label="Correction requests" value={v(String(c.corrections ?? 0))} href="/verification" tone={attention("corrections")} />
        <KpiCard label="Return requests" value={v(String(c.returns ?? 0))} href="/verification" tone={attention("returns")} />
        <KpiCard label="Not assigned" value={v(String(unassignedCount))} href="/assignments" />
        <KpiCard label="Handovers awaiting confirmation" value={v(String(c.handovers_outstanding ?? 0))} href="/handovers" tone={attention("handovers_outstanding")} />
        <KpiCard label="Disputed handovers" value={v(String(c.handovers_disputed ?? 0))} href="/handovers" tone={!bad && count("handovers_disputed") > 0 ? "destructive" : "default"} />
        <KpiCard label="Open reconciliation items" value={v(String(c.reconciliation_open ?? 0))} href="/handovers" tone={attention("reconciliation_open")} /></div></section>
    {((routeCount ?? 0) > 1000) && <p role="status" className="rounded-xl border border-warning/40 bg-warning/5 p-3 text-sm">The active route list is showing its first 1,000 entries.</p>}
    <section className="space-y-3"><SectionTitle>Today&rsquo;s route</SectionTitle>
      {e6 || (routeCount ?? 0) > 1000 ? (e6 ? <LoadFailed what="today's route" className="py-0" /> : <EmptyState title="Too many routes to summarise" description="Open the route list to find today's visit." action={<EmptyAction href="/routes">View routes</EmptyAction>} className="py-0" />) : todaysRoutes.length === 0 ? <EmptyState title="No route scheduled today" description="Routes appear here on their weekly visit day." action={<EmptyAction href="/routes">View routes</EmptyAction>} className="py-0" /> : <div className="grid gap-3 sm:grid-cols-2">{todaysRoutes.map((r: any) => <Link key={r.route_id} href={`/routes/${r.route_id}`} prefetch={false} className="card flex items-center justify-between gap-3"><div><b>{r.name}</b><p className="text-xs text-muted-foreground">{weekdayLabel(r.visit_weekday)}</p></div><div className="text-right"><p className="num text-sm font-semibold">{Number(r.unpaid_bills)} bills</p><p className="num text-xs text-muted-foreground">{formatINR(fromDb(r.outstanding))}</p></div></Link>)}</div>}
    </section>
    <section className="space-y-3"><SectionTitle>Recent activity</SectionTitle>
      <div className="card">{e5 ? <LoadFailed what="recent activity" className="py-0" /> : (audit ?? []).length === 0 ? <EmptyState title="No activity yet." description="Bills, payments and handovers are logged here. Adding a bill creates the first entry." action={<AddBillSheet className="btn-ghost" listenToUrl={false} routes={activeRoutes ?? []} />} className="py-2" /> :
      <ul className="divide-y divide-border text-sm">{audit!.map((a, i) => <li key={i} className="flex flex-wrap items-baseline justify-between gap-x-4 gap-y-0.5 py-2 first:pt-0 last:pb-0"><span className="capitalize">{a.entity_type} {a.action.replaceAll("_", " ")}</span><span className="num text-xs text-muted-foreground">{new Date(a.created_at).toLocaleString("en-IN")}</span></li>)}</ul>}</div></section></div>);
}
