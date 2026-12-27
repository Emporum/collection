"use client";
import { createContext, useContext, useEffect, useRef, useState, useTransition, type ReactNode } from "react";
import { usePathname, useRouter, useSearchParams } from "next/navigation";
import { Loader2, Search, X } from "lucide-react";
import { cn } from "@/lib/utils";

// Filters that live in the URL. The pages read the same query-string keys as before (q, status, asg, sp, from, to, sort ...), so
// the server code, the Pager and shareable links are unchanged: these controls only write the URL, instead of needing an "Apply" click.
type Ctx = { get: (k: string) => string; set: (k: string, v: string) => void; pending: boolean };
const FilterCtx = createContext<Ctx | null>(null);
const useFilters = () => { const c = useContext(FilterCtx); if (!c) throw new Error("Filter controls must be inside <FilterBar>"); return c; };

export function FilterBar({ keys, children, className }: { keys: string[]; children: ReactNode; className?: string }) {
  const router = useRouter(), pathname = usePathname(), sp = useSearchParams();
  const [pending, start] = useTransition();
  const set = (k: string, v: string) => {
    const u = new URLSearchParams(sp.toString());
    if (v) u.set(k, v); else u.delete(k);
    u.delete("page");                                              // a changed filter always starts again at page 1
    const qs = u.toString();
    start(() => router.replace(qs ? `${pathname}?${qs}` : pathname, { scroll: false }));
  };
  const active = keys.filter(k => sp.get(k));
  return (
    <FilterCtx.Provider value={{ get: k => sp.get(k) ?? "", set, pending }}>
      <div role="search" className={cn("grid grid-cols-2 items-end gap-2 sm:flex sm:flex-wrap", className)} aria-busy={pending}>
        {children}
        {pending && <Loader2 className="mb-2.5 h-4 w-4 animate-spin text-muted-foreground" aria-label="Updating results" />}
        {active.length > 0 && (
          <button type="button" className="btn-ghost col-span-2 mb-px sm:col-span-1" onClick={() => { const u = new URLSearchParams(sp.toString()); keys.forEach(k => u.delete(k)); u.delete("page"); const qs = u.toString(); start(() => router.replace(qs ? `${pathname}?${qs}` : pathname, { scroll: false })); }}>
            <X className="h-3.5 w-3.5" aria-hidden="true" />Clear filters</button>)}
      </div>
    </FilterCtx.Provider>
  );
}

/** Text search: updates the URL 300 ms after the person stops typing (or at once on Enter). */
export function SearchFilter({ param = "q", label, placeholder, className }: { param?: string; label: string; placeholder?: string; className?: string }) {
  const { get, set } = useFilters();
  const urlValue = get(param);
  const [text, setText] = useState(urlValue);
  const last = useRef(urlValue);
  useEffect(() => { if (urlValue !== last.current) { last.current = urlValue; setText(urlValue); } }, [urlValue]);   // follows "Clear filters" and back/forward
  useEffect(() => {
    if (text.trim() === last.current) return;
    const t = setTimeout(() => { last.current = text.trim(); set(param, text.trim()); }, 300);
    return () => clearTimeout(t);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [text]);
  return (
    <div className={cn("relative col-span-2 w-full sm:col-span-1 sm:w-64", className)}>
      <Search className="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-muted-foreground" aria-hidden="true" />
      <input type="search" name={param} value={text} onChange={e => setText(e.target.value)} placeholder={placeholder} aria-label={label} autoComplete="off"
        onKeyDown={e => { if (e.key === "Enter") { e.preventDefault(); if (text.trim() !== last.current) { last.current = text.trim(); set(param, text.trim()); } } }} className="input pl-9" />
    </div>
  );
}

export function SelectFilter({ param, label, allLabel, options, className }: { param: string; label: string; allLabel: string; options: { value: string; label: string }[]; className?: string }) {
  const { get, set } = useFilters();
  return (
    <select aria-label={label} name={param} value={get(param)} onChange={e => set(param, e.target.value)} className={cn("input w-full min-w-0 sm:w-auto sm:min-w-[10rem]", className)}>
      <option value="">{allLabel}</option>{options.map(o => <option key={o.value} value={o.value}>{o.label}</option>)}
    </select>
  );
}

export function DateFilter({ param, label }: { param: string; label: string }) {
  const { get, set } = useFilters();
  return (<label className="flex flex-col text-xs font-medium text-muted-foreground">{label}<input type="date" name={param} value={get(param)} onChange={e => set(param, e.target.value)} className="input mt-1 w-full min-w-0 sm:w-40" /></label>);
}
