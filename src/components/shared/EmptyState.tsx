import Link from "next/link";
import { cn } from "@/lib/utils";

/** Every empty screen says why it is empty and offers one next step, so both are required. */
export function EmptyState({ title, description, action, className }: { title: string; description: string; action: React.ReactNode; className?: string }) {
  return (
    <div className={cn("flex flex-col items-start gap-4 py-8 text-left", className)}>
      <div className="space-y-1"><p className="text-base font-semibold text-foreground">{title}</p><p className="max-w-prose text-sm text-muted-foreground">{description}</p></div>
      {action}
    </div>
  );
}

export function EmptyAction({ href, children }: { href: string; children: React.ReactNode }) {
  return <Link className="btn-ghost" href={href} prefetch={false}>{children}</Link>;
}

/** A failed query is not an empty list. An empty href reloads the current URL, filters included. */
export function LoadFailed({ what, className }: { what: string; className?: string }) {
  return <EmptyState className={className} title={`Could not load ${what}`} description="This does not mean there is nothing here." action={<a className="btn-ghost" href="">Try again</a>} />;
}

/** An empty state as a full-width table row, so the table keeps its header. */
export function EmptyRow({ cols, ...props }: { cols: number } & React.ComponentProps<typeof EmptyState>) {
  return (<tr><td colSpan={cols} className="td"><EmptyState {...props} className="py-4" /></td></tr>);
}
