import { requireOwner } from "@/lib/auth";
import { supabaseServer } from "@/lib/supabase";
import { pageRange } from "@/lib/paging";
import { dateOrUndef, uuidOrUndef } from "@/lib/validate";
import QueryError from "@/components/QueryError";
import Pager from "@/components/Pager";
import { Suspense } from "react";
import AddBillSheet from "./AddBillSheet";
import { FilterBar, SearchFilter, SelectFilter, DateFilter } from "@/components/FilterBar";
import { PageHeader } from "@/components/shared/PageHeader";
import BillTable from "./BillTable";
export const dynamic = "force-dynamic";
type SP = { q?: string; status?: string; asg?: string; sp?: string; route?: string; from?: string; to?: string; sort?: string; page?: string };
export default async function Bills({ searchParams }: { searchParams: SP }) {
  await requireOwner();
  const r = pageRange(searchParams);
  const sort = ["bill_date", "amount", "balance"].includes(searchParams.sort ?? "") ? searchParams.sort! : "bill_date";
  const sb = supabaseServer();
  let q = sb.from("bill_balances").select("bill_id,bill_number,bill_date,amount,collected,balance,payment_status,salesperson_id,route_id", { count: "exact" }).eq("is_archived", false).order(sort, { ascending: false }).range(r.from, r.to);
  if (searchParams.q) q = q.ilike("bill_number", `%${searchParams.q.replace(/[%_]/g, "")}%`);
  if (searchParams.status) q = q.eq("payment_status", searchParams.status);
  if (searchParams.route === "none") q = q.is("route_id", null);
  else if (searchParams.route && uuidOrUndef(searchParams.route)) q = q.eq("route_id", searchParams.route);
  if (searchParams.asg === "assigned") q = q.not("assignment_id", "is", null);
  if (searchParams.asg === "unassigned") q = q.is("assignment_id", null);
  const spf = uuidOrUndef(searchParams.sp), from = dateOrUndef(searchParams.from), to = dateOrUndef(searchParams.to);   // invalid values are ignored, not sent to the database
  if (spf) q = q.eq("salesperson_id", spf);
  if (from) q = q.gte("bill_date", from);
  if (to) q = q.lte("bill_date", to);
  const [{ data, count, error: e1 }, { data: people, count: peopleCount, error: e2 }, { data: routes, count: routeCount, error: e3 }] = await Promise.all([q, sb.from("salespersons").select("id,name", { count: "exact" }).order("name").range(0, 999), sb.from("routes").select("id,name,visit_weekday,is_active", { count: "exact" }).order("visit_weekday").order("name").range(0, 999)]);
  const peopleRows = (people ?? []) as { id: string; name: string }[];
  const routeRows = (routes ?? []) as { id: string; name: string; visit_weekday: number; is_active: boolean }[];
  const keep = { q: searchParams.q, status: searchParams.status, asg: searchParams.asg, sp: searchParams.sp, route: searchParams.route, from: searchParams.from, to: searchParams.to, sort };
  return (<div className="space-y-5"><PageHeader title="Bills" description="Every unpaid and partly paid bill. Filters update as you type."
      action={<Suspense fallback={null}><AddBillSheet routes={routeRows} /></Suspense>} /><QueryError errors={[e1, e2, e3]} what="the bills" />
    {((peopleCount ?? 0) > 1000 || (routeCount ?? 0) > 1000) && <p role="status" className="rounded-xl border border-warning/40 bg-warning/5 p-3 text-sm">The salesperson or route filter list is showing its first 1,000 entries. Narrow the list before treating it as complete.</p>}
    <Suspense fallback={null}><FilterBar keys={["q", "status", "asg", "sp", "route", "from", "to", "sort"]}>
      <SearchFilter label="Search bill number" placeholder="Search bill number" />
      <SelectFilter param="route" label="Route" allLabel="All routes" options={[...routeRows.map(p => ({ value: p.id, label: p.name })), { value: "none", label: "No route" }]} />
      <SelectFilter param="status" label="Payment status" allLabel="All payment" options={[{ value: "unpaid", label: "Unpaid" }, { value: "partial", label: "Partially paid" }]} />
      <SelectFilter param="asg" label="Assignment" allLabel="All assignment" options={[{ value: "assigned", label: "Assigned" }, { value: "unassigned", label: "Not assigned" }]} />
      <SelectFilter param="sp" label="Salesperson" allLabel="All salespeople" options={peopleRows.map(p => ({ value: p.id, label: p.name }))} />
      <DateFilter param="from" label="From" /><DateFilter param="to" label="To" />
      <SelectFilter param="sort" label="Sort" allLabel="Newest" options={[{ value: "amount", label: "Largest amount" }, { value: "balance", label: "Largest balance" }]} />
    </FilterBar></Suspense>
    <BillTable bills={data ?? []} routes={routeRows} people={peopleRows} filters={{ q: searchParams.q, status: searchParams.status, asg: searchParams.asg, sp: searchParams.sp, route: searchParams.route, from: searchParams.from, to: searchParams.to, sort }} total={count ?? 0} routesUnavailable={!!e3} />
    <Pager base="/bills" params={keep} page={r.page} total={count ?? 0} size={r.size} /></div>);
}
