"use client";
import { Sheet, SheetContent, SheetDescription, SheetHeader, SheetTitle, SheetTrigger } from "@/components/ui/sheet";
import ActionForm from "@/components/ActionForm";
import { WEEKDAYS } from "@/lib/routes";
import { createRoute, updateRoute } from "./actions";
type Route = { id: string; name: string; visit_weekday: number; is_active: boolean };
export default function RouteFormSheet({ mode, route, label }: { mode: "create" | "edit"; route?: Route; label?: string }) {
  const edit = mode === "edit";
  return <Sheet><SheetTrigger asChild><button type="button" className={edit ? "btn-ghost" : "btn"}>{label ?? (edit ? "Edit" : "Create route")}</button></SheetTrigger>
    <SheetContent side="right"><SheetHeader className="pr-8"><SheetTitle>{edit ? `Edit ${route?.name ?? "route"}` : "Create route"}</SheetTitle><SheetDescription>Set the route name and its weekly visit day. Existing bills stay on this route if it is deactivated.</SheetDescription></SheetHeader>
      <ActionForm action={edit ? updateRoute : createRoute} resetOnSuccess className="mt-5 space-y-4">
        {edit && <input type="hidden" name="id" value={route?.id ?? ""} />}
        <label className="label-text block">Route name<input name="name" required maxLength={80} defaultValue={route?.name ?? ""} className="input mt-1.5" placeholder="e.g. Jayanagar" /></label>
        <label className="label-text block">Visit weekday<select name="weekday" required defaultValue={route?.visit_weekday ?? ""} className="input mt-1.5"><option value="">Choose day</option>{WEEKDAYS.map(d => <option key={d.value} value={d.value}>{d.label}</option>)}</select></label>
        {edit && <label className="label-text block">Status<select name="active" defaultValue={String(route?.is_active ?? true)} className="input mt-1.5"><option value="true">Active</option><option value="false">Inactive</option></select></label>}
        <button className="btn w-full">{edit ? "Save changes" : "Create route"}</button>
      </ActionForm>
    </SheetContent>
  </Sheet>;
}
