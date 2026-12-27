"use server";
import { revalidatePath } from "next/cache";
import { requireOwner } from "@/lib/auth";
import { supabaseServer } from "@/lib/supabase";
import { parseRupees, toDecimalString } from "@/lib/money";
import { collectionInput, firstIssue } from "@/lib/validate";
import { failFrom, isControlFlow, UNCONFIRMED } from "@/lib/actionState";

export type CollectionResult = { ok: true; duplicate: boolean; count: number } | { ok: false; error: string };

// Called from a client form with an object (untrusted): validated, every failure returned, never thrown.
export async function recordCollection(input: unknown): Promise<CollectionResult> {
  await requireOwner();
  try {
    const p = collectionInput.safeParse(input);
    if (!p.success) return { ok: false, error: firstIssue(p.error) };
    const items: { bill_id: string; amount: string }[] = [];
    for (const i of p.data.items) {
      if (!i.amount.trim()) continue;                       // blank rows are skipped, never auto-filled
      const paise = parseRupees(i.amount);
      if (!paise || paise <= 0) return { ok: false, error: "Amounts must be positive numbers with at most 2 decimals." };
      items.push({ bill_id: i.billId, amount: toDecimalString(paise) });
    }
    if (!items.length) return { ok: false, error: "Enter at least one amount." };
    const { data, error } = await supabaseServer().rpc("record_collection", { p_items: items, p_date: p.data.date || null, p_method: p.data.method,
      p_reported_by: p.data.reportedBy || null, p_assignment: null, p_txn_ref: null, p_notes: null, p_idempotency_key: p.data.key });
    if (error) { const f = failFrom(error); return { ok: false, error: f && !f.ok ? f.error : UNCONFIRMED }; }
    const r = data as { result?: string; count?: number } | null;
    if (!r || (r.result !== "recorded" && r.result !== "duplicate")) return { ok: false, error: UNCONFIRMED };
    for (const path of ["/collections", "/bills", "/archive", "/dashboard", "/handovers", "/reports"]) revalidatePath(path);
    return { ok: true, duplicate: r.result === "duplicate", count: Number(r.count ?? items.length) };
  } catch (e) {
    if (isControlFlow(e)) throw e;
    console.error("action_exception", e instanceof Error ? e.name : typeof e);
    return { ok: false, error: UNCONFIRMED };
  }
}
