import { likePattern } from "./search.ts";
import { dateOrUndef, uuidOrUndef } from "./validate.ts";

// ONE definition of the Bills filters, shared by the list and by "select all matching", so the two can never disagree.
export type BillFilterInput = Partial<Record<"q" | "status" | "asg" | "sp" | "route" | "from" | "to" | "sort", unknown>>;
export function billSort(v: unknown): "bill_date" | "amount" | "balance" {
  return v === "amount" || v === "balance" ? v : "bill_date";
}
export function applyBillFilters<Q>(query: Q, f: BillFilterInput): Q {
  const str = (v: unknown) => (typeof v === "string" ? v : "");
  let q: any = query;
  q = q.eq("is_archived", false);
  const like = likePattern(f.q); if (like) q = q.ilike("bill_number", like);
  if (f.status === "unpaid" || f.status === "partial") q = q.eq("payment_status", f.status);
  if (f.asg === "assigned") q = q.not("assignment_id", "is", null);
  if (f.asg === "unassigned") q = q.is("assignment_id", null);
  if (f.route === "none") q = q.is("route_id", null); else if (uuidOrUndef(str(f.route))) q = q.eq("route_id", f.route);
  if (uuidOrUndef(str(f.sp))) q = q.eq("salesperson_id", f.sp);
  const from = dateOrUndef(str(f.from)), to = dateOrUndef(str(f.to));
  if (from) q = q.gte("bill_date", from);
  if (to) q = q.lte("bill_date", to);
  // bill_id breaks ties: without a total order, rows can repeat or vanish between pages.
  return q.order(billSort(f.sort), { ascending: false }).order("bill_id") as Q;
}
