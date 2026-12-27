"use server";
import { requireOwner } from "@/lib/auth";
import { callRpc } from "@/lib/rpc";
import { fail, type ActionState } from "@/lib/actionState";
import { isUuid } from "@/lib/validate";

const RELOAD = "Reload the page and try again.";
export async function reversePayment(_prev: ActionState, fd: FormData): Promise<ActionState> {
  await requireOwner();
  const payment = String(fd.get("payment") ?? ""), bill = String(fd.get("bill") ?? "");
  if (!isUuid(payment) || !isUuid(bill)) return fail(RELOAD);
  return callRpc("reverse_payment", { p_payment: payment, p_reason: String(fd.get("reason") ?? "") },
    { revalidate: [`/bills/${bill}`, "/bills", "/archive", "/dashboard", "/handovers", "/reports"], message: "Payment reversed." });
}

export async function setBillRoute(_prev: ActionState, fd: FormData): Promise<ActionState> {
  await requireOwner();
  const bill = String(fd.get("bill") ?? ""), route = String(fd.get("route") ?? "");
  if (!isUuid(bill) || (route && !isUuid(route))) return fail(RELOAD);
  return callRpc("set_bill_route", { p_bill_id: bill, p_route_id: route || null },
    { revalidate: [`/bills/${bill}`, "/bills", "/routes", "/dashboard", "/assignments"], message: "Bill route updated." });
}
