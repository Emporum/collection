"use client";
import { useState } from "react";
import { HandCoins } from "lucide-react";
import { Sheet, SheetContent, SheetDescription, SheetHeader, SheetTitle, SheetTrigger } from "@/components/ui/sheet";
import CollectionForm from "./CollectionForm";

/** Record a collection against one bill without leaving the list. Uses the same form and server action as the Collections screen. */
export default function RecordCollectionSheet({ bill }: { bill: { id: string; no: string; amount: number; collected: number } }) {
  const [open, setOpen] = useState(false);
  return (
    <Sheet open={open} onOpenChange={setOpen}>
      <SheetTrigger asChild><button type="button" className="btn-ghost min-h-8 px-3 text-xs" aria-label={`Record collection for ${bill.no}`}><HandCoins className="h-3.5 w-3.5" aria-hidden="true" />Collect</button></SheetTrigger>
      <SheetContent side="right">
        <SheetHeader className="pr-8"><SheetTitle>Record collection · {bill.no}</SheetTitle><SheetDescription>Owner-entered collections are verified immediately and added to the payment ledger.</SheetDescription></SheetHeader>
        <CollectionForm bills={[bill]} bare onDone={() => setOpen(false)} />
      </SheetContent>
    </Sheet>
  );
}
