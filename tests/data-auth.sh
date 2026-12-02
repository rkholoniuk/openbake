#!/bin/bash
# Runs inside a disposable data image, with no ports published.
set -euo pipefail

PASSWORD=$(openssl rand -hex 24)
export PASSWORD
ws-sample-data start
trap 'ws-sample-data stop' EXIT
for port in 3000 8501; do
  url="http://127.0.0.1:$port/"
  ready=0
  for _ in {1..60}; do
    if curl --silent --fail --config - --max-time 2 "$url" >/dev/null <<< "user = \"user:$PASSWORD\""; then
      ready=1
      break
    fi
    sleep 1
  done
  (( ready )) || { echo "Authenticated UI on port $port did not start" >&2; exit 1; }
  test "$(curl --silent --output /dev/null --write-out '%{http_code}' "$url")" = 401
done
export PGHOST="$HOME/.local/state/ws-postgres/socket"
test "$(stat -c '%a' "$PGHOST")" = 700
test "$(psql -d postgres -Atc 'SHOW hba_file')" = /etc/ws-pg-hba.conf
test -z "$(psql -d postgres -Atc 'SHOW listen_addresses')"
