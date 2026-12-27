-- =====================================================================================
-- 0008_handover_checks_batch.sql: one round trip instead of one per handover (removes an N+1 from the Handovers page).
--
-- handover_checks(p_handovers uuid[]) returns jsonb { "<handover id>": <exactly what handover_check(id) returns>, ... }.
-- It does NOT re-implement anything: it CALLS handover_check() for every id, so the authorization, business scoping and state checks
-- live in that one function only. Consequences, by design:
--   * a caller who is not an active owner gets NOT_AUTHORIZED (the same gate, _need_owner(), is also applied up front so that an EMPTY array
--     is refused for non-owners too, instead of returning '{}');
--   * an id that does not exist, or belongs to another business, raises HANDOVER_NOT_FOUND exactly like the single function (all or nothing).
-- Attributes mirror handover_check: plpgsql, STABLE, SECURITY DEFINER, search_path pinned to public, pg_temp, returns jsonb.
-- Arrays of more than 100 ids are rejected (TOO_MANY_HANDOVERS). Duplicate ids are computed once. NULL / empty array => '{}' (for an owner).
-- Grants: nothing for PUBLIC / anon, EXECUTE for authenticated only (0004 invariant: no public function executable by PUBLIC/anon).
-- =====================================================================================
create or replace function public.handover_checks(p_handovers uuid[]) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare r jsonb := '{}'::jsonb; i uuid;
begin
  perform _need_owner();
  if coalesce(cardinality(p_handovers), 0) > 100 then raise exception 'TOO_MANY_HANDOVERS'; end if;
  for i in select distinct x from unnest(p_handovers) x loop
    r := r || jsonb_build_object(i::text, handover_check(i));
  end loop;
  return r;
end $$;

revoke all on function public.handover_checks(uuid[]) from public, anon;
grant execute on function public.handover_checks(uuid[]) to authenticated;
