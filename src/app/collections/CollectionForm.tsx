"use client";
import { useState, useTransition } from "react";
import { toast } from "sonner";
import { Loader2 } from "lucide-react";
import { todayIST } from "@/lib/dates";
import { recordCollection } from "./actions";
import { formatINR, parseRupees } from "@/lib/money";
import { summarizeCollection } from "@/lib/collection";
type B = { id: string; no: string; amount: number; collected: number };
export default function CollectionForm({ bills, bare = false, onDone }: { bills: B[]; bare?: boolean; onDone?: () => void }) {
  const [vals, setVals] = useState<Record<string, string>>({});
  const [key, setKey] = useState(() => crypto.randomUUID());
  const [pending, start] = useTransition();
  const rows = bills.map(b => ({ billNo: b.no, amount: b.amount, collected: b.collected, entry: parseRupees(vals[b.id] || "0") ?? 0 }));
  const s = summarizeCollection(rows);
  const invalid = bills.filter(b => (vals[b.id] ?? "").trim() !== "" && parseRupees(vals[b.id]!) === null).map(b => b.no);
  function submit(fd: FormData) {
    start(async () => {
      let r: Awaited<ReturnType<typeof recordCollection>>;
      try { r = await recordCollection({ items: bills.map(b => ({ billId: b.id, amount: vals[b.id] ?? "" })), method: String(fd.get("method")),
        reportedBy: String(fd.get("by") || ""), date: String(fd.get("date") || ""), key }); }
      catch { toast.error("We could not reach the server. Nothing was confirmed as saved; reload and check before trying again."); return; }
      if (!r.ok) { toast.error(r.error); return; }
      if (r.duplicate) toast.info(`This entry was already saved (${r.count} payment(s)). Nothing new was recorded.`); else toast.success(`Recorded ${r.count} payment(s)`); setVals({}); setKey(crypto.randomUUID()); onDone?.();
    });
  }
  return (<form onSubmit={e => { e.preventDefault(); if (!pending) submit(new FormData(e.currentTarget)); }} className="space-y-4" aria-busy={pending}>
    <div className={bare ? "grid gap-3 sm:grid-cols-2" : "grid gap-3 sm:grid-cols-3"}>
      <label className="label-text">Method<select name="method" className="input mt-1.5"><option value="cash">Cash</option><option value="upi">UPI</option><option value="bank_transfer">Bank transfer</option><option value="cheque">Cheque</option><option value="other">Other</option></select></label>
      <label className={bare ? "label-text order-3 col-span-2" : "label-text"}>Reported by<input name="by" className="input mt-1.5" /></label>
      <label className={bare ? "label-text order-2" : "label-text"}>Date<input name="date" type="date" defaultValue={todayIST()} className="input mt-1.5" /></label></div>
    {bare ? <div className="space-y-3">{bills.map(b => <div key={b.id} className="card space-y-3">
      <div className="flex items-baseline justify-between gap-3"><b className="font-display text-base tabular-nums">{b.no}</b><span className="num text-sm text-muted-foreground">Balance <b className="text-foreground">{formatINR(b.amount - b.collected)}</b></span></div>
      <p className="num text-xs text-muted-foreground">Bill {formatINR(b.amount)} · collected so far {formatINR(b.collected)}</p>
      <label className="label-text block">Collected now (₹)<input aria-label={`Amount collected for ${b.no}`} inputMode="decimal" className="input num mt-1.5 h-12 text-lg" value={vals[b.id] ?? ""} onChange={e => setVals({ ...vals, [b.id]: e.target.value })} /></label></div>)}</div>
    : <div className="card overflow-x-auto p-0"><table className="w-full"><thead><tr className="border-b">{["Bill", "Amount", "Collected so far", "Balance", "Collected now (₹)"].map((h, i) => <th key={h} className={i > 0 ? "th text-right" : "th"}>{h}</th>)}</tr></thead><tbody>
      {bills.map(b => <tr key={b.id} className="border-b last:border-0"><td className="td whitespace-nowrap font-medium">{b.no}</td><td className="td text-right">{formatINR(b.amount)}</td><td className="td text-right">{formatINR(b.collected)}</td><td className="td text-right font-semibold">{formatINR(b.amount - b.collected)}</td>
        <td className="td text-right"><input aria-label={`Amount collected for ${b.no}`} inputMode="decimal" className="input num w-32 text-right" value={vals[b.id] ?? ""} onChange={e => setVals({ ...vals, [b.id]: e.target.value })} /></td></tr>)}</tbody></table></div>}
    <dl className="card grid grid-cols-2 gap-3 text-sm sm:grid-cols-4" aria-live="polite">
      {([["Bill value", s.assigned, false], ["Collected before", s.previously, false], ["Entering now", s.entered, true], ["Still owed by customers", s.outstanding, false]] as const).map(([l, v, hi]) => <div key={l}><dt className="text-xs text-muted-foreground">{l}</dt><dd className={`mt-0.5 font-display text-lg font-semibold tabular-nums ${hi ? "text-primary" : ""}`}>{formatINR(v)}</dd></div>)}</dl>
    {invalid.length > 0 && <p role="alert" className="text-sm font-medium text-destructive">Not a valid amount (use digits with at most 2 decimals): {invalid.join(", ")}</p>}
    {s.errors.map(e => <p key={e} role="alert" className="text-sm font-medium text-destructive">{e}</p>)}
    <button disabled={pending || s.errors.length > 0 || invalid.length > 0 || s.entered === 0} className="btn">{pending && <Loader2 className="h-4 w-4 animate-spin" aria-hidden="true" />}{pending ? "Saving…" : "Record collection"}</button></form>);
}
