import { EmptyRow, EmptyState, EmptyAction } from "@/components/shared/EmptyState";
import { supabaseServer } from "@/lib/supabase";
import ActionForm from "@/components/ActionForm";
import { requireOwner } from "@/lib/auth";
import QueryError, { anyError } from "@/components/QueryError";
import { formatINR, fromDb } from "@/lib/money";
import ConfirmButton from "@/components/ConfirmButton";
import { PageHeader, SectionTitle } from "@/components/shared/PageHeader";
import { StatusBadge } from "@/components/shared/StatusBadge";
import { verifySubmission, rejectSubmission, decideCorrection, decideReturn } from "./actions";
export const dynamic = "force-dynamic";
const M: Record<string, string> = { cash: "Cash", upi: "UPI", bank_transfer: "Bank transfer", cheque: "Cheque", other: "Other" };
export default async function Verification() {
  await requireOwner();
  const sb = supabaseServer();
  const [{ data: subs, count: subCount, error: e1 }, { data: cors, count: corCount, error: e2 }, { data: rets, count: retCount, error: e3 }, { data: people, error: e4 }, { data: recent, error: e6 }] = await Promise.all([
    sb.from("collection_submissions").select("*", { count: "exact" }).eq("status", "pending").order("submitted_at").order("id").limit(200),
    sb.from("payment_correction_requests").select("*", { count: "exact" }).eq("status", "pending").order("requested_at").order("id").limit(200),
    sb.from("return_requests").select("*", { count: "exact" }).eq("status", "pending").order("requested_at").order("id").limit(200),
    sb.from("salespersons").select("id,name"),
    sb.from("collection_submissions").select("id,bill_id,salesperson_id,amount,method,status,rejection_reason,verified_at,rejected_at").neq("status", "pending").order("submitted_at", { ascending: false }).limit(15)]);
  // Only the bills this page actually shows (pending submissions, recent decisions, return requests). Corrections point at pending submissions, so
  // their bills are already included. Ids go in chunks so a long queue can neither exceed URL limits nor hit the 1000-row response cap.
  // A correction can point at a pending submission beyond the first 200: fetch those, so none is shown without its bill.
  const have = new Set((subs ?? []).map(x => x.id));
  const missing = (cors ?? []).map(c => c.submission_id).filter((id: string) => !have.has(id));
  const extra = missing.length ? await sb.from("collection_submissions").select("*").in("id", missing) : { data: [], error: null };
  const billIds = Array.from(new Set([...(subs ?? []), ...(extra.data ?? []), ...(recent ?? []), ...(rets ?? [])].map(r => r.bill_id).filter(Boolean))) as string[];
  const chunks: string[][] = []; for (let i = 0; i < billIds.length; i += 100) chunks.push(billIds.slice(i, i + 100));
  const billRes = await Promise.all(chunks.map(ids => sb.from("bill_balances").select("bill_id,bill_number,amount,balance").in("bill_id", ids)));
  const bills = billRes.flatMap(r => r.data ?? []), e5 = billRes.find(r => r.error)?.error ?? null;   // a failed lookup is still reported, never shown as "no bill"
  const who = new Map((people ?? []).map(p => [p.id, p.name])), bill = new Map(bills.map(b => [b.bill_id, b]));
  const subById = new Map([...(subs ?? []), ...(extra.data ?? [])].map(s => [s.id, s]));
  return (<div className="space-y-8"><PageHeader title="Verification" description={<>Salesperson collections are <b className="text-foreground">pending</b> until you verify them. Pending amounts reserve the bill balance but are not payments and never archive a bill.</>} />
    <QueryError errors={[e1, e2, e3, e4, e5, e6, extra.error]} what="the pending items" />
    {[subCount, corCount, retCount].some(n => (n ?? 0) > 200) && <p role="status" className="rounded-xl border border-warning/40 bg-warning/5 p-3 text-sm">Showing the oldest 200 of each queue. Decide these to see the rest.</p>}
    <section className="space-y-3"><SectionTitle>Pending collections ({e1 ? "-" : subCount ?? 0})</SectionTitle>
      <div className="card overflow-x-auto p-0"><table className="w-full [&_.td]:px-3 [&_.th]:px-3"><thead><tr className="border-b border-border">{["Salesperson", "Bill", "Amount", "Method", "Paid on", "Reference / notes", "Bill balance", "Decision"].map((h, i) => <th key={h} className={[2, 6].includes(i) ? "th text-right" : "th"}>{h}</th>)}</tr></thead><tbody className="divide-y divide-border">
        {(subs ?? []).map(s => { const b = bill.get(s.bill_id); const full = b && fromDb(s.amount) >= fromDb(b.balance);
          return (<tr key={s.id} className="align-top"><td className="td">{who.get(s.salesperson_id) ?? "-"}</td><td className="td whitespace-nowrap font-semibold">{b?.bill_number}</td>
            <td className="td min-w-[9rem] text-right font-semibold">{formatINR(fromDb(s.amount))}{full && <div className="mt-0.5 text-xs font-medium text-warning">Full remaining balance</div>}{s.corrected_at && <div className="mt-0.5 text-xs font-normal text-muted-foreground">Corrected</div>}</td>
            <td className="td">{M[s.method] ?? s.method}</td><td className="td whitespace-nowrap">{s.payment_date}</td><td className="td text-xs text-muted-foreground">{[s.transaction_ref, s.notes].filter(Boolean).join(" · ")}</td><td className="td text-right">{b ? formatINR(fromDb(b.balance)) : "-"}</td>
            <td className="td"><div className="flex min-w-[12rem] flex-col gap-2">
              <ActionForm action={verifySubmission}><input type="hidden" name="id" value={s.id} /><ConfirmButton title="Verify collection" confirmLabel="Verify" message={`Verify ${formatINR(fromDb(s.amount))} for ${b?.bill_number}? This adds it to the payment ledger.`}>Verify</ConfirmButton></ActionForm>
              <ActionForm action={rejectSubmission} className="flex flex-wrap gap-1.5"><input type="hidden" name="id" value={s.id} /><input name="reason" required minLength={3} placeholder="Rejection reason" aria-label="Rejection reason" className="input w-40" /><ConfirmButton className="btn-ghost" destructive title="Reject collection" confirmLabel="Reject" message="Reject this collection? Its reserved balance is released.">Reject</ConfirmButton></ActionForm></div></td></tr>); })}
        {(subs ?? []).length === 0 && !e1 && <EmptyRow cols={8} title="Nothing waiting for verification" description="Collections your salespeople submit appear here for you to check." action={<EmptyAction href="/assignments">See who holds which bills</EmptyAction>} />}</tbody></table></div></section>
    <section className="space-y-3"><SectionTitle>Correction requests ({e2 ? "-" : corCount ?? 0})</SectionTitle>
      {(cors ?? []).map(c => { const s = subById.get(c.submission_id); return (<div key={c.id} className="card space-y-3 text-sm">
        <div className="flex flex-wrap items-center gap-x-4 gap-y-1"><b>{bill.get(s?.bill_id)?.bill_number}</b><span>{who.get(c.salesperson_id)}</span><span className="text-muted-foreground">Reason: {c.reason}</span></div>
        <div className="grid gap-2 sm:grid-cols-2"><div className="rounded-xl border border-border bg-secondary/30 p-3"><span className="text-xs text-muted-foreground">Original</span><br /><span className="num">{formatINR(fromDb(c.original_amount))} · {M[c.original_method]} · {c.original_payment_date}{c.original_transaction_ref ? ` · ${c.original_transaction_ref}` : ""}</span></div>
          <div className="rounded-xl border border-accent/40 bg-accent/5 p-3"><span className="text-xs text-muted-foreground">Requested</span><br /><span className="num">{c.requested_amount != null ? formatINR(fromDb(c.requested_amount)) : "same amount"} · {c.requested_method ? M[c.requested_method] : "same method"} · {c.requested_payment_date ?? "same date"}{c.requested_transaction_ref ? ` · ${c.requested_transaction_ref}` : ""}</span></div></div>
        <ActionForm action={decideCorrection} className="flex flex-wrap gap-2"><input type="hidden" name="id" value={c.id} /><input name="note" placeholder="Note (required to reject)" aria-label="Decision note" className="input w-full sm:w-64" />
          <ConfirmButton name="decision" value="approve" title="Approve correction" confirmLabel="Approve" message="Apply this correction? The collection stays pending until you verify it.">Approve correction</ConfirmButton>
          <ConfirmButton name="decision" value="reject" className="btn-ghost" destructive title="Reject correction" confirmLabel="Reject" message="Reject this correction?">Reject</ConfirmButton></ActionForm>
        <p className="help-text">Approving never verifies the payment. The original values stay on this request and in the audit trail.</p></div>); })}
      {(cors ?? []).length === 0 && !e2 && <EmptyState title="No pending corrections" description="A salesperson can ask to fix a collection you have not verified yet." action={<EmptyAction href="#recent">See recent decisions</EmptyAction>} />}</section>
    <section className="space-y-3"><SectionTitle>Return requests ({e3 ? "-" : retCount ?? 0})</SectionTitle>
      {(rets ?? []).map(r => (<div key={r.id} className="card space-y-3 text-sm"><div className="flex flex-wrap items-center gap-x-4 gap-y-1"><b>{bill.get(r.bill_id)?.bill_number}</b><span>{who.get(r.salesperson_id)}</span><span className="num text-muted-foreground">{new Date(r.requested_at).toLocaleString("en-IN")}</span><span>Reason: {r.reason}</span></div>
        <p className="help-text">Collection on this bill is paused until you decide. Rejecting resumes collection; approving releases the bill to the unassigned pool.</p>
        <ActionForm action={decideReturn} className="flex flex-wrap gap-2"><input type="hidden" name="id" value={r.id} /><input name="note" placeholder="Note (required to reject)" aria-label="Decision note" className="input w-full sm:w-64" />
          <ConfirmButton name="decision" value="approve" title="Approve return" confirmLabel="Approve return" message="Approve the return and release this bill?">Approve return</ConfirmButton><ConfirmButton name="decision" value="reject" className="btn-ghost" destructive title="Reject return" confirmLabel="Reject" message="Reject the return? Collection resumes.">Reject</ConfirmButton></ActionForm></div>))}
      {(rets ?? []).length === 0 && !e3 && <EmptyState title="No pending return requests" description="Requests to hand a bill back appear here." action={<EmptyAction href="#recent">See recent decisions</EmptyAction>} />}</section>
    <section id="recent" className="scroll-mt-20 space-y-3"><SectionTitle>Recently decided</SectionTitle><ul className="card divide-y divide-border text-sm">{(recent ?? []).map(r => <li key={r.id} className="flex flex-wrap items-center gap-x-3 gap-y-1 py-2 first:pt-0 last:pb-0"><b className="num">{bill.get(r.bill_id)?.bill_number}</b><span>{who.get(r.salesperson_id)}</span><span className="num">{formatINR(fromDb(r.amount))}</span><span className="text-muted-foreground">{M[r.method]}</span><StatusBadge status={r.status} />{r.rejection_reason && <span className="text-muted-foreground">({r.rejection_reason})</span>}</li>)}
      {(recent ?? []).length === 0 && !e6 && <li><EmptyState title="No decisions yet" description="Verified and rejected collections are listed here." action={<EmptyAction href="/assignments">View assignments</EmptyAction>} className="py-0" /></li>}</ul></section></div>);
}
