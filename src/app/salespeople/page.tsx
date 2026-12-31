import { EmptyState, EmptyAction, LoadFailed } from "@/components/shared/EmptyState";
import { supabaseServer } from "@/lib/supabase";
import ActionForm from "@/components/ActionForm";
import { requireOwner } from "@/lib/auth";
import QueryError, { anyError } from "@/components/QueryError";
import ConfirmButton from "@/components/ConfirmButton";
import { PageHeader, SectionTitle } from "@/components/shared/PageHeader";
import { StatusBadge } from "@/components/shared/StatusBadge";
import { addSalesperson, renameSalesperson, invite, resend, revokeInvitation, deactivate, reactivate } from "./actions";
export const dynamic = "force-dynamic";
type Inv = { id: string; salesperson_id: string; email: string; status: string; expires_at: string; created_at: string };
export default async function Salespeople() {
  await requireOwner();
  const sb = supabaseServer();
  const [{ data: people, error: e1 }, { data: asg, error: e2 }, { data: invs, error: e3 }, { data: profs, error: e4 }] = await Promise.all([
    sb.from("salespersons").select("id,name,active,email").order("name"),
    sb.rpc("owner_open_item_counts"),
    sb.from("salesperson_invitations").select("id,salesperson_id,email,status,expires_at,created_at").order("created_at", { ascending: false }),
    sb.from("profiles").select("salesperson_id").eq("role", "salesperson")]);
  const open = new Map<string, number>(((asg ?? []) as { salesperson_id: string; open_items: number }[]).map(a => [a.salesperson_id, Number(a.open_items)]));
  const hasAccount = new Set((profs ?? []).map(p => p.salesperson_id));
  const invBy = new Map<string, Inv[]>(); (invs ?? []).forEach((i: Inv) => invBy.set(i.salesperson_id, [...(invBy.get(i.salesperson_id) ?? []), i]));
  const state = (i: Inv) => i.status === "pending" && new Date(i.expires_at) <= new Date() ? "expired" : i.status;
  return (<div className="space-y-6"><PageHeader title="Salespeople" description="Invite a salesperson by email. They set their own password from the link (valid 7 days, single use). Deactivating removes access immediately and keeps all history." /><QueryError errors={[e1, e2, e3, e4]} what="the salespeople" />
    <section className="card space-y-3"><SectionTitle>Invite</SectionTitle>
      <ActionForm action={invite} resetOnSuccess className="flex flex-wrap gap-2">
        <select name="salesperson" aria-label="Existing salesperson" className="input w-full sm:w-56"><option value="">New salesperson…</option>{(people ?? []).filter(p => p.active && !hasAccount.has(p.id)).map(p => <option key={p.id} value={p.id}>{p.name}</option>)}</select>
        <input name="name" placeholder="Name (for a new salesperson)" aria-label="New salesperson name" className="input w-full sm:w-64" />
        <input id="invite-email" name="email" type="email" required placeholder="Email" aria-label="Email" className="input w-full sm:w-64" /><button className="btn">Send invitation</button></ActionForm></section>
    <ActionForm action={addSalesperson} resetOnSuccess className="flex flex-wrap gap-2"><input name="name" required placeholder="Add a record without inviting" aria-label="New salesperson name" className="input w-full sm:w-72" /><button className="btn-ghost">Add record</button></ActionForm>
    <div className="card divide-y divide-border p-0">{(people ?? []).map(s => { const list = invBy.get(s.id) ?? []; const pending = list.find(i => state(i) === "pending"); const last = list[0];
      return (<div key={s.id} className="space-y-3 p-4 text-sm">
        <div className="flex flex-wrap items-center gap-3"><ActionForm action={renameSalesperson} className="flex gap-2"><input type="hidden" name="id" value={s.id} /><input name="name" defaultValue={s.name} aria-label="Name" className="input w-full sm:w-64" /><button className="btn-ghost">Rename</button></ActionForm>
          <StatusBadge status={s.active ? "active" : "inactive"} label={s.active ? "Active" : "Deactivated"} />
          <span className="text-muted-foreground">{hasAccount.has(s.id) ? "Has account" : pending ? `Invited · expires ${new Date(pending.expires_at).toLocaleDateString("en-IN")}` : last ? `Invitation ${state(last)}` : "No account"}</span>
          <span className="num text-muted-foreground">{e2 ? "-" : open.get(s.id) ?? 0} active bills</span></div>
        <div className="flex flex-wrap items-center gap-3">
          {!hasAccount.has(s.id) && s.active && <ActionForm action={resend} className="flex flex-wrap gap-2"><input type="hidden" name="salesperson" value={s.id} /><input name="email" type="email" required defaultValue={s.email ?? ""} aria-label="Email" className="input w-full sm:w-60" /><button className="btn-ghost">{pending ? "Resend (invalidates old link)" : "Send invitation"}</button></ActionForm>}
          {pending && <ActionForm action={revokeInvitation}><input type="hidden" name="id" value={pending.id} /><ConfirmButton className="btn-ghost" destructive title="Revoke invitation" confirmLabel="Revoke" message="Revoke this invitation? The link stops working.">Revoke invitation</ConfirmButton></ActionForm>}
          {s.active ? <ActionForm action={deactivate} className="flex gap-2"><input type="hidden" name="id" value={s.id} /><input name="reason" placeholder="Reason" aria-label="Deactivation reason" className="input w-40" /><ConfirmButton className="btn-ghost border-destructive/50 text-destructive hover:border-destructive" destructive title={`Deactivate ${s.name}?`} confirmLabel="Deactivate" message="They lose access immediately and their outstanding bills return to the unassigned pool. History is kept and you can reactivate them later.">Deactivate</ConfirmButton></ActionForm>
            : <ActionForm action={reactivate}><input type="hidden" name="id" value={s.id} /><button className="btn-ghost">Reactivate</button></ActionForm>}</div>
        {s.active && <p className="help-text">Deactivating releases their outstanding bills to the unassigned pool. Pending collections stay for your review.</p>}</div>); })}
      {(people ?? []).length === 0 && (e1 ? <LoadFailed what="salespeople" className="px-4 py-4" /> : <EmptyState title="No salespeople yet" description="An invitation gives someone their own login to collect payments." action={<EmptyAction href="#invite-email">Invite a salesperson</EmptyAction>} className="px-4 py-4" />)}</div></div>);
}
