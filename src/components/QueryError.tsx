import { AlertTriangle } from "lucide-react";
type E = { message: string; code?: string | null } | null | undefined;

// A failed query must never look like "no data": an empty table or a ₹0 total would be read as a fact. Pages render this banner
// whenever any of their queries failed, and the figures built from those queries are shown as unavailable.
export default function QueryError({ errors, what = "some of the data on this page" }: { errors: E[]; what?: string }) {
  const failed = errors.filter((e): e is NonNullable<E> => !!e);
  if (!failed.length) return null;
  console.error("query_error", failed.map(e => e.code ?? "UNKNOWN").join(","));
  return (<p role="alert" className="flex items-start gap-2 rounded-xl border border-destructive/30 bg-destructive/10 p-3 text-sm text-destructive">
    <AlertTriangle className="mt-0.5 h-4 w-4 shrink-0" aria-hidden="true" />
    <span>We could not load {what}, so what you see may be incomplete. Reload the page; if this keeps happening, contact support.</span></p>);
}
export const anyError = (errors: E[]) => errors.some(Boolean);
