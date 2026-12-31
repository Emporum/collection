import { EmptyState, EmptyAction } from "@/components/shared/EmptyState";
import { supabaseServer } from "@/lib/supabase";
import ActionForm from "@/components/ActionForm";
import { requireOwner } from "@/lib/auth";
import QueryError from "@/components/QueryError";
import { dateOrUndef, uuidOrUndef } from "@/lib/validate";
import { formatINR, fromDb } from "@/lib/money";
import { todayIST } from "@/lib/dates";
import { pageRange } from "@/lib/paging";
import Pager from "@/components/Pager";
import ConfirmButton from "@/components/ConfirmButton";
import { Suspense } from "react";
import { AlertTriangle } from "lucide-react";
import { FilterBar, SelectFilter } from "@/components/FilterBar";
import { PageHeader, SectionTitle } from "@/components/shared/PageHeader";
import { StatusBadge } from "@/components/shared/StatusBadge";
import HandoverForm from "./HandoverForm";
import { submitHandover, confirmHandover, resolveHandover, resolveReconciliation } from "./actions";
export const dynamic = "force-dynamic";
type SP = { page?: string; status?: string; mode?: string; salesperson?: string; assignment?: string; from?: string; to?: string };
export default async function Handovers(props: { searchParams: Promise<SP> }) {
  const searchParams = await props.searchParams;
  await requireOwner();
  const sb = supabaseServer(); const r = pageRange(searchParams, 20);
  const mode = searchParams.mode === "period" ? "period" : "assignment";
  const asgId = uuidOrUndef(searchParams.assignment), spId = uuidOrUndef(searchParams.salesperson), dFrom = dateOrUndef(searchParams.from), dTo = dateOrUndef(searchParams.to);
  let hq = sb.from("cash_handovers").select("*", { count: "exact" }).order("created_at", { ascending: false }).order("id").range(r.from, r.to);
  if (searchParams.status) hq = hq.eq("status", searchParams.status);
  const canPreview = mode === "assignment" ? !!asgId : !!(spId && dFrom && dTo);
  const [{ data: hs, count, error: e1 }, { data: people, error: e2 }, { data: asg, error: e3 }, { data: rec, count: recCount, error: e4 }, preview] = await Promise.all([hq,
    sb.from("salespersons").select("id,name").order("name"),
    sb.from("collection_assignments").select("id,reference,salesperson_id").order("status", { ascending: false }).order("assigned_at", { ascending: false }).limit(500),   // open assignments first
    sb.from("reconciliation_items").select("*", { count: "exact" }).order("status").order("created_at", { ascending: false }).limit(50),   // open items first
    canPreview ? sb.rpc("handover_preview", { p_mode: mode, p_assignment: mode === "assignment" ? asgId : null, p_salesperson: mode === "period" ? spId : null,
      p_from: dFrom || null, p_to: dTo || null }) : Promise.resolve({ data: null })]);
  const name = new Map((people ?? []).map(p => [p.id, p.name])); const pv = preview.data as any;
  const n = (v: any) => formatINR(fromDb(v));
  // Reversals made since each submitted handover was recorded: ONE database call for the whole page (was one call per handover).
  // A failure is reported through QueryError below; it is never read as "no reversals".
  const checks = new Map<string, any>();
  const submittedIds = (hs ?? []).filter(h => h.status === "submitted").map(h => h.id);
  let e5: { message: string; code?: string | null } | null = null;
  if (submittedIds.length) {
    const { data, error } = await sb.rpc("handover_checks", { p_handovers: submittedIds });
    e5 = error;
    for (const [id, v] of Object.entries((data ?? {}) as Record<string, any>)) checks.set(id, v);
  }
  const scope = mode === "assignment" ? `${mode}:${asgId}` : `${mode}:${spId}:${dFrom}:${dTo}`;
  const lbl = "label-text";
  return (<div className="space-y-8"><PageHeader title="Handovers" description={<>You record what a salesperson hands over, then confirm what you actually received. Cash and digital are kept separate. Pending (unverified) collections are included in <b className="text-foreground">expected</b> but shown separately from verified. Nothing here changes the payment ledger.</>} />
    <QueryError errors={[e1, e2, e3, e4, e5, (preview as { error?: { message: string } | null }).error]} what="the handovers" />
    <section id="scope" className="card scroll-mt-20 space-y-4"><SectionTitle>1. Choose scope</SectionTitle>
      <form className="flex flex-wrap items-end gap-3"><label className={lbl}>Type<select name="mode" defaultValue={mode} className="input mt-1.5"><option value="assignment">Assignment</option><option value="period">Period (by payment date)</option></select></label>
        {mode === "assignment" ? <label className={lbl}>Assignment<select name="assignment" defaultValue={searchParams.assignment ?? ""} className="input mt-1.5"><option value="">Choose…</option>{(asg ?? []).map(a => <option key={a.id} value={a.id}>{a.reference} · {name.get(a.salesperson_id)}</option>)}</select></label>
          : <><label className={lbl}>Salesperson<select name="salesperson" defaultValue={searchParams.salesperson ?? ""} className="input mt-1.5"><option value="">Choose…</option>{(people ?? []).map(p => <option key={p.id} value={p.id}>{p.name}</option>)}</select></label>
            <label className={lbl}>From<input type="date" name="from" defaultValue={searchParams.from} className="input mt-1.5" /></label><label className={lbl}>To<input type="date" name="to" defaultValue={searchParams.to ?? todayIST()} className="input mt-1.5" /></label></>}
        <button className="btn-ghost">Show expected</button></form>
      {pv && <div className="grid gap-3 text-sm sm:grid-cols-2">{([["Cash", pv.cash_verified, pv.cash_pending, pv.cash_expected], ["Digital (UPI, bank, cheque, other)", pv.digital_verified, pv.digital_pending, pv.digital_expected]] as const).map(([t, ver, pen, exp]) =>
        <dl key={t} className="rounded-xl border border-border bg-secondary/30 p-4"><dt className="mb-2 font-semibold">{t}</dt>
          <dd className="flex justify-between"><span className="text-muted-foreground">Verified</span><span className="fig">{n(ver)}</span></dd><dd className="flex justify-between"><span className="text-muted-foreground">Pending verification</span><span className="fig">{n(pen)}</span></dd>
          <dd className="mt-1 flex justify-between border-t border-border pt-1 font-semibold"><span>Expected total</span><span className="fig">{n(exp)}</span></dd></dl>)}</div>}</section>
    {pv && <HandoverForm key={scope} scope={scope} className="card grid gap-4 sm:grid-cols-3"><h2 className="font-display text-base font-semibold sm:col-span-3">2. Record what was handed over</h2>
      <input type="hidden" name="mode" value={mode} /><input type="hidden" name="assignment" value={searchParams.assignment ?? ""} /><input type="hidden" name="salesperson" value={searchParams.salesperson ?? ""} /><input type="hidden" name="from" value={searchParams.from ?? ""} /><input type="hidden" name="to" value={searchParams.to ?? ""} />
      <label className={lbl}>Date<input name="date" type="date" defaultValue={todayIST()} className="input mt-1.5" /></label>
      <label className={lbl}>Cash handed over (₹)<input name="cash" inputMode="decimal" required className="input num mt-1.5 text-right" /></label>
      <label className={lbl}>Digital reported (₹)<input name="digital" inputMode="decimal" defaultValue="0" className="input num mt-1.5 text-right" /></label>
      <label className={`${lbl} sm:col-span-2`}>Notes<input name="notes" className="input mt-1.5" /></label>
      <label className={`${lbl} flex items-end gap-2 pb-2.5`}><input type="checkbox" name="draft" /> Save as draft</label>
      <div className="sm:col-span-3"><button className="btn">Record handover</button></div></HandoverForm>}
    <section className="space-y-3"><SectionTitle>Handover records</SectionTitle>
    <Suspense fallback={null}><FilterBar keys={["status"]}><SelectFilter param="status" label="Status" allLabel="All statuses" options={["draft", "submitted", "disputed", "confirmed", "resolved"].map(s => ({ value: s, label: s[0]!.toUpperCase() + s.slice(1) }))} /></FilterBar></Suspense>
    <div className="space-y-3">{(hs ?? []).map(h => (<div key={h.id} className="card space-y-3 text-sm">
      <div className="flex flex-wrap items-center gap-x-4 gap-y-1"><b className="num">{h.handover_date}</b><span>{name.get(h.salesperson_id) ?? "-"}</span><span className="num text-muted-foreground">{h.mode === "period" ? `Period ${h.period_from} to ${h.period_to}` : "Assignment"}</span><StatusBadge status={h.status} /></div>
      <div className="grid gap-2 sm:grid-cols-2"><div className="rounded-xl border border-border bg-secondary/30 p-3"><b>Cash</b> · verified <span className="fig">{n(h.cash_verified)}</span> · pending <span className="fig">{n(h.cash_pending)}</span> · expected <span className="fig">{n(h.expected_amount)}</span><br />Reported handed over <span className="fig">{n(h.cash_reported)}</span>{h.confirmed_at && <> · confirmed <span className="fig">{n(h.received_amount)}</span> · difference <span className="fig font-semibold">{n(h.cash_discrepancy)}</span></>}</div>
        <div className="rounded-xl border border-border bg-secondary/30 p-3"><b>Digital</b> · verified <span className="fig">{n(h.digital_system_verified)}</span> · pending <span className="fig">{n(h.digital_pending)}</span> · expected <span className="fig">{n(h.digital_expected)}</span><br />Reported <span className="fig">{n(h.digital_reported)}</span>{h.confirmed_at && <> · confirmed <span className="fig">{n(h.digital_verified)}</span> · difference <span className="fig font-semibold">{n(h.digital_discrepancy)}</span></>}</div></div>
      {h.status === "submitted" && checks.get(h.id)?.reversed_count > 0 && <p role="alert" className="flex items-start gap-2 rounded-xl border border-destructive/30 bg-destructive/10 p-3 text-destructive"><AlertTriangle className="mt-0.5 h-4 w-4 shrink-0" aria-hidden="true" /><span>Warning: {checks.get(h.id).reversed_count} payment(s) counted in this handover were reversed after it was recorded (cash {n(checks.get(h.id).cash_reversed)}, digital {n(checks.get(h.id).digital_reversed)}). Confirmation compares what you received with the adjusted expectation (cash {n(checks.get(h.id).cash_expected_adjusted)}, digital {n(checks.get(h.id).digital_expected_adjusted)}) and opens a reconciliation item for each reversal.</span></p>}
      {h.confirmed_at && (fromDb(h.cash_reversed) > 0 || fromDb(h.digital_reversed) > 0) && <p className="text-muted-foreground">Reversed since recorded: cash <span className="fig">{n(h.cash_reversed)}</span>, digital <span className="fig">{n(h.digital_reversed)}</span> (differences below are measured against the adjusted expectation).</p>}
      {h.discrepancy_reason && <p>Discrepancy reason: {h.discrepancy_reason}</p>}{h.resolution_note && <p>Resolution: {h.resolution_note}</p>}
      {h.status === "draft" && <ActionForm action={submitHandover}><input type="hidden" name="id" value={h.id} /><button className="btn-ghost">Submit draft</button></ActionForm>}
      {h.status === "submitted" && <ActionForm action={confirmHandover} className="flex flex-wrap items-end gap-3 border-t border-border pt-3"><input type="hidden" name="id" value={h.id} />
        <label className={lbl}>Actual cash received (₹)<input name="cash" inputMode="decimal" className="input num mt-1.5 w-36 text-right" /></label><label className={lbl}>Actual digital received (₹)<input name="digital" inputMode="decimal" className="input num mt-1.5 w-36 text-right" /></label>
        <label className={lbl}>Reason if different<input name="reason" className="input mt-1.5 w-56" /></label>
        <ConfirmButton name="mode" value="actual" title="Confirm actual amounts" confirmLabel="Confirm receipt" message="Confirm receipt of these actual amounts?">Confirm actual amounts</ConfirmButton>
        <ConfirmButton name="mode" value="reported" className="btn-ghost" title="Confirm reported totals" confirmLabel="Confirm receipt" message="Confirm the reported totals as received?">Confirm reported totals</ConfirmButton></ActionForm>}
      {h.status === "disputed" && <ActionForm action={resolveHandover} className="flex flex-wrap gap-2 border-t border-border pt-3"><input type="hidden" name="id" value={h.id} /><input name="note" required minLength={3} placeholder="Resolution note" aria-label="Resolution note" className="input w-full sm:w-72" /><ConfirmButton title="Resolve discrepancy" confirmLabel="Resolve" message="Resolve this discrepancy? The original amounts stay on record.">Resolve discrepancy</ConfirmButton></ActionForm>}</div>))}
      {(hs ?? []).length === 0 && !e1 && <div className="card">{searchParams.status ? <EmptyState title="No handovers with this status" description="Other statuses may still have records." action={<EmptyAction href="/handovers">Show all statuses</EmptyAction>} className="py-2" /> : <EmptyState title="No handovers recorded" description="A handover records the money a salesperson gives you." action={<EmptyAction href="#scope">Choose a scope</EmptyAction>} className="py-2" />}</div>}</div>
    <Pager base="/handovers" params={{ status: searchParams.status }} page={r.page} total={count ?? 0} size={r.size} /></section>
    <section className="space-y-3"><SectionTitle>Reconciliation items</SectionTitle><p className="help-text">Payments reversed after a completed handover.{(recCount ?? 0) > 50 && ` Showing 50 of ${recCount}, open items first.`}</p>
      {(rec ?? []).map(x => (<div key={x.id} className="card flex flex-wrap items-center gap-3 text-sm"><span>{name.get(x.salesperson_id) ?? "-"}</span><span className="num">{x.channel}: {n(x.amount)}</span><span className="num text-muted-foreground">{new Date(x.created_at).toLocaleDateString("en-IN")}</span>
        {x.status === "open" ? <ActionForm action={resolveReconciliation} className="flex flex-wrap gap-2"><input type="hidden" name="id" value={x.id} /><input name="note" required minLength={3} placeholder="How you reconciled it" aria-label="Reconciliation note" className="input w-full sm:w-64" /><button className="btn-ghost">Resolve</button></ActionForm> : <span className="flex items-center gap-2"><StatusBadge status="resolved" /><span className="text-muted-foreground">{x.resolution_note}</span></span>}</div>))}
      {(rec ?? []).length === 0 && !e4 && <EmptyState title="Nothing to reconcile" description="A payment reversed after a confirmed handover appears here for you to decide." action={<EmptyAction href="/reports">View salesperson report</EmptyAction>} />}</section></div>);
}
