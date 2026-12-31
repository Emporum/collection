import { EmptyRow, EmptyState, EmptyAction } from "@/components/shared/EmptyState";
import Link from "next/link";
import { notFound } from "next/navigation";
import { requireSalesperson } from "@/lib/auth";
import { supabaseServer } from "@/lib/supabase";
import { formatINR, fromDb } from "@/lib/money";
import { weekdayLabel } from "@/lib/routes";
import { todayIST } from "@/lib/dates";
import { isUuid } from "@/lib/validate";
import { ageDays, cursorOf, type SheetBill } from "@/lib/routeSheet";
import { readCursor, sheetFetcher } from "@/lib/routeSheetServer";
import QueryError from "@/components/QueryError";
import PrintButton from "@/components/PrintButton";
import { PageHeader } from "@/components/shared/PageHeader";
export default async function MyRouteSheet(props: { params: Promise<{ id: string }>; searchParams?: Promise<Record<string, string | undefined>> }) {
  const params = await props.params;
  await requireSalesperson();
  if (!isUuid(params.id)) notFound();
  const sb = supabaseServer();
  const { data: route, error: er } = await sb.from("routes").select("id,name,visit_weekday").eq("id", params.id).maybeSingle();
  if (!route && !er) notFound();
  const after = readCursor((await props.searchParams) ?? {});
  const fetcher = sheetFetcher("sp_route_sheet_page", params.id);
  const page = await fetcher.screen(after);
  const sheet = page?.totals ? { bills: page.bills, totals: page.totals, hasMore: page.hasMore } : null;
  const count = sheet?.totals.count;
  const complete = !!sheet && !after && !sheet.hasMore;   // every bill is on this screen
  const next = sheet?.hasMore && sheet.bills.length ? cursorOf(sheet.bills[sheet.bills.length - 1]!) : null;
  const self = `/my/routes/${params.id}`;
  const today = todayIST();
  const total = (v: number | undefined) => (v === undefined ? "-" : formatINR(v));
  const action = (b: SheetBill) => b.return_pending ? <span className="text-muted-foreground">Return pending</span>
    : fromDb(b.available) <= 0 ? <span className="text-muted-foreground">Awaiting verification</span>
    : <Link className="link inline-flex min-h-11 items-center sm:min-h-0" href={`/my/collect/${b.bill_id}`} prefetch={false}>Collect</Link>;
  return <div className="space-y-5"><PageHeader title={route?.name ?? "Route"} description={`Your assigned bills · ${weekdayLabel(route?.visit_weekday)}`} action={<><Link className="btn-ghost print:hidden" href="/my/routes">Back to routes</Link>{complete ? <PrintButton /> : sheet && <a className="btn-ghost print:hidden" href={`${self}/print`}>Print all {count} bills</a>}</>} />
    <div className="hidden print:block"><p className="text-sm">Generated {new Date().toLocaleString("en-IN", { timeZone: "Asia/Kolkata" })}</p></div>
    <QueryError errors={[er, sheet ? null : { message: "incomplete" }]} what="your route sheet" />
    {sheet && !complete && <nav aria-label="Bill pages" className="flex flex-wrap items-center gap-3 text-sm print:hidden"><span>Showing {sheet.bills.length} of {count} bills. Totals cover all {count}.</span>
      {after && <Link className="btn-ghost" href={self}>First page</Link>}{next && <Link className="btn-ghost" href={{ pathname: self, query: { after_date: next.date, after_number: next.number, after_id: next.id } }}>Next page</Link>}</nav>}
    {sheet && !complete && <p className="hidden print:block">This is one page only, not the full route sheet. Use “Print all” to print every bill.</p>}
    {/* Phones: one card per bill, the Collect action within thumb reach. Print always uses the table. */}
    <ul className="space-y-3 sm:hidden print:hidden">{sheet?.bills.map(b => <li key={b.bill_id} className="card space-y-2 text-sm">
      <div className="flex items-baseline justify-between gap-3"><b className="num text-base">{b.bill_number}</b><b className="num text-lg">{formatINR(fromDb(b.balance))}</b></div>
      <p className="num text-muted-foreground">{b.bill_date} · {ageDays(b.bill_date, today)} days · amount {formatINR(fromDb(b.amount))} · pending {formatINR(fromDb(b.pending))}</p>{action(b)}</li>)}
      {sheet && count === 0 && <li className="card"><EmptyState title="Nothing to collect here" description="You hold no unpaid bills on this route." action={<EmptyAction href="/my">View my bills</EmptyAction>} className="py-0" /></li>}
      {sheet && count !== 0 && <li className="card flex justify-between text-sm font-semibold"><span>{count} bills</span><span className="num">{formatINR(sheet.totals.balance)}</span></li>}</ul>
    <div className="card hidden overflow-x-auto p-0 sm:block print:block"><table className="w-full route-print-table"><thead><tr>{["Bill no.", "Bill date", "Age (days)", "Amount", "Collected", "Balance", "Pending verification"].map(h => <th key={h} className={/Age|Amount|Collected|Balance|Pending/.test(h) ? "th text-right" : "th"}>{h}</th>)}<th className="th print:hidden">Collect</th></tr></thead><tbody className="divide-y divide-border">
      {sheet?.bills.map(b => <tr key={b.bill_id}><td className="td font-semibold">{b.bill_number}</td><td className="td num whitespace-nowrap">{b.bill_date}</td><td className="td num text-right">{ageDays(b.bill_date, today)}</td><td className="td num text-right">{formatINR(fromDb(b.amount))}</td><td className="td num text-right">{formatINR(fromDb(b.collected))}</td><td className="td num font-semibold text-right">{formatINR(fromDb(b.balance))}</td><td className="td num text-right">{formatINR(fromDb(b.pending))}</td><td className="td print:hidden">{action(b)}</td></tr>)}
      {sheet && count === 0 && <EmptyRow cols={8} title="Nothing to collect here" description="You hold no unpaid bills on this route." action={<EmptyAction href="/my">View my bills</EmptyAction>} />}
    </tbody><tfoot><tr className="border-t-2 border-foreground font-semibold"><td className="td" colSpan={3}>Totals ({count ?? "-"} bills)</td><td className="td num text-right">{total(sheet?.totals.amount)}</td><td className="td num text-right">{total(sheet?.totals.collected)}</td><td className="td num text-right">{total(sheet?.totals.balance)}</td><td className="td num text-right">{total(sheet?.totals.pending)}</td><td className="td print:hidden" /></tr></tfoot></table></div>
  </div>;
}
