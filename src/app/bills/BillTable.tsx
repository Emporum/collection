"use client";
import { EmptyRow, EmptyAction, LoadFailed } from "@/components/shared/EmptyState";
import Link from "next/link";
import AddBillSheet from "./AddBillSheet";
import { useEffect, useMemo, useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { toast } from "sonner";
import { formatINR, fromDb } from "@/lib/money";
import { StatusBadge } from "@/components/shared/StatusBadge";
import RecordCollectionSheet from "@/app/collections/RecordCollectionSheet";
import { AlertDialog, AlertDialogAction, AlertDialogCancel, AlertDialogContent, AlertDialogDescription, AlertDialogFooter, AlertDialogHeader, AlertDialogTitle } from "@/components/ui/alert-dialog";
import { bulkAssignBillRoute } from "./actions";

type Bill = { bill_id: string; bill_number: string; bill_date: string; amount: number | string; collected: number | string; balance: number | string; payment_status: string; salesperson_id: string | null; route_id: string | null };
type Route = { id: string; name: string; visit_weekday: number; is_active: boolean };
export default function BillTable({ bills, routes, people, filters, total, routesUnavailable = false, unavailable = false }: { bills: Bill[]; routes: Route[]; people: { id: string; name: string }[]; filters: Record<string, string | undefined>; total: number; routesUnavailable?: boolean; unavailable?: boolean }) {
  const [selected, setSelected] = useState<string[]>([]), [allMatching, setAllMatching] = useState(false), [routeId, setRouteId] = useState(""), [confirmOpen, setConfirmOpen] = useState(false);
  const [pending, start] = useTransition(); const router = useRouter();
  const routeMap = useMemo(() => new Map(routes.map(r => [r.id, r])), [routes]);
  const name = useMemo(() => new Map(people.map(p => [p.id, p.name])), [people]);
  const matchingCount = Math.min(total, 500);
  const filterKey = Object.entries(filters).filter(([key]) => key !== "sort").sort(([a], [b]) => a.localeCompare(b)).map(([k, v]) => `${k}=${v ?? ""}`).join("&");
  const pageKey = bills.map(b => b.bill_id).join(",");
  useEffect(() => { setSelected([]); setAllMatching(false); }, [filterKey, pageKey]);
  const hasActiveFilter = Object.entries(filters).some(([key, value]) => key !== "sort" && Boolean(value));
  const allOnPage = bills.length > 0 && bills.every(b => selected.includes(b.bill_id));
  function togglePage(checked: boolean) { setSelected(checked ? bills.map(b => b.bill_id) : []); setAllMatching(false); }
  function toggleOne(id: string, checked: boolean) { setSelected(old => checked ? [...old, id] : old.filter(x => x !== id)); setAllMatching(false); }
  function requestSubmit() {
    if (!routeId) { toast.error("Choose a route."); return; }
    const count = allMatching ? matchingCount : selected.length;
    if (!count) { toast.error("Select at least one bill."); return; }
    setConfirmOpen(true);
  }
  function submit() {
    setConfirmOpen(false);
    start(async () => {
      const result = await bulkAssignBillRoute({ billIds: selected, allMatching, filters, routeId });
      if (!result.ok) { toast.error(result.error); return; }
      toast.success(`Assigned ${result.updated} bills to route.`); setSelected([]); setAllMatching(false); router.refresh();
    });
  }
  return <div className="space-y-3">
    <div className="card flex flex-wrap items-center gap-3 p-3"><label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={allOnPage} onChange={e => togglePage(e.target.checked)} />Select all on this page</label>
      {hasActiveFilter && total > bills.length && <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={allMatching} onChange={e => { setAllMatching(e.target.checked); if (e.target.checked) setSelected([]); }} />Select all {matchingCount} matching bills{total > 500 ? ` (first 500 of ${total}, capped)` : ""}</label>}
      {(selected.length > 0 || allMatching) && <><span className="text-sm font-medium">{allMatching ? matchingCount : selected.length} selected</span><select className="input w-full sm:w-56" value={routeId} onChange={e => setRouteId(e.target.value)} aria-label="Assign selected bills to route"><option value="">Choose active route</option>{routes.filter(r => r.is_active).map(r => <option key={r.id} value={r.id}>{r.name}</option>)}</select><button type="button" className="btn" disabled={pending} onClick={requestSubmit}>{pending ? "Assigning…" : "Assign route"}</button></>}
    </div>
    <AlertDialog open={confirmOpen} onOpenChange={setConfirmOpen}><AlertDialogContent><AlertDialogHeader><AlertDialogTitle>Assign bills to route?</AlertDialogTitle><AlertDialogDescription>Assign {allMatching ? matchingCount : selected.length}{allMatching && total > 500 ? ` of ${total} matching` : ""} bill{(allMatching ? matchingCount : selected.length) === 1 ? "" : "s"} to {routeMap.get(routeId)?.name ?? "the selected route"}? This updates the route for every selected bill.</AlertDialogDescription></AlertDialogHeader><AlertDialogFooter><AlertDialogCancel>Cancel</AlertDialogCancel><AlertDialogAction disabled={pending} onClick={submit}>Confirm assignment</AlertDialogAction></AlertDialogFooter></AlertDialogContent></AlertDialog>
    <div className="card overflow-x-auto p-0"><table className="w-full"><thead><tr className="border-b border-border">{["Select", "Bill no.", "Date", "Route", "Amount", "Collected", "Balance", "Assigned to", "Payment", ""].map((h, i) => <th key={h || "actions"} className={[4, 5, 6].includes(i) ? "th text-right" : "th"}>{h || <span className="sr-only">Actions</span>}</th>)}</tr></thead><tbody className="divide-y divide-border">
      {bills.map(x => <tr key={x.bill_id}><td className="td"><input type="checkbox" checked={selected.includes(x.bill_id)} onChange={e => toggleOne(x.bill_id, e.target.checked)} aria-label={`Select ${x.bill_number}`} /></td><td className="td whitespace-nowrap font-semibold"><Link className="link" href={`/bills/${x.bill_id}`} prefetch={false}>{x.bill_number}</Link></td><td className="td whitespace-nowrap">{x.bill_date}</td><td className="td">{routeMap.get(x.route_id ?? "")?.name ?? <span className="text-muted-foreground">{x.route_id ? (routesUnavailable ? "-" : "Unknown route") : "No route"}</span>}</td>
        <td className="td text-right">{formatINR(fromDb(x.amount))}</td><td className="td text-right">{formatINR(fromDb(x.collected))}</td><td className="td text-right font-semibold">{formatINR(fromDb(x.balance))}</td><td className="td">{x.salesperson_id ? name.get(x.salesperson_id) ?? "Assigned" : <span className="text-muted-foreground">Not assigned</span>}</td><td className="td"><StatusBadge status={x.payment_status} /></td><td className="td text-right"><RecordCollectionSheet bill={{ id: x.bill_id, no: x.bill_number, amount: fromDb(x.amount), collected: fromDb(x.collected) }} /></td></tr>)}
      {bills.length === 0 && (unavailable ? <tr><td colSpan={10} className="td"><LoadFailed what="the bills" className="py-4" /></td></tr>
        : hasActiveFilter ? <EmptyRow cols={10} title="No bills match these filters" description="Nothing fits this combination of search and filters." action={<EmptyAction href="/bills">Clear filters</EmptyAction>} />
        : <EmptyRow cols={10} title="No bills yet" description="Bills you add appear here until they are paid in full." action={<AddBillSheet className="btn-ghost" listenToUrl={false} routes={routes} />} />)}
    </tbody></table></div>
  </div>;
}
