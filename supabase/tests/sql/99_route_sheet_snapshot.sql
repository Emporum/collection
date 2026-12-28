-- 0016: the one-call sheet equals the paged walk (same bills, order, values, totals) and keeps the same access rules.
-- Uses the 11,315-bill route built by 96_route_pages.sql.
create function pg_temp.paged(fn text) returns jsonb language plpgsql as $$
declare p jsonb; r jsonb := '[]'; d date; num text; id uuid; l jsonb;
begin
  loop
    execute format('select %I($1,$2,$3,$4,1000,false)', fn) into p using t.get('st')::uuid, d, num, id;
    r := r || (p->'bills'); exit when not (p->>'has_more')::boolean;
    l := r->-1; d := (l->>'bill_date')::date; num := l->>'bill_number'; id := (l->>'bill_id')::uuid;
  end loop;
  return r;
end $$;
set role authenticated;
select t.claim('a1000000-0000-0000-0000-000000000001');
do $$ declare a jsonb := owner_route_sheet_all(t.get('st')::uuid); begin
  perform t.ok(jsonb_array_length(a->'bills') > 10000 and a->'bills' = pg_temp.paged('owner_route_sheet_page'), 'owner: one-call sheet equals the paged walk');
  perform t.ok(a->'totals' = owner_route_sheet_page(t.get('st')::uuid)->'totals', 'owner: same totals');
end $$;
select t.claim('a2000000-0000-0000-0000-000000000001');
do $$ declare a jsonb := sp_route_sheet_all(t.get('st')::uuid); begin
  perform t.ok(jsonb_array_length(a->'bills') = 3000 and a->'bills' = pg_temp.paged('sp_route_sheet_page'), 'salesperson: only own bills, equal to the paged walk');
  perform t.ok(a->'totals' = sp_route_sheet_page(t.get('st')::uuid)->'totals', 'salesperson: same totals');
  perform t.err($q$select owner_route_sheet_all(null)$q$, 'NOT_AUTHORIZED', 'salesperson cannot read the owner sheet');
end $$;
select t.claim('b1000000-0000-0000-0000-000000000001');
select t.ok((owner_route_sheet_all(t.get('st')::uuid)->'totals'->>'bill_count')::int = 0, 'another business sees nothing');
reset role; set role anon;
select t.err($q$select owner_route_sheet_all(null)$q$, 'permission denied', 'anon refused (owner)');
select t.err($q$select sp_route_sheet_all(null)$q$, 'permission denied', 'anon refused (salesperson)');
reset role;
