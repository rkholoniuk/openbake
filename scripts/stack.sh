#!/usr/bin/env bash
# The control-plane stack: make start | stack-stop | stack-status | stack-logs
# (docs/design/ui-roadmap.md 4.1, 4.3; docs/design/implementation-plan.md S0).
#
#   scripts/stack.sh start|stop|status|logs|project|down-test|docker-host
#
# OPENBAKE_PORT         published loopback port (default 7080; a second installation needs another)
# OPENBAKE_STACK_STATE  state directory (default .state/stack; tests use a temporary one)
#
# The stack always runs on a local daemon, whatever DOCKER_HOST says: an ssh:// workspace
# endpoint is never the stack's host (ui-roadmap.md 4.3 step 4). The endpoint is resolved once
# and exported as DOCKER_HOST, so every later docker call (build, inspect, Compose) uses it.
set -euo pipefail

cd "$(dirname "$0")/.."
repo=$(pwd -P)
state=${OPENBAKE_STACK_STATE:-$repo/.state/stack}
compose_file=$repo/stack/compose.yaml
port=${OPENBAKE_PORT:-7080}
# Values Compose interpolates. They come only from the generated env file: a stale exported
# value must not pick the image or the installation.
reserved=(OPENBAKE_INSTALLATION OPENBAKE_PORT OPENBAKE_ORIGIN OPENBAKE_SERVER_IMAGE
  COMPOSE_PROJECT_NAME COMPOSE_FILE COMPOSE_PROFILES COMPOSE_ENV_FILES)

die() { echo "stack: $*" >&2; exit 1; }

# The local endpoint comes from the host facts (scripts/host-facts.sh, web-app.md 3.1): a local
# DOCKER_HOST, else the selected context, which must be local. Every later call is pinned to it.
resolve_local_docker() {
  # --local: only the stack's daemon, so a remote or unsupported workspace endpoint never stops
  # start, stop or status.
  host_facts=$(bash "$repo/scripts/host-facts.sh" --local) || die "cannot detect the local Docker endpoint (scripts/host-facts.sh)"
  local endpoint
  endpoint=$(sed -n 's/^OPENBAKE_LOCAL_ENDPOINT=//p' <<< "$host_facts")
  [[ "$endpoint" == unix://* || "$endpoint" == npipe://* ]] || die "the host facts name no local Docker endpoint"
  if [[ -n "${DOCKER_HOST:-}" && "$DOCKER_HOST" != "$endpoint" ]]; then
    echo "stack: DOCKER_HOST names a remote daemon; the stack uses the local one instead" >&2
  fi
  export DOCKER_HOST=$endpoint
  unset DOCKER_CONTEXT
}

version_at_least() { # version_at_least <have> <major> <minor>
  local have=${1#v} major minor
  major=${have%%.*}
  minor=${have#*.}
  minor=${minor%%.*}
  [[ "$major" =~ ^[0-9]+$ && "$minor" =~ ^[0-9]+$ ]] || return 1
  ((major > $2 || (major == $2 && minor >= $3)))
}

check_docker() {
  local engine compose
  engine=$(docker version --format '{{.Server.Version}}' 2> /dev/null) || die "cannot reach the Docker daemon"
  # Engine 28 closes access from the LAN to ports published on 127.0.0.1 (ui-roadmap.md 7.1).
  version_at_least "$engine" 28 0 || die "Docker Engine $engine is too old for the stack; 28 or later is needed"
  compose=$(docker compose version --short 2> /dev/null) ||
    die "Docker Compose is missing; install the docker-compose-plugin package or Docker Desktop"
  # 2.20: `up --wait` with one-shot dependencies. Shared mode will need 2.24 (`!reset`).
  version_at_least "$compose" 2 20 || die "Docker Compose $compose is too old; 2.20 or later is needed"
}

check_port() {
  # Decimal without leading zeros (bash reads 0-prefixed numbers as octal).
  if [[ ! "$port" =~ ^[1-9][0-9]{0,4}$ ]] || ((10#$port > 65535)); then
    die "OPENBAKE_PORT must be 1-65535"
  fi
}

read_installation() {
  local file=$state/installation path
  [[ -f "$file" ]] || return 1
  installation_id=$(sed -n 's/^id=//p' "$file")
  path=$(sed -n 's/^path=//p' "$file")
  [[ "$installation_id" =~ ^[0-9a-f]{32}$ ]] || die "$file is damaged: no valid id"
  [[ "$path" == "$repo" ]] || die "$file belongs to another checkout; remove $state to create a new installation here"
}

create_installation() {
  local tmp
  installation_id=$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')
  tmp=$(mktemp "$state/installation.XXXXXX")
  printf 'id=%s\npath=%s\n' "$installation_id" "$repo" > "$tmp"
  mv "$tmp" "$state/installation"
  echo "stack: new installation ${installation_id:0:12}"
}

# One start at a time per installation (mkdir is atomic everywhere; flock is not on macOS).
lock() {
  mkdir -p "$state"
  chmod 0700 "$state"
  mkdir "$state/lock" 2> /dev/null || die "another start of this installation is running (remove $state/lock if it is not)"
  trap 'rmdir "$state/lock"' EXIT
}

project() { echo "openbake-${installation_id:0:12}"; }

compose() {
  env "${reserved[@]/#/-u}" docker compose --project-name "$(project)" --file "$compose_file" \
    --env-file "$state/compose.env" "$@"
}

start() {
  check_docker
  check_port
  lock
  read_installation || create_installation
  # Built locally until T9 publishes it. Compose gets the image ID of this build, read from the
  # build's own metadata, so a concurrent build elsewhere cannot swap the image. The build is
  # tagged only with this installation's own name, never the shared openbake-server:local:
  # with the containerd store an image without any name can be removed, and another build
  # could move a shared tag before this one is recorded.
  local metadata image tmp
  metadata=$(mktemp "$state/bake.XXXXXX")
  docker buildx bake -f images/docker-bake.hcl --load --metadata-file "$metadata" \
    --set "server.tags=openbake-server:$(project)" server > /dev/null
  # The image ID is the config digest with the classic image store and the manifest digest
  # with the containerd store; take the one this daemon uses and check that it exists.
  image=$(grep -o '"containerimage.config.digest": *"sha256:[0-9a-f]*"' "$metadata" | grep -o 'sha256:[0-9a-f]*' || true)
  [[ -n "$image" ]] || image=$(grep -o '"containerimage.digest": *"sha256:[0-9a-f]*"' "$metadata" | grep -o 'sha256:[0-9a-f]*' || true)
  rm -f "$metadata"
  [[ "$image" =~ ^sha256:[0-9a-f]{64}$ ]] || die "the build did not report an image digest"
  docker image inspect "$image" > /dev/null 2>&1 || die "the image the build reported is not on the daemon"
  local origin="http://openbake.localhost:$port"
  [[ "$port" != 80 ]] || origin="http://openbake.localhost" # browsers omit the default port
  tmp=$(mktemp "$state/compose.env.XXXXXX")
  printf 'OPENBAKE_INSTALLATION=%s\nOPENBAKE_PORT=%s\nOPENBAKE_ORIGIN=%s\nOPENBAKE_SERVER_IMAGE=%s\n' \
    "$installation_id" "$port" "$origin" "$image" > "$tmp"
  mv "$tmp" "$state/compose.env"
  # The local facts this start used (ui-roadmap.md 4.3 step 1); no secrets. The executor's
  # workspace facts are added with it (S6).
  tmp=$(mktemp "$state/facts.env.XXXXXX")
  printf '%s\n' "$host_facts" > "$tmp"
  mv "$tmp" "$state/facts.env"
  compose up --detach --wait --remove-orphans
  echo "stack: $(project) is up at $origin"
}

require_installation() {
  read_installation || die "no installation in $state; run make start"
  [[ -f "$state/compose.env" ]] || die "$state/compose.env is missing; run make start"
}

resolve_local_docker
case "${1:-}" in
  start) start ;;
  stop) require_installation; compose stop ;;
  status) require_installation; compose ps --all ;;
  logs) require_installation; compose logs --tail=200 ;;
  project) require_installation; project ;;
  # For tests/stack.sh only: removes the installation's containers and volumes.
  down-test)
    # Only for a temporary state directory that tests/stack.sh created and marked.
    [[ -n "${OPENBAKE_STACK_STATE:-}" && "$state" != "$repo/.state/stack" && -f "$state/stack-test-marker" ]] ||
      die "down-test removes volumes and runs only on a marked test state directory"
    require_installation
    compose down --volumes --remove-orphans
    docker image rm "openbake-server:$(project)" > /dev/null 2>&1 || true
    ;;
  # For tests/stack.sh only: the resolved local endpoint.
  docker-host) echo "$DOCKER_HOST" ;;
  *) die "usage: $0 start|stop|status|logs|project" ;;
esac
