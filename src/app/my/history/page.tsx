import { EmptyState, EmptyAction } from "@/components/shared/EmptyState";
import { supabaseServer } from "@/lib/supabase";
import Link from "next/link";
import { pageRange } from "@/lib/paging";
import ActionForm from "@/components/ActionForm";
import { requireSalesperson } from "@/lib/auth";
import QueryError from "@/components/QueryError";
import { formatINR, fromDb } from "@/lib/money";
import { requestCorrection } from "../actions";
import { PageHeader } from "@/components/shared/PageHeader";
import { StatusBadge } from "@/components/shared/StatusBadge";
export const dynamic = "force-dynamic";
export default async function History(props: { searchParams: Promise<{ page?: string }> }) {
  const r = pageRange(await props.searchParams, 50);
  await requireSalesperson();
  const { data, error } = await supabaseServer().rpc("sp_my_submissions", { p_limit: r.size, p_offset: r.from });
  return (<div className="space-y-5"><PageHeader title="My collection history" description="Only your own submissions. You can ask for a correction until the owner verifies a payment; after that only the owner can reverse it." /><QueryError errors={[error]} what="your history" />
    <ul className="space-y-3">{(data ?? []).map((s: any) => (<li key={s.id} className="card space-y-3 text-sm"><div className="flex flex-wrap items-center justify-between gap-x-4 gap-y-2"><div className="flex items-baseline gap-3"><b className="font-display text-base tabular-nums">{s.bill_number}</b><span className="num font-display text-base font-semibold">{formatINR(fromDb(s.amount))}</span></div>
      <div className="flex flex-wrap items-center gap-2">{s.reversed ? <StatusBadge status="rejected" label="Verified, then reversed by owner" /> : <StatusBadge status={s.status} />}{s.correction_pending && <StatusBadge status="pending" label="Correction requested" />}</div></div>
      <p className="num text-muted-foreground">{s.method} · {s.payment_date}{s.corrected ? " · corrected" : ""}</p>
      {s.rejection_reason && <p className="font-medium text-destructive">Rejected: {s.rejection_reason}</p>}
      {s.status === "pending" && !s.correction_pending && <details><summary className="link inline-block">Request a correction</summary>
        <ActionForm action={requestCorrection} className="mt-3 grid gap-3 sm:grid-cols-3"><input type="hidden" name="id" value={s.id} />
          <input name="amount" inputMode="decimal" placeholder="New amount (₹)" aria-label="New amount" className="input num" />
          <select name="method" aria-label="New method" className="input"><option value="">Same method</option><option value="cash">Cash</option><option value="upi">UPI</option><option value="bank_transfer">Bank transfer</option><option value="cheque">Cheque</option><option value="other">Other</option></select>
          <input name="date" type="date" aria-label="New date" className="input" /><input name="ref" placeholder="New reference" aria-label="New reference" className="input" /><input name="notes" placeholder="New notes" aria-label="New notes" className="input" />
          <input name="reason" required minLength={3} placeholder="Why? (required)" aria-label="Correction reason" className="input" /><div className="sm:col-span-3"><button className="btn-ghost min-h-11 w-full sm:w-auto">Send to owner</button></div></ActionForm></details>}</li>))}</ul>
      {(data ?? []).length === 0 && !error && <div className="card">{r.page > 1 ? <EmptyState title="No older collections" description="You have reached the end of your history." action={<EmptyAction href="/my/history">Back to newest</EmptyAction>} className="py-2" /> : <EmptyState title="No collections yet" description="Payments you record on assigned bills show up here." action={<EmptyAction href="/my">Go to my bills</EmptyAction>} className="py-2" />}</div>}
      <nav aria-label="Pagination" className="flex gap-2 text-sm">{r.page > 1 && <Link className="btn-ghost" href={`/my/history?page=${r.page - 1}`}>Newer</Link>}{(data ?? []).length === r.size && <Link className="btn-ghost" href={`/my/history?page=${r.page + 1}`}>Older</Link>}</nav></div>);
}
