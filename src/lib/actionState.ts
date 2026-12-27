import { friendlyError, loggableCode } from "./errors.ts";

// What every server action returns. Actions never throw to the framework: a thrown error from a form action replaces the whole
// page with the error boundary and loses what the person typed. `at` makes every result a new object so the UI reacts to it.
export type ActionState = { ok: true; message?: string; at: number } | { ok: false; error: string; at: number } | null;
export const succeed = (message?: string): ActionState => ({ ok: true, message, at: Date.now() });
export const fail = (error: string): ActionState => ({ ok: false, error, at: Date.now() });

export type RpcError = { message: string; code?: string | null };
export function failFrom(e: RpcError): ActionState {
  console.error("rpc_error", loggableCode(e.message, e.code));
  return fail(friendlyError(e.message, e.code));
}

export const UNCONFIRMED = "We could not confirm whether this was saved. Reload the page and check before trying again.";

// Redirects, notFound() and dynamic-rendering bail-outs are implemented as thrown errors and must reach the framework.
export function isControlFlow(e: unknown): boolean {
  const d = typeof e === "object" && e !== null && "digest" in e ? (e as { digest?: unknown }).digest : undefined;
  return typeof d === "string" && (d.startsWith("NEXT_REDIRECT") || d === "NEXT_NOT_FOUND" || d === "DYNAMIC_SERVER_USAGE" || d.startsWith("NEXT_HTTP_ERROR"));
}

export async function guard(fn: () => Promise<ActionState>): Promise<ActionState> {
  try { return await fn(); }
  catch (e) {
    if (isControlFlow(e)) throw e;
    console.error("action_exception", e instanceof Error ? e.name : typeof e);
    return fail(UNCONFIRMED);
  }
}
