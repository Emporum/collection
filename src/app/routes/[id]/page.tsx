import Link from "next/link";
import { notFound } from "next/navigation";
import { requireOwner } from "@/lib/auth";
import { supabaseServer } from "@/lib/supabase";
import { formatINR, fromDb } from "@/lib/money";
import { weekdayLabel } from "@/lib/routes";
import { todayIST } from "@/lib/dates";
import { isUuid } from "@/lib/validate";
import QueryError from "@/components/QueryError";
import PrintButton from "@/components/PrintButton";
import { PageHeader } from "@/components/shared/PageHeader";
export const dynamic = "force-dynamic";
export default async function RouteSheet({ params }: { params: { id: string } }) {
  await requireOwner();
  if (params.id !== "none" && !isUuid(params.id)) notFound();
  const sb = supabaseServer();
  const isNone = params.id === "none";
  const [{ data: route, error: er }, { data: bills, count, error: eb }, { data: people, count: peopleCount, error: ep }] = await Promise.all([
    isNone ? Promise.resolve({ data: null, error: null }) : sb.from("routes").select("id,name,visit_weekday,is_active").eq("id", params.id).maybeSingle(),
    (() => { let q = sb.from("bill_balances").select("bill_id,bill_number,bill_date,amount,collected,balance,salesperson_id", { count: "exact" }).eq("is_archived", false).gt("balance", 0).order("bill_date", { ascending: true }).order("bill_number", { ascending: true }).range(0, 999); q = isNone ? q.is("route_id", null) : q.eq("route_id", params.id); return q; })(),
    sb.from("salespersons").select("id,name", { count: "exact" }).order("name").range(0, 999)
  ]);
  if (!isNone && !route && !er) notFound();
  const name = isNone ? "No route" : route?.name ?? "Route";
  const weekday = isNone ? null : route?.visit_weekday ?? null;
  type RouteBill = { bill_id: string; bill_number: string; bill_date: string; amount: number | string; collected: number | string; balance: number | string; salesperson_id: string | null };
  const billRows = (bills ?? []) as RouteBill[];
  const personRows = (people ?? []) as { id: string; name: string }[];
  const idChunks: string[][] = [];   // chunked so the request URL stays short on large routes
  for (let i = 0; i < billRows.length; i += 100) idChunks.push(billRows.slice(i, i + 100).map((b: RouteBill) => b.bill_id));
  const pendingRes = await Promise.all(idChunks.map(ids => sb.from("collection_submissions").select("bill_id,amount").eq("status", "pending").in("bill_id", ids)));
  const epend = pendingRes.find(r => r.error)?.error ?? null;
  const pendingRows = pendingRes.flatMap(r => r.data ?? []);
  const pending = new Map<string, number>();
  for (const p of (pendingRows ?? []) as { bill_id: string; amount: number | string }[]) pending.set(p.bill_id, (pending.get(p.bill_id) ?? 0) + fromDb(p.amount));
  const totals = billRows.reduce((a, b) => ({ amount: a.amount + fromDb(b.amount), collected: a.collected + fromDb(b.collected), balance: a.balance + fromDb(b.balance), pending: a.pending + (pending.get(b.bill_id) ?? 0) }), { amount: 0, collected: 0, balance: 0, pending: 0 });
  const salesperson = new Map<string, string>(personRows.map(p => [p.id, p.name] as const));
  const today = new Date(`${todayIST()}T12:00:00Z`);
  return <div className="space-y-5"><PageHeader title={name} description={weekday ? `Weekly visit: ${weekdayLabel(weekday)}` : "Bills not yet assigned to a route"} action={<><Link className="btn-ghost print:hidden" href="/routes">Back to routes</Link><PrintButton /></>} />
    <div className="hidden print:block"><p className="text-sm">Generated {new Date().toLocaleString("en-IN", { timeZone: "Asia/Kolkata" })}</p></div>
    <QueryError errors={[er, eb, ep, epend]} what="the route sheet" />
    {(peopleCount ?? 0) > 1000 && <p role="status" className="rounded-xl border border-warning/40 bg-warning/5 p-3 text-sm">Showing the first 1,000 salesperson names.</p>}
    {Number(count ?? 0) > 1000 && <p role="status" className="rounded-xl border border-warning/40 bg-warning/5 p-3 text-sm">Showing the first 1,000 of {count} bills. Narrow this route before printing; the list is not complete.</p>}
    <div className="card overflow-x-auto p-0"><table className="w-full route-print-table"><thead><tr>{["Bill no.", "Bill date", "Age (days)", "Amount", "Collected", "Balance", "Pending verification", "Salesperson"].map(h => <th key={h} className="th">{h}</th>)}</tr></thead><tbody className="divide-y divide-border">
      {billRows.map(b => { const age = Math.max(0, Math.floor((today.getTime() - new Date(`${b.bill_date}T00:00:00Z`).getTime()) / 86400000)); return <tr key={b.bill_id}><td className="td font-semibold">{b.bill_number}</td><td className="td num">{b.bill_date}</td><td className="td num">{age}</td><td className="td num">{formatINR(fromDb(b.amount))}</td><td className="td num">{formatINR(fromDb(b.collected))}</td><td className="td num font-semibold">{formatINR(fromDb(b.balance))}</td><td className="td num">{epend ? "-" : formatINR(pending.get(b.bill_id) ?? 0)}</td><td className="td">{ep ? "-" : b.salesperson_id ? salesperson.get(b.salesperson_id) ?? ((peopleCount ?? 0) > 1000 ? "-" : "Inactive") : "Not assigned"}</td></tr>; })}
      {billRows.length === 0 && !eb && <tr><td colSpan={8} className="td py-8 text-center text-muted-foreground">No unpaid bills on this route.</td></tr>}
    </tbody><tfoot><tr className="border-t-2 border-foreground font-semibold"><td className="td" colSpan={3}>{Number(count ?? 0) > 1000 ? `Subtotal (first 1,000 of ${count} bills)` : `Totals (${eb ? "-" : count ?? 0} bills)`}</td><td className="td num">{eb ? "-" : formatINR(totals.amount)}</td><td className="td num">{eb ? "-" : formatINR(totals.collected)}</td><td className="td num">{eb ? "-" : formatINR(totals.balance)}</td><td className="td num">{epend ? "-" : formatINR(totals.pending)}</td><td className="td" /></tr></tfoot></table></div>
  </div>;
}
