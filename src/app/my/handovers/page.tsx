import { EmptyState, EmptyAction } from "@/components/shared/EmptyState";
import { supabaseServer } from "@/lib/supabase";
import { requireSalesperson } from "@/lib/auth";
import QueryError from "@/components/QueryError";
import { formatINR, fromDb } from "@/lib/money";
import { PageHeader } from "@/components/shared/PageHeader";
import { StatusBadge } from "@/components/shared/StatusBadge";
export const dynamic = "force-dynamic";
export default async function MyHandovers() {
  await requireSalesperson();
  const { data, error } = await supabaseServer().rpc("sp_my_handovers");
  const n = (v: any) => (v == null ? "awaiting owner" : formatINR(fromDb(v)));
  return (<div className="space-y-5"><PageHeader title="My handovers" description="The owner records and confirms handovers; you can see their status here. Cash and digital amounts are shown separately." /><QueryError errors={[error]} what="your handovers" />
    <ul className="space-y-3">{(data ?? []).map((h: any) => (<li key={h.id} className="card space-y-2 text-sm"><div className="flex flex-wrap items-center gap-x-4 gap-y-1"><b className="num">{h.handover_date}</b><span className="text-muted-foreground">{h.mode === "period" ? "Period" : "Assignment"}</span><StatusBadge status={h.status} /></div>
      <div><b>Cash</b> <span className="num text-muted-foreground">expected {n(h.expected_cash)} · you reported {n(h.reported_cash)} · owner confirmed {n(h.confirmed_cash)}{h.cash_discrepancy != null && fromDb(h.cash_discrepancy) !== 0 && <> · <span className="font-semibold text-foreground">difference {n(h.cash_discrepancy)}</span></>}</span></div>
      <div><b>Digital</b> <span className="num text-muted-foreground">expected {n(h.expected_digital)} · reported {n(h.reported_digital)} · owner confirmed {n(h.confirmed_digital)}</span></div>
      {h.discrepancy_reason && <div className="rounded-xl border border-border bg-secondary/30 p-3">Owner note on difference: {h.discrepancy_reason}</div>}</li>))}</ul>
      {(data ?? []).length === 0 && !error && <div className="card"><EmptyState title="No handovers yet" description="The owner records a handover when you give them money." action={<EmptyAction href="/my/history">View my collections</EmptyAction>} className="py-2" /></div>}</div>);
}
