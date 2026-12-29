#!/usr/bin/env bash
# make app-test: pytest for app/ against a throwaway Postgres (app/compose.test.yaml).
set -euo pipefail
cd "$(dirname "$0")/.."
project="openbake-app-test-$$"
cleanup() { docker compose -p "$project" -f app/compose.test.yaml down --volumes --remove-orphans > /dev/null 2>&1 || true; }
trap cleanup EXIT
docker compose -p "$project" -f app/compose.test.yaml run --rm test "$@"
