import { EmptyRow, EmptyAction, LoadFailed } from "@/components/shared/EmptyState";
import { supabaseServer } from "@/lib/supabase";
import { requireOwner } from "@/lib/auth";
import { dateOrUndef, uuidOrUndef } from "@/lib/validate";
import { formatINR, fromDb } from "@/lib/money";
import { Suspense } from "react";
import { FilterBar, SelectFilter, DateFilter } from "@/components/FilterBar";
import { PageHeader } from "@/components/shared/PageHeader";
import QueryError from "@/components/QueryError";
export const dynamic = "force-dynamic";
type SP = { from?: string; to?: string; sp?: string };
export default async function Reports(props: { searchParams: Promise<SP> }) {
  const searchParams = await props.searchParams;
  await requireOwner();
  const sb = supabaseServer();
  const [{ data: rows, error }, { data: people, error: ep }] = await Promise.all([
    sb.rpc("owner_salesperson_report", { p_from: dateOrUndef(searchParams.from) ?? null, p_to: dateOrUndef(searchParams.to) ?? null, p_salesperson: uuidOrUndef(searchParams.sp) ?? null }),
    sb.from("salespersons").select("id,name").order("name")]);
  const n = (v: any) => formatINR(fromDb(v));
  const cols: [string, (r: any) => string][] = [
    ["Active bills", r => String(r.active_assignments)], ["Assigned outstanding", r => n(r.assigned_outstanding)],
    ["Reported (verified + pending)", r => n(r.reported_total)], ["Verified", r => n(r.verified_total)], ["Pending verification", r => n(r.pending_total)], ["Rejected", r => n(r.rejected_total)],
    ["Cash verified", r => n(r.cash_verified)], ["Cash pending", r => n(r.cash_pending)], ["Cash reported", r => n(r.cash_reported)], ["Cash confirmed handed over", r => n(r.cash_confirmed)], ["Cash still held", r => n(r.cash_held)],
    ["Digital verified", r => n(r.digital_verified)], ["Digital pending", r => n(r.digital_pending)], ["Digital reported at handover", r => n(r.digital_reported)],
    ["Pending returns", r => String(r.pending_returns)], ["Pending corrections", r => String(r.pending_corrections)], ["Returns approved", r => String(r.returns_approved)], ["Reassigned away", r => String(r.reassigned_away)],
    ["Handovers outstanding", r => String(r.handovers_outstanding)], ["Disputed handovers", r => String(r.handovers_disputed)], ["Open reconciliation", r => String(r.reconciliation_open)]];
  return (<div className="space-y-5"><PageHeader title="Salesperson report" description="Collection figures use the payment date and the date range below. Pending, verified, rejected and handed-over amounts are separate columns and are never added together unless the label says so." />
    <Suspense fallback={null}><FilterBar keys={["sp", "from", "to"]}><SelectFilter param="sp" label="Salesperson" allLabel="All salespeople" options={(people ?? []).map(p => ({ value: p.id, label: p.name }))} /><DateFilter param="from" label="From" /><DateFilter param="to" label="To" /></FilterBar></Suspense>
    <QueryError errors={[error, ep]} what="the report" />
    <div className="card overflow-x-auto p-0"><table className="w-full text-sm"><thead><tr className="border-b border-border"><th className="th sticky left-0 z-10 bg-secondary">Salesperson</th>{cols.map(([h]) => <th key={h} className="th text-right">{h}</th>)}</tr></thead><tbody className="divide-y divide-border">
      {(rows ?? []).map((r: any) => <tr key={r.salesperson_id}><td className="td sticky left-0 z-10 whitespace-nowrap bg-card font-semibold">{r.name}{r.active ? "" : " (inactive)"}</td>{cols.map(([h, f]) => <td key={h} className="td whitespace-nowrap text-right">{f(r)}</td>)}</tr>)}
      {(rows ?? []).length === 0 && (error ? <tr><td colSpan={cols.length + 1} className="td"><LoadFailed what="the report" className="py-4" /></td></tr> : <EmptyRow cols={cols.length + 1} title="No figures to show" description="The report has one row for each salesperson." action={<EmptyAction href="/salespeople">Add a salesperson</EmptyAction>} />)}</tbody></table></div></div>);
}
