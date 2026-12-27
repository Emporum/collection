import Link from "next/link";
import { notFound } from "next/navigation";
import { supabaseServer } from "@/lib/supabase";
import { requireSalesperson } from "@/lib/auth";
import { isUuid } from "@/lib/validate";
import { fromDb } from "@/lib/money";
import { ArrowLeft } from "lucide-react";
import CollectForm from "./CollectForm";
export const dynamic = "force-dynamic";
export default async function Collect(props: { params: Promise<{ billId: string }> }) {
  const params = await props.params;
  await requireSalesperson();
  if (!isUuid(params.billId)) notFound();
  const { data, error } = await supabaseServer().rpc("sp_my_bills").eq("bill_id", params.billId);
  if (error) throw new Error("bills_query_failed");   // a failed lookup is an error page (with Try again), not a 404
  const b = (data ?? [])[0] as any;                                          // only bills assigned to the caller are ever returned
  if (!b) notFound();
  if (b.return_pending) return (<div className="card max-w-xl space-y-3"><p className="text-sm">A return request is pending for <b className="tabular-nums">{b.bill_number}</b>, so collection is paused until the owner decides.</p><Link className="link inline-flex items-center gap-1 text-sm" href="/my"><ArrowLeft className="h-3.5 w-3.5" aria-hidden="true" />Back</Link></div>);
  return <CollectForm billId={b.bill_id} billNo={b.bill_number} amount={fromDb(b.amount)} verified={fromDb(b.verified_collected)} pendingMine={fromDb(b.pending_mine)} pendingTotal={fromDb(b.pending_total)} />;
}
