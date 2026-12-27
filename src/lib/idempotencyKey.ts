// One key per logical submission, kept until the server confirms it, so a retry (even after a reload) sends the same key.
type Store = Pick<Storage, "getItem" | "setItem" | "removeItem">;
const memory = new Map<string, string>();   // used when browser storage is blocked
const name = (scope: string) => `collection:handover-key:${scope}`;
export function pendingKey(scope: string, store: () => Store, make: () => string): string {
  const k = name(scope);
  try { const old = store().getItem(k); if (old) return old; } catch { /* fall back to memory */ }
  const key = memory.get(k) ?? make();
  memory.set(k, key);
  try { store().setItem(k, key); } catch { /* memory only */ }
  return key;
}
export function clearKey(scope: string, store: () => Store): void {
  memory.delete(name(scope));
  try { store().removeItem(name(scope)); } catch { /* nothing stored */ }
}
