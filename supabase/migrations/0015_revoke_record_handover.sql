-- 0015: record_handover has no idempotency key, so clients may no longer call it. record_handover_once (0014) is SECURITY
-- DEFINER and calls it as the function owner, so recording keeps working. service_role is revoked too: it has no session
-- user, so the function could never succeed for it.
-- Apply only after every running app instance is 1.1 or later (the 1.0 app calls record_handover directly).
begin;
revoke execute on function public.record_handover(text,uuid,uuid,date,date,date,numeric,numeric,text,text) from public, anon, authenticated, service_role;
do $$
declare f constant regprocedure := 'public.record_handover(text,uuid,uuid,date,date,date,numeric,numeric,text,text)';
begin
  if has_function_privilege('authenticated', f, 'execute') or has_function_privilege('anon', f, 'execute') then
    raise exception 'SECURITY GUARD: record_handover is still executable';
  end if;
  if not has_function_privilege((select proowner from pg_proc where proname = 'record_handover_once' and pronamespace = 'public'::regnamespace), f, 'execute') then
    raise exception 'SECURITY GUARD: record_handover_once could no longer call record_handover';
  end if;
end $$;
commit;
