import { requireOwner } from "@/lib/auth";
import { supabaseServer } from "@/lib/supabase";
import { likePattern } from "@/lib/search";
import { fromDb } from "@/lib/money";
import { pageRange } from "@/lib/paging";
import QueryError, { anyError } from "@/components/QueryError";
import Pager from "@/components/Pager";
import { Suspense } from "react";
import CollectionForm from "./CollectionForm";
import { FilterBar, SearchFilter } from "@/components/FilterBar";
import { PageHeader } from "@/components/shared/PageHeader";
import { EmptyState } from "@/components/shared/EmptyState";
export const dynamic = "force-dynamic";
export default async function Collections(props: { searchParams: Promise<{ q?: string; page?: string }> }) {
  const searchParams = await props.searchParams;
  await requireOwner();
  const r = pageRange(searchParams, 40);
  let q = supabaseServer().from("bill_balances").select("bill_id,bill_number,amount,collected", { count: "exact" }).eq("is_archived", false).order("bill_number").range(r.from, r.to);
  const like = likePattern(searchParams.q); if (like) q = q.ilike("bill_number", like);
  const { data, count, error } = await q;
  const bills = (data ?? []).map(x => ({ id: x.bill_id, no: x.bill_number, amount: fromDb(x.amount), collected: fromDb(x.collected) }));
  return (<div className="space-y-5"><PageHeader title="Collections" description="Enter what was collected against each bill. Leave a row blank if nothing was collected. Amounts are never split automatically. Save before changing page or search." />
    <QueryError errors={[error]} what="the bills" />
    <Suspense fallback={null}><FilterBar keys={["q"]}><SearchFilter label="Find bill number" placeholder="Find bill number" /></FilterBar></Suspense>
    {bills.length ? <CollectionForm bills={bills} /> : error ? null : <div className="card"><EmptyState title="No outstanding bills match." description="Clear the search to see every bill with a balance." className="py-2" /></div>}
    {!error && <Pager base="/collections" params={{ q: searchParams.q }} page={r.page} total={count ?? 0} size={r.size} />}</div>);
}
