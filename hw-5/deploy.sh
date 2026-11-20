#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")"
source ../hw-4/config/cluster.env

if [[ "$(hostname -s)" != "$SPARK_HOST" ]]; then
  echo "Запустите скрипт на edge-ноде $SPARK_HOST." >&2
  exit 1
fi

exec 9>.run.lock
flock -n 9 || { echo "Поток hw-5 уже запущен из этой папки." >&2; exit 1; }

if [[ ! -x .venv/bin/python ]]; then
  python_bin="${HW5_PYTHON:-python3}"
  if ! "$python_bin" -c 'import sys; sys.exit(not ((3, 11) <= sys.version_info[:2] < (3, 16)))'; then
    echo "Для Prefect нужен Python 3.11–3.15. Укажите его через HW5_PYTHON." >&2
    exit 1
  fi
  "$python_bin" -m venv .venv
fi

.venv/bin/python -m pip --disable-pip-version-check install -r requirements.txt

export HADOOP_USER HADOOP_HOME SPARK_HOME HIVE_HOST HIVE_HOME HS2_PORT HIVE_DB
export HW5_INPUT="hdfs://${NN_HOST}:${NN_RPC_PORT}${RAW_SALES_DIR}/sales.csv"
export PREFECT_SERVER_EPHEMERAL_ENABLED=true
export PREFECT_SERVER_ANALYTICS_ENABLED=false
exec .venv/bin/python flow.py
