#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")"
if ! command -v psql >/dev/null; then
    source /usr/cloudberry-db/cloudberry-env.sh
fi

export PGHOST="${PGHOST:-team-05-nn}"
export PGPORT="${PGPORT:-5432}"
export PGUSER="${PGUSER:-team17}"
export PGDATABASE="${PGDATABASE:-idp}"
source_csv="${HW7_CSV:-/srv/gpfdist/taxi_small.csv}"
csv_stats=$(python3 ../hw-6/csv_stats.py "$source_csv")
read -r csv_rows csv_cents unique_pickups <<< "$csv_stats"
printf 'CSV: %s bytes, %s rows, %s cents, %s unique pickup_at\n' \
    "$(wc -c < "$source_csv" | tr -d '[:space:]')" "$csv_rows" "$csv_cents" "$unique_pickups"

psql -w -X -P pager=off -v ON_ERROR_STOP=1 \
    -v csv_rows="$csv_rows" -v csv_cents="$csv_cents" \
    -v dataset_sql="$(cat sql/dataset.sql)" -f sql/check.sql
echo HW7_DATA_OK
