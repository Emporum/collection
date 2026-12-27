"use server";
import { requireOwner } from "@/lib/auth";
import { callRpc } from "@/lib/rpc";
import { fail, type ActionState } from "@/lib/actionState";
import { isUuid } from "@/lib/validate";

const PATHS = ["/verification", "/bills", "/archive", "/dashboard", "/assignments", "/handovers", "/reports"];
const id = (fd: FormData) => String(fd.get("id") ?? "");
const RELOAD = "Reload the page and try again.";
const note = (fd: FormData) => String(fd.get("note") ?? "").trim() || null;

export async function verifySubmission(_prev: ActionState, fd: FormData): Promise<ActionState> {
  await requireOwner(); if (!isUuid(id(fd))) return fail(RELOAD);
  return callRpc("verify_submission", { p_submission: id(fd) }, { revalidate: PATHS, message: "Collection verified and added to the ledger." });
}
export async function rejectSubmission(_prev: ActionState, fd: FormData): Promise<ActionState> {
  await requireOwner(); if (!isUuid(id(fd))) return fail(RELOAD);
  return callRpc("reject_submission", { p_submission: id(fd), p_reason: String(fd.get("reason") ?? "") }, { revalidate: PATHS, message: "Collection rejected." });
}
export async function decideCorrection(_prev: ActionState, fd: FormData): Promise<ActionState> {
  await requireOwner(); if (!isUuid(id(fd))) return fail(RELOAD);
  const approve = fd.get("decision") === "approve";
  return callRpc("decide_correction", { p_request: id(fd), p_approve: approve, p_note: note(fd) }, { revalidate: PATHS, message: approve ? "Correction approved." : "Correction rejected." });
}
export async function decideReturn(_prev: ActionState, fd: FormData): Promise<ActionState> {
  await requireOwner(); if (!isUuid(id(fd))) return fail(RELOAD);
  const approve = fd.get("decision") === "approve";
  return callRpc("decide_return", { p_request: id(fd), p_approve: approve, p_note: note(fd) }, { revalidate: PATHS, message: approve ? "Return approved; the bill is released." : "Return rejected; collection resumes." });
}
