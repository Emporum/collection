import { isUuid } from "./validate.ts";
import { likePattern } from "./search.ts";

export type AssignmentSearchParams = { q?: string; route?: string; page?: string; apage?: string };
export function buildAssignmentFilters(params: AssignmentSearchParams) {
  const route = params.route === "none" ? { kind: "none" as const } : params.route && isUuid(params.route)
    ? { kind: "route" as const, id: params.route } : { kind: "all" as const };
  return { searchPattern: likePattern(params.q), route, pagerParams: { q: params.q, route: params.route } };
}
