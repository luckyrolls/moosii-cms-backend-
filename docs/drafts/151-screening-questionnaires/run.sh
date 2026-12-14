#!/usr/bin/env bash
# Throwaway local PG17 proof for migrations 151 (schema) + 152 (seed), screening questionnaires.
#
#   bash docs/drafts/151-screening-questionnaires/run.sh
#
# Moosii dumps (READ-ONLY): the public schema, plus the content rows the PRE-CHECKs look at
# (tracks, lessons, questionnaires; no user data) -> local cluster on 55451 -> 151 then 152, once per
# domain, with their refusals. Nothing is written to any live project. Reuses the 127 stubs.
set -euo pipefail

BIN="${PGBIN:-/c/Program Files/PostgreSQL/17/bin}"
PORT="${PGPORT_TEST:-55451}"
WORK="${WORK:-$(mktemp -d)}"
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
export PGCLIENTENCODING=UTF8 PATH="$BIN:$PATH"

DBURL="$(grep -m1 '^MOOSII_DB_URL=' "$REPO/.env.moosii" | cut -d= -f2- | tr -d '"\r')"
[ -n "$DBURL" ] || { echo "MOOSII_DB_URL not set in .env.moosii"; exit 1; }

pg_dump.exe "$DBURL" --schema-only --schema=public --no-owner --no-comments -f "$WORK/schema.sql"
pg_dump.exe "$DBURL" --data-only --disable-triggers --no-owner -f "$WORK/data.sql" \
  -t public.tracks -t public.lessons -t public.questionnaire -t public.questionnaire_questions \
  -t public.questionnaire_answers -t public.questionnaire_response -t public.questionnaire_answer_actions
initdb.exe -D "$WORK/data" -U postgres -A trust -E UTF8 --no-locale > "$WORK/initdb.log" 2>&1
pg_ctl.exe -D "$WORK/data" -o "-p $PORT -c listen_addresses=localhost" -l "$WORK/server.log" start > "$WORK/pgctl.log" 2>&1
trap 'pg_ctl.exe -D "$WORK/data" stop -m immediate >/dev/null 2>&1 || true' EXIT
until pg_isready.exe -h localhost -p "$PORT" >/dev/null 2>&1; do sleep 0.2; done

H=(-w -h localhost -p "$PORT" -U postgres)
sql() { psql.exe "${H[@]}" -X -q -v ON_ERROR_STOP=1 "$@"; }
M151="$REPO/migrations/151_screening_questionnaires.sql"
M152="$REPO/migrations/152_screening_0_12_weeks_seed.sql"
apply()  { sql -d "$1" -f "$2" 2>&1 | sed -E 's#^psql:.*[0-9]+: ##'; }
refuse() { local out; out="$(sql -d "$1" -f "$2" 2>&1 || true)"
           grep -qF "$3" <<<"$out" && echo "refused as expected: $3" || { echo "NOT REFUSED ($3): $out"; exit 1; }; }
count()  { sql -d "$1" -At -c "SELECT concat_ws('/', (SELECT count(*) FROM questionnaire), (SELECT count(*) FROM questionnaire_questions), (SELECT count(*) FROM questionnaire_answers), (SELECT count(*) FROM questionnaire_risk_bands), (SELECT count(*) FROM questionnaire_answer_risk_floors))"; }

createdb.exe "${H[@]}" base
sql -d base -f "$REPO/docs/drafts/127-test-accounts/stubs.sql"
psql.exe "${H[@]}" -X -q -d base -f "$WORK/schema.sql" > "$WORK/restore.log" 2>&1 || true
grep -iE 'ERROR' "$WORK/restore.log" | grep -viE 'already exists|supabase_admin' | head -5 || true
sql -d base -f "$REPO/docs/drafts/127-test-accounts/defaults.sql"
sql -d base -f "$WORK/data.sql" > /dev/null
refuse base "$M151" "151 PRE-CHECK: app_settings.domain is (absent)"

for domain in financial onward moosii; do
  echo "== $domain =="
  createdb.exe "${H[@]}" -T base "t_$domain"
  sql -d "t_$domain" -c "INSERT INTO public.app_settings (key, value) VALUES ('domain', '$domain')"
  if [ -f "$M152" ] && [ "$domain" = moosii ]; then refuse t_moosii "$M152" "152 PRE-CHECK: apply 151 first"; fi
  apply "t_$domain" "$M151"
  refuse "t_$domain" "$M151" "151 PRE-CHECK: some of this migration already exists"
  [ -f "$M152" ] || continue
  echo "rows (questionnaires/questions/answers/bands/floors) before 152: $(count "t_$domain")"
  if [ "$domain" = moosii ]; then createdb.exe "${H[@]}" -T t_moosii t_bad; fi
  apply "t_$domain" "$M152"
  echo "rows after 152: $(count "t_$domain")"
done

if [ -f "$M152" ]; then
  COG="'c13d8112-9822-42c8-91bf-e157dafb0e46'"
  echo "== 152 refusals on moosii =="
  refuse t_moosii "$M152" "these item codes already exist"
  sql -d t_bad -c "UPDATE tracks SET archived_at = now() WHERE id = $COG"
  refuse t_bad "$M152" "host track missing, archived or not in the live group: c13d8112"
  sql -d t_bad -c "UPDATE tracks SET archived_at = NULL WHERE id = $COG"
  sql -d t_bad -c "UPDATE lessons SET priority = 380 WHERE id = (SELECT id FROM lessons WHERE track_id = $COG ORDER BY priority LIMIT 1)"
  refuse t_bad "$M152" "a target priority is already taken: Cognitive"
  sql -d t_bad -c "UPDATE lessons SET priority = 381 WHERE track_id = $COG AND priority = 380"
  (export PGCLIENTENCODING=WIN1252; refuse t_bad "$M152" "the stored wording differs from the document")
  echo "rows after the refusals: $(count t_bad)"

  echo "== moosii after 152 =="
  echo "pool rows of the 20 that rebuildMlp's is_published filter would let through: $(sql -d t_moosii -At -c "SELECT count(*) FILTER (WHERE is_published) || ' of ' || count(*) FROM mlp_item_pool WHERE item_id IN (SELECT questionnaire_id FROM questionnaire_questions WHERE item_code IS NOT NULL)")"
  sql -d t_moosii -c "DELETE FROM questionnaire WHERE id IN (SELECT questionnaire_id FROM questionnaire_questions WHERE item_code IS NOT NULL)"
  echo "rows after the documented undo: $(count t_moosii)"
fi
