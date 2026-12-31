"use client";
import { useEffect, useRef, useState, useTransition } from "react";
import { toast } from "sonner";
import Link from "next/link";
import { Loader2 } from "lucide-react";
import { todayIST } from "@/lib/dates";
import { addBill } from "./actions";
import { validRememberedRoute, weekdayLabel } from "@/lib/routes";
type RouteOption = { id: string; name: string; visit_weekday: number; is_active: boolean };
export default function AddBillForm({ bare = false, routes }: { bare?: boolean; routes: RouteOption[] }) {
  const [seq, setSeq] = useState(true);
  const [num, setNum] = useState("");
  const [routeId, setRouteId] = useState("");
  useEffect(() => { try { const saved = localStorage.getItem("collection:last-route"); setRouteId(validRememberedRoute(saved, routes)); } catch { setRouteId(""); } }, [routes]);
  const [pending, start] = useTransition();
  const amountRef = useRef<HTMLInputElement>(null);
  const numRef = useRef<HTMLInputElement>(null);
  function submit(fd: FormData) {
    start(async () => {
      let r: Awaited<ReturnType<typeof addBill>>;
      try { r = await addBill({ billNumber: num, routeId, amount: String(fd.get("amount")), billDate: String(fd.get("billDate") || ""),
        dueDate: String(fd.get("dueDate") || ""), notes: String(fd.get("notes") || "") }); }
      catch { toast.error("We could not reach the server. Nothing was confirmed as saved; reload and check before trying again."); return; }
      if (!r.ok) { toast.error(r.error); return; }
      toast.success(`Saved ${r.saved}`);
      try { localStorage.setItem("collection:last-route", routeId); } catch { /* storage can be disabled */ }
      if (amountRef.current) amountRef.current.value = "";
      if (seq && r.next) { setNum(r.next); amountRef.current?.focus(); }   // next suggestion, focus stays on amount
      else { setNum(""); numRef.current?.focus(); }
    });
  }
  return (<form onSubmit={e => { e.preventDefault(); if (!pending) submit(new FormData(e.currentTarget)); }} className={bare ? "grid gap-4 sm:grid-cols-2" : "card grid gap-4 sm:grid-cols-2"} aria-busy={pending}>
    {!routes.some(r => r.is_active) && <p role="status" className="rounded-xl border border-warning/40 bg-warning/10 p-3 text-sm sm:col-span-2">A bill needs a route. <Link className="link" href="/routes">Create a route first</Link></p>}
    <label className="label-text flex items-center gap-2 sm:col-span-2"><input type="checkbox" checked={seq} onChange={e => setSeq(e.target.checked)} /> Sequential entry (suggest the next number after each save)</label>
    <label className="label-text">Bill number<input ref={numRef} value={num} onChange={e => setNum(e.target.value)} required className="input num mt-1.5" placeholder="INV 2002" />
      {seq && <span className="help-text mt-1 block font-normal">You can edit this. The next suggestion follows the number you save.</span>}</label>
    <label className="label-text">Route<select value={routeId} onChange={e => setRouteId(e.target.value)} required className="input mt-1.5"><option value="">Choose route</option>{routes.filter(r => r.is_active).map(r => <option key={r.id} value={r.id}>{r.name} - {weekdayLabel(r.visit_weekday)}</option>)}</select></label>
    <label className="label-text">Amount (₹)<input ref={amountRef} name="amount" inputMode="decimal" required className="input num mt-1.5" /></label>
    <label className="label-text">Bill date<input name="billDate" type="date" defaultValue={todayIST()} className="input mt-1.5" /></label>
    <label className="label-text">Due date (optional)<input name="dueDate" type="date" className="input mt-1.5" /></label>
    <label className="label-text sm:col-span-2">Notes (optional)<input name="notes" className="input mt-1.5" /></label>
    <div className="sm:col-span-2"><button disabled={pending} className="btn">{pending && <Loader2 className="h-4 w-4 animate-spin" aria-hidden="true" />}{pending ? "Saving…" : "Save bill"}</button></div></form>);
}
