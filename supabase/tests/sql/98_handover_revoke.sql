-- 0015: record_handover cannot be called directly; record_handover_once still records.
select t.ok(not has_function_privilege('authenticated', 'public.record_handover(text,uuid,uuid,date,date,date,numeric,numeric,text,text)', 'execute'), 'authenticated has no EXECUTE on record_handover');
select t.ok(has_function_privilege('authenticated', 'public.record_handover_once(uuid,text,uuid,uuid,date,date,date,numeric,numeric,text,text)', 'execute'), 'authenticated keeps EXECUTE on record_handover_once');
set role authenticated;
select t.claim('a1000000-0000-0000-0000-000000000001');
do $$
declare sp uuid := 'a3000000-0000-0000-0000-000000000001'; n int; h uuid;
begin
  select count(*) into n from cash_handovers;
  perform t.err(format('select record_handover(''period'', null, %L, current_date, current_date, null, 1, 0, null)', sp), 'permission denied', 'owner: direct record_handover call refused');
  perform t.err(format('select record_handover(''period'', null, %L, current_date, current_date, null, 1, 0, null, ''draft'')', sp), 'permission denied', 'owner: direct draft call refused');
  perform t.ok((select count(*) from cash_handovers) = n, 'refused calls create nothing');
  h := t.handover('period', null, sp, current_date, current_date, null, 1, 0, 'via once');
  perform t.ok((select count(*) from cash_handovers) = n + 1 and h is not null, 'record_handover_once still records');
end $$;
reset role;
