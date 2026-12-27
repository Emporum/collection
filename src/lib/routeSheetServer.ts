import "server-only";
import { supabaseServer } from "@/lib/supabase";
import { isIsoDate, isUuid } from "@/lib/validate";
import { cursorArgs, loadCompleteSheet, parsePage, CHUNK_SIZE, PAGE_SIZE, type Cursor } from "@/lib/routeSheet";

import { printError, printSheet } from "@/lib/printSheet";
import { todayIST } from "@/lib/dates";
import { weekdayLabel } from "@/lib/routes";

type Params = { after_date?: string; after_number?: string; after_id?: string };
// A cursor from the URL is untrusted. It only chooses a starting point; the database decides what the caller may see.
export function readCursor(q: Params): Cursor | null {
  const { after_date: date, after_number: number, after_id: id } = q;
  return date && isIsoDate(date) && number && number.length <= 100 && id && isUuid(id) ? { date, number, id } : null;
}
export function sheetFetcher(fn: "owner_route_sheet_page" | "sp_route_sheet_page", routeId: string | null) {
  const sb = supabaseServer();
  const call = async (after: Cursor | null, totals: boolean, limit: number) => {
    const { data, error } = await sb.rpc(fn, { p_route_id: routeId, ...cursorArgs(after), p_limit: limit, p_totals: totals });
    return error ? null : parsePage(data);
  };
  return {
    screen: (after: Cursor | null) => call(after, true, PAGE_SIZE),
    chunk: (after: Cursor | null, totals: boolean) => call(after, totals, totals ? 1 : CHUNK_SIZE),
  };
}

export async function printResponse(fn: "owner_route_sheet_page" | "sp_route_sheet_page", id: string): Promise<Response> {
  const owner = fn === "owner_route_sheet_page", isNone = owner && id === "none";
  if (!isNone && !isUuid(id)) return new Response("Not found", { status: 404 });
  const back = `${owner ? "/routes" : "/my/routes"}/${id}`;
  const html = (body: string, status = 200) => new Response(body, { status, headers: { "Content-Type": "text/html; charset=utf-8", "Cache-Control": "private, no-store" } });
  const { data: route, error } = isNone ? { data: null, error: null } : await supabaseServer().from("routes").select("name,visit_weekday").eq("id", id).maybeSingle();
  if (error) return html(printError(back), 503);
  if (!isNone && !route) return new Response("Not found", { status: 404 });
  const all = await loadCompleteSheet(sheetFetcher(fn, isNone ? null : id).chunk);
  if (!all) return html(printError(back), 503);
  return html(printSheet({ title: route?.name ?? "No route", subtitle: route ? `Weekly visit: ${weekdayLabel(route.visit_weekday)}` : "Bills not yet assigned to a route",
    back, owner, today: todayIST(), generated: new Date().toLocaleString("en-IN", { timeZone: "Asia/Kolkata" }), ...all }));
}
