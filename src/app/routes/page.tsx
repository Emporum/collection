import { EmptyRow, LoadFailed } from "@/components/shared/EmptyState";
import Link from "next/link";
import ActionForm from "@/components/ActionForm";
import ConfirmButton from "@/components/ConfirmButton";
import QueryError from "@/components/QueryError";
import { PageHeader } from "@/components/shared/PageHeader";
import { requireOwner } from "@/lib/auth";
import { formatINR, fromDb } from "@/lib/money";
import { weekdayLabel } from "@/lib/routes";
import { supabaseServer } from "@/lib/supabase";
import { deleteRoute } from "./actions";
import RouteFormSheet from "./RouteFormSheet";
export const dynamic = "force-dynamic";
export default async function RoutesPage() {
  await requireOwner();
  const sb = supabaseServer();
  const [{ data: routes, count: routeCount, error: e1 }, { data: summary, error: e2 }] = await Promise.all([
    sb.from("routes").select("id,name,visit_weekday,is_active", { count: "exact" }).order("visit_weekday").order("name").range(0, 999), sb.rpc("route_summary")
  ]);
  type RouteRow = { id: string; name: string; visit_weekday: number; is_active: boolean };
  const routeRows = (routes ?? []) as RouteRow[];
  const stats = new Map<string, any>((summary ?? []).map((r: any) => [r.route_id ?? "none", r] as const));
  const noRoute: any = stats.get("none");
  return <div className="space-y-6"><PageHeader title="Routes" description="Weekly visits keep older unpaid bills with the route until they are collected." action={<RouteFormSheet mode="create" />} />
    <QueryError errors={[e1, e2]} what="routes" />
    {(routeCount ?? 0) > 1000 && <p role="status" className="rounded-xl border border-warning/40 bg-warning/5 p-3 text-sm">Showing the first 1,000 routes of {routeCount}. Narrow the route list before relying on it as a complete register.</p>}
    <div className="card overflow-x-auto p-0"><table className="w-full"><thead><tr>{["Route", "Visit day", "Status", "Unpaid bills", "Outstanding", "Route sheet", "Manage"].map((h, i) => <th className={i === 3 || i === 4 ? "th text-right" : "th"} key={h}>{h}</th>)}</tr></thead><tbody className="divide-y divide-border">
      {routeRows.map(r => { const stat: any = stats.get(r.id); return <tr key={r.id}>
        <td className="td font-semibold">{r.name}</td><td className="td">{weekdayLabel(r.visit_weekday)}</td><td className="td">{r.is_active ? "Active" : "Inactive"}</td>
        <td className="td num text-right">{e2 || ((routeCount ?? 0) > 1000 && !stat) ? "-" : Number(stat?.unpaid_bills ?? 0)}</td><td className="td num text-right">{e2 || ((routeCount ?? 0) > 1000 && !stat) ? "-" : formatINR(fromDb(stat?.outstanding ?? "0"))}</td>
        <td className="td"><Link className="link" href={`/routes/${r.id}`} prefetch={false}>Open sheet</Link></td>
        <td className="td"><div className="flex min-w-40 items-center gap-2"><RouteFormSheet mode="edit" route={r} /><ActionForm action={deleteRoute}><input type="hidden" name="id" value={r.id} /><ConfirmButton className="btn-ghost text-destructive" destructive message={`Delete ${r.name}? This is allowed only when no bills reference it. If it has bills, deactivate it instead.`}>Delete</ConfirmButton></ActionForm></div></td>
      </tr>; })}
      {noRoute && Number(noRoute.unpaid_bills ?? 0) > 0 && <tr><td className="td font-semibold">No route</td><td className="td">-</td><td className="td">-</td><td className="td num text-right">{e2 ? "-" : Number(noRoute.unpaid_bills ?? 0)}</td><td className="td num text-right">{e2 ? "-" : formatINR(fromDb(noRoute.outstanding))}</td><td className="td"><Link className="link" href="/routes/none" prefetch={false}>Open sheet</Link></td><td className="td"><Link className="link" href="/bills?route=none" prefetch={false}>View bills</Link></td></tr>}
      {routeRows.length === 0 && (e1 ? <tr><td colSpan={7} className="td"><LoadFailed what="routes" className="py-4" /></td></tr> : <EmptyRow cols={7} title="No routes yet" description="A route groups bills by the weekday you visit them." action={<RouteFormSheet mode="create" label="Add your first route" />} />)}
    </tbody></table></div></div>;
}
