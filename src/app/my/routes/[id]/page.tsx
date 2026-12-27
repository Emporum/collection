import Link from "next/link";
import { notFound } from "next/navigation";
import { requireSalesperson } from "@/lib/auth";
import { supabaseServer } from "@/lib/supabase";
import { formatINR, fromDb } from "@/lib/money";
import { weekdayLabel } from "@/lib/routes";
import { todayIST } from "@/lib/dates";
import { isUuid } from "@/lib/validate";
import { ageDays, parseSheet, type SheetBill } from "@/lib/routeSheet";
import QueryError from "@/components/QueryError";
import PrintButton from "@/components/PrintButton";
import { PageHeader } from "@/components/shared/PageHeader";
export const dynamic = "force-dynamic";
export default async function MyRouteSheet(props: { params: Promise<{ id: string }> }) {
  const params = await props.params;
  await requireSalesperson();
  if (!isUuid(params.id)) notFound();
  const sb = supabaseServer();
  const [{ data: route, error: er }, { data, error: es }] = await Promise.all([
    sb.from("routes").select("id,name,visit_weekday").eq("id", params.id).maybeSingle(), sb.rpc("sp_route_sheet", { p_route_id: params.id }),
  ]);
  if (!route && !er) notFound();
  const sheet = es ? null : parseSheet(data);
  const today = todayIST();
  const total = (v: number | undefined) => (v === undefined ? "-" : formatINR(v));
  const action = (b: SheetBill) => b.return_pending ? <span className="text-muted-foreground">Return pending</span>
    : fromDb(b.available) <= 0 ? <span className="text-muted-foreground">Awaiting verification</span>
    : <Link className="link inline-flex min-h-11 items-center sm:min-h-0" href={`/my/collect/${b.bill_id}`} prefetch={false}>Collect</Link>;
  return <div className="space-y-5"><PageHeader title={route?.name ?? "Route"} description={`Your assigned bills · ${weekdayLabel(route?.visit_weekday)}`} action={<><Link className="btn-ghost print:hidden" href="/my/routes">Back to routes</Link>{sheet && !sheet.tooLarge && <PrintButton />}</>} />
    <div className="hidden print:block"><p className="text-sm">Generated {new Date().toLocaleString("en-IN", { timeZone: "Asia/Kolkata" })}</p></div>
    <QueryError errors={[er, es ?? (sheet ? null : { message: "incomplete" })]} what="your route sheet" />
    {sheet?.tooLarge && <p role="alert" className="rounded-xl border border-destructive/30 bg-destructive/10 p-3 text-sm">This route has {sheet.count} bills, too many for one sheet. Ask the owner to split it.</p>}
    {/* Phones: one card per bill, the Collect action within thumb reach. Print always uses the table. */}
    <ul className="space-y-3 sm:hidden print:hidden">{sheet?.bills.map(b => <li key={b.bill_id} className="card space-y-2 text-sm">
      <div className="flex items-baseline justify-between gap-3"><b className="num text-base">{b.bill_number}</b><b className="num text-lg">{formatINR(fromDb(b.balance))}</b></div>
      <p className="num text-muted-foreground">{b.bill_date} · {ageDays(b.bill_date, today)} days · amount {formatINR(fromDb(b.amount))} · pending {formatINR(fromDb(b.pending))}</p>{action(b)}</li>)}
      {sheet && <li className="card flex justify-between text-sm font-semibold"><span>{sheet.count} bills</span><span className="num">{formatINR(sheet.totals.balance)}</span></li>}</ul>
    <div className="card hidden overflow-x-auto p-0 sm:block print:block"><table className="w-full route-print-table"><thead><tr>{["Bill no.", "Bill date", "Age (days)", "Amount", "Collected", "Balance", "Pending verification"].map(h => <th className="th" key={h}>{h}</th>)}<th className="th print:hidden">Collect</th></tr></thead><tbody className="divide-y divide-border">
      {sheet?.bills.map(b => <tr key={b.bill_id}><td className="td font-semibold">{b.bill_number}</td><td className="td num whitespace-nowrap">{b.bill_date}</td><td className="td num">{ageDays(b.bill_date, today)}</td><td className="td num">{formatINR(fromDb(b.amount))}</td><td className="td num">{formatINR(fromDb(b.collected))}</td><td className="td num font-semibold">{formatINR(fromDb(b.balance))}</td><td className="td num">{formatINR(fromDb(b.pending))}</td><td className="td print:hidden">{action(b)}</td></tr>)}
      {sheet && sheet.count === 0 && <tr><td colSpan={8} className="td py-8 text-center text-muted-foreground">No unpaid bills assigned to you on this route.</td></tr>}
    </tbody><tfoot><tr className="border-t-2 border-foreground font-semibold"><td className="td" colSpan={3}>Totals ({sheet?.count ?? "-"} bills)</td><td className="td num">{total(sheet?.totals.amount)}</td><td className="td num">{total(sheet?.totals.collected)}</td><td className="td num">{total(sheet?.totals.balance)}</td><td className="td num">{total(sheet?.totals.pending)}</td><td className="td print:hidden" /></tr></tfoot></table></div>
  </div>;
}
