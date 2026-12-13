#!/usr/bin/env bash
# Prints the Docker endpoint that workspace commands (make up, stop, down, ...)
# use: DOCKER_HOST when set, otherwise the endpoint of the active Docker
# context. Colima, OrbStack, Docker Desktop and rootless Docker have different
# endpoints, so each gets its own state under .state/<host-id>/.
set -euo pipefail

if [ -n "${DOCKER_HOST:-}" ]; then
  printf '%s\n' "$DOCKER_HOST"
else
  docker context inspect --format '{{.Endpoints.docker.Host}}'
fi
