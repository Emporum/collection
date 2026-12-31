import { EmptyState, EmptyAction, LoadFailed } from "@/components/shared/EmptyState";
import ActionForm from "@/components/ActionForm";
import ConfirmButton from "@/components/ConfirmButton";
import { supabaseServer } from "@/lib/supabase";
import { formatINR, fromDb } from "@/lib/money";
import { pageRange } from "@/lib/paging";
import Pager from "@/components/Pager";
import { assign, reassign } from "./actions";
import { requireOwner } from "@/lib/auth";
import QueryError from "@/components/QueryError";
import { Suspense } from "react";
import { FilterBar, SearchFilter, SelectFilter } from "@/components/FilterBar";
import { PageHeader, SectionTitle } from "@/components/shared/PageHeader";
import { StatusBadge } from "@/components/shared/StatusBadge";
import { weekdayLabel, isoWeekdayFromDate } from "@/lib/routes";
import { todayIST } from "@/lib/dates";
import { buildAssignmentFilters } from "@/lib/assignmentFilters";
export const dynamic = "force-dynamic";
type SP = { q?: string; route?: string; page?: string; apage?: string; hpage?: string };
export default async function Assignments(props: { searchParams: Promise<SP> }) {
  const searchParams = await props.searchParams;
  await requireOwner();
  const sb = supabaseServer();
  const businessDate = todayIST();
  const b = pageRange(searchParams, 30), a = pageRange({ page: searchParams.apage }, 15), hr = pageRange({ page: searchParams.hpage }, 50);
  const filters = buildAssignmentFilters(searchParams);
  let bq = sb.from("bill_balances").select("bill_id,bill_number,bill_date,balance,route_id", { count: "exact" })
    .eq("is_archived", false).is("assignment_id", null).gt("balance", 0).order("bill_number").range(b.from, b.to);
  if (filters.searchPattern) bq = bq.ilike("bill_number", filters.searchPattern);
  if (filters.route.kind === "none") bq = bq.is("route_id", null); else if (filters.route.kind === "route") bq = bq.eq("route_id", filters.route.id);
  let hq = sb.from("bill_balances").select("bill_id,bill_number,balance,salesperson_id,route_id", { count: "exact" }).eq("is_archived", false).not("assignment_id", "is", null).order("bill_number").range(hr.from, hr.to);
  if (filters.route.kind === "none") hq = hq.is("route_id", null); else if (filters.route.kind === "route") hq = hq.eq("route_id", filters.route.id);
  const [{ data: bills, count: bc, error: e1 }, { data: people, count: peopleCount, error: e2 }, { data: asg, count: ac, error: e3 }, { data: held, count: hc, error: e4 }, { data: routes, count: routeCount, error: e5 }] = await Promise.all([bq,
    sb.from("salespersons").select("id,name", { count: "exact" }).eq("active", true).order("name").range(0, 999),
    sb.from("collection_assignments").select("id,reference,assigned_at,status,notes,salesperson_id, collection_assignment_items(bill_id,assigned_amount,status,released_at,release_reason)", { count: "exact" })
      .order("assigned_at", { ascending: false }).order("id").range(a.from, a.to), hq,
    sb.from("routes").select("id,name,visit_weekday,is_active", { count: "exact" }).order("visit_weekday").order("name").range(0, 999)]);
  type BillRow = { bill_id: string; bill_number: string; bill_date: string; balance: number | string; route_id: string | null };
  type HeldRow = { bill_id: string; bill_number: string; balance: number | string; salesperson_id: string; route_id: string | null };
  const billRows = (bills ?? []) as BillRow[];
  const heldRows = (held ?? []) as HeldRow[];
  const peopleRows = (people ?? []) as { id: string; name: string }[];
  const routeRows = (routes ?? []) as { id: string; name: string; visit_weekday: number; is_active: boolean }[];
  const name = new Map<string, string>(peopleRows.map(p => [p.id, p.name] as const));
  const routeMap = new Map<string, { id: string; name: string; visit_weekday: number; is_active: boolean }>(routeRows.map(r => [r.id, r] as const));
  const activeRoute = filters.route.kind === "route" ? routeMap.get(filters.route.id) : null;
  const today = isoWeekdayFromDate(businessDate);
  const keep = filters.pagerParams;
  const capped = Math.min(bc ?? 0, 500);
  const routeLabel = activeRoute ? `${activeRoute.name} (${weekdayLabel(activeRoute.visit_weekday)})` : searchParams.route === "none" ? "No route" : "";
  return (<div className="space-y-8"><PageHeader title="Assignments" description="Hand bills to salespeople for collection, move them, and see the history." /><QueryError errors={[e1, e2, e3, e4, e5]} what="the assignments" />
    {(routeCount ?? 0) > 1000 && <p role="status" className="rounded-xl border border-warning/40 bg-warning/5 p-3 text-sm">Showing the first 1,000 routes in the filter list.</p>}
    {(peopleCount ?? 0) > 1000 && <p role="status" className="rounded-xl border border-warning/40 bg-warning/5 p-3 text-sm">Showing the first 1,000 active salespeople.</p>}
    <section id="assign" className="scroll-mt-20 space-y-3"><SectionTitle>Assign bills</SectionTitle>
      <Suspense fallback={null}><FilterBar keys={["q", "route"]}><SearchFilter label="Search unassigned bills" placeholder="Search unassigned bills" /><SelectFilter param="route" label="Route" allLabel="All routes" options={[...routeRows.filter(r => r.is_active).map(r => ({ value: r.id, label: `${r.name} - ${weekdayLabel(r.visit_weekday)}` })), { value: "none", label: "No route" }]} /></FilterBar></Suspense>
      {activeRoute?.is_active && activeRoute.visit_weekday === today && <p className="rounded-xl border border-primary/30 bg-primary/5 px-3 py-2 text-sm font-medium text-primary">Today&rsquo;s route: {activeRoute.name}</p>}
      <ActionForm action={assign} className="space-y-3" resetOnSuccess>
        <input type="hidden" name="route" value={searchParams.route ?? ""} /><input type="hidden" name="search" value={searchParams.q ?? ""} />
        <div className="card max-h-80 divide-y divide-border overflow-auto p-0">{billRows.map(r => { const route = r.route_id ? routeMap.get(r.route_id) : null; return <label key={r.bill_id} className="flex cursor-pointer items-center gap-3 px-4 py-3 text-sm hover:bg-secondary/40">
          <input type="checkbox" name="bill" value={r.bill_id} /><span className="w-32 font-semibold">{r.bill_number}</span><span className="num text-muted-foreground">{r.bill_date}</span><span className="hidden text-xs text-muted-foreground sm:inline">{route ? `${route.name} · ${weekdayLabel(route.visit_weekday)}` : r.route_id ? (e5 ? "-" : "Unknown route") : "No route"}</span><span className="num ml-auto font-medium">{formatINR(fromDb(r.balance))} due</span></label>; })}
          {billRows.length === 0 && (e1 ? <LoadFailed what="unassigned bills" className="px-4 py-4" /> : searchParams.q || searchParams.route ? <EmptyState title="No unassigned bills match" description="Try a different number or route." action={<EmptyAction href="/assignments">Clear filters</EmptyAction>} className="px-4 py-4" /> : <EmptyState title="Nothing left to assign" description="Every bill with a balance already has a salesperson." action={<EmptyAction href="/bills?add=1">Add a bill</EmptyAction>} className="px-4 py-4" />)}</div>
        <Pager base="/assignments" params={{ ...keep, apage: searchParams.apage, hpage: searchParams.hpage }} pageParam="page" page={b.page} total={bc ?? 0} size={b.size} />
        {(bc ?? 0) > b.size && <label className="flex items-start gap-2 rounded-xl border border-border p-3 text-sm"><input type="checkbox" name="allMatching" className="mt-0.5" /><span>Select all {capped} matching bills{(bc ?? 0) > 500 ? ` (first 500 of ${bc}; capped at 500)` : ""}. The server rechecks the current filters before assigning.</span></label>}
        <div className="flex flex-wrap gap-2"><select name="salesperson" required className="input w-full sm:w-56" aria-label="Salesperson"><option value="">Choose salesperson</option>
          {peopleRows.map(p => <option key={p.id} value={p.id}>{p.name}</option>)}</select>
          <input name="notes" defaultValue={routeLabel ? `Route: ${routeLabel}` : ""} placeholder="Notes (optional)" className="input w-full sm:w-72" /><button className="btn">Assign selected bills</button></div>
        <p className="help-text">Tick bills on this page, then assign. Selections do not carry across pages. Each submit creates one assignment; maximum 500 bills.</p></ActionForm></section>
    <section className="space-y-3"><SectionTitle>Currently assigned</SectionTitle>
      <p className="help-text">Reassigning releases the old assignment (kept in history) and creates a new one immediately. The previous salesperson can no longer collect.</p>
      <div className="card max-h-96 divide-y divide-border overflow-auto p-0">{heldRows.map(h => { const route = h.route_id ? routeMap.get(h.route_id) : null; return <ActionForm key={h.bill_id} action={reassign} className="flex flex-wrap items-center gap-2 p-4 text-sm">
        <input type="hidden" name="bill" value={h.bill_id} /><b className="w-28">{h.bill_number}</b><span className="num w-24 text-right font-medium">{formatINR(fromDb(h.balance))}</span><span className="w-32 text-muted-foreground">{name.get(h.salesperson_id) ?? "Inactive"}</span><span className="min-w-32 text-xs text-muted-foreground">{route ? `${route.name} · ${weekdayLabel(route.visit_weekday)}` : h.route_id ? (e5 ? "-" : "Unknown route") : "No route"}</span>
        <select name="salesperson" required aria-label={`New salesperson for ${h.bill_number}`} className="input w-40"><option value="">Move to…</option>{peopleRows.filter(p => p.id !== h.salesperson_id).map(p => <option key={p.id} value={p.id}>{p.name}</option>)}</select>
        <input name="reason" required minLength={3} placeholder="Reason" aria-label="Reassignment reason" className="input w-48" /><ConfirmButton className="btn-ghost" title="Reassign bill" confirmLabel="Reassign" message={`Move ${h.bill_number} to another salesperson? The current one can no longer collect it.`}>Reassign</ConfirmButton></ActionForm>; })}
        {heldRows.length === 0 && (e4 ? <LoadFailed what="assigned bills" className="px-4 py-4" /> : <EmptyState title="No bills are assigned" description="Bills you assign show here, where you can move them." action={<EmptyAction href="#assign">Assign bills</EmptyAction>} className="px-4 py-4" />)}</div>
      {!e4 && <Pager base="/assignments" params={{ ...searchParams }} pageParam="hpage" page={hr.page} total={hc ?? 0} size={hr.size} />}</section>
    <section className="space-y-3"><SectionTitle>History</SectionTitle>
      {(asg ?? []).map(x => { const items = x.collection_assignment_items ?? []; const total = items.reduce((t: number, i: any) => t + fromDb(i.assigned_amount), 0);
        return (<div key={x.id} className="card text-sm"><div className="flex flex-wrap items-center gap-x-4 gap-y-1"><b className="num">{x.reference}</b><span>{name.get(x.salesperson_id) ?? "Inactive salesperson"}</span>
          <span className="num text-muted-foreground">{new Date(x.assigned_at).toLocaleDateString("en-IN")}</span><span className="num">{items.length} bills · {formatINR(total)} assigned</span>
          <span className="num text-muted-foreground">{items.filter((i: any) => i.released_at).length} released</span><StatusBadge status={x.status} /></div></div>); })}
      {(asg ?? []).length === 0 && !e3 && <EmptyState title="No assignments yet" description="Each assignment you make is kept here as history." action={<EmptyAction href="#assign">Make the first assignment</EmptyAction>} />}
      <Pager base="/assignments" params={{ ...searchParams }} pageParam="apage" page={a.page} total={ac ?? 0} size={a.size} /></section></div>);
}
