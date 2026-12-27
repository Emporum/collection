import { cn } from "@/lib/utils";

/**
 * Collection's mark, drawn in the same visual language as EduTrack's TrackMark (stacked rounded bars, ink + gold).
 * Here the bars read as a ledger being filled: two settled rows and one gold row that has just been collected.
 */
export function Mark({ className }: { className?: string }) {
  return (
    <svg viewBox="0 0 26 20" aria-hidden="true" focusable="false" className={cn("h-5 w-[26px] shrink-0", className)}>
      <rect x="0" y="0" width="26" height="4" rx="2" fill="currentColor" />
      <rect x="0" y="8" width="26" height="4" rx="2" fill="currentColor" />
      <rect x="0" y="16" width="17" height="4" rx="2" fill="hsl(var(--accent))" />
    </svg>
  );
}
