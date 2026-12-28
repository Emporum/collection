#!/usr/bin/env bash
# Local Supabase-compatible stack (real Supabase Auth + PostgREST + PostgreSQL) for the browser acceptance run.
# usage: AUTH_DIR=<unpacked supabase/auth release> POSTGREST=<postgrest binary> tests/e2e/stack.sh
# Needs PGHOST/PGPORT/PGUSER/PGPASSWORD for a LOCAL superuser, python3 with playwright + chromium, and `npm ci`.
# It DROPS and recreates the database collection_live. Never point it at real data.
set -euo pipefail
cd "$(dirname "$0")/../.."; ROOT=$PWD; E2E=$ROOT/tests/e2e
: "${AUTH_DIR:?}" "${POSTGREST:?}" "${PGPASSWORD:?}"; PGHOST=${PGHOST:-localhost}; PGPORT=${PGPORT:-5432}; PGUSER=${PGUSER:-postgres}
case "$PGHOST" in localhost|127.0.0.1) ;; *) echo "local database only"; exit 1;; esac
export PGHOST PGPORT PGUSER PGPASSWORD
export JWT_SECRET=local-test-secret-at-least-32-characters-long
eval "$(python3 $E2E/keys.py)"
export DB_URL="postgres://$PGUSER:$PGPASSWORD@$PGHOST:$PGPORT/collection_live?sslmode=disable&search_path=auth"
export GOTRUE_DB_DRIVER=postgres DATABASE_URL="$DB_URL" GOTRUE_DB_MIGRATIONS_PATH="$AUTH_DIR/migrations" GOTRUE_JWT_SECRET=$JWT_SECRET GOTRUE_JWT_EXP=3600 \
  GOTRUE_JWT_AUD=authenticated GOTRUE_JWT_DEFAULT_GROUP_NAME=authenticated GOTRUE_JWT_ADMIN_ROLES=service_role GOTRUE_API_HOST=127.0.0.1 PORT=9999 \
  API_EXTERNAL_URL=http://localhost:8000/auth/v1 GOTRUE_SITE_URL=http://localhost:3000 GOTRUE_DISABLE_SIGNUP=true GOTRUE_EXTERNAL_EMAIL_ENABLED=true GOTRUE_MAILER_AUTOCONFIRM=true
psql -q -d postgres -c "drop database if exists collection_live" -c "create database collection_live"
P="psql -v ON_ERROR_STOP=1 -q -d collection_live"
$P -c "do \$\$ declare r text; begin foreach r in array array['anon','authenticated','service_role'] loop if not exists (select 1 from pg_roles where rolname=r) then execute format('create role %I nologin', r); end if; end loop; end \$\$" -c "create schema auth"
"$AUTH_DIR/auth" migrate >/tmp/gotrue-migrate.log 2>&1
$P <<'SQL'
create or replace function auth.uid() returns uuid language sql stable as $$ select nullif(coalesce(nullif(current_setting('request.jwt.claim.sub', true),''), nullif(current_setting('request.jwt.claims', true),'')::jsonb->>'sub'),'')::uuid $$;
grant usage on schema public, auth to anon, authenticated, service_role; grant execute on function auth.uid() to anon, authenticated, service_role;
alter role service_role bypassrls;
alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
alter default privileges in schema public grant all on sequences to anon, authenticated, service_role;
alter default privileges in schema public grant all on functions to anon, authenticated, service_role;
do $$ begin if not exists (select 1 from pg_roles where rolname='authenticator') then create role authenticator login noinherit password 'local-only'; end if; end $$;
alter role authenticator password 'local-only';
grant anon, authenticated, service_role to authenticator;
SQL
for m in supabase/migrations/*.sql; do PGOPTIONS="-c client_min_messages=warning" $P -f "$m"; done
export NEXT_PUBLIC_SUPABASE_URL=http://localhost:8000 NEXT_PUBLIC_SUPABASE_ANON_KEY=$ANON_KEY
npx next build >/tmp/e2e-build.log 2>&1
CONF=$(mktemp)
cat > "$CONF" <<C
db-uri="postgres://authenticator:local-only@$PGHOST:$PGPORT/collection_live"
db-schemas="public"
db-anon-role="anon"
db-extra-search-path="public,extensions"
db-max-rows=1000
jwt-secret="$JWT_SECRET"
server-port=3001
C
PIDS=(); trap 'kill "${PIDS[@]}" 2>/dev/null || true; pkill -f next-server || true; rm -f "$CONF"' EXIT
"$AUTH_DIR/auth" serve >/tmp/gotrue.log 2>&1 & PIDS+=($!)
"$POSTGREST" "$CONF" >/tmp/pgrst.log 2>&1 & PIDS+=($!)
node "$E2E/proxy.js" & PIDS+=($!)
SUPABASE_SERVICE_ROLE_KEY=$SERVICE_KEY APP_URL=http://localhost:3000 node_modules/.bin/next start -p 3000 >/tmp/next.log 2>&1 & PIDS+=($!)
for i in $(seq 1 60); do curl -s -o /dev/null localhost:3000/login && curl -sf localhost:8000/auth/v1/health >/dev/null && break; sleep 0.5; done
python3 "$E2E/acceptance.py"
python3 "$E2E/navigation.py"
