export type ItemState = "active" | "pending_return" | "closed" | "released";
export type ReleaseReason = "paid" | "returned" | "reassigned" | "deactivated";
export type Event = "request_return" | "reject_return" | "approve_return" | "reassign" | "deactivate" | "verified_full_payment";
// Allowed lifecycle transitions (mirrors the database). Returns null when the transition is not allowed.
export function transition(state: ItemState, ev: Event): { state: ItemState; reason?: ReleaseReason } | null {
  if (state === "closed" || state === "released") return null;
  switch (ev) {
    case "request_return": return state === "active" ? { state: "pending_return" } : null;
    case "reject_return": return state === "pending_return" ? { state: "active" } : null;
    case "approve_return": return state === "pending_return" ? { state: "released", reason: "returned" } : null;
    case "reassign": return { state: "released", reason: "reassigned" };
    case "deactivate": return { state: "released", reason: "deactivated" };
    case "verified_full_payment": return { state: "closed", reason: "paid" };
  }
}
export const canCollect = (s: ItemState) => s === "active";
