"use server";
import { requireOwner } from "@/lib/auth";
import { callRpc, refresh } from "@/lib/rpc";
import { supabaseServer } from "@/lib/supabase";
import { fail, failFrom, guard, succeed, UNCONFIRMED, type ActionState } from "@/lib/actionState";
import { parseRupees, toDecimalString } from "@/lib/money";
import { isIsoDate, isUuid } from "@/lib/validate";

const RELOAD = "Reload the page and try again.";
const PATHS = ["/handovers", "/dashboard", "/reports"];
// Strict: an amount with more than 2 decimals is an error, never silently rounded. Blank means zero.
function amount(v: FormDataEntryValue | null): string | null { const p = parseRupees(String(v ?? "").trim() || "0"); return p === null || p < 0 ? null : toDecimalString(p); }
const opt = (fd: FormData, k: string) => String(fd.get(k) ?? "") || null;
const BAD_AMOUNT = "Amounts must be valid, non-negative numbers with at most 2 decimals.";

export async function recordHandover(_prev: ActionState, fd: FormData): Promise<ActionState> {
  await requireOwner();
  const mode = String(fd.get("mode") ?? "");
  if (mode !== "assignment" && mode !== "period") return fail("Choose a handover type.");
  const assignment = opt(fd, "assignment"), salesperson = opt(fd, "salesperson");
  if (mode === "assignment" && !isUuid(assignment)) return fail("Choose an assignment, then press Show expected.");
  if (mode === "period" && !isUuid(salesperson)) return fail("Choose a salesperson, then press Show expected.");
  for (const k of ["from", "to", "date"]) { const v = opt(fd, k); if (v && !isIsoDate(v)) return fail("Enter valid dates."); }
  const cash = amount(fd.get("cash")), digital = amount(fd.get("digital"));
  if (cash === null || digital === null) return fail(BAD_AMOUNT);
  const draft = !!fd.get("draft");
  const key = String(fd.get("key") ?? "");
  if (!isUuid(key)) return fail(RELOAD);
  const args = { p_key: key, p_mode: mode, p_assignment: mode === "assignment" ? assignment : null, p_salesperson: mode === "period" ? salesperson : null,
    p_from: opt(fd, "from"), p_to: opt(fd, "to"), p_date: opt(fd, "date"), p_reported_cash: cash, p_reported_digital: digital, p_notes: opt(fd, "notes"), p_status: draft ? "draft" : "submitted" };
  return guard(async () => {
    const { data, error } = await supabaseServer().rpc("record_handover_once", args);
    if (error) return failFrom(error);
    refresh(...PATHS);
    const result = (data as { result?: string } | null)?.result;
    if (result === "duplicate") return succeed("This handover was already recorded. No second record was created.");
    return result === "created" ? succeed(draft ? "Draft saved." : "Handover recorded.") : fail(UNCONFIRMED);
  });
}
export async function submitHandover(_prev: ActionState, fd: FormData): Promise<ActionState> {
  await requireOwner();
  const id = String(fd.get("id") ?? ""); if (!isUuid(id)) return fail(RELOAD);
  return callRpc("submit_handover", { p_handover: id }, { revalidate: PATHS, message: "Handover submitted." });
}
export async function confirmHandover(_prev: ActionState, fd: FormData): Promise<ActionState> {
  await requireOwner();
  const id = String(fd.get("id") ?? ""); if (!isUuid(id)) return fail(RELOAD);
  const useReported = fd.get("mode") === "reported";
  let cash: string | null = null, digital: string | null = null;
  if (!useReported) {
    cash = amount(fd.get("cash")); digital = amount(fd.get("digital"));
    if (cash === null || digital === null) return fail(BAD_AMOUNT);
  }
  return callRpc("confirm_handover", { p_handover: id, p_use_reported: useReported, p_cash: cash, p_digital: digital, p_reason: opt(fd, "reason") },
    { revalidate: PATHS, message: "Handover confirmed." });
}
export async function resolveHandover(_prev: ActionState, fd: FormData): Promise<ActionState> {
  await requireOwner();
  const id = String(fd.get("id") ?? ""); if (!isUuid(id)) return fail(RELOAD);
  return callRpc("resolve_handover", { p_handover: id, p_note: String(fd.get("note") ?? "") }, { revalidate: PATHS, message: "Discrepancy resolved." });
}
export async function resolveReconciliation(_prev: ActionState, fd: FormData): Promise<ActionState> {
  await requireOwner();
  const id = String(fd.get("id") ?? ""); if (!isUuid(id)) return fail(RELOAD);
  return callRpc("resolve_reconciliation", { p_item: id, p_note: String(fd.get("note") ?? "") }, { revalidate: PATHS, message: "Reconciliation item resolved." });
}
