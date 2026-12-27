-- Local-only stand-in for the Supabase objects the migrations rely on.
-- It is NOT real Supabase: no GoTrue, no PostgREST, no statement-timeout settings, simplified role grants.
do $$ declare r text; begin foreach r in array array['anon','authenticated','service_role'] loop
  if not exists (select 1 from pg_roles where rolname = r) then execute format('create role %I nologin', r); end if; end loop; end $$;
create schema auth;
create table auth.users(id uuid primary key, email text, encrypted_password text, banned_until timestamptz,
  raw_app_meta_data jsonb not null default '{}'::jsonb, last_sign_in_at timestamptz, email_confirmed_at timestamptz, created_at timestamptz default now());
create function auth.uid() returns uuid language sql stable as
  $$ select nullif(nullif(current_setting('request.jwt.claims', true), '')::jsonb->>'sub','')::uuid $$;
grant usage on schema public, auth to anon, authenticated, service_role;
grant select on auth.users to authenticated;
grant execute on function auth.uid() to anon, authenticated, service_role;

-- Supabase-like role attributes and DEFAULT PRIVILEGES: every object created later by the migration role is automatically granted to
-- anon / authenticated / service_role (this is what real Supabase does). The migrations must therefore revoke explicitly.
alter role service_role bypassrls;
alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
alter default privileges in schema public grant all on sequences to anon, authenticated, service_role;
alter default privileges in schema public grant all on functions to anon, authenticated, service_role;
