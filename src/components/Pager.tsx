import Link from "next/link";
import { ChevronLeft, ChevronRight } from "lucide-react";
// `pageParam` is the query-string key that carries THIS list's page number. A screen with two paged lists must give them different keys,
// otherwise the second pager overwrites the first one's page (the Assignments history pager used to move the wrong list).
export default function Pager({ base, params, page, total, size, pageParam = "page" }: { base: string; params: Record<string, string | undefined>; page: number; total: number; size: number; pageParam?: string }) {
  const pages = Math.max(Math.ceil(total / size), 1);
  const href = (p: number) => { const u = new URLSearchParams(); Object.entries(params).forEach(([k, v]) => v && k !== pageParam && u.set(k, v)); u.set(pageParam, String(p)); return `${base}?${u}`; };
  const off = "btn-ghost pointer-events-none opacity-50";
  return (<nav aria-label="Pagination" className="flex flex-wrap items-center justify-between gap-3 text-sm">
    <span className="tabular-nums text-muted-foreground">Page {page} of {pages} · {total} records</span>
    <span className="flex items-center gap-2">
      {page > 1 ? <Link className="btn-ghost" href={href(page - 1)} scroll={false} prefetch={false}><ChevronLeft className="h-4 w-4" aria-hidden="true" />Previous</Link> : <span className={off} aria-disabled="true"><ChevronLeft className="h-4 w-4" aria-hidden="true" />Previous</span>}
      {page < pages ? <Link className="btn-ghost" href={href(page + 1)} scroll={false} prefetch={false}>Next<ChevronRight className="h-4 w-4" aria-hidden="true" /></Link> : <span className={off} aria-disabled="true">Next<ChevronRight className="h-4 w-4" aria-hidden="true" /></span>}
    </span></nav>);
}
