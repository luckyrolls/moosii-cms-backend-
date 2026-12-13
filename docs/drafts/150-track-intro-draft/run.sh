#!/usr/bin/env bash
# Throwaway local PG17 proof for migration 150 + onward/012 (track-intro drafting).
#
#   bash docs/drafts/150-track-intro-draft/run.sh
#
# Schema-only dump of Moosii (READ-ONLY, post-149) → local cluster on 55450 → 150 applied once per
# domain, onward/012 on onward, with their refusals → both track-intro DB suites. Nothing is written
# to any live project. Reuses the 127 harness's stubs; its README lists the traps.
set -euo pipefail

BIN="${PGBIN:-/c/Program Files/PostgreSQL/17/bin}"
PORT="${PGPORT_TEST:-55450}"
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
M150="$REPO/migrations/150_track_intro_draft_prompt.sql"
M012="$REPO/migrations/onward/012_track_intro_draft_prompt.sql"
apply()  { sql -d "$1" -f "$2" 2>&1 | sed -E 's#^psql:.*[0-9]+: ##'; }
refuse() { local out; out="$(sql -d "$1" -f "$2" 2>&1 || true)"
           grep -q "PRE-CHECK: $3" <<<"$out" && echo "refused as expected: $3" || { echo "NOT REFUSED ($3): $out"; exit 1; }; }

createdb.exe "${H[@]}" base
sql -d base -f "$REPO/docs/drafts/127-test-accounts/stubs.sql"
psql.exe "${H[@]}" -X -q -d base -f "$WORK/schema.sql" > "$WORK/restore.log" 2>&1 || true
grep -iE 'ERROR' "$WORK/restore.log" | grep -viE 'already exists|supabase_admin' | head -5 || true
sql -d base -f "$REPO/docs/drafts/127-test-accounts/defaults.sql"
refuse base "$M150" "app_settings.domain is (absent)"

for domain in moosii financial onward; do
  echo "== $domain =="
  createdb.exe "${H[@]}" -T base "t_$domain"
  sql -d "t_$domain" -c "INSERT INTO public.app_settings (key, value) VALUES ('domain', '$domain')"
  if [ "$domain" = onward ]; then refuse t_onward "$M012" "prompt_blocks does not accept track_intro"
  else refuse "t_$domain" "$M012" "app_settings.domain is '$domain'"; fi
  apply "t_$domain" "$M150"
  if [ "$domain" = onward ]; then
    apply t_onward "$M012"
    refuse t_onward "$M012" "track-intro prompt rows already exist"
  fi
  refuse "t_$domain" "$M150" "track-intro prompt rows already exist"
done

cd "$REPO"
TRACK_INTRO_TEST_DB_URL="postgresql://postgres@localhost:$PORT/t_moosii" \
  node --import tsx --test src/lib/__tests__/trackIntros.db.test.ts src/lib/__tests__/trackIntroDraft.db.test.ts
