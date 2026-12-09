#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")"
prefix="${1:-}"
if [[ $# -ne 1 || ! "$prefix" =~ ^team17(_[A-Za-z0-9][A-Za-z0-9._-]*)?$ || ${#prefix} -gt 57 ]]; then
  echo "Использование: $0 team17_логин (или $0 team17 при командной сдаче)" >&2
  exit 2
fi

if ! command -v psql >/dev/null; then
  source /usr/cloudberry-db/cloudberry-env.sh
fi

pg_host="${PGHOST:-team-05-nn}"
psql_args=(-X -w -h "$pg_host" -U team17 -d idp -v ON_ERROR_STOP=1)
source_csv=/srv/gpfdist/taxi_small.csv
data_dir=/srv/gpfdist/team17
stage_csv=

cleanup() {
  local exit_code=$?
  if [[ -n "$stage_csv" ]]; then
    if rm -- "$stage_csv" && [[ ! -e "$stage_csv" ]]; then
      printf 'Временный CSV удалён: %s\n' "$stage_csv"
    else
      printf 'Не удалось удалить временный CSV: %s\n' "$stage_csv" >&2
      exit_code=1
    fi
  fi
  if (( exit_code == 0 )); then
    echo "HW6_SUCCESS"
  fi
  exit "$exit_code"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

identity=$(psql "${psql_args[@]}" -At -c "SELECT current_user || '/' || current_database()")
printf 'Учётная запись и база: %s\n' "$identity"
[[ "$identity" == "team17/idp" ]] || { echo "Ожидается team17/idp" >&2; exit 1; }

stage_csv=$(mktemp --suffix=.csv "${data_dir}/${prefix}_taxi.XXXXXXXX")
cp -- "$source_csv" "$stage_csv"
chmod 644 "$stage_csv"

stats=$(python3 csv_stats.py "$stage_csv")
read -r source_rows source_cents pickup_timestamps <<< "$stats"
printf 'Исходный CSV: %s байт, %s строк, выручка %s центов\n' \
  "$(wc -c < "$stage_csv" | tr -d '[:space:]')" "$source_rows" "$source_cents"
printf 'Уникальных значений pickup_at: %s\n' "$pickup_timestamps"

psql "${psql_args[@]}" --single-transaction \
  -v schema=team17 -v external_table="${prefix}_ext" \
  -v trips_table="${prefix}_taxi" -v daily_table="${prefix}_daily" \
  -v gpfdist_url="gpfdist://10.5.0.10:8081/team17/${stage_csv##*/}" \
  -v expected_rows="$source_rows" -v expected_cents="$source_cents" \
  -f sql/load.sql
