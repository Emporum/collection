"use server";
import { requireOwner } from "@/lib/auth";
import { callRpc } from "@/lib/rpc";
import { fail, type ActionState } from "@/lib/actionState";
import { isUuid } from "@/lib/validate";

const val = (fd: FormData, key: string) => String(fd.get(key) ?? "").trim();
const day = (fd: FormData) => Number(val(fd, "weekday"));
export async function createRoute(_prev: ActionState, fd: FormData): Promise<ActionState> {
  await requireOwner();
  const name = val(fd, "name"), weekday = day(fd);
  if (!name || name.length > 80) return fail("Enter a route name (up to 80 characters).");
  if (!Number.isInteger(weekday) || weekday < 1 || weekday > 7) return fail("Choose a valid weekday.");
  return callRpc("create_route", { p_name: name, p_weekday: weekday }, { revalidate: ["/routes", "/dashboard", "/assignments"], message: "Route created." });
}
export async function updateRoute(_prev: ActionState, fd: FormData): Promise<ActionState> {
  await requireOwner();
  const id = val(fd, "id"), name = val(fd, "name"), weekday = day(fd), activeText = val(fd, "active");
  const active = activeText === "true";
  if (!isUuid(id)) return fail("Reload the page and try again.");
  if (!name || name.length > 80) return fail("Enter a route name (up to 80 characters).");
  if (!Number.isInteger(weekday) || weekday < 1 || weekday > 7) return fail("Choose a valid weekday.");
  if (activeText !== "true" && activeText !== "false") return fail("Choose whether the route is active.");
  return callRpc("update_route", { p_id: id, p_name: name, p_weekday: weekday, p_is_active: active }, { revalidate: ["/routes", "/dashboard", "/assignments"], message: "Route updated." });
}
export async function deleteRoute(_prev: ActionState, fd: FormData): Promise<ActionState> {
  await requireOwner();
  const id = val(fd, "id");
  if (!isUuid(id)) return fail("Reload the page and try again.");
  return callRpc("delete_route", { p_id: id }, { revalidate: ["/routes", "/dashboard"], message: "Route deleted." });
}
