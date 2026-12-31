import { EmptyState, EmptyAction, LoadFailed } from "@/components/shared/EmptyState";
import Link from "next/link";
import ActionForm from "@/components/ActionForm";
import { supabaseServer } from "@/lib/supabase";
import { requireSalesperson } from "@/lib/auth";
import Pager from "@/components/Pager";
import { pageRange } from "@/lib/paging";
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
export const dynamic = "force-dynamic";
const label: Record<string, string> = { partial: "Partly paid (verified)" };
export default async function MyDashboard(props: { searchParams: Promise<{ page?: string }> }) {
  const r = pageRange(await props.searchParams, 50);
  await requireSalesperson();
  const sb = supabaseServer();
  const businessDate = todayIST();
  const [{ data: dash, error: e1 }, { data: bills, count: billCount, error: e2 }, { data: subs, error: e3 }, { data: cors, error: e4 }, { data: rets, error: e5 }, { data: myRoutes, error: e6 }] = await Promise.all([sb.rpc("sp_dashboard"), sb.rpc("sp_my_bills", {}, { count: "exact" }).range(r.from, r.to),
    sb.rpc("sp_my_submissions", { p_limit: 100, p_offset: 0 }), sb.rpc("sp_my_corrections"), sb.rpc("sp_my_returns"), sb.rpc("sp_route_summary")]);
  const d: any = dash ?? {}; const n = (v: any) => formatINR(fromDb(v)); const k = (v: any) => (e1 ? "-" : n(v));
  const weekday = isoWeekdayFromDate(businessDate);
  const todaysRoutes = ((myRoutes ?? []) as { route_id: string; name: string; visit_weekday: number; is_active: boolean }[]).filter(x => x.is_active && x.visit_weekday === weekday);
  const pending = (subs ?? []).filter((s: any) => s.status === "pending"), pc = (cors ?? []).filter((c: any) => c.status === "pending"), pr = (rets ?? []).filter((r: any) => r.status === "pending");
  const cards: [string, string][] = [["Assigned bills", e1 ? "-" : String(d.assigned_bills ?? 0)], ["Outstanding on assigned bills", k(d.assigned_outstanding)], ["Reported by me (pending + verified)", k(d.reported_amount)],
    ["Verified by owner (net of reversals)", k(d.verified_amount)], ["Pending verification", k(d.pending_amount)], ["Rejected", k(d.rejected_amount)], ["Reversed by owner (not counted)", k(d.reversed_amount)]];
  const list = (items: any[], why: string, render: (x: any) => React.ReactNode) => items.length === 0 ? <li><EmptyState title="Nothing waiting" description={why} action={<EmptyAction href="#my-bills">Go to my bills</EmptyAction>} className="py-1" /></li> : items.map(render);
  return (<div className="space-y-8"><PageHeader title="My dashboard" description="Your assigned bills and what is waiting for the owner." /><QueryError errors={[e1, e2, e3, e4, e5, e6]} what="your bills and requests" />
    <section className="space-y-3"><SectionTitle>Today&rsquo;s route</SectionTitle>
      {e6 ? <LoadFailed what="today's route" className="py-0" /> : todaysRoutes.length === 0 ? <EmptyState title="No route today" description="None of your routes has a visit scheduled today." action={<EmptyAction href="/my/routes">See all routes</EmptyAction>} className="py-0" /> : <div className="flex flex-wrap gap-2">{todaysRoutes.map((r: any) => <Link key={r.route_id} href={`/my/routes/${r.route_id}`} className="card border-primary/50 bg-primary/5"><b>{r.name}</b><p className="text-xs text-muted-foreground">{weekdayLabel(r.visit_weekday)} · Today&rsquo;s route</p></Link>)}</div>}
    </section>
    <section id="my-bills" className="scroll-mt-20 space-y-3"><SectionTitle>My assigned bills</SectionTitle>
      <ul className="grid gap-3 md:grid-cols-2">{(bills ?? []).map((b: any) => { const st = displayState({ amountPaise: fromDb(b.amount), verifiedPaise: fromDb(b.verified_collected), pendingPaise: fromDb(b.pending_total) });
        return (<li key={b.bill_id} className="card space-y-4">
          <div className="flex items-start justify-between gap-3"><div><p className="font-display text-lg font-semibold tabular-nums">{b.bill_number}</p><p className="text-xs text-muted-foreground">{b.assignment_status === "pending_return" ? "Pending return" : "Active assignment"}{b.route_name ? ` · ${b.route_name} (${weekdayLabel(b.route_weekday)})` : " · No route"}</p></div>
            {b.return_pending ? <StatusBadge status="pending" label="Return requested" /> : <StatusBadge status={st} label={label[st]} />}</div>
          <dl className="grid grid-cols-2 gap-x-4 gap-y-3 text-sm"><div><dt className="text-xs text-muted-foreground">Remaining</dt><dd className="num font-display text-xl font-semibold">{n(b.balance)}</dd></div><div><dt className="text-xs text-muted-foreground">Amount</dt><dd className="num font-medium">{n(b.amount)}</dd></div>
            <div><dt className="text-xs text-muted-foreground">Verified paid</dt><dd className="num">{n(b.verified_collected)}</dd></div><div><dt className="text-xs text-muted-foreground">My pending</dt><dd className="num">{n(b.pending_mine)}</dd></div></dl>
          <div className="space-y-2">{!b.return_pending && fromDb(b.available) > 0 && <Link className="btn min-h-11 w-full" href={`/my/collect/${b.bill_id}`} prefetch={false}><HandCoins className="h-4 w-4" aria-hidden="true" />Record payment</Link>}
            {!b.return_pending && <details className="group"><summary className="link inline-block text-sm">Request return</summary><ActionForm action={requestReturn} className="mt-2 flex gap-2"><input type="hidden" name="bill" value={b.bill_id} /><input name="reason" required minLength={3} placeholder="Reason" aria-label="Return reason" className="input min-w-0 flex-1" /><button className="btn-ghost">Send</button></ActionForm></details>}</div></li>); })}</ul>
      {(bills ?? []).length === 0 && !e2 && <div className="card"><EmptyState title="No bills assigned to you" description="Bills appear here when the owner assigns them." action={<EmptyAction href="/my/history">View my past collections</EmptyAction>} className="py-2" /></div>}
      {!e2 && (billCount ?? 0) > r.size && <Pager base="/my" params={{}} page={r.page} total={billCount ?? 0} size={r.size} />}</section>
    <section className="space-y-3"><SectionTitle>Summary</SectionTitle>
  <div className="grid grid-cols-2 gap-3 lg:grid-cols-3">{cards.map(([l, v]) => <KpiCard key={l} label={l} value={v} />)}</div></section>
    <section className="space-y-3"><SectionTitle>Waiting for the owner</SectionTitle><div className="grid gap-3 md:grid-cols-3">
      <div className="card text-sm"><b>Collections ({e3 ? "-" : pending.length})</b><ul className="mt-2 divide-y divide-border">{list(pending, "Payments you submit wait here until verified.", (s: any) => <li key={s.id} className="num py-1.5">{s.bill_number} · {n(s.amount)} · {s.method}</li>)}</ul></div>
      <div className="card text-sm"><b>Correction requests ({e4 ? "-" : pc.length})</b><ul className="mt-2 divide-y divide-border">{list(pc, "Corrections you request wait here.", (c: any) => <li key={c.id} className="py-1.5"><span className="num">{c.bill_number}</span> · {c.reason}</li>)}</ul></div>
      <div className="card text-sm"><b>Return requests ({e5 ? "-" : pr.length})</b><ul className="mt-2 divide-y divide-border">{list(pr, "Return requests you send wait here.", (r: any) => <li key={r.id} className="py-1.5"><span className="num">{r.bill_number}</span> · {r.reason}</li>)}</ul></div></div></section>
    <section className="space-y-3"><SectionTitle>Recent decisions</SectionTitle><ul className="card divide-y divide-border text-sm">
      {[...(rets ?? []).filter((r: any) => r.status !== "pending").map((r: any) => ({ k: "r" + r.id, t: `Return for ${r.bill_number}: ${r.status}${r.decision_note ? ` (${r.decision_note})` : ""}` })),
        ...(cors ?? []).filter((c: any) => c.status !== "pending").map((c: any) => ({ k: "c" + c.id, t: `Correction for ${c.bill_number}: ${c.status}${c.decision_note ? ` (${c.decision_note})` : ""}` }))].slice(0, 10).map(x => <li key={x.k} className="py-2 first:pt-0 last:pb-0">{x.t}</li>)}
      {(rets ?? []).every((r: any) => r.status === "pending") && (cors ?? []).every((c: any) => c.status === "pending") && <li><EmptyState title="No decisions yet" description="The owner's answers to your requests appear here." action={<EmptyAction href="/my/history">View my history</EmptyAction>} className="py-0" /></li>}</ul></section></div>);
}
