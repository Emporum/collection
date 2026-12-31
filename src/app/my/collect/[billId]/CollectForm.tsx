"use client";
import { useEffect, useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { toast } from "sonner";
import Link from "next/link";
import { ArrowLeft, Check, Info, Loader2 } from "lucide-react";
import { submitCollection } from "../../actions";
import { todayIST } from "@/lib/dates";
import { formatINR, parseRupees } from "@/lib/money";
import { canSubmit } from "@/lib/reserve";
type Props = { billId: string; billNo: string; amount: number; verified: number; pendingMine: number; pendingTotal: number };
export default function CollectForm(p: Props) {
  const [amt, setAmt] = useState(""); const [key, setKey] = useState(() => crypto.randomUUID()); const [pending, start] = useTransition(); const router = useRouter();
  const [receipt, setReceipt] = useState<number | null>(null);
  useEffect(() => {
    if (receipt === null) return;
    const t = setTimeout(() => router.push("/my"), 2500);
    return () => clearTimeout(t);
  }, [receipt, router]);
  const entered = parseRupees(amt || "0") ?? NaN;
  const check = canSubmit({ amountPaise: p.amount, verifiedPaise: p.verified, pendingPaise: p.pendingTotal }, entered);
  const remaining = p.amount - p.verified, available = Math.max(remaining - p.pendingTotal, 0);
  function submit(fd: FormData) {
    if (pending) return;                                                       // double-click guard; the idempotency key is the real protection
    start(async () => {
      let r: Awaited<ReturnType<typeof submitCollection>>;
      try { r = await submitCollection({ billId: p.billId, amount: amt, method: String(fd.get("method")), date: String(fd.get("date") || ""), ref: String(fd.get("ref") || ""), notes: String(fd.get("notes") || ""), key }); }
      catch { toast.error("We could not reach the server. Nothing was confirmed as saved; reload and check before trying again."); return; }
      if (!r.ok) { toast.error(r.error); return; }
      setKey(crypto.randomUUID());
      if (r.duplicate) { toast.info(`This payment was already submitted earlier (status: ${r.status}). Nothing new was recorded.`); router.push("/my"); return; }
      setReceipt(entered);
    });
  }
  const facts: [string, number, boolean?][] = [["Bill amount", p.amount], ["Verified paid", p.verified], ["Pending (mine)", p.pendingMine], ["Pending (all)", p.pendingTotal], ["Remaining balance", remaining], ["You can submit up to", available, true]];
  if (receipt !== null) return (<div role="status" className="card max-w-xl space-y-6 p-6 sm:p-8">
    <span aria-hidden="true" className="flex h-16 w-16 animate-stamp items-center justify-center rounded-full border-2 border-primary text-primary"><Check className="h-8 w-8" /></span>
    <div className="animate-settle space-y-1 [animation-delay:150ms]">
      <p className="font-display text-4xl font-semibold tabular-nums">{formatINR(receipt)}</p>
      <p className="text-base">Submitted for <b className="tabular-nums">{p.billNo}</b></p>
    </div>
    <div className="animate-settle space-y-4 border-t border-dashed border-input pt-4 [animation-delay:250ms]">
      <p className="text-sm text-muted-foreground">Waiting for the owner to verify. It is not counted as paid yet.</p>
      <Link className="btn min-h-11 w-full" href="/my">Back to my bills</Link>
    </div></div>);
  return (<form onSubmit={e => { e.preventDefault(); if (!pending) submit(new FormData(e.currentTarget)); }} className="card max-w-xl space-y-5" aria-busy={pending}>
    <Link href="/my" className="link inline-flex items-center gap-1 text-sm"><ArrowLeft className="h-3.5 w-3.5" aria-hidden="true" />Back to my bills</Link>
    <h1 className="font-display text-xl font-semibold tracking-tight">Record payment for <span className="tabular-nums">{p.billNo}</span></h1>
    <dl className="grid grid-cols-2 gap-x-4 gap-y-3 text-sm">{facts.map(([l, v, hi]) => <div key={l} className={hi ? "col-span-2 rounded-xl border border-accent/40 bg-accent/5 p-3" : ""}><dt className="text-xs text-muted-foreground">{l}</dt><dd className={`num font-display font-semibold ${hi ? "text-2xl text-primary" : "text-base"}`}>{formatINR(v)}</dd></div>)}</dl>
    {available === 0 && <p role="status" className="text-sm text-muted-foreground">The whole balance is already paid or waiting for verification, so there is nothing left to submit.</p>}
    <label className="label-text block">Amount collected (₹)<input value={amt} onChange={e => setAmt(e.target.value)} inputMode="decimal" required className="input num mt-1.5 h-12 text-lg" aria-invalid={amt !== "" && !check.ok} /></label>
    {amt !== "" && !check.ok && <p role="alert" className="text-sm font-medium text-destructive">{check.reason === "OVERPAYMENT" ? `That is more than the ${formatINR(available)} available.` : "Enter a valid amount."}</p>}
    <div className="grid grid-cols-2 gap-3"><label className="label-text">Method<select name="method" className="input mt-1.5"><option value="cash">Cash</option><option value="upi">UPI</option><option value="bank_transfer">Bank transfer</option><option value="cheque">Cheque</option><option value="other">Other</option></select></label>
      <label className="label-text">Payment date<input name="date" type="date" max={todayIST()} defaultValue={todayIST()} className="input mt-1.5" /></label></div>
    <label className="label-text block">Transaction reference (optional)<input name="ref" maxLength={100} className="input mt-1.5" /></label>
    <label className="label-text block">Notes (optional)<input name="notes" maxLength={500} className="input mt-1.5" /></label>
    <p className="flex items-start gap-2 rounded-xl border border-warning/40 bg-warning/10 p-3 text-sm text-warning"><Info className="mt-0.5 h-4 w-4 shrink-0" aria-hidden="true" /><span>This is <b>pending owner verification</b>. It is not counted as paid until the owner verifies it.</span></p>
    <button disabled={pending || !check.ok} className="btn min-h-12 w-full text-base">{pending && <Loader2 className="h-4 w-4 animate-spin" aria-hidden="true" />}{pending ? "Submitting…" : "Submit for verification"}</button></form>);
}
