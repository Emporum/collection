import Link from "next/link";
export default function NotFound() {
  return (<div className="card mx-auto mt-16 max-w-md space-y-3"><h1 className="font-display text-xl font-semibold tracking-tight">Not found</h1>
    <p className="text-sm text-muted-foreground">That page or record does not exist, or you do not have access to it.</p><Link className="btn-ghost" href="/">Go to start</Link></div>);
}
