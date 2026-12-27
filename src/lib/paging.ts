const MAX_PAGE = 100_000;
// Pass { page: searchParams.<name> } so a screen with two lists can page them independently (see Pager's pageParam).
export function pageRange(sp: { page?: string }, size = 25) {
  const n = parseInt(sp.page ?? "1", 10);
  const page = Math.min(Math.max(Number.isFinite(n) ? n : 1, 1), MAX_PAGE);
  return { page, size, from: (page - 1) * size, to: page * size - 1 };
}
