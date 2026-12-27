"use server";
import { revalidatePath } from "next/cache";
import { requireSalesperson } from "@/lib/auth";
import { supabaseServer } from "@/lib/supabase";
import { callRpc } from "@/lib/rpc";
import { parseRupees, toDecimalString } from "@/lib/money";
import { fail, failFrom, isControlFlow, UNCONFIRMED, type ActionState } from "@/lib/actionState";
import { firstIssue, isUuid, submitInput } from "@/lib/validate";

export type SubmitResult = { ok: true; duplicate: boolean; status: string; amount: string } | { ok: false; error: string };

// ONE bill per submission. The salesperson identity and business are derived by the database from the session; nothing here sends them.
// Called from a client form with an object (untrusted): validated, every failure returned, never thrown.
export async function submitCollection(input: unknown): Promise<SubmitResult> {
  await requireSalesperson();
  try {
    const v = submitInput.safeParse(input);
    if (!v.success) return { ok: false, error: firstIssue(v.error) };
    const p = parseRupees(v.data.amount);
    if (p === null || p <= 0) return { ok: false, error: "Enter an amount greater than zero with at most 2 decimals." };
    const { data, error } = await supabaseServer().rpc("submit_collection", { p_bill: v.data.billId, p_amount: toDecimalString(p), p_method: v.data.method,
      p_date: v.data.date || null, p_txn_ref: v.data.ref || null, p_notes: v.data.notes || null, p_idempotency_key: v.data.key });
    if (error) { const f = failFrom(error); return { ok: false, error: f && !f.ok ? f.error : UNCONFIRMED }; }
    const r = data as { result?: string; status?: string; amount?: string | number } | null;
    if (!r || (r.result !== "created" && r.result !== "duplicate")) return { ok: false, error: UNCONFIRMED };
    revalidatePath("/my"); revalidatePath("/my/history");
    return { ok: true, duplicate: r.result === "duplicate", status: String(r.status ?? "pending"), amount: String(r.amount ?? "") };
  } catch (e) {
    if (isControlFlow(e)) throw e;
    console.error("action_exception", e instanceof Error ? e.name : typeof e);
    return { ok: false, error: UNCONFIRMED };
  }
}
export async function requestReturn(_prev: ActionState, fd: FormData): Promise<ActionState> {
  await requireSalesperson();
  const bill = String(fd.get("bill") ?? ""); if (!isUuid(bill)) return fail("Reload the page and try again.");
  return callRpc("request_return", { p_bill: bill, p_reason: String(fd.get("reason") ?? "") }, { revalidate: ["/my"], message: "Return request sent to the owner." });
}
export async function requestCorrection(_prev: ActionState, fd: FormData): Promise<ActionState> {
  await requireSalesperson();
  const id = String(fd.get("id") ?? ""); if (!isUuid(id)) return fail("Reload the page and try again.");
  const raw = String(fd.get("amount") ?? "").trim(); let amount: string | null = null;
  if (raw) { const p = parseRupees(raw); if (p === null || p <= 0) return fail("Enter a valid amount with at most 2 decimals."); amount = toDecimalString(p); }
  const opt = (k: string) => String(fd.get(k) ?? "") || null;
  return callRpc("request_correction", { p_submission: id, p_amount: amount, p_method: opt("method"), p_date: opt("date"), p_txn_ref: opt("ref"), p_notes: opt("notes"), p_reason: String(fd.get("reason") ?? "") },
    { revalidate: ["/my/history", "/my"], message: "Correction request sent to the owner." });
}
