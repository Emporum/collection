import "server-only";
import { loggableCode } from "@/lib/errors";
import { supabaseServer } from "@/lib/supabase";
import { isIsoDate, isUuid } from "@/lib/validate";
import { cursorArgs, loadCompleteSheet, parsePage, PAGE_SIZE, type Cursor } from "@/lib/routeSheet";

import { printError, printSheet } from "@/lib/printSheet";
import { todayIST } from "@/lib/dates";
import { weekdayLabel } from "@/lib/routes";

type Params = { after_date?: string; after_number?: string; after_id?: string };
// A cursor from the URL is untrusted. It only chooses a starting point; the database decides what the caller may see.
export function readCursor(q: Params): Cursor | null {
  const { after_date: date, after_number: number, after_id: id } = q;
  return date && isIsoDate(date) && number && number.length <= 100 && id && isUuid(id) ? { date, number, id } : null;
}
type Fn = "owner_route_sheet_page" | "sp_route_sheet_page";
// Only the error code is logged: messages can contain row data.
export function sheetFetcher(fn: Fn, routeId: string | null) {
  const sb = supabaseServer();
  const call = async (name: string, args: Record<string, unknown>) => {
    const { data, error } = await sb.rpc(name, { p_route_id: routeId, ...args });
    if (error) { console.error("route_sheet_error", name, loggableCode(error.message, error.code)); return null; }
    const page = parsePage(data);
    if (!page) console.error("route_sheet_error", name, "BAD_RESPONSE");
    return page;
  };
  return {
    screen: (after: Cursor | null) => call(fn, { ...cursorArgs(after), p_limit: PAGE_SIZE, p_totals: true }),
    all: () => call(fn.replace(/_page$/, "_all"), {}),
  };
}

export async function printResponse(fn: "owner_route_sheet_page" | "sp_route_sheet_page", id: string): Promise<Response> {
  const owner = fn === "owner_route_sheet_page", isNone = owner && id === "none";
  if (!isNone && !isUuid(id)) return new Response("Not found", { status: 404 });
  const back = `${owner ? "/routes" : "/my/routes"}/${id}`;
  const html = (body: string, status = 200) => new Response(body, { status, headers: { "Content-Type": "text/html; charset=utf-8", "Cache-Control": "private, no-store" } });
  const { data: route, error } = isNone ? { data: null, error: null } : await supabaseServer().from("routes").select("name,visit_weekday").eq("id", id).maybeSingle();
  if (error) { console.error("route_sheet_error", "routes", loggableCode(error.message, error.code)); return html(printError(back), 503); }
  if (!isNone && !route) return new Response("Not found", { status: 404 });
  const all = await loadCompleteSheet(sheetFetcher(fn, isNone ? null : id).all);
  if (!all) { console.error("print_incomplete"); return html(printError(back), 503); }
  return html(printSheet({ title: route?.name ?? "No route", subtitle: route ? `Weekly visit: ${weekdayLabel(route.visit_weekday)}` : "Bills not yet assigned to a route",
    back, owner, today: todayIST(), generated: new Date().toLocaleString("en-IN", { timeZone: "Asia/Kolkata" }), ...all }));
}
