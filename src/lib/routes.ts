export const WEEKDAYS = [
  { value: 1, label: "Monday" }, { value: 2, label: "Tuesday" }, { value: 3, label: "Wednesday" },
  { value: 4, label: "Thursday" }, { value: 5, label: "Friday" }, { value: 6, label: "Saturday" }, { value: 7, label: "Sunday" },
] as const;
export function weekdayLabel(day: number | null | undefined): string {
  return WEEKDAYS.find(x => x.value === day)?.label ?? "Unknown day";
}
/** Maps an ISO calendar date to ISO weekday numbering; UTC parsing avoids the server's local timezone. */
export function isoWeekdayFromDate(isoDate: string): number {
  const date = new Date(`${isoDate}T12:00:00Z`);
  const day = date.getUTCDay();
  return day === 0 ? 7 : day;
}
export function validRememberedRoute(value: string | null, routes: readonly { id: string; is_active: boolean }[]): string {
  return value && routes.some(r => r.id === value && r.is_active) ? value : "";
}
