import test from "node:test";
import assert from "node:assert/strict";
import { isoWeekdayFromDate, validRememberedRoute, weekdayLabel, WEEKDAYS } from "../src/lib/routes.ts";
import { todayIST } from "../src/lib/dates.ts";
import { buildAssignmentFilters } from "../src/lib/assignmentFilters.ts";

test("route weekday labels use ISO Monday=1 through Sunday=7", () => {
  assert.deepEqual(WEEKDAYS.map(x => x.value), [1, 2, 3, 4, 5, 6, 7]);
  assert.equal(weekdayLabel(1), "Monday");
  assert.equal(weekdayLabel(7), "Sunday");
  assert.equal(weekdayLabel(0), "Unknown day");
});

test("ISO weekday helper maps Sunday to 7", () => {
  assert.equal(isoWeekdayFromDate("2026-12-20"), 7);
  assert.equal(isoWeekdayFromDate("2026-12-21"), 1);
});

test("business timezone date determines weekday across UTC midnight", () => {
  const justBeforeKolkataMidnight = new Date("2026-12-20T18:29:00.000Z");
  const justAfterKolkataMidnight = new Date("2026-12-20T18:31:00.000Z");
  assert.equal(todayIST(justBeforeKolkataMidnight), "2026-12-20");
  assert.equal(todayIST(justAfterKolkataMidnight), "2026-12-21");
  assert.equal(isoWeekdayFromDate(todayIST(justBeforeKolkataMidnight)), 7);
  assert.equal(isoWeekdayFromDate(todayIST(justAfterKolkataMidnight)), 1);
});

test("remembered route is accepted only when it still exists and is active", () => {
  const routes = [{ id: "active", is_active: true }, { id: "inactive", is_active: false }];
  assert.equal(validRememberedRoute("active", routes), "active");
  assert.equal(validRememberedRoute("inactive", routes), "");
  assert.equal(validRememberedRoute("deleted", routes), "");
  assert.equal(validRememberedRoute(null, routes), "");
});

test("assignment filters map URL values to query filters and preserve route/search pager params", () => {
  assert.deepEqual(buildAssignmentFilters({ q: "INV_%20", route: "none", page: "3", apage: "2" }), {
    searchPattern: "%INV20%", route: { kind: "none" }, pagerParams: { q: "INV_%20", route: "none" },
  });
  const routeId = "a1000000-0000-0000-0000-000000000001";
  const f = buildAssignmentFilters({ q: "ABC", route: routeId, page: "4", apage: "7" });
  assert.deepEqual(f.route, { kind: "route", id: routeId });
  assert.deepEqual(f.pagerParams, { q: "ABC", route: routeId });
  assert.equal(buildAssignmentFilters({ route: "invalid" }).route.kind, "all");
});
