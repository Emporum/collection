import { Skeleton } from "@/components/ui/skeleton";

// Only PageSkeleton animates (one animate-pulse on its wrapper). The smaller pieces below are plain, static building blocks; nesting a second
// pulse inside would multiply the opacity animation, so wrap them in an `animate-pulse` element if you ever use one on its own.

export function StatStripSkeleton({ n = 4 }: { n?: number }) {
  return (<div className="flex flex-wrap gap-x-8 gap-y-3 border-y border-border py-4" aria-hidden="true">{Array.from({ length: n }).map((_, i) => (<div key={i} className="space-y-2"><Skeleton className="h-7 w-20" /><Skeleton className="h-3 w-24" /></div>))}</div>);
}
export function KpiGridSkeleton({ n = 8 }: { n?: number }) {
  return (<div className="grid grid-cols-2 gap-3 lg:grid-cols-4" aria-hidden="true">{Array.from({ length: n }).map((_, i) => (<div key={i} className="card space-y-3"><Skeleton className="h-3 w-24" /><Skeleton className="h-7 w-20" /></div>))}</div>);
}
export function TableSkeleton({ rows = 8, cols = 6 }: { rows?: number; cols?: number }) {
  return (
    <div className="card overflow-hidden p-0" aria-hidden="true">
      <div className="flex gap-4 border-b border-border bg-secondary/50 px-4 py-4">{Array.from({ length: cols }).map((_, i) => <Skeleton key={i} className="h-3 flex-1" />)}</div>
      {Array.from({ length: rows }).map((_, r) => (<div key={r} className="flex gap-4 border-b border-border px-4 py-4 last:border-0">{Array.from({ length: cols }).map((_, c) => <Skeleton key={c} className="h-4 flex-1" />)}</div>))}
    </div>
  );
}
/** Page-level skeleton used by every route's loading.tsx. The sidebar and top bar live in the layout, so only the content area shows this. */
export function PageSkeleton({ kpis = 0, filters = false, rows = 8, cols = 6, title = "Loading" }: { kpis?: number; filters?: boolean; rows?: number; cols?: number; title?: string }) {
  return (
    <div className="animate-pulse space-y-5" role="status" aria-live="polite" aria-busy="true">   {/* the one pulse for the whole page */}
      <span className="sr-only">{title}…</span>
      <div className="space-y-2" aria-hidden="true"><Skeleton className="h-7 w-48" /><Skeleton className="h-4 w-72 max-w-full" /></div>
      {kpis > 0 && <KpiGridSkeleton n={kpis} />}
      {filters && <div className="flex flex-wrap gap-2" aria-hidden="true"><Skeleton className="h-10 w-48" /><Skeleton className="h-10 w-36" /><Skeleton className="h-10 w-36" /></div>}
      {rows > 0 && <TableSkeleton rows={rows} cols={cols} />}
    </div>
  );
}
