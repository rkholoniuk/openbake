#!/usr/bin/env bash
# Runs a command in the ws-runner image with the contract of docs/design/web-app.md 5.1 and 5.2
# (S1 spike; T10 makes it the default path). `make up|stop|down|ls|shell|password WS_RUNNER=1`
# runs scripts/workspace.sh through it.
#
#   scripts/runner.sh <command> [args...]
#
# Host facts come from scripts/host-facts.sh, detected here on the host. The runner runs on the
# local daemon with a read-only root, all capabilities dropped and no new privileges; the repo
# and ~/.config/ws are mounted at their host paths, so paths it hands to the daemon are valid.
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd -P)
die() { echo "runner: $*" >&2; exit 1; }
[[ $# -gt 0 ]] || die "usage: scripts/runner.sh <command> [args...]"

facts_file=$(mktemp)
trap 'rm -f "$facts_file"' EXIT
bash "$repo/scripts/host-facts.sh" > "$facts_file" || die "cannot detect the host facts"
fact() { sed -n "s/^$1=//p" "$facts_file"; }

export DOCKER_HOST
DOCKER_HOST=$(fact OPENBAKE_LOCAL_ENDPOINT)
unset DOCKER_CONTEXT
# Run the image this build produced, by ID and never pulled: a tag can name a stale or foreign
# image (another checkout's build, a WS_REGISTRY override), and the runner gets the socket.
metadata=$(mktemp)
trap 'rm -f "$facts_file" "$metadata"' EXIT
(cd "$repo" && docker buildx bake -f images/docker-bake.hcl --load --progress quiet \
  --metadata-file "$metadata" runner > /dev/null) || die "building the runner image failed (docker buildx bake runner)"
# The image ID is the config digest with the classic store, the manifest digest with containerd.
image=$(grep -o '"containerimage.config.digest": *"sha256:[0-9a-f]*"' "$metadata" | grep -o 'sha256:[0-9a-f]*' || true)
[[ -n "$image" ]] || image=$(grep -o '"containerimage.digest": *"sha256:[0-9a-f]*"' "$metadata" | grep -o 'sha256:[0-9a-f]*' || true)
[[ "$image" =~ ^sha256:[0-9a-f]{64}$ ]] || die "the runner build did not report an image digest"
docker image inspect "$image" > /dev/null 2>&1 || die "the runner image the build reported is not on the daemon"

# The workspace state IDs as the host sees them now. On a VM file share (Colima's sshfs or
# virtiofs) the runner can still see a state file the host changed a moment ago, so it takes
# ownership decisions from this snapshot, which the Docker CLI reads on the host (--env-file).
ids=v1
uuid='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
if [[ -d "$repo/.state" && ! -L "$repo/.state" ]]; then
  for d in "$repo"/.state/*/*/; do
    d=${d%/}
    # Only real directories; a state without a valid ID (a regular file, not a symlink, holding
    # exactly one lowercase UUID) is listed as "<rel>=" so the runner can say so.
    [[ -d "$d" && ! -L "$d" && ! -L "$(dirname "$d")" ]] || continue
    rel=${d#"$repo/.state/"}
    [[ "$rel" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] || continue
    v=''
    if [[ -f "$d/ID" && ! -L "$d/ID" ]]; then
      v=$(< "$d/ID") || die "cannot read $d/ID"
      [[ "$v" =~ $uuid ]] || v=''
    fi
    ids+=" $rel=$v"
  done
fi
printf 'OPENBAKE_STATE_IDS=%s\n' "$ids" >> "$facts_file"

home=$(fact OPENBAKE_HOME)
mkdir -p "$home/.config/ws"
args=(
  --rm --init --pull=never --read-only --tmpfs /tmp --cap-drop ALL --security-opt no-new-privileges:true
  # Ctrl-C reaches the whole process group, as on the host: tini otherwise signals only its
  # child, and a `docker exec` that child started (a clone in the workspace) would run on.
  -e TINI_KILL_PROCESS_GROUP=1
  # Facts are used only in the runner; an exported OPENBAKE_HOST_ID on the host is ignored.
  -e OPENBAKE_IN_RUNNER=1
  --env-file "$facts_file"
  -u "$(fact OPENBAKE_RUN_AS)"
  -v "$(fact OPENBAKE_SOCKET):/var/run/docker.sock"
  -v "$repo:$repo"
  -v "$home/.config/ws:$home/.config/ws"
  -w "$repo"
)
gid=$(fact OPENBAKE_SOCKET_GID)
if [[ -n "$gid" ]]; then
  # Native Linux: the caller's uid needs a passwd entry (OpenSSH refuses one without) and the
  # socket's group. Written here, so the read-only root stays untouched; its own file, since
  # workspace.sh writes the tool container's passwd-<uid> with another home.
  passwd=$repo/.tools/runner-passwd-$(id -u)
  mkdir -p "$repo/.tools"
  printf 'root:x:0:0:root:/root:/bin/sh\nws:x:%s:%s:ws:/tmp/ws-home:/bin/sh\n' "$(id -u)" "$(id -g)" > "$passwd"
  args+=(--group-add "$gid" -v "$passwd:/etc/passwd:ro")
fi
if [[ "$(fact OPENBAKE_ENDPOINT_KIND)" == ssh ]]; then
  # The workspace daemon is remote: the runner and its tool containers dial it over SSH with the
  # caller's agent. config and known_hosts are mounted read-only at the fixed paths the runner's
  # ssh wrapper reads (runner/ssh); key files never enter the runner.
  args+=(-e "DOCKER_HOST=$(fact OPENBAKE_ENDPOINT)")
  for f in known_hosts config; do
    [[ -f "$home/.ssh/$f" ]] && args+=(--mount "type=bind,src=$home/.ssh/$f,dst=/run/openbake/ssh/$f,readonly")
  done
  # The agent socket as the daemon sees it: workspace.sh hands the same source to its tool
  # container (OPENBAKE_SSH_AGENT_SOURCE), not the path inside the runner.
  agent=
  if [[ "$(fact OPENBAKE_HOST_OS)" == Darwin ]]; then
    agent=/run/host-services/ssh-auth.sock # Docker Desktop and OrbStack; Colima: not by default
    args+=(-v "$agent:/run/ssh-agent.sock")
  elif [[ -n "${SSH_AUTH_SOCK:-}" ]]; then
    [[ -S "$SSH_AUTH_SOCK" ]] || die "SSH_AUTH_SOCK is not a socket: $SSH_AUTH_SOCK"
    agent=$SSH_AUTH_SOCK
    args+=(--mount "type=bind,src=$agent,dst=/run/ssh-agent.sock")
  fi
  [[ -z "$agent" ]] || args+=(-e SSH_AUTH_SOCK=/run/ssh-agent.sock -e "OPENBAKE_SSH_AGENT_SOURCE=$agent")
fi
# The Makefile's WS_* inputs (none is a secret) and the image tag.
for v in WS_PROFILE WS_NAME WS_IMAGE WS_REPO WS_DIR WS_BIND WS_CONFIRM WS_ENV WS_TAG WS_REGISTRY; do
  [[ -n "${!v+x}" ]] && args+=(-e "$v")
done
# stdin is always attached, so piped input reaches `make shell` as on the host; a terminal only
# when there is one (the down prompt needs one, or CONFIRM=yes).
args+=(-i)
[[ -t 0 && -t 1 ]] && args+=(-t)

rc=0
docker run "${args[@]}" "$image" "$@" || rc=$?
exit "$rc"
