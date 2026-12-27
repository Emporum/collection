"use client";
import { useRef, useState } from "react";
import { CircleHelp, TriangleAlert } from "lucide-react";
import { AlertDialog, AlertDialogAction, AlertDialogCancel, AlertDialogContent, AlertDialogDescription, AlertDialogFooter, AlertDialogHeader, AlertDialogTitle } from "@/components/ui/alert-dialog";

// Sensitive actions ask for confirmation in an accessible dialog (focus is trapped, Escape cancels, Cancel is focused first);
// the server action and database still authorise independently. The original button stays the form's submitter, so its name/value
// reach the server action exactly as before: on confirm we call form.requestSubmit(button) instead of letting the click through.
export default function ConfirmButton({ message, children, className = "btn", name, value, title = "Please confirm", confirmLabel = "Confirm", destructive = false }:
  { message: string; children: React.ReactNode; className?: string; name?: string; value?: string; title?: string; confirmLabel?: string; destructive?: boolean }) {
  const [open, setOpen] = useState(false);
  const trigger = useRef<HTMLButtonElement>(null);
  function confirm() {
    const b = trigger.current, f = b?.form;
    setOpen(false);
    if (b && f) f.requestSubmit(b);
  }
  return (<>
    <button ref={trigger} type="submit" name={name} value={value} className={className} aria-haspopup="dialog" onClick={e => { e.preventDefault(); if (trigger.current?.form && !trigger.current.form.reportValidity()) return; setOpen(true); }}   /* required fields are checked first, so the dialog never opens over an invalid form */>{children}</button>
    <AlertDialog open={open} onOpenChange={setOpen}>
      <AlertDialogContent>
        <AlertDialogHeader>
          <div aria-hidden="true" className={destructive ? "flex h-10 w-10 items-center justify-center rounded-full bg-destructive/10 text-destructive" : "flex h-10 w-10 items-center justify-center rounded-full bg-primary/10 text-primary"}>{destructive ? <TriangleAlert className="h-5 w-5" /> : <CircleHelp className="h-5 w-5" />}</div>
          <AlertDialogTitle>{title}</AlertDialogTitle>
          <AlertDialogDescription>{message}</AlertDialogDescription>
        </AlertDialogHeader>
        <AlertDialogFooter>
          <AlertDialogCancel>Cancel</AlertDialogCancel>
          <AlertDialogAction variant={destructive ? "destructive" : "default"} onClick={confirm}>{confirmLabel}</AlertDialogAction>
        </AlertDialogFooter>
      </AlertDialogContent>
    </AlertDialog>
  </>);
}
