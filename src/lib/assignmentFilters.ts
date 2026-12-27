import { isUuid } from "./validate";

export type AssignmentSearchParams = { q?: string; route?: string; page?: string; apage?: string };
export function buildAssignmentFilters(params: AssignmentSearchParams) {
  const q = (params.q ?? "").replace(/[%_]/g, "");
  const route = params.route === "none" ? { kind: "none" as const } : params.route && isUuid(params.route)
    ? { kind: "route" as const, id: params.route } : { kind: "all" as const };
  return { searchPattern: q ? `%${q}%` : null, route, pagerParams: { q: params.q, route: params.route } };
}
