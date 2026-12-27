import { CREATOR_NAME, getEmporumUrl } from "@/lib/brand";
import { Wordmark } from "@/components/brand/Wordmark";

/**
 * Frame for the signed-out screens (log in, invitation, no access): obsidian ground, film grain, a faint halo behind the card.
 * It wraps the existing form unchanged; film grain and halo rings appear on these screens only, as in EduTrack.
 */
export function AuthFrame({ children }: { children: React.ReactNode }) {
  return (
    <div className="grain relative flex min-h-screen min-h-dvh flex-col items-center justify-center overflow-hidden bg-background px-4 py-10">
      <div aria-hidden="true" className="halo pointer-events-none absolute left-1/2 top-1/2 aspect-square w-[min(560px,140vw)] -translate-x-1/2 -translate-y-1/2" />
      <div className="relative z-10 w-full max-w-sm animate-rise">
        <p className="mb-8 flex justify-center text-sm text-foreground"><Wordmark credit={false} /></p>
        {children}
      </div>
      <p className="relative z-10 mt-10 text-xs text-muted-foreground">A collections product by{" "}
        <a href={getEmporumUrl()} target="_blank" rel="noopener noreferrer" aria-label={`${CREATOR_NAME} (opens in a new tab)`} className="rounded-sm font-semibold text-foreground underline decoration-muted-foreground/60 underline-offset-4 transition-colors hover:text-primary hover:decoration-accent focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring">{CREATOR_NAME}</a></p>
    </div>
  );
}
