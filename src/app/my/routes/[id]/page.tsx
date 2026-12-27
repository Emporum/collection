import Link from "next/link";
import { notFound } from "next/navigation";
import { requireSalesperson } from "@/lib/auth";
import { supabaseServer } from "@/lib/supabase";
import { formatINR, fromDb } from "@/lib/money";
import { weekdayLabel } from "@/lib/routes";
import { todayIST } from "@/lib/dates";
import { isUuid } from "@/lib/validate";
import QueryError from "@/components/QueryError";
import PrintButton from "@/components/PrintButton";
import { PageHeader } from "@/components/shared/PageHeader";
export const dynamic = "force-dynamic";
export default async function MyRouteSheet({ params }: { params: { id: string } }) {
  await requireSalesperson();
  if (!isUuid(params.id)) notFound();
  const sb = supabaseServer();
  const [{ data: route, error: er }, { data: allBills, error: eb }] = await Promise.all([
    sb.from("routes").select("id,name,visit_weekday").eq("id", params.id).maybeSingle(), sb.rpc("sp_my_bills")
  ]);
  if (!route && !er) notFound();
  type MyBillRow = { bill_id: string; bill_number: string; bill_date: string; amount: number | string; verified_collected: number | string; balance: number | string; pending_total: number | string; route_id: string | null };
  const allBillRows = (allBills ?? []) as MyBillRow[];
  const bills = allBillRows.filter(b => b.route_id === params.id && fromDb(b.balance) > 0).sort((a, b) => String(a.bill_date).localeCompare(String(b.bill_date)) || String(a.bill_number).localeCompare(String(b.bill_number)));
  const amountTotal = bills.reduce((n: number, b: any) => n + fromDb(b.amount), 0);
  const collectedTotal = bills.reduce((n: number, b: any) => n + fromDb(b.verified_collected), 0);
  const total = bills.reduce((n: number, b: any) => n + fromDb(b.balance), 0);
  const pendingTotal = bills.reduce((n: number, b: any) => n + fromDb(b.pending_total), 0);
  const today = new Date(`${todayIST()}T12:00:00Z`);
  return <div className="space-y-5"><PageHeader title={route?.name ?? "Route"} description={`Your assigned bills · ${weekdayLabel(route?.visit_weekday)}`} action={<><Link className="btn-ghost print:hidden" href="/my/routes">Back to routes</Link><PrintButton /></>} /><QueryError errors={[er, eb]} what="your route sheet" />
    <div className="hidden print:block"><p className="text-sm">Generated {new Date().toLocaleString("en-IN", { timeZone: "Asia/Kolkata" })}</p></div>
    {allBillRows.length >= 1000 && <p role="status" className="rounded-xl border border-warning/40 bg-warning/5 p-3 text-sm">The salesperson bill response reached 1,000 rows. This route sheet may be incomplete.</p>}
    <div className="card overflow-x-auto p-0"><table className="w-full route-print-table"><thead><tr>{["Bill no.", "Bill date", "Age (days)", "Amount", "Collected", "Balance", "Pending verification", "Salesperson", "Collect"].map(h => <th className="th" key={h}>{h}</th>)}</tr></thead><tbody className="divide-y divide-border">
      {bills.map((b: MyBillRow) => { const age = Math.max(0, Math.floor((today.getTime() - new Date(`${b.bill_date}T00:00:00Z`).getTime()) / 86400000)); return <tr key={b.bill_id}><td className="td font-semibold">{b.bill_number}</td><td className="td num">{b.bill_date}</td><td className="td num">{age}</td><td className="td num">{formatINR(fromDb(b.amount))}</td><td className="td num">{formatINR(fromDb(b.verified_collected))}</td><td className="td num font-semibold">{formatINR(fromDb(b.balance))}</td><td className="td num">{formatINR(fromDb(b.pending_total))}</td><td className="td">You</td><td className="td"><Link className="link" href={`/my/collect/${b.bill_id}`} prefetch={false}>Collect</Link></td></tr>; })}
      {bills.length === 0 && !eb && <tr><td colSpan={9} className="td py-8 text-center text-muted-foreground">No unpaid bills assigned to you on this route.</td></tr>}
    </tbody><tfoot><tr className="border-t-2 border-foreground font-semibold"><td className="td" colSpan={3}>{allBillRows.length >= 1000 ? `Subtotal (${bills.length} in response; response may be truncated)` : `Totals (${eb ? "-" : bills.length} bills)`}</td><td className="td num">{eb ? "-" : formatINR(amountTotal)}</td><td className="td num">{eb ? "-" : formatINR(collectedTotal)}</td><td className="td num">{eb ? "-" : formatINR(total)}</td><td className="td num">{eb ? "-" : formatINR(pendingTotal)}</td><td className="td" colSpan={2} /></tr></tfoot></table></div>
  </div>;
}
