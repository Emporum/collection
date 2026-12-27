import Link from "next/link";
import ActionForm from "@/components/ActionForm";
import { supabaseServer } from "@/lib/supabase";
import { requireSalesperson } from "@/lib/auth";
import QueryError from "@/components/QueryError";
import { formatINR, fromDb } from "@/lib/money";
import { displayState } from "@/lib/reserve";
import { todayIST } from "@/lib/dates";
import { isoWeekdayFromDate, weekdayLabel } from "@/lib/routes";
import { requestReturn } from "./actions";
import { HandCoins } from "lucide-react";
import { PageHeader, SectionTitle } from "@/components/shared/PageHeader";
import { KpiCard } from "@/components/shared/KpiCard";
import { StatusBadge } from "@/components/shared/StatusBadge";
import { EmptyState } from "@/components/shared/EmptyState";
export const dynamic = "force-dynamic";
const label: Record<string, string> = { partial: "Partly paid (verified)" };
export default async function MyDashboard() {
  await requireSalesperson();
  const sb = supabaseServer();
  const businessDate = todayIST();
  const [{ data: dash, error: e1 }, { data: bills, error: e2 }, { data: subs, error: e3 }, { data: cors, error: e4 }, { data: rets, error: e5 }] = await Promise.all([sb.rpc("sp_dashboard"), sb.rpc("sp_my_bills"),
    sb.rpc("sp_my_submissions", { p_limit: 100, p_offset: 0 }), sb.rpc("sp_my_corrections"), sb.rpc("sp_my_returns")]);
  const d: any = dash ?? {}; const n = (v: any) => formatINR(fromDb(v));
  const weekday = isoWeekdayFromDate(businessDate);
  const todaysRoutes = [...new Map((bills ?? []).filter((b: any) => b.route_id && b.route_weekday === weekday).map((b: any) => [b.route_id, b] as const)).values()];
  const pending = (subs ?? []).filter((s: any) => s.status === "pending"), pc = (cors ?? []).filter((c: any) => c.status === "pending"), pr = (rets ?? []).filter((r: any) => r.status === "pending");
  const cards: [string, string][] = [["Assigned bills", String(d.assigned_bills ?? 0)], ["Outstanding on assigned bills", n(d.assigned_outstanding)], ["Reported by me (pending + verified)", n(d.reported_amount)],
    ["Verified by owner (net of reversals)", n(d.verified_amount)], ["Pending verification", n(d.pending_amount)], ["Rejected", n(d.rejected_amount)], ["Reversed by owner (not counted)", n(d.reversed_amount)]];
  const list = (items: any[], render: (x: any) => React.ReactNode) => items.length === 0 ? <li className="py-1 text-muted-foreground">None</li> : items.map(render);
  return (<div className="space-y-8"><PageHeader title="My dashboard" description="Your assigned bills and what is waiting for the owner." /><QueryError errors={[e1, e2, e3, e4, e5]} what="your bills and requests" />
    <section className="space-y-3"><SectionTitle>Today&rsquo;s route</SectionTitle>
      {e2 ? <p className="text-sm text-muted-foreground">-</p> : todaysRoutes.length === 0 ? <p className="text-sm text-muted-foreground">No route assigned to you is scheduled today.</p> : <div className="flex flex-wrap gap-2">{todaysRoutes.map((r: any) => <Link key={r.route_id} href={`/my/routes/${r.route_id}`} className="card border-primary/50 bg-primary/5"><b>{r.route_name}</b><p className="text-xs text-muted-foreground">{weekdayLabel(r.route_weekday)} · Today&rsquo;s route</p></Link>)}</div>}
    </section>
    <section className="space-y-3"><SectionTitle>My assigned bills</SectionTitle>
      <ul className="grid gap-3 md:grid-cols-2">{(bills ?? []).map((b: any) => { const st = displayState({ amountPaise: fromDb(b.amount), verifiedPaise: fromDb(b.verified_collected), pendingPaise: fromDb(b.pending_total) });
        return (<li key={b.bill_id} className="card space-y-4">
          <div className="flex items-start justify-between gap-3"><div><p className="font-display text-lg font-semibold tabular-nums">{b.bill_number}</p><p className="text-xs text-muted-foreground">{b.assignment_status === "pending_return" ? "Pending return" : "Active assignment"}{b.route_name ? ` · ${b.route_name} (${weekdayLabel(b.route_weekday)})` : " · No route"}</p></div>
            {b.return_pending ? <StatusBadge status="pending" label="Return requested" /> : <StatusBadge status={st} label={label[st]} />}</div>
          <dl className="grid grid-cols-2 gap-x-4 gap-y-3 text-sm"><div><dt className="text-xs text-muted-foreground">Remaining</dt><dd className="num font-display text-xl font-semibold">{n(b.balance)}</dd></div><div><dt className="text-xs text-muted-foreground">Amount</dt><dd className="num font-medium">{n(b.amount)}</dd></div>
            <div><dt className="text-xs text-muted-foreground">Verified paid</dt><dd className="num">{n(b.verified_collected)}</dd></div><div><dt className="text-xs text-muted-foreground">My pending</dt><dd className="num">{n(b.pending_mine)}</dd></div></dl>
          <div className="space-y-2">{!b.return_pending && fromDb(b.available) > 0 && <Link className="btn min-h-11 w-full" href={`/my/collect/${b.bill_id}`} prefetch={false}><HandCoins className="h-4 w-4" aria-hidden="true" />Record payment</Link>}
            {!b.return_pending && <details className="group"><summary className="link inline-block text-sm">Request return</summary><ActionForm action={requestReturn} className="mt-2 flex gap-2"><input type="hidden" name="bill" value={b.bill_id} /><input name="reason" required minLength={3} placeholder="Reason" aria-label="Return reason" className="input min-w-0 flex-1" /><button className="btn-ghost">Send</button></ActionForm></details>}</div></li>); })}</ul>
      {(bills ?? []).length === 0 && !e2 && <div className="card"><EmptyState title="No bills are assigned to you right now." description="When the owner assigns bills, they appear here." className="py-2" /></div>}</section>
    <section className="space-y-3"><SectionTitle>Summary</SectionTitle>
  <div className="grid grid-cols-2 gap-3 lg:grid-cols-3">{cards.map(([l, v]) => <KpiCard key={l} label={l} value={v} />)}</div></section>
    <section className="space-y-3"><SectionTitle>Waiting for the owner</SectionTitle><div className="grid gap-3 md:grid-cols-3">
      <div className="card text-sm"><b>Collections ({pending.length})</b><ul className="mt-2 divide-y divide-border">{list(pending, (s: any) => <li key={s.id} className="num py-1.5">{s.bill_number} · {n(s.amount)} · {s.method}</li>)}</ul></div>
      <div className="card text-sm"><b>Correction requests ({pc.length})</b><ul className="mt-2 divide-y divide-border">{list(pc, (c: any) => <li key={c.id} className="py-1.5"><span className="num">{c.bill_number}</span> · {c.reason}</li>)}</ul></div>
      <div className="card text-sm"><b>Return requests ({pr.length})</b><ul className="mt-2 divide-y divide-border">{list(pr, (r: any) => <li key={r.id} className="py-1.5"><span className="num">{r.bill_number}</span> · {r.reason}</li>)}</ul></div></div></section>
    <section className="space-y-3"><SectionTitle>Recent decisions</SectionTitle><ul className="card divide-y divide-border text-sm">
      {[...(rets ?? []).filter((r: any) => r.status !== "pending").map((r: any) => ({ k: "r" + r.id, t: `Return for ${r.bill_number}: ${r.status}${r.decision_note ? ` (${r.decision_note})` : ""}` })),
        ...(cors ?? []).filter((c: any) => c.status !== "pending").map((c: any) => ({ k: "c" + c.id, t: `Correction for ${c.bill_number}: ${c.status}${c.decision_note ? ` (${c.decision_note})` : ""}` }))].slice(0, 10).map(x => <li key={x.k} className="py-2 first:pt-0 last:pb-0">{x.t}</li>)}
      {(rets ?? []).every((r: any) => r.status === "pending") && (cors ?? []).every((c: any) => c.status === "pending") && <li className="py-0.5 text-muted-foreground">Nothing yet.</li>}</ul></section></div>);
}
