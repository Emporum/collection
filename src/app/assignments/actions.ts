"use server";
import { requireOwner } from "@/lib/auth";
import { callRpc } from "@/lib/rpc";
import { fail, type ActionState } from "@/lib/actionState";
import { isUuid } from "@/lib/validate";
import { buildAssignmentFilters } from "@/lib/assignmentFilters";
import { supabaseServer } from "@/lib/supabase";

const RELOAD = "Reload the page and try again.";
const text = (fd: FormData, k: string) => String(fd.get(k) ?? "").trim() || null;

export async function assign(_prev: ActionState, fd: FormData): Promise<ActionState> {
  await requireOwner();
  let bills = fd.getAll("bill").map(String), sp = String(fd.get("salesperson") ?? "");
  if (!isUuid(sp)) return fail("Choose a salesperson.");
  if (fd.get("allMatching") === "on") {
    const filters = buildAssignmentFilters({ q: String(fd.get("search") ?? ""), route: String(fd.get("route") ?? "") });
    const sb = supabaseServer();
    let q = sb.from("bill_balances").select("bill_id").eq("is_archived", false).is("assignment_id", null).gt("balance", 0).order("bill_number").range(0, 499);
    if (filters.route.kind === "none") q = q.is("route_id", null); else if (filters.route.kind === "route") q = q.eq("route_id", filters.route.id);
    if (filters.searchPattern) q = q.ilike("bill_number", filters.searchPattern);
    const { data, error } = await q;
    if (error) return fail("Could not load matching bills. Reload and try again.");
    bills = ((data ?? []) as { bill_id: string }[]).map(x => x.bill_id);
  }
  if (!bills.length) return fail("Tick at least one bill.");
  if (bills.length > 500) return fail("At most 500 bills can be assigned in one handout.");
  if (!bills.every(isUuid)) return fail(RELOAD);
  return callRpc("assign_bills", { p_salesperson: sp, p_bills: bills, p_notes: text(fd, "notes") },
    { revalidate: ["/assignments", "/bills", "/dashboard", "/my", "/my/routes"], message: `Assigned ${bills.length} bill${bills.length === 1 ? "" : "s"}.` });
}
export async function returnBill(_prev: ActionState, fd: FormData): Promise<ActionState> {
  await requireOwner();
  const bill = String(fd.get("bill") ?? "");
  if (!isUuid(bill)) return fail(RELOAD);
  return callRpc("return_bill", { p_bill: bill, p_reason: text(fd, "reason") }, { revalidate: ["/assignments", `/bills/${bill}`, "/bills", "/dashboard"], message: "Bill released." });
}
export async function reassign(_prev: ActionState, fd: FormData): Promise<ActionState> {
  await requireOwner();
  const bill = String(fd.get("bill") ?? ""), sp = String(fd.get("salesperson") ?? "");
  if (!isUuid(bill)) return fail(RELOAD);
  if (!isUuid(sp)) return fail("Choose the salesperson to move the bill to.");
  return callRpc("reassign_bill", { p_bill: bill, p_salesperson: sp, p_reason: String(fd.get("reason") ?? "") },
    { revalidate: ["/assignments", "/verification", `/bills/${bill}`, "/dashboard"], message: "Bill reassigned." });
}
