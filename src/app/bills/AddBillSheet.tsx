"use client";
import { useEffect, useState } from "react";
import { usePathname, useRouter, useSearchParams } from "next/navigation";
import { Plus } from "lucide-react";
import { Sheet, SheetContent, SheetDescription, SheetHeader, SheetTitle, SheetTrigger } from "@/components/ui/sheet";
import AddBillForm from "./AddBillForm";
type RouteOption = { id: string; name: string; visit_weekday: number; is_active: boolean };

/** "Add bill" as a slide-over. Stays open after a save so sequential entry keeps its rhythm; the list behind it refreshes itself. */
export default function AddBillSheet({ className = "btn", listenToUrl = true, routes }: { className?: string; listenToUrl?: boolean; routes: RouteOption[] }) {
  const [open, setOpen] = useState(false);
  const router = useRouter(), pathname = usePathname(), sp = useSearchParams();
  const wanted = listenToUrl && sp.get("add") === "1";                       // the sidebar's "Add bill" button links to /bills?add=1
  useEffect(() => { if (wanted) setOpen(true); }, [wanted]);
  function change(next: boolean) {
    setOpen(next);
    if (!next && wanted) { const u = new URLSearchParams(sp.toString()); u.delete("add"); const qs = u.toString(); router.replace(qs ? `${pathname}?${qs}` : pathname, { scroll: false }); }
  }
  return (
    <Sheet open={open} onOpenChange={change}>
      <SheetTrigger asChild><button type="button" className={className}><Plus className="h-4 w-4" aria-hidden="true" />Add bill</button></SheetTrigger>
      <SheetContent side="right">
        <SheetHeader className="pr-8"><SheetTitle>Add bill</SheetTitle><SheetDescription>Saved bills appear in the register straight away. Keep this panel open to enter the next one.</SheetDescription></SheetHeader>
        <AddBillForm bare routes={routes} />
      </SheetContent>
    </Sheet>
  );
}
