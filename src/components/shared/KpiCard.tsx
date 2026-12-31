import Link from "next/link";
import { cn } from "@/lib/utils";

type Tone = "default" | "warning" | "destructive" | "success";
const TONE: Record<Tone, string> = { default: "text-foreground", warning: "text-warning", destructive: "text-destructive", success: "text-success" };

/** A key number. With `href` the whole card is a link and EduTrack's gold rule draws in along the top edge on hover/focus. */
// Only a figure that needs action is tinted; a zero count steps back so the eye skips it.
const SURFACE: Partial<Record<Tone, string>> = { warning: "border-warning/40 bg-warning/10", destructive: "border-destructive/40 bg-destructive/10" };

export function KpiCard({ label, value, href, tone = "default", hint, lead = false, className }: { label: string; value: string; href?: string; tone?: Tone; hint?: string; lead?: boolean; className?: string }) {
  const quiet = value === "0";
  const body = (
    <>
      <p className="text-xs font-medium text-muted-foreground">{label}</p>
      <p className={cn("mt-2 font-display font-semibold tabular-nums", lead ? "text-3xl sm:text-4xl" : "text-2xl", quiet ? "text-muted-foreground" : TONE[tone])}>{value}</p>
      {hint && <p className="mt-1 text-xs text-muted-foreground">{hint}</p>}
    </>
  );
  const base = cn("card group relative block overflow-hidden rule-hover", SURFACE[tone], quiet && "bg-transparent", className);
  return href
    ? <Link href={href} className={cn(base, "hover:border-accent/60 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring")}>{body}</Link>
    : <div className={base}>{body}</div>;
}

/** A row of key numbers in a ruled strip (EduTrack's StatStrip), for compact summaries. */
export function StatStrip({ stats }: { stats: { label: string; value: string; tone?: Tone }[] }) {
  return (
    <dl className="flex flex-wrap gap-x-8 gap-y-3 border-y border-border py-4">
      {stats.map(s => (<div key={s.label}><dd className={cn("font-display text-2xl font-semibold tabular-nums", TONE[s.tone ?? "default"])}>{s.value}</dd><dt className="text-sm text-muted-foreground">{s.label}</dt></div>))}
    </dl>
  );
}
