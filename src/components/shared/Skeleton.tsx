import { cn } from "@/lib/utils";

const Bar = ({ className }: { className: string }) => <div className={cn("rounded-md bg-secondary", className)} />;

export const shapeFor = (href: string) => href === "/dashboard" ? "dashboard" as const : href === "/handovers" || href.startsWith("/my") ? "cards" as const : "table" as const;

/** Placeholder shaped like the screen that is coming. No table or list elements, so it is never read as data. */
export function PageSkeleton({ shape }: { shape: "dashboard" | "table" | "cards" }) {
  return (
    <div role="status" aria-busy="true">
      <span className="sr-only">Loading</span>
      <div aria-hidden="true" className="animate-pulse space-y-8">
        <div className="space-y-3"><Bar className="h-8 w-48" /><Bar className="h-4 w-full max-w-md" /></div>
        {shape === "dashboard" && <div className="grid grid-cols-2 gap-3 lg:grid-cols-3 xl:grid-cols-5">
          {[0, 1, 2, 3].map(i => <div key={i} className={cn("card space-y-4", i === 0 && "col-span-2 lg:col-span-3 xl:col-span-2", i === 3 && "col-span-2 lg:col-span-1")}><Bar className="h-3 w-24" /><Bar className="h-8 w-32 max-w-full" /></div>)}</div>}
        {shape === "table" && <div className="card divide-y divide-border p-0">
          {[0, 1, 2, 3, 4, 5].map(i => <div key={i} className="flex items-center justify-between gap-4 p-4"><Bar className="h-4 w-24" /><Bar className="hidden h-4 w-32 sm:block" /><Bar className="h-4 w-20" /></div>)}</div>}
        {shape === "cards" && <div className="grid gap-3 md:grid-cols-2">
          {[0, 1, 2, 3].map(i => <div key={i} className="card space-y-4"><Bar className="h-5 w-28" /><Bar className="h-8 w-36" /><Bar className="h-10 w-full" /></div>)}</div>}
      </div>
    </div>
  );
}
