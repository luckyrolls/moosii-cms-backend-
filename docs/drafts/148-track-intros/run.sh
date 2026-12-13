#!/usr/bin/env bash
# Throwaway local PG17 proof for migrations 148 + 149 (track intros).
#
#   bash docs/drafts/148-track-intros/run.sh
#
# Schema-only dump of Moosii (READ-ONLY, post-147) → local cluster on 55448 → 148 + 149 applied once
# per domain, with their refusals → src/lib/__tests__/trackIntros.db.test.ts. Nothing is written to
# any live project. Reuses the 127 harness's stubs and default privileges; its README lists the traps.
set -euo pipefail

BIN="${PGBIN:-/c/Program Files/PostgreSQL/17/bin}"
PORT="${PGPORT_TEST:-55448}"
WORK="${WORK:-$(mktemp -d)}"
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
export PGCLIENTENCODING=UTF8 PATH="$BIN:$PATH"

DBURL="$(grep -m1 '^MOOSII_DB_URL=' "$REPO/.env.moosii" | cut -d= -f2- | tr -d '"\r')"
[ -n "$DBURL" ] || { echo "MOOSII_DB_URL not set in .env.moosii"; exit 1; }

pg_dump.exe "$DBURL" --schema-only --schema=public --no-owner --no-comments -f "$WORK/schema.sql"
initdb.exe -D "$WORK/data" -U postgres -A trust -E UTF8 --no-locale > "$WORK/initdb.log" 2>&1
pg_ctl.exe -D "$WORK/data" -o "-p $PORT -c listen_addresses=localhost" -l "$WORK/server.log" start > "$WORK/pgctl.log" 2>&1
trap 'pg_ctl.exe -D "$WORK/data" stop -m immediate >/dev/null 2>&1 || true' EXIT
until pg_isready.exe -h localhost -p "$PORT" >/dev/null 2>&1; do sleep 0.2; done

H=(-w -h localhost -p "$PORT" -U postgres)
sql() { psql.exe "${H[@]}" -X -q -v ON_ERROR_STOP=1 "$@"; }
M148="$REPO/migrations/148_track_intros.sql"
M149="$REPO/migrations/149_track_intro_audit_and_reset.sql"
apply()  { sql -d "$1" -f "$2" 2>&1 | sed -E 's#^psql:.*[0-9]+: ##'; }
# A refusal must be the file's OWN pre-check speaking, not any old error.
refuse() { local out; out="$(sql -d "$1" -f "$2" 2>&1 || true)"
           grep -q "PRE-CHECK: $3" <<<"$out" && echo "refused as expected: $3" || { echo "NOT REFUSED ($3): $out"; exit 1; }; }

echo "== restore =="
createdb.exe "${H[@]}" base
sql -d base -f "$REPO/docs/drafts/127-test-accounts/stubs.sql"
psql.exe "${H[@]}" -X -q -d base -f "$WORK/schema.sql" > "$WORK/restore.log" 2>&1 || true
grep -iE 'ERROR' "$WORK/restore.log" | grep -viE 'already exists|supabase_admin' | head -5 || true
sql -d base -f "$REPO/docs/drafts/127-test-accounts/defaults.sql"

for domain in moosii financial onward; do
  echo "== $domain =="
  createdb.exe "${H[@]}" -T base "t_$domain"
  sql -d "t_$domain" -c "INSERT INTO public.app_settings (key, value) VALUES ('domain', '$domain')"
  refuse "t_$domain" "$M149" "track_intros and/or user_track_intro_seen are missing"
  apply  "t_$domain" "$M148"
  refuse "t_$domain" "$M148" "public.track_intros already exists"
  apply  "t_$domain" "$M149"
  refuse "t_$domain" "$M149" "content_approvals_entity_type_check is not 126's definition"
done

echo "== no domain row, and an unknown reset body =="
createdb.exe "${H[@]}" -T base t_bad
refuse t_bad "$M148" "app_settings.domain is (absent)"
sql -d t_bad -c "INSERT INTO public.app_settings (key, value) VALUES ('domain', 'moosii')"
apply t_bad "$M148"
sql -d t_bad -c "CREATE OR REPLACE FUNCTION public.reset_test_account(p_user uuid, p_depth text, p_actor uuid) RETURNS jsonb LANGUAGE sql AS 'SELECT NULL::jsonb'"
refuse t_bad "$M149" "reset_test_account body md5 is"

echo "== behaviour suite =="
cd "$REPO"
TRACK_INTRO_TEST_DB_URL="postgresql://postgres@localhost:$PORT/t_moosii" \
  node --import tsx --test src/lib/__tests__/trackIntros.db.test.ts
