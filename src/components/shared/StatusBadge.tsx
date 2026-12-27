import { AlertTriangle, Ban, CheckCircle2, CircleDashed, CircleDot, Clock, FileEdit, Lock, PauseCircle, PieChart, Send, ShieldAlert, ShieldCheck, Undo2, XCircle, type LucideIcon } from "lucide-react";
import { cn } from "@/lib/utils";

type Tone = "success" | "warning" | "destructive" | "neutral";
const TONE: Record<Tone, string> = {
  success: "border-success/30 bg-success/15 text-success",
  warning: "border-warning/30 bg-warning/15 text-warning",
  destructive: "border-destructive/30 bg-destructive/15 text-destructive",
  neutral: "border-border bg-secondary text-secondary-foreground",
};

// Status is never colour alone: every status has its own icon and a text label.
const META: Record<string, { label: string; icon: LucideIcon; tone: Tone }> = {
  paid:                 { label: "Paid",                 icon: CheckCircle2, tone: "success" },
  partial:              { label: "Partially paid",       icon: PieChart,     tone: "warning" },
  unpaid:               { label: "Unpaid",               icon: CircleDashed, tone: "neutral" },
  pending_verification: { label: "Pending verification", icon: Clock,        tone: "warning" },
  verified:             { label: "Verified",             icon: ShieldCheck,  tone: "success" },
  unverified:           { label: "Unverified",           icon: ShieldAlert,  tone: "warning" },
  pending:              { label: "Pending",              icon: Clock,        tone: "warning" },
  rejected:             { label: "Rejected",             icon: XCircle,      tone: "destructive" },
  draft:                { label: "Draft",                icon: FileEdit,     tone: "neutral" },
  submitted:            { label: "Submitted",            icon: Send,         tone: "warning" },
  resolved:             { label: "Resolved",             icon: CheckCircle2, tone: "success" },
  approved:             { label: "Approved",             icon: CheckCircle2, tone: "success" },
  cancelled:            { label: "Cancelled",            icon: Ban,          tone: "neutral" },
  open:                 { label: "Open",                 icon: CircleDot,    tone: "warning" },
  closed:               { label: "Closed",               icon: Lock,         tone: "neutral" },
  confirmed:            { label: "Confirmed",            icon: CheckCircle2, tone: "success" },
  disputed:             { label: "Disputed",             icon: AlertTriangle, tone: "destructive" },
  released:             { label: "Released",             icon: Undo2,        tone: "neutral" },
  returned:             { label: "Returned",             icon: Undo2,        tone: "neutral" },
  active:               { label: "Active",               icon: CircleDot,    tone: "success" },
  inactive:             { label: "Inactive",             icon: PauseCircle,  tone: "neutral" },
};

const human = (s: string) => s.replace(/_/g, " ").replace(/^./, c => c.toUpperCase());

/** A pill with an icon and a label. `label` overrides the default wording (e.g. "Partly paid (verified)"). */
export function StatusBadge({ status, label, className }: { status: string; label?: string; className?: string }) {
  const m = META[status] ?? { label: human(status), icon: CircleDot, tone: "neutral" as Tone };
  const Icon = m.icon;
  return (
    <span className={cn("inline-flex items-center gap-1 whitespace-nowrap rounded-full border px-2.5 py-0.5 text-xs font-semibold", TONE[m.tone], className)}>
      <Icon className="h-3 w-3 shrink-0" aria-hidden="true" />{label ?? m.label}
    </span>
  );
}
