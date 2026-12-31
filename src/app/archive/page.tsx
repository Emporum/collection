import { EmptyRow, EmptyAction } from "@/components/shared/EmptyState";
import { requireOwner } from "@/lib/auth";
import Link from "next/link";
import { supabaseServer } from "@/lib/supabase";
import { formatINR, fromDb } from "@/lib/money";
import { pageRange } from "@/lib/paging";
import { likePattern } from "@/lib/search";
import { dateOrUndef } from "@/lib/validate";
import QueryError, { anyError } from "@/components/QueryError";
import Pager from "@/components/Pager";
import { Suspense } from "react";
import { Download } from "lucide-react";
import { FilterBar, SearchFilter, SelectFilter, DateFilter } from "@/components/FilterBar";
import { PageHeader } from "@/components/shared/PageHeader";
import { StatusBadge } from "@/components/shared/StatusBadge";
export const dynamic = "force-dynamic";
type SP = { q?: string; sort?: string; pf?: string; pt?: string; bf?: string; bt?: string; page?: string };
export default async function Archive(props: { searchParams: Promise<SP> }) {
  const searchParams = await props.searchParams;
  await requireOwner();
  const r = pageRange(searchParams);
  const sort = ["bill_number", "amount", "paid_date"].includes(searchParams.sort ?? "") ? searchParams.sort! : "paid_date";
  let q = supabaseServer().from("bill_balances").select("*", { count: "exact" }).eq("is_archived", true).order(sort, { ascending: sort === "bill_number" }).order("bill_id").range(r.from, r.to);
  const like = likePattern(searchParams.q); if (like) q = q.ilike("bill_number", like);
  const pf = dateOrUndef(searchParams.pf), pt = dateOrUndef(searchParams.pt), bf = dateOrUndef(searchParams.bf), bt = dateOrUndef(searchParams.bt);
  if (pf) q = q.gte("paid_date", pf); if (pt) q = q.lte("paid_date", pt);
  if (bf) q = q.gte("bill_date", bf); if (bt) q = q.lte("bill_date", bt);
  const { data, count, error } = await q;
  const keep = { q: searchParams.q, sort, pf: searchParams.pf, pt: searchParams.pt, bf: searchParams.bf, bt: searchParams.bt };
  const exp = new URLSearchParams(Object.entries(keep).filter(([, v]) => v) as [string, string][]);
  return (<div className="space-y-5"><PageHeader title="Paid Bills Archive" description="Fully paid bills. Records are kept; nothing is deleted when the retention date passes."
      action={<a className="btn-ghost" href={`/archive/export?${exp}`}><Download className="h-4 w-4" aria-hidden="true" />Export CSV</a>} /><QueryError errors={[error]} what="the archive" />
    <Suspense fallback={null}><FilterBar keys={["q", "pf", "pt", "bf", "bt", "sort"]}><SearchFilter label="Search bill number" placeholder="Search bill number" />
      <DateFilter param="pf" label="Paid from" /><DateFilter param="pt" label="Paid to" /><DateFilter param="bf" label="Bill from" /><DateFilter param="bt" label="Bill to" />
      <SelectFilter param="sort" label="Sort" allLabel="Paid date" options={[{ value: "bill_number", label: "Bill number" }, { value: "amount", label: "Amount" }]} /></FilterBar></Suspense>
    <div className="card overflow-x-auto p-0"><table className="w-full"><thead><tr className="border-b border-border">{["Bill no.", "Bill date", "Amount", "Paid on", "Retain until", "Status"].map((h, i) => <th key={h} className={i === 2 ? "th text-right" : "th"}>{h}</th>)}</tr></thead><tbody className="divide-y divide-border">
      {(data ?? []).map(x => <tr key={x.bill_id}><td className="td whitespace-nowrap font-semibold"><Link className="link" href={`/bills/${x.bill_id}`} prefetch={false}>{x.bill_number}</Link></td><td className="td whitespace-nowrap">{x.bill_date}</td>
        <td className="td text-right">{formatINR(fromDb(x.amount))}</td><td className="td whitespace-nowrap">{x.paid_date}</td><td className="td whitespace-nowrap">{x.retention_until}</td><td className="td"><StatusBadge status="paid" /></td></tr>)}
      {(data ?? []).length === 0 && !error && (searchParams.q || pf || pt || bf || bt ? <EmptyRow cols={6} title="No paid bills match" description="Try a wider date range or a different number." action={<EmptyAction href="/archive">Clear filters</EmptyAction>} />
        : <EmptyRow cols={6} title="No paid bills yet" description="A bill moves here when its balance reaches zero." action={<EmptyAction href="/collections">Record a collection</EmptyAction>} />)}</tbody></table></div>
    {!error && <Pager base="/archive" params={keep} page={r.page} total={count ?? 0} size={r.size} />}</div>);
}
