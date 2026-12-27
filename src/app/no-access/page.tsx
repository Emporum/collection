import { LogOut } from "lucide-react";
import { AuthFrame } from "@/components/layout/AuthFrame";
export default function NoAccess() {
  return (<AuthFrame><div className="card space-y-3"><h1 className="font-display text-xl font-semibold tracking-tight">No access</h1>
    <p className="text-sm text-muted-foreground">This account is not active or is not linked to a business. Ask the business owner for help.</p>
    <form action="/logout" method="post"><button className="btn-ghost"><LogOut className="h-4 w-4" aria-hidden="true" />Log out</button></form></div></AuthFrame>);
}
