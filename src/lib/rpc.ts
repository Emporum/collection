import "server-only";
import { revalidatePath } from "next/cache";
import { supabaseServer } from "@/lib/supabase";
import { guard, failFrom, succeed, type ActionState } from "./actionState";

export const refresh = (...paths: string[]) => { for (const p of paths) revalidatePath(p); };

// Calls one database function and converts the outcome into an ActionState. The database is the authority on every rule; this only
// reports its answer. Revalidation happens only after the database accepted the change.
export function callRpc(name: string, args: Record<string, unknown>, opts: { revalidate?: string[]; message?: string } = {}): Promise<ActionState> {
  return guard(async () => {
    const { error } = await supabaseServer().rpc(name, args);
    if (error) return failFrom(error);
    refresh(...(opts.revalidate ?? []));
    return succeed(opts.message);
  });
}
