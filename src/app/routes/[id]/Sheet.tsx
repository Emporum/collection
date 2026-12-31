import { EmptyRow, EmptyAction } from "@/components/shared/EmptyState";
import Link from "next/link";
import { notFound } from "next/navigation";
import { requireOwner } from "@/lib/auth";
import { supabaseServer } from "@/lib/supabase";
import { formatINR, fromDb } from "@/lib/money";
import { weekdayLabel } from "@/lib/routes";
import { todayIST } from "@/lib/dates";
import { isUuid } from "@/lib/validate";
import { ageDays, cursorOf, loadCompleteSheet } from "@/lib/routeSheet";
import { readCursor, sheetFetcher } from "@/lib/routeSheetServer";
import QueryError from "@/components/QueryError";
import PrintButton from "@/components/PrintButton";
import { PageHeader } from "@/components/shared/PageHeader";
export default async function RouteSheet(props: { params: Promise<{ id: string }>; searchParams?: Promise<Record<string, string | undefined>> }) {
  const params = await props.params;
  await requireOwner();
  const isNone = params.id === "none";
  if (!isNone && !isUuid(params.id)) notFound();
  const sb = supabaseServer();
  const { data: route, error: er } = isNone ? { data: null, error: null } : await sb.from("routes").select("id,name,visit_weekday,is_active").eq("id", params.id).maybeSingle();
  if (!isNone && !route && !er) notFound();
  const after = readCursor((await props.searchParams) ?? {});
  const fetcher = sheetFetcher("owner_route_sheet_page", isNone ? null : params.id);
  const page = await fetcher.screen(after);
  const sheet = page?.totals ? { bills: page.bills, totals: page.totals, hasMore: page.hasMore } : null;
  const count = sheet?.totals.count;
  const complete = !!sheet && !after && !sheet.hasMore;   // every bill is on this screen
  const next = sheet?.hasMore && sheet.bills.length ? cursorOf(sheet.bills[sheet.bills.length - 1]!) : null;
  const self = `/routes/${params.id}`;
  const weekday = isNone ? null : route?.visit_weekday ?? null;
  const today = todayIST();
  const total = (v: number | undefined) => (v === undefined ? "-" : formatINR(v));
  return <div className="space-y-5"><PageHeader title={isNone ? "No route" : route?.name ?? "Route"} description={weekday ? `Weekly visit: ${weekdayLabel(weekday)}${route?.is_active ? "" : " · Inactive route"}` : "Bills not yet assigned to a route"} action={<><Link className="btn-ghost print:hidden" href="/routes">Back to routes</Link>{complete ? <PrintButton /> : sheet && <a className="btn-ghost print:hidden" href={`${self}/print`}>Print all {count} bills</a>}</>} />
    <div className="hidden print:block"><p className="text-sm">Generated {new Date().toLocaleString("en-IN", { timeZone: "Asia/Kolkata" })}</p></div>
    <QueryError errors={[er, sheet ? null : { message: "incomplete" }]} what="the route sheet" />
    {sheet && !complete && <nav aria-label="Bill pages" className="flex flex-wrap items-center gap-3 text-sm print:hidden"><span>Showing {sheet.bills.length} of {count} bills. Totals cover all {count}.</span>
      {after && <Link className="btn-ghost" href={self}>First page</Link>}{next && <Link className="btn-ghost" href={{ pathname: self, query: { after_date: next.date, after_number: next.number, after_id: next.id } }}>Next page</Link>}</nav>}
    {sheet && !complete && <p className="hidden print:block">This is one page only, not the full route sheet. Use “Print all” to print every bill.</p>}
    <div className="card overflow-x-auto p-0"><table className="w-full route-print-table"><thead><tr>{["Bill no.", "Bill date", "Age (days)", "Amount", "Collected", "Balance", "Pending verification", "Salesperson"].map(h => <th key={h} className={/Age|Amount|Collected|Balance|Pending/.test(h) ? "th text-right" : "th"}>{h}</th>)}</tr></thead><tbody className="divide-y divide-border">
      {sheet?.bills.map(b => <tr key={b.bill_id}><td className="td font-semibold"><Link className="link" href={`/bills/${b.bill_id}`} prefetch={false}>{b.bill_number}</Link></td><td className="td num whitespace-nowrap">{b.bill_date}</td><td className="td num text-right">{ageDays(b.bill_date, today)}</td><td className="td num text-right">{formatINR(fromDb(b.amount))}</td><td className="td num text-right">{formatINR(fromDb(b.collected))}</td><td className="td num font-semibold text-right">{formatINR(fromDb(b.balance))}</td><td className="td num text-right">{formatINR(fromDb(b.pending))}</td><td className="td">{b.salesperson_id ? b.salesperson_name ?? "-" : "Not assigned"}</td></tr>)}
      {sheet && count === 0 && <EmptyRow cols={8} title="No unpaid bills on this route" description="New or unpaid bills on this route appear here." action={<EmptyAction href="/bills?add=1">Add a bill</EmptyAction>} />}
    </tbody><tfoot><tr className="border-t-2 border-foreground font-semibold"><td className="td" colSpan={3}>Totals ({count ?? "-"} bills)</td><td className="td num text-right">{total(sheet?.totals.amount)}</td><td className="td num text-right">{total(sheet?.totals.collected)}</td><td className="td num text-right">{total(sheet?.totals.balance)}</td><td className="td num text-right">{total(sheet?.totals.pending)}</td><td className="td" /></tr></tfoot></table></div>
  </div>;
}
