import { EmptyState, EmptyAction, LoadFailed } from "@/components/shared/EmptyState";
import { requireOwner } from "@/lib/auth";
import QueryError from "@/components/QueryError";
import { isUuid } from "@/lib/validate";
import ActionForm from "@/components/ActionForm";
import ConfirmButton from "@/components/ConfirmButton";
import Link from "next/link";
import { ArrowLeft } from "lucide-react";
import { SectionTitle } from "@/components/shared/PageHeader";
import { StatusBadge } from "@/components/shared/StatusBadge";
import { notFound } from "next/navigation";
import { supabaseServer } from "@/lib/supabase";
import { formatINR, fromDb } from "@/lib/money";
import { reversePayment, setBillRoute } from "./actions";
import { returnBill } from "@/app/assignments/actions";
import { weekdayLabel } from "@/lib/routes";
export const dynamic = "force-dynamic";
export default async function BillDetail(props: { params: Promise<{ id: string }> }) {
  const params = await props.params;
  await requireOwner();
  if (!isUuid(params.id)) notFound();
  const sb = supabaseServer();
  const [{ data: bal, error: e0 }, { data: bill, error: eb }, { data: pays, error: e1 }, { data: items, error: e2 }, { data: people, count: peopleCount, error: ep }, { data: pend, error: epd }, { data: routes, count: routeCount, error: e3 }] = await Promise.all([
    sb.from("bill_balances").select("*").eq("bill_id", params.id).maybeSingle(),
    sb.from("bills").select("notes,created_at").eq("id", params.id).maybeSingle(),
    sb.from("payments").select("*").eq("bill_id", params.id).order("created_at"),
    sb.from("collection_assignment_items").select("assigned_amount,status,released_at,release_reason,return_reason, collection_assignments(reference,assigned_at,salesperson_id)").eq("bill_id", params.id),
    sb.from("salespersons").select("id,name", { count: "exact" }).order("name").range(0, 999),
    sb.from("collection_submissions").select("amount,status,method").eq("bill_id", params.id).eq("status", "pending"),
    sb.from("routes").select("id,name,visit_weekday,is_active", { count: "exact" }).order("visit_weekday").range(0, 999)]);
  if (e0) throw new Error("bill_query_failed");   // a failed lookup is an error page (with Try again), not a 404
  if (!bal) notFound();
  // The audit trail is the only query that needs the payment ids, so it is the only one that waits for them.
  const ids = [params.id, ...(pays ?? []).map(p => p.id)];
  const { data: audit, error: eau } = await sb.from("audit_logs").select("entity_type,action,reason,created_at").in("entity_id", ids).order("created_at");
  const peopleRows = (people ?? []) as { id: string; name: string }[];
  const routeRows = (routes ?? []) as { id: string; name: string; visit_weekday: number; is_active: boolean }[];
  const pendingRows = (pend ?? []) as { amount: number | string; status: string; method: string }[];
  const name = new Map<string, string>(peopleRows.map(p => [p.id, p.name] as const));
  const route = routeRows.find(r => r.id === bal.route_id);
  const reversed = new Set((pays ?? []).filter(p => p.kind === "reversal").map(p => p.reverses_payment_id));
  const active = (items ?? []).find((i: any) => !i.released_at);
  const facts: [string, string][] = [["Amount", formatINR(fromDb(bal.amount))], ["Collected", formatINR(fromDb(bal.collected))], ["Balance", formatINR(fromDb(bal.balance))], ["Bill date", bal.bill_date]];
  if (bal.is_archived) facts.push(["Paid on", bal.paid_date], ["Retain until", bal.retention_until]);
  if (bal.due_date) facts.push(["Due", bal.due_date]);
  facts.push(["Route", route?.name ?? (bal.route_id || e3 ? "-" : "No route")]);
  return (<div className="space-y-6"><Link href="/bills" className="link inline-flex items-center gap-1 text-sm"><ArrowLeft className="h-3.5 w-3.5" aria-hidden="true" />Back to bills</Link><QueryError errors={[e1, e2, e3, ep, eb, epd, eau]} what="this bill's payments or assignments" />
    <div className="flex flex-wrap items-center gap-3"><h1 className="font-display text-3xl font-bold tabular-nums">{bal.bill_number}</h1>
      <StatusBadge status={bal.is_archived ? "paid" : bal.payment_status === "partial" ? "partial" : "unpaid"} label={bal.is_archived ? "Paid (archived)" : undefined} /></div>
    <dl className="card grid grid-cols-2 gap-4 text-sm sm:grid-cols-4">{facts.map(([l, v]) => <div key={l}><dt className="text-xs text-muted-foreground">{l}</dt><dd className="num mt-0.5 font-display text-lg font-semibold">{v}</dd></div>)}
      {bill?.notes && <div className="col-span-2 sm:col-span-4"><dt className="text-xs text-muted-foreground">Notes</dt><dd className="mt-0.5">{bill.notes}</dd></div>}</dl>
    {(peopleCount ?? 0) > 1000 && <p role="status" className="rounded-xl border border-warning/40 bg-warning/5 p-3 text-sm">Showing the first 1,000 salesperson names.</p>}
    {(routeCount ?? 0) > 1000 && <p role="status" className="rounded-xl border border-warning/40 bg-warning/5 p-3 text-sm">Showing the first 1,000 routes in the selector.</p>}
    {!e3 && <section className="card space-y-2"><SectionTitle>Route</SectionTitle><ActionForm action={setBillRoute} className="flex flex-wrap items-end gap-2"><input type="hidden" name="bill" value={params.id} /><label className="label-text w-full max-w-sm">Assign route<select name="route" defaultValue={bal.route_id ?? ""} className="input mt-1.5"><option value="">No route</option>{routeRows.map(r => <option key={r.id} value={r.id} disabled={!r.is_active && r.id !== bal.route_id}>{r.name} - {weekdayLabel(r.visit_weekday)}</option>)}</select></label><button className="btn">Save route</button></ActionForm></section>}
    {epd && <p className="card text-sm">Pending verification: -</p>}
    {pendingRows.length > 0 && <p className="card border-warning/40 bg-warning/10 text-sm text-warning">Pending verification: <b className="num">{formatINR(pendingRows.reduce((t: number, p) => t + fromDb(p.amount), 0))}</b> reported by a salesperson. Not yet part of the balance. <Link className="link" href="/verification">Review</Link></p>}
    <section className="space-y-3"><SectionTitle>Payments</SectionTitle><div className="card divide-y divide-border p-0">
      {(pays ?? []).map(p => { const isRev = p.kind === "reversal"; const after = fromDb(bal.balance) + fromDb(p.amount);
        return (<div key={p.id} className="p-4 text-sm"><div className="flex flex-wrap items-center gap-x-4 gap-y-1"><b className={`num text-base ${isRev ? "text-destructive" : ""}`}>{isRev ? "Reversal " : ""}{formatINR(fromDb(p.amount))}</b>
          <span>{p.method}</span><span className="num text-muted-foreground">{p.payment_date}</span>{p.reported_by && <span className="text-muted-foreground">by {p.reported_by}</span>}{p.transaction_ref && <span className="num text-muted-foreground">ref {p.transaction_ref}</span>}
          {isRev && <span className="text-muted-foreground">Reason: {p.reason}</span>}{!isRev && reversed.has(p.id) && <span className="inline-flex items-center gap-1 rounded-full border border-destructive/30 bg-destructive/15 px-2.5 py-0.5 text-xs font-semibold text-destructive">Reversed</span>}</div>
          {!isRev && !reversed.has(p.id) && <details className="mt-3"><summary className="link inline-block">Reverse this payment</summary>
            <ActionForm action={reversePayment} className="mt-3 space-y-3 rounded-xl border border-border bg-secondary/30 p-4"><input type="hidden" name="payment" value={p.id} /><input type="hidden" name="bill" value={params.id} />
              <p>The original payment stays on record. Balance becomes <b className="num">{formatINR(after)}</b>{bal.is_archived ? "; the bill returns to the active register." : "."}</p>
              <input name="reason" required minLength={3} placeholder="Reason (required)" aria-label="Reversal reason" className="input max-w-sm" /><ConfirmButton className="btn-danger" destructive title="Reverse payment" confirmLabel="Reverse" message="Reverse this payment? It stays on record and the balance is restored.">Confirm reversal</ConfirmButton></ActionForm></details>}</div>); })}
      {(pays ?? []).length === 0 && (e1 ? <LoadFailed what="payments" className="px-4 py-4" /> : <EmptyState title="No payments yet" description="The full amount is still owed." action={<EmptyAction href={`/collections?q=${encodeURIComponent(bal.bill_number)}`}>Record a collection</EmptyAction>} className="px-4 py-4" />)}</div></section>
    <section className="space-y-3"><SectionTitle>Assignments</SectionTitle><div className="card divide-y divide-border p-0 text-sm">
      {(items ?? []).map((i: any, k: number) => <div key={k} className="flex flex-wrap items-center gap-x-4 gap-y-1 p-4"><b className="num">{i.collection_assignments?.reference}</b><span>{name.get(i.collection_assignments?.salesperson_id) ?? ""}</span>
        <span className="num text-muted-foreground">{formatINR(fromDb(i.assigned_amount))} at assignment</span>{i.released_at ? <span className="text-muted-foreground">Released ({i.release_reason}) {new Date(i.released_at).toLocaleDateString("en-IN")}{i.return_reason ? `: ${i.return_reason}` : ""}</span> : <StatusBadge status={i.status === "pending_return" ? "pending" : "active"} label={i.status === "pending_return" ? "Return requested" : "Currently assigned"} />}</div>)}
      {(items ?? []).length === 0 && (e2 ? <LoadFailed what="assignments" className="px-4 py-4" /> : <EmptyState title="Never assigned" description="No salesperson has been given this bill." action={<EmptyAction href={`/assignments?q=${encodeURIComponent(bal.bill_number)}`}>Assign it</EmptyAction>} className="px-4 py-4" />)}</div>
      {active && <ActionForm action={returnBill} className="flex flex-wrap gap-2"><input type="hidden" name="bill" value={params.id} /><input name="reason" placeholder="Reason (optional)" className="input w-full sm:w-72" /><ConfirmButton className="btn-ghost" title="Release bill" confirmLabel="Release" message="Release this bill? The salesperson can no longer collect it.">Release (return)</ConfirmButton></ActionForm>}</section>
    <section className="space-y-3"><SectionTitle>Audit trail</SectionTitle><ul className="card divide-y divide-border text-sm">{(audit ?? []).map((a, i) => <li key={i} className="flex flex-wrap items-baseline justify-between gap-x-4 py-2 first:pt-0 last:pb-0"><span className="capitalize">{a.entity_type} {a.action.replaceAll("_", " ")}{a.reason ? ` (${a.reason})` : ""}</span><span className="num text-xs text-muted-foreground">{new Date(a.created_at).toLocaleString("en-IN")}</span></li>)}
      {(audit ?? []).length === 0 && <li>{eau ? <LoadFailed what="the audit trail" className="py-0" /> : <EmptyState title="No history yet" description="Changes to this bill are logged here." action={<EmptyAction href="/bills">Back to bills</EmptyAction>} className="py-0" />}</li>}</ul></section></div>);
}
