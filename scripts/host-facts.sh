#!/usr/bin/env bash
# Host facts (docs/design/web-app.md 3.1): detected here, on the host, and passed into the runner
# and the stack as variables. Inside a container the Docker endpoint, the OS, HOME and the
# socket all look different, and some of them decide where state lives, so nothing re-detects
# them there.
#
#   scripts/host-facts.sh            KEY=VALUE lines (docker --env-file and Compose env-file format)
#   scripts/host-facts.sh --local    only OPENBAKE_LOCAL_ENDPOINT: the stack's daemon, whatever the
#                                    workspace endpoint is (a remote DOCKER_HOST of any transport
#                                    is ignored there, and npipe:// is accepted)
#
# OPENBAKE_ENDPOINT       the workspace endpoint: DOCKER_HOST, or the active context's endpoint
# OPENBAKE_ENDPOINT_KIND  local | ssh
# OPENBAKE_HOST_ID        <kind>-<sha12 of the endpoint>: .state/<id>/ and ~/.config/ws/<id>/
# OPENBAKE_LOCAL_ENDPOINT the local daemon that runs the runner and the stack (never ssh://)
# OPENBAKE_SOCKET         that daemon's socket as a bind-mount source for containers it runs
# OPENBAKE_HOST_OS        uname -s
# OPENBAKE_VM_BACKED      1 when the local daemon runs in a VM (Docker Desktop, Colima, OrbStack)
# OPENBAKE_ROOTLESS       1 for rootless Docker
# OPENBAKE_RUN_AS         uid:gid for the runner (web-app.md 5.2): 0:0 on VM-backed and rootless
# OPENBAKE_SOCKET_GID     the socket's group, added on a native daemon; empty otherwise
# OPENBAKE_HOME           the caller's HOME
# OPENBAKE_REPO           the repository's absolute path (mounted at the same path)
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd -P)
die() { echo "host-facts: $*" >&2; exit 1; }
mode=${1:-all}
[[ "$mode" == all || "$mode" == --local ]] || die "usage: scripts/host-facts.sh [--local]"

# An endpoint URL with a password would be written to env files and passed to containers.
# Checked before anything is printed, for any scheme spelling (SSH:// as well as ssh://).
[[ ! "${DOCKER_HOST:-}" =~ ^[^@]*:[^@/]*@ ]] || die "DOCKER_HOST carries a password; use an SSH key or agent instead"

# The local daemon: a local DOCKER_HOST, else the selected context, which must be local. A remote
# DOCKER_HOST (ssh://, tcp://, ...) is the workspace endpoint below, never the runner's or the
# stack's daemon.
if [[ "${DOCKER_HOST:-}" == unix://* || "${DOCKER_HOST:-}" == npipe://* ]]; then
  local_endpoint=$DOCKER_HOST
else
  local_endpoint=$(env -u DOCKER_HOST docker ${DOCKER_CONTEXT:+--context "$DOCKER_CONTEXT"} context inspect \
    --format '{{.Endpoints.docker.Host}}' 2> /dev/null) || die "cannot read the Docker context"
  [[ "$local_endpoint" == unix://* || "$local_endpoint" == npipe://* ]] ||
    die "the selected Docker context is not a local daemon; select a local context first"
fi
[[ "$local_endpoint" != *[[:cntrl:]]* ]] || die "the local endpoint contains a control character"
if [[ "$mode" == --local ]]; then
  printf 'OPENBAKE_LOCAL_ENDPOINT=%s\n' "$local_endpoint"
  exit 0
fi
[[ "$local_endpoint" == unix://* ]] || die "the runner needs a unix socket; $local_endpoint is not one"

sha12() { if command -v sha256sum > /dev/null; then sha256sum; else shasum -a 256; fi | cut -c1-12; }

# The workspace endpoint, exactly as scripts/docker-endpoint.sh resolves it today.
endpoint=$(bash "$repo/scripts/docker-endpoint.sh") || die "can't resolve the Docker endpoint (is Docker running?)"
[[ ! "$endpoint" =~ ^[^@]*:[^@/]*@ ]] || die "the Docker endpoint carries a password; use an SSH key or agent instead"
case $endpoint in
  unix://*) kind=local ;;
  ssh://*) kind=ssh ;;
  *)
    # Only a well-formed scheme is printed; anything else (ssh:/user:pw@host) is never echoed.
    scheme=unrecognised
    [[ "$endpoint" =~ ^([A-Za-z][A-Za-z0-9+.-]*):// ]] && scheme="${BASH_REMATCH[1]}://"
    die "the Docker endpoint's transport ($scheme) is not supported; use a local socket or DOCKER_HOST=ssh://user@host"
    ;;
esac
host_id="$kind-$(printf '%s' "$endpoint" | sha12)"

ldocker() { env -u DOCKER_CONTEXT DOCKER_HOST="$local_endpoint" docker "$@"; }

host_os=$(uname -s)
info=$(ldocker info --format '{{.OperatingSystem}}|{{json .SecurityOptions}}' 2> /dev/null) ||
  die "cannot reach the local Docker daemon at $local_endpoint"
vm_backed=0 rootless=0
# On a Mac every daemon runs in a VM; on Linux only Docker Desktop does.
if [[ "$host_os" == Darwin || "${info%%|*}" == *"Docker Desktop"* ]]; then vm_backed=1; fi
if [[ "${info#*|}" == *rootless* ]]; then rootless=1; fi

socket=${local_endpoint#unix://}
socket_gid=
if ((vm_backed)); then
  socket=/var/run/docker.sock # the socket's path inside the VM, where the daemon mounts from
  run_as=0:0                  # file sharing maps writes to the caller
elif ((rootless)); then
  run_as=0:0 # root in the user namespace is the caller
else
  run_as="$(id -u):$(id -g)"
  socket_gid=$(stat -c %g "$socket") || die "cannot read the group of $socket"
fi

emit() { # one line per fact; a value with a newline or other control character is refused
  [[ "$2" != *[[:cntrl:]]* ]] || die "$1 contains a control character"
  printf '%s=%s\n' "$1" "$2"
}
emit OPENBAKE_ENDPOINT "$endpoint"
emit OPENBAKE_ENDPOINT_KIND "$kind"
emit OPENBAKE_HOST_ID "$host_id"
emit OPENBAKE_LOCAL_ENDPOINT "$local_endpoint"
emit OPENBAKE_SOCKET "$socket"
emit OPENBAKE_HOST_OS "$host_os"
emit OPENBAKE_VM_BACKED "$vm_backed"
emit OPENBAKE_ROOTLESS "$rootless"
emit OPENBAKE_RUN_AS "$run_as"
emit OPENBAKE_SOCKET_GID "$socket_gid"
emit OPENBAKE_HOME "$HOME"
emit OPENBAKE_REPO "$repo"
