"use server";
import { revalidatePath } from "next/cache";
import { requireOwner } from "@/lib/auth";
import { supabaseServer } from "@/lib/supabase";
import { parseRupees, toDecimalString } from "@/lib/money";
import { parseBillNumber } from "@/lib/billNumber";
import { addBillInput, firstIssue, dateOrUndef, isUuid } from "@/lib/validate";
import { friendlyError, loggableCode } from "@/lib/errors";
import { isControlFlow, UNCONFIRMED } from "@/lib/actionState";

export type AddResult = { ok: true; saved: string; next: string | null } | { ok: false; error: string };

// Called from a client form with an object, so the input is untrusted: validated here, and every failure is returned, never thrown.
export async function addBill(input: unknown): Promise<AddResult> {
  await requireOwner();
  try {
    const p = addBillInput.safeParse(input);
    if (!p.success) return { ok: false, error: firstIssue(p.error) };
    const paise = parseRupees(p.data.amount);
    if (!paise || paise <= 0) return { ok: false, error: "Enter an amount greater than zero, with at most 2 decimals." };
    const parsed = parseBillNumber(p.data.billNumber);
    if (!parsed) return { ok: false, error: "Bill number needs a number at the end, e.g. INV 2002. Set the prefix and number separately." };
    const sb = supabaseServer();
    const { data, error } = await sb.rpc("create_bill", {
      p_prefix: parsed.prefix, p_number: parsed.number, p_pad: parsed.width, p_amount: toDecimalString(paise),
      p_bill_date: p.data.billDate || null, p_due: p.data.dueDate || null, p_notes: p.data.notes || null, p_route_id: p.data.routeId });
    if (error) {
      if (error.message.includes("DUPLICATE_BILL")) {
        const { data: nxt } = await sb.rpc("suggest_next_bill_number", { p_prefix: parsed.prefix });
        return { ok: false, error: `${p.data.billNumber} already exists.${nxt ? ` Next available: ${nxt}` : ""}` };
      }
      console.error("rpc_error", loggableCode(error.message, error.code));
      return { ok: false, error: friendlyError(error.message, error.code) };
    }
    const row = Array.isArray(data) ? data[0] : null;
    if (!row?.bill_number) return { ok: false, error: UNCONFIRMED };
    revalidatePath("/bills"); revalidatePath("/dashboard"); revalidatePath("/routes");
    return { ok: true, saved: String(row.bill_number), next: row.next_suggestion ?? null };
  } catch (e) {
    if (isControlFlow(e)) throw e;
    console.error("action_exception", e instanceof Error ? e.name : typeof e);
    return { ok: false, error: UNCONFIRMED };
  }
}

export type BulkRouteResult = { ok: true; updated: number } | { ok: false; error: string };
export async function bulkAssignBillRoute(input: unknown): Promise<BulkRouteResult> {
  await requireOwner();
  try {
    if (!input || typeof input !== "object") return { ok: false, error: "Reload the page and try again." };
    const v = input as { billIds?: unknown; allMatching?: unknown; filters?: Record<string, unknown>; routeId?: unknown };
    if (!isUuid(v.routeId)) return { ok: false, error: "Choose an active route." };
    let ids: string[] = [];
    if (v.allMatching === true) {
      const f: Record<string, unknown> = v.filters && typeof v.filters === "object" ? v.filters : {};
      const sb = supabaseServer();
      const str = (k: string) => typeof f[k] === "string" ? String(f[k]) : "";
      const sort = ["bill_date", "amount", "balance"].includes(str("sort")) ? str("sort") : "bill_date";
      let q = sb.from("bill_balances").select("bill_id", { count: "exact" }).eq("is_archived", false).order(sort, { ascending: false }).range(0, 499);
      if (str("q")) q = q.ilike("bill_number", `%${str("q").replace(/[%_]/g, "")}%`);
      if (str("status")) q = q.eq("payment_status", str("status"));
      if (str("asg") === "assigned") q = q.not("assignment_id", "is", null);
      if (str("asg") === "unassigned") q = q.is("assignment_id", null);
      if (str("route") === "none") q = q.is("route_id", null); else if (isUuid(str("route"))) q = q.eq("route_id", str("route"));
      if (isUuid(str("sp"))) q = q.eq("salesperson_id", str("sp"));
      const from = dateOrUndef(str("from")), to = dateOrUndef(str("to"));
      if (from) q = q.gte("bill_date", from); if (to) q = q.lte("bill_date", to);
      const { data, error } = await q;
      if (error) return { ok: false, error: "Could not load matching bills. Nothing was changed." };
      ids = ((data ?? []) as { bill_id: string }[]).map(x => x.bill_id);
    } else {
      if (!Array.isArray(v.billIds) || v.billIds.length === 0 || v.billIds.length > 500 || !v.billIds.every(isUuid)) return { ok: false, error: "Select between 1 and 500 bills." };
      ids = v.billIds;
    }
    if (ids.length === 0) return { ok: false, error: "No matching bills were found." };
    const { data, error } = await supabaseServer().rpc("assign_bills_to_route", { p_bill_ids: ids, p_route_id: v.routeId });
    if (error) { console.error("rpc_error", loggableCode(error.message, error.code)); return { ok: false, error: friendlyError(error.message, error.code) }; }
    revalidatePath("/bills"); revalidatePath("/routes"); revalidatePath("/dashboard"); revalidatePath("/assignments"); revalidatePath("/my"); revalidatePath("/my/routes");
    return { ok: true, updated: Number(data ?? ids.length) };
  } catch (e) {
    if (isControlFlow(e)) throw e;
    return { ok: false, error: UNCONFIRMED };
  }
}
