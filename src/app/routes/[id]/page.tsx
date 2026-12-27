import Link from "next/link";
import { notFound } from "next/navigation";
import { requireOwner } from "@/lib/auth";
import { supabaseServer } from "@/lib/supabase";
import { formatINR, fromDb } from "@/lib/money";
import { weekdayLabel } from "@/lib/routes";
import { todayIST } from "@/lib/dates";
import { isUuid } from "@/lib/validate";
import { ageDays, parseSheet } from "@/lib/routeSheet";
import QueryError from "@/components/QueryError";
import PrintButton from "@/components/PrintButton";
import { PageHeader } from "@/components/shared/PageHeader";
export const dynamic = "force-dynamic";
export default async function RouteSheet(props: { params: Promise<{ id: string }> }) {
  const params = await props.params;
  await requireOwner();
  const isNone = params.id === "none";
  if (!isNone && !isUuid(params.id)) notFound();
  const sb = supabaseServer();
  const [{ data: route, error: er }, { data, error: es }] = await Promise.all([
    isNone ? Promise.resolve({ data: null, error: null }) : sb.from("routes").select("id,name,visit_weekday,is_active").eq("id", params.id).maybeSingle(),
    sb.rpc("owner_route_sheet", { p_route_id: isNone ? null : params.id }),   // every unpaid bill, with totals, in one snapshot
  ]);
  if (!isNone && !route && !er) notFound();
  const sheet = es ? null : parseSheet(data);
  const weekday = isNone ? null : route?.visit_weekday ?? null;
  const today = todayIST();
  const total = (v: number | undefined) => (v === undefined ? "-" : formatINR(v));
  return <div className="space-y-5"><PageHeader title={isNone ? "No route" : route?.name ?? "Route"} description={weekday ? `Weekly visit: ${weekdayLabel(weekday)}${route?.is_active ? "" : " · Inactive route"}` : "Bills not yet assigned to a route"} action={<><Link className="btn-ghost print:hidden" href="/routes">Back to routes</Link>{sheet && !sheet.tooLarge && <PrintButton />}</>} />
    <div className="hidden print:block"><p className="text-sm">Generated {new Date().toLocaleString("en-IN", { timeZone: "Asia/Kolkata" })}</p></div>
    <QueryError errors={[er, es ?? (sheet ? null : { message: "incomplete" })]} what="the route sheet" />
    {sheet?.tooLarge && <p role="alert" className="rounded-xl border border-destructive/30 bg-destructive/10 p-3 text-sm">This route has {sheet.count} unpaid bills, too many for one sheet. The totals below cover all of them; split the route to print it.</p>}
    <div className="card overflow-x-auto p-0"><table className="w-full route-print-table"><thead><tr>{["Bill no.", "Bill date", "Age (days)", "Amount", "Collected", "Balance", "Pending verification", "Salesperson"].map(h => <th key={h} className="th">{h}</th>)}</tr></thead><tbody className="divide-y divide-border">
      {sheet?.bills.map(b => <tr key={b.bill_id}><td className="td font-semibold"><Link className="link" href={`/bills/${b.bill_id}`} prefetch={false}>{b.bill_number}</Link></td><td className="td num whitespace-nowrap">{b.bill_date}</td><td className="td num">{ageDays(b.bill_date, today)}</td><td className="td num">{formatINR(fromDb(b.amount))}</td><td className="td num">{formatINR(fromDb(b.collected))}</td><td className="td num font-semibold">{formatINR(fromDb(b.balance))}</td><td className="td num">{formatINR(fromDb(b.pending))}</td><td className="td">{b.salesperson_id ? b.salesperson_name ?? "-" : "Not assigned"}</td></tr>)}
      {sheet && sheet.count === 0 && <tr><td colSpan={8} className="td py-8 text-center text-muted-foreground">No unpaid bills on this route.</td></tr>}
    </tbody><tfoot><tr className="border-t-2 border-foreground font-semibold"><td className="td" colSpan={3}>Totals ({sheet?.count ?? "-"} bills)</td><td className="td num">{total(sheet?.totals.amount)}</td><td className="td num">{total(sheet?.totals.collected)}</td><td className="td num">{total(sheet?.totals.balance)}</td><td className="td num">{total(sheet?.totals.pending)}</td><td className="td" /></tr></tfoot></table></div>
  </div>;
}
