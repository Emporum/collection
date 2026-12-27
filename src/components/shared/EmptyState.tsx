import { cn } from "@/lib/utils";

/** Plain empty-state: write the copy per screen. No illustration, as in EduTrack. */
export function EmptyState({ title, description, action, className }: { title: string; description?: string; action?: React.ReactNode; className?: string }) {
  return (
    <div className={cn("flex flex-col items-start gap-3 py-8", className)}>
      <div className="space-y-1"><p className="text-sm font-medium text-foreground">{title}</p>{description && <p className="text-sm text-muted-foreground">{description}</p>}</div>
      {action}
    </div>
  );
}

/** An empty-state as a full-width table row, so the table keeps its header. */
export function EmptyRow({ cols, title, description, action }: { cols: number; title: string; description?: string; action?: React.ReactNode }) {
  return (<tr><td colSpan={cols} className="td"><EmptyState title={title} description={description} action={action} className="py-4" /></td></tr>);
}
