"use client";
import { useState, type ReactNode } from "react";
import ActionForm from "@/components/ActionForm";
import { fail, isControlFlow, type ActionState } from "@/lib/actionState";
import { clearKey, pendingKey } from "@/lib/idempotencyKey";
import { recordHandover } from "./actions";

const store = () => window.localStorage;
const RETRY = "We could not confirm whether this was saved. It is safe to press Record again: it will not be recorded twice.";

export default function HandoverForm({ scope, className, children }: { scope: string; className?: string; children: ReactNode }) {
  const [conflict, setConflict] = useState(false);
  async function submit(prev: ActionState, fd: FormData): Promise<ActionState> {
    fd.set("key", pendingKey(scope, store, () => crypto.randomUUID()));
    try {
      const r = await recordHandover(prev, fd);
      if (r?.ok) clearKey(scope, store);   // the next submission is a new handover
      setConflict(!!r && !r.ok && r.error.startsWith("An earlier attempt"));
      return r;
    } catch (e) {
      if (isControlFlow(e)) throw e;
      return fail(RETRY);   // connection lost: keep the key
    }
  }
  return <ActionForm action={submit} className={className}>{children}
    {conflict && <button type="button" className="btn-ghost sm:col-span-3" onClick={() => { clearKey(scope, store); setConflict(false); }}>I checked the records: record this as a new handover</button>}
  </ActionForm>;
}
