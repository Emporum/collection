// Turns user text into a "contains" pattern. LIKE wildcards, the escape character and PostgREST's `*` alias are removed.
export function likePattern(input: unknown): string | null {
  const q = typeof input === "string" ? input.replace(/[%_*\\]/g, "").slice(0, 60) : "";
  return q ? `%${q}%` : null;
}
