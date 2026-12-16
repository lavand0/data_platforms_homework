#!/usr/bin/env bash
set -euo pipefail
umask 077

cd "$(dirname "${BASH_SOURCE[0]}")"
source_dir="$PWD"
app_dir="${HW7_APP:-$HOME/hw7-asskogoreva-app}"
mkdir -p "$app_dir"
app_dir="$(cd "$app_dir" && pwd)"
export HW7_RUNTIME="$app_dir/runtime"
export SUPERSET_CONFIG_PATH="$app_dir/superset_config.py"
export FLASK_APP=superset
export OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 MKL_NUM_THREADS=1
export MALLOC_ARENA_MAX="${MALLOC_ARENA_MAX:-2}"
install -d -m 700 "$HW7_RUNTIME" "$app_dir/bin"

# Keep a single writer for this instance's application metadata.
exec 9>"$HW7_RUNTIME/deploy.lock"
flock -n 9 || { echo "An HW7 deployment is already running" >&2; exit 1; }

./check.sh
venv="${HW7_VENV:-$app_dir/.venv}"
if [[ ! -x "$venv/bin/superset" || ! -x "$venv/bin/gunicorn" ]]; then
    uv="${HW7_UV:-$(command -v uv || true)}"
    if [[ -z "$uv" ]]; then
        uv="$app_dir/bin/uv"
        if [[ ! -x "$uv" ]]; then
            curl -fsSL https://astral.sh/uv/install.sh | env UV_UNMANAGED_INSTALL="$app_dir/bin" sh
        fi
    fi
    "$uv" venv --allow-existing --python 3.11 "$venv"
    UV_CONCURRENT_BUILDS=1 UV_CONCURRENT_INSTALLS=1 UV_CONCURRENT_DOWNLOADS=1 \
        RAYON_NUM_THREADS=1 "$uv" pip install --python "$venv/bin/python" \
        'apache-superset==6.0.0' psycopg2-binary 'gunicorn==27.0.1' rich
fi
"$venv/bin/python" -c 'from importlib.metadata import version; assert version("apache-superset") == "6.0.0"'

install -m 600 "$source_dir/superset_config.py" "$SUPERSET_CONFIG_PATH"
if [[ ! -s "$HW7_RUNTIME/secret_key" ]]; then
    openssl rand -hex 48 > "$HW7_RUNTIME/secret_key"
fi
"$venv/bin/superset" db upgrade
"$venv/bin/superset" init
"$venv/bin/python" init_user.py
"$venv/bin/python" build_dashboard.py "$HW7_RUNTIME/dashboard.zip"
"$venv/bin/superset" import-dashboards -p "$HW7_RUNTIME/dashboard.zip" -u user_asskogoreva

port="${HW7_PORT:-18127}"
pid_file="$HW7_RUNTIME/gunicorn.pid"
superset_running() {
    [[ -s "$pid_file" ]] && kill -0 "$(cat "$pid_file")" 2>/dev/null
}
if ! superset_running; then
    if curl -fsS --max-time 2 "http://127.0.0.1:$port/health" >/dev/null 2>&1; then
        printf 'Port %s serves another application. Set HW7_PORT.\n' "$port" >&2
        exit 1
    fi
    "$venv/bin/gunicorn" --daemon --pid "$pid_file" --no-control-socket \
        --bind "127.0.0.1:$port" --workers 1 --threads 4 --timeout 90 \
        --error-logfile "$HW7_RUNTIME/gunicorn.log" 'superset.app:create_app()' 9>&-
fi

for (( attempt=0; attempt<30; attempt++ )); do
    if superset_running && curl -fsS --max-time 2 "http://127.0.0.1:$port/health" >/dev/null 2>&1; then
        printf 'HW7_DEPLOY_OK http://127.0.0.1:%s/superset/dashboard/user_asskogoreva/\n' "$port"
        exit 0
    fi
    sleep 1
done
printf 'Superset health check failed. See %s/gunicorn.log\n' "$HW7_RUNTIME" >&2
exit 1
