#!/usr/bin/env bash
# Workspace lifecycle on a Docker endpoint: the Makefile's up, stop, down, ls,
# shell and password targets. OpenTofu applies templates/docker from the
# ws-tofu tool image (Docker is the only prerequisite); state lives in
# .state/<host-id>/<name>/ and the env file in ~/.config/ws/<host-id>/<name>.env.
#
#   scripts/workspace.sh up|stop|down|ls|shell|password
#
# Inputs (set by the Makefile from PROFILE=, NAME=, ...; none of them is a secret):
#   WS_PROFILE  profile (up; defaults to the one the workspace was created with)
#   WS_NAME     workspace name (default: the profile)
#   WS_IMAGE    image reference (default: ws-<profile>:<WS_TAG>, built with make image)
#   WS_REPO     Git URL to clone into ~/workspace/<dir> (up)
#   WS_DIR      checkout directory name under ~/workspace (up, with WS_REPO)
#   WS_ENV      JSON object of non-secret container variables (up)
#   WS_BIND     address for published ports (up; default 127.0.0.1)
#   WS_CONFIRM  yes = don't ask before deleting (down)
# See docs/design/phase1-design.md, section 6.4.
set -euo pipefail

cmd=${1:-}
repo_root=$(cd "$(dirname "$0")/.." && pwd -P)

die() {
  echo "make $cmd: $*" >&2
  exit 1
}

case $cmd in
  up | stop | down | ls | shell | password) ;;
  *) die "usage: scripts/workspace.sh up|stop|down|ls|shell|password" ;;
esac

# --- endpoint and state ------------------------------------------------------
# Host facts (scripts/host-facts.sh, docs/design/web-app.md 3.1) are used only when
# scripts/runner.sh started this in the runner (OPENBAKE_IN_RUNNER=1), where the endpoint, HOME,
# OS and socket look different. On the host, exported OPENBAKE_* values are ignored.
facts=
if [ "${OPENBAKE_IN_RUNNER:-}" = 1 ]; then
  [ -n "${OPENBAKE_HOST_ID:-}" ] || die "the runner started without host facts"
  [[ "${OPENBAKE_STATE_IDS:-}" == v1* ]] || die "the runner started without the host's state snapshot"
  facts=1
fi
if [ -n "$facts" ]; then
  endpoint=$OPENBAKE_ENDPOINT
  host_home=$OPENBAKE_HOME
  # shellcheck disable=SC2153 # set by scripts/host-facts.sh
  host_os=$OPENBAKE_HOST_OS
else
  endpoint=$(bash "$repo_root/scripts/docker-endpoint.sh") || die "can't resolve the Docker endpoint (is Docker running?)"
  host_home=$HOME
  host_os=$(uname -s)
fi
# An endpoint URL with a password (any scheme case) is refused without echoing it: make ls
# and every message print the endpoint.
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

sha12() {
  if command -v sha256sum > /dev/null; then sha256sum; else shasum -a 256; fi | cut -c1-12
}
host_id="$kind-$(printf '%s' "$endpoint" | sha12)"
[ -z "$facts" ] || [ "$host_id" = "$OPENBAKE_HOST_ID" ] || die "host facts do not match the endpoint ($OPENBAKE_HOST_ID, $host_id)"
state_root=$repo_root/.state/$host_id
env_dir=$host_home/.config/ws/$host_id

prefix=${WS_REGISTRY:+$WS_REGISTRY/}
tag=${WS_TAG:-local}

name=${WS_NAME:-${WS_PROFILE:-}}
if [ "$cmd" != ls ]; then
  [ -n "$name" ] || die "NAME= is required"
  [[ $name =~ ^[a-z0-9][a-z0-9_.-]{0,62}$ ]] \
    || die "invalid NAME '$name' (start with a-z or 0-9; then a-z, 0-9, '.', '_', '-'; at most 63 characters)"
fi
sd=$state_root/$name
tfvars=$sd/workspace.tfvars.json
container=ws-$name
volume=ws-$name-home
env_file=$env_dir/$name.env

stored() { # stored <key>: a string value from this workspace's tfvars
  [ -f "$tfvars" ] || return 0
  local pattern="s/^  \"$1\": \"\(.*\)\",\{0,1\}\$/\1/p" out err
  if ! out=$(sed -n "$pattern" "$tfvars" 2>&1); then
    err=$out
    # In the runner only: a file the host has just moved away can still pass the test above
    # (a VM file share's attribute cache), so "no such file" there means absent. Anything
    # else, such as a permission error, stops the command.
    if [ -n "$facts" ] && [[ $err == *"No such file or directory"* ]]; then return 0; fi
    die "cannot read $tfvars: $err"
  fi
  printf '%s\n' "$out"
}

# --- ssh endpoints -----------------------------------------------------------
ssh_cmd=()
if [ "$kind" = ssh ]; then
  ssh_target=${endpoint#ssh://}
  ssh_target=${ssh_target%%/*}
  ssh_port=
  if [[ $ssh_target =~ ^(.*):([0-9]+)$ ]]; then
    ssh_target=${BASH_REMATCH[1]}
    ssh_port=${BASH_REMATCH[2]}
  fi
  ssh_cmd=(ssh -o BatchMode=yes ${ssh_port:+-p "$ssh_port"} "$ssh_target")
fi

remote_env_dir() {
  local home
  # $HOME expands on the remote host
  # shellcheck disable=SC2016
  home=$("${ssh_cmd[@]}" 'printf %s "$HOME"') || die "can't reach $ssh_target over ssh"
  [[ $home =~ ^/[A-Za-z0-9._/-]*$ ]] || die "unexpected remote home directory '$home'"
  printf '%s\n' "$home/.config/ws/$host_id"
}

# --- OpenTofu in the tool image ----------------------------------------------
# The tool container runs on the local Docker daemon. For a local endpoint
# that is the workspace daemon too (socket mounted); for ssh:// the Docker
# provider dials the remote host itself (DOCKER_HOST, SSH agent, known_hosts).
tofu_image=${prefix}ws-tofu:$tag
tool_docker=(docker)
[ "$kind" = ssh ] && tool_docker=(env -u DOCKER_HOST docker)

ensure_tofu_image() {
  # Always bake (cached: about a second) so the image matches images/Dockerfile.
  (cd "$repo_root" && env -u DOCKER_HOST docker buildx bake -f images/docker-bake.hcl --load --progress quiet tofu > /dev/null) \
    || die "building the OpenTofu tool image failed (docker buildx bake tofu)"
}

# Whether the caller has ~/.ssh/<file>. In the runner the host's home is not mounted; the
# runner's fixed-path copies (runner/ssh) tell, while the tool container still gets the host path.
ssh_file_present() {
  if [ -n "$facts" ]; then [ -f "/run/openbake/ssh/$1" ]; else [ -f "$host_home/.ssh/$1" ]; fi
}

tofu_args=()
setup_tofu() {
  local vm_backed=0 rootless=0 sock gid ssh_opts passwd
  # These describe the local daemon, which runs the tool container (also for ssh://).
  if [ -n "$facts" ]; then
    vm_backed=$OPENBAKE_VM_BACKED
    rootless=$OPENBAKE_ROOTLESS
  else
    if [ "$host_os" = Darwin ] || "${tool_docker[@]}" info -f '{{.OperatingSystem}}' 2> /dev/null | grep -q 'Docker Desktop'; then
      vm_backed=1 # the daemon runs in a VM: its socket there is /var/run/docker.sock
    fi
    if "${tool_docker[@]}" info -f '{{.SecurityOptions}}' 2> /dev/null | grep -q rootless; then
      rootless=1
    fi
  fi
  if [ "$kind" = local ]; then
    sock=${endpoint#unix://}
    [ "$vm_backed" = 1 ] && sock=/var/run/docker.sock
    [ -n "$facts" ] && sock=$OPENBAKE_SOCKET
    tofu_args+=(-v "$sock:/var/run/docker.sock" -e DOCKER_HOST=unix:///var/run/docker.sock)
  else
    # The Docker provider runs `ssh` in the tool container: give it the caller's
    # known_hosts and config at fixed paths (ssh_opts, because ssh takes ~/.ssh
    # from the user database, not $HOME) and the SSH agent; key files stay out.
    tofu_args+=(-e "DOCKER_HOST=$endpoint")
    ssh_opts='"-o","BatchMode=yes"'
    if ssh_file_present known_hosts; then
      tofu_args+=(-v "$host_home/.ssh/known_hosts:/tmp/.ssh/known_hosts:ro")
      ssh_opts+=',"-o","UserKnownHostsFile=/tmp/.ssh/known_hosts"'
    fi
    if ssh_file_present config; then
      tofu_args+=(-v "$host_home/.ssh/config:/tmp/.ssh/config:ro")
      ssh_opts+=',"-F","/tmp/.ssh/config"'
    fi
    tofu_args+=(-e "TF_VAR_docker_ssh_opts=[$ssh_opts]")
    if [ -n "$facts" ]; then
      # The agent's path as the daemon sees it, not the runner's own mount of it.
      if [ -n "${OPENBAKE_SSH_AGENT_SOURCE:-}" ]; then
        tofu_args+=(-v "$OPENBAKE_SSH_AGENT_SOURCE:/run/ssh-agent.sock" -e SSH_AUTH_SOCK=/run/ssh-agent.sock)
      fi
    elif [ "$host_os" = Darwin ]; then
      # Docker Desktop and OrbStack forward the macOS agent here (Colima: not by default).
      tofu_args+=(-v /run/host-services/ssh-auth.sock:/run/ssh-agent.sock -e SSH_AUTH_SOCK=/run/ssh-agent.sock)
    elif [ -n "${SSH_AUTH_SOCK:-}" ]; then
      tofu_args+=(-v "$SSH_AUTH_SOCK:/run/ssh-agent.sock" -e SSH_AUTH_SOCK=/run/ssh-agent.sock)
    fi
  fi
  # Files in .state/ must belong to the caller. VM-backed daemons map bind-mount
  # writes to the caller already, and rootless root is the caller.
  if [ "$vm_backed" = 0 ] && [ "$rootless" = 0 ]; then
    tofu_args+=(-u "$(id -u):$(id -g)")
    # OpenSSH refuses to run for a uid without a user entry.
    mkdir -p "$repo_root/.tools"
    passwd=$repo_root/.tools/passwd-$(id -u)
    printf 'root:x:0:0:root:/root:/bin/sh\nws:x:%s:%s:ws:/tmp:/bin/sh\n' "$(id -u)" "$(id -g)" > "$passwd"
    tofu_args+=(-v "$passwd:/etc/passwd:ro")
    if [ "$kind" = local ]; then
      if [ -n "$facts" ]; then gid=$OPENBAKE_SOCKET_GID; else gid=$(stat -c %g "$sock"); fi
      tofu_args+=(--group-add "$gid")
    fi
  fi
  mkdir -p "$repo_root/.tools/tofu-plugins"
  tofu_args+=(
    -v "$repo_root:/src:ro"
    -v "$sd:/src/.state/$host_id/$name"
    -v "$repo_root/.tools/tofu-plugins:/tmp/tofu-plugins"
    -e HOME=/tmp
    -e TF_IN_AUTOMATION=1
    -e TF_PLUGIN_CACHE_DIR=/tmp/tofu-plugins
    -e "TF_DATA_DIR=/src/.state/$host_id/$name/.terraform"
    -e TF_VAR_env
    -w /src/templates/docker
  )
}

tofu() { # tofu <args>: output shown only on failure
  local out
  # The template's env variable (JSON object, non-secret) comes from TF_VAR_env:
  # a value of its own, so WS_ENV can't touch other variables.
  if ! out=$(TF_VAR_env=${TF_VAR_env:-$(cat "$sd/env.json" 2> /dev/null || echo '{}')} \
    "${tool_docker[@]}" run --rm "${tofu_args[@]}" "$tofu_image" "$@" -no-color 2>&1); then
    printf '%s\n' "$out" >&2
    die "tofu $1 failed (output above)"
  fi
}

tofu_init() {
  ensure_tofu_image
  setup_tofu
  tofu init -input=false -lockfile=readonly "-backend-config=path=/src/.state/$host_id/$name/terraform.tfstate"
}

tofu_apply() { # tofu_apply apply|destroy [tfvars file]: default, the variables of the last good up
  # OpenTofu reads a copy under a new name: file-sharing caches (Colima's sshfs)
  # can serve a stale size for a path that was just rewritten.
  local src=${2:-$tfvars} run
  run=run-$(date +%s)-$$-$RANDOM.tfvars.json
  cp "$src" "$sd/$run"
  # shellcheck disable=SC2064 # expand now: the path of this run's copy
  trap "rm -f -- '$sd/$run'" EXIT
  tofu "$1" -input=false -auto-approve "-var-file=/src/.state/$host_id/$name/$run" "${@:3}"
  rm -f -- "$sd/$run"
  trap - EXIT
}

# --- helpers -----------------------------------------------------------------
json_str() {
  local s=$1
  s=${s//\\/\\\\}
  s=${s//\"/\\\"}
  printf '"%s"' "$s"
}

new_uuid() {
  local u
  u=$(uuidgen 2> /dev/null || cat /proc/sys/kernel/random/uuid)
  printf '%s\n' "$u" | tr '[:upper:]' '[:lower:]'
}

running() {
  [ "$(docker container inspect -f '{{.State.Running}}' "$container" 2> /dev/null)" = true ]
}

# In the runner, workspace state IDs come from the host's snapshot (scripts/runner.sh), not
# from the VM file share, which can show a state the host just moved or deleted.
state_id_of() { # state_id_of <host-id>/<name>: the state's ID, empty if it has none
  local t
  if [ -n "$facts" ]; then
    for t in $OPENBAKE_STATE_IDS; do
      [ "${t%%=*}" != "$1" ] || { printf '%s\n' "${t#*=}"; return 0; }
    done
    return 0
  fi
  if [ -s "$repo_root/.state/$1/ID" ]; then cat "$repo_root/.state/$1/ID"; fi
}

state_listed() { # in the runner: the host's snapshot has a state directory <host-id>/<name>
  local t
  for t in $OPENBAKE_STATE_IDS; do [ "${t%%=*}" != "$1" ] || return 0; done
  return 1
}

state_with_id() { # state_with_id <state-id>: the ID file of the state that has it, if any
  local t
  if [ -n "$facts" ]; then
    for t in $OPENBAKE_STATE_IDS; do
      [ "${t#*=}" != "$1" ] || [ "$t" = v1 ] || { printf '%s\n' "$repo_root/.state/${t%%=*}/ID"; return 0; }
    done
    return 0
  fi
  grep -lx -- "$1" "$repo_root"/.state/*/*/ID 2> /dev/null | head -1 || true
}

state_guard() { # in the runner (up, stop, down): the file share must agree with the host's snapshot
  [ -n "$facts" ] || return 0
  local seen='' snap changed
  changed="the workspace state $sd changed on the host a moment ago, and the runner still sees an older copy through the VM file share. Nothing was changed. Run the command again in a few seconds."
  snap=$(state_id_of "$host_id/$name")
  if state_listed "$host_id/$name" && [ -z "$snap" ]; then
    die "the workspace state $sd has no valid ID file (one lowercase UUID). Nothing was changed. Restore or replace the ID file (one lowercase UUID), or run the command on the host instead (WS_RUNNER=0)."
  fi
  if [ -e "$sd/ID" ] || [ -L "$sd/ID" ]; then
    seen=$(cat "$sd/ID" 2> /dev/null) || die "$changed (Cannot read $sd/ID.)"
  fi
  [ "$seen" = "$snap" ] || die "$changed"
  # The host has no such state, but the runner still sees its directory (or files in it).
  if [ -z "$snap" ] && [ -e "$sd" ]; then die "$changed"; fi
}

check_owner() { # check_owner container|volume <name> <state-id>
  local id other
  if [ "$1" = container ]; then
    id=$(docker container inspect -f '{{index .Config.Labels "ws.state-id"}}' "$2" 2> /dev/null) || return 0
  else
    id=$(docker volume inspect -f '{{index .Labels "ws.state-id"}}' "$2" 2> /dev/null) || return 0
  fi
  [ "$id" = "$3" ] && return 0
  if [ -z "$id" ] || [ "$id" = "<no value>" ]; then
    die "$1 $2 already exists and was not created by make up (no ws.state-id label, e.g. from an earlier make run-*). Nothing was changed. Use another NAME=, or remove it with: docker $1 rm $2"
  fi
  other=$(state_with_id "$id")
  if [ -n "$other" ]; then
    die "$1 $2 belongs to the workspace state in $(dirname "$other"), not to $sd. Nothing was changed. Use that state (same Docker endpoint and NAME=), pick another NAME=, or remove the other workspace with make down."
  fi
  die "$1 $2 belongs to a workspace state ($id) that is no longer in .state/. Nothing was changed. To take it over, keeping the home volume: mkdir -p $sd && echo $id > $sd/ID$( [ "$1" = container ] && printf ' && docker rm -f %s' "$2"), then make up again. Or pick another NAME=."
}

ensure_env_file() {
  local pw
  if [ ! -e "$env_file" ]; then
    (umask 077 && mkdir -p "$env_dir")
    pw=$(set +o pipefail; LC_ALL=C tr -dc 'A-Za-z0-9' < /dev/urandom | head -c 24)
    (
      umask 077
      cat > "$env_file" << EOF
# OpenBake workspace env file for $name ($endpoint).
# KEY=VALUE lines only (KEY: A-Z, 0-9, _); values are used literally, never
# evaluated. Add API keys here (ANTHROPIC_API_KEY=..., OPENAI_API_KEY=...).
# GH_TOKEN=... lets git clone and pull private github.com repositories over
# HTTPS (or GIT_TOKEN=... with GIT_TOKEN_HOST=<host> for another host).
# Changes apply when the workspace restarts: make stop NAME=$name && make up NAME=$name
# The file is readable (0644) so the workspace user can read it through the
# bind mount whatever your uid; its directory is 0700, so other users can't.
PASSWORD=$pw
EOF
    )
    echo "Created $env_file (PASSWORD generated; see make password NAME=$name)."
  fi
  chmod 700 "$host_home/.config/ws" "$env_dir"
  chmod 644 "$env_file"
  if [ "$kind" = ssh ]; then
    local rdir
    rdir=$(remote_env_dir)
    "${ssh_cmd[@]}" "umask 077 && mkdir -p '$rdir' && chmod 700 '${rdir%/*}' '$rdir' && cat > '$rdir/$name.env.tmp' && chmod 644 '$rdir/$name.env.tmp' && mv '$rdir/$name.env.tmp' '$rdir/$name.env'" < "$env_file" \
      || die "copying the env file to $ssh_target failed"
    env_file_path=$rdir/$name.env
  else
    env_file_path=$env_file
  fi
}

# --- commands ----------------------------------------------------------------
cmd_up() {
  local profile image_ref image_id state_id prev_profile env_json bind
  prev_profile=$(stored profile)
  profile=${WS_PROFILE:-$prev_profile}
  [ -n "$profile" ] || die "PROFILE= is required for a new workspace"
  [ -f "$repo_root/ansible/profiles/$profile.yml" ] || die "no profile ansible/profiles/$profile.yml"
  if [ -n "$prev_profile" ] && [ "$prev_profile" != "$profile" ]; then
    echo "Workspace $name changes profile from $prev_profile to $profile; its home volume is kept."
  fi

  # IMAGE, BIND and WS_ENV default to what the workspace last ran with, so
  # `make up NAME=x` brings back the same workspace; a profile change resets IMAGE.
  # A standalone assignment, so a failed read stops here instead of falling back to the
  # profile image inside a test.
  saved_image=
  if [ -z "${WS_IMAGE:-}" ] && [ "$profile" = "$prev_profile" ]; then
    saved_image=$(stored image_ref)
  fi
  if [ -n "${WS_IMAGE:-}" ]; then
    image_ref=$WS_IMAGE
  elif [ -n "$saved_image" ]; then
    image_ref=$saved_image
  else
    image_ref=${prefix}ws-$profile:$tag
  fi
  image_id=$(docker image inspect -f '{{.Id}}' "$image_ref" 2> /dev/null) \
    || die "image $image_ref is not on this Docker endpoint. Build it with make image PROFILE=$profile (or pull/load it there and pass IMAGE=)."

  env_json=${WS_ENV:-$(cat "$sd/env.json" 2> /dev/null || echo '{}')}
  if ! [[ $env_json =~ ^[[:space:]]*\{.*\}[[:space:]]*$ ]] || [[ $env_json == *$'\n'* ]]; then
    die "WS_ENV must be a one-line JSON object, e.g. WS_ENV='{\"TZ\":\"UTC\"}'"
  fi
  bind=${WS_BIND:-$(stored bind_address)}
  bind=${bind:-127.0.0.1}
  [[ $bind =~ ^[0-9a-fA-F.:]+$ ]] || die "invalid BIND address '$bind'"

  state_id=$(state_id_of "$host_id/$name")
  [ -n "$state_id" ] || state_id=$(new_uuid)
  check_owner container "$container" "$state_id"
  check_owner volume "$volume" "$state_id"
  # After the ownership checks, so a state the host has moved away is refused with its owner.
  state_guard
  # Only now: a refused up leaves no state directory behind.
  mkdir -p "$sd"
  [ -f "$state_root/ENDPOINT" ] || printf '%s\n' "$endpoint" > "$state_root/ENDPOINT"
  [ -s "$sd/ID" ] || printf '%s\n' "$state_id" > "$sd/ID"

  ensure_env_file

  # Written next to the last good one and kept only if apply succeeds, so a
  # refused up (bad WS_ENV, ...) leaves stop and down working.
  cat > "$tfvars.new" << EOF
{
  "profile": $(json_str "$profile"),
  "name": $(json_str "$name"),
  "image_ref": $(json_str "$image_ref"),
  "image_id": $(json_str "$image_id"),
  "env_file_path": $(json_str "$env_file_path"),
  "bind_address": $(json_str "$bind"),
  "state_id": $(json_str "$state_id")
}
EOF

  echo "Starting workspace $name ($image_ref) on $endpoint"
  tofu_init
  TF_VAR_env=$env_json tofu_apply apply "$tfvars.new" -var running=true
  mv "$tfvars.new" "$tfvars"
  printf '%s\n' "$env_json" > "$sd/env.json"

  local checkout=
  if [ -n "${WS_REPO:-}" ]; then
    clone_repo
  fi
  summary "$image_ref" "$profile" "$checkout"
}

workdir() { docker exec -u user "$container" sh -c 'cat ~/.local/state/ws/workdir 2> /dev/null || true'; }

stop_clone() {
  # Without a terminal, Ctrl-C ends `docker exec` but not the clone inside the
  # container. Cancel only this invocation (ws-repo's WS_CLONE_ID protocol): write
  # the cancel request and wait for its exit record, which ws-repo publishes
  # after git's whole process group is gone and the lock is released. Nothing is
  # signalled from here.
  # shellcheck disable=SC2016 # expanded inside the container
  if docker exec -u user "$container" sh -c '
    s=$HOME/.local/state/ws id=$1
    mkdir -p "$s" && : > "$s/clone.$id.cancel" || exit 2
    i=0
    while [ ! -e "$s/clone.$id.exit" ]; do
      i=$((i + 1))
      [ "$i" -le 150 ] || exit 1
      sleep 0.1
    done
    [ -f "$s/clone.$id.exit" ] && rc=$(cat "$s/clone.$id.exit") || exit 1
    rm -f "$s/clone.$id.exit" "$s/clone.$id.cancel"
    # ws-repo exit codes after which nothing of this clone runs; 75 = not confirmed.
    case $rc in 0 | 2 | 3 | 4 | 5 | 130) exit 0 ;; *) exit 1 ;; esac' sh "$clone_id" > /dev/null 2>&1; then
    echo "make up: clone interrupted; run make up again to retry" >&2
  else
    echo "make up: clone interrupted, but it could not be confirmed stopped within 15 s; check with make shell (or restart the workspace: make stop, then make up) before retrying" >&2
  fi
  exit 130
}

clone_repo() {
  local log status before
  # shellcheck disable=SC2016 # expanded inside the container
  docker exec "$container" sh -c 'f=$(command -v ws-repo) && grep -q WS_CLONE_ID "$f"' > /dev/null 2>&1 \
    || die "the image's ws-repo is missing or too old; rebuild it (make image) and run make up again"
  clone_id=$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')
  before=$(workdir)
  log=$(mktemp)
  trap stop_clone INT TERM
  set +e
  if [ -t 0 ] && [ -t 1 ]; then
    # A terminal: Ctrl-C reaches ws-repo through the pseudo-terminal, and ws-repo
    # stops git's process group (git itself is in its own session).
    docker exec -it -u user -e WS_CLONE_ID="$clone_id" "$container" ws-repo clone "$WS_REPO" ${WS_DIR:+"$WS_DIR"} | tee "$log"
  else
    docker exec -i -u user -e WS_CLONE_ID="$clone_id" "$container" ws-repo clone "$WS_REPO" ${WS_DIR:+"$WS_DIR"} < /dev/null | tee "$log"
  fi
  status=${PIPESTATUS[0]}
  set -e
  trap - INT TERM
  docker exec -u user "$container" sh -c 'rm -f "$HOME/.local/state/ws/clone.$1.exit"' sh "$clone_id" > /dev/null 2>&1 || true
  checkout=$(tr -d '\r' < "$log" | sed -n 's/^ws-repo: status=[a-z]* dir=\([^[:space:]]*\).*/\1/p' | tail -1)
  rm -f "$log"
  if [ "$status" = 0 ] && [ "$(workdir)" != "$before" ]; then
    # Restart so the main process (code-server, ...) opens the checkout.
    docker restart "$container" > /dev/null
  fi
  [ "$status" = 0 ] || die "the workspace is running, but REPO= could not be set up (see above)"
}

summary() { # summary <image> <profile> <checkout>
  local ports
  echo
  echo "Workspace $name is running: container $container, image $1 (profile $2)."
  echo "  shell:     make shell NAME=$name"
  if grep -q '^PASSWORD=' "$env_file" 2> /dev/null; then
    echo "  password:  make password NAME=$name"
  fi
  ports=$(docker port "$container" 2> /dev/null | sed -n 's|^[0-9]*/tcp -> \(.*\)$|\1|p' | sort -u)
  for p in $ports; do
    echo "  url:       http://$p/"
  done
  if [ -n "$ports" ] && [ "$kind" = ssh ]; then
    echo "             (on the remote host's loopback: ssh -L <port>:127.0.0.1:<port> $ssh_target)"
  fi
  [ -n "$3" ] && echo "  checkout:  ~/workspace/$3"
  echo "  env file:  $env_file"
}

cmd_stop() {
  state_guard
  [ -f "$tfvars" ] || die "no workspace $name on $endpoint (make ls)"
  tofu_init
  tofu_apply apply "$tfvars" -var running=false
  echo "Workspace $name stopped: container removed, home volume $volume kept."
}

cmd_down() {
  state_guard
  [ -d "$sd" ] || die "no workspace $name on $endpoint (make ls)"
  if [ "${WS_CONFIRM:-}" != yes ]; then
    [ -t 0 ] || die "this deletes workspace $name and every file in its home volume; add CONFIRM=yes"
    local answer
    read -r -p "Delete workspace $name and its home volume $volume, with every file in it? Type the name to confirm: " answer
    [ "$answer" = "$name" ] || die "not confirmed; nothing was deleted"
  fi
  # A first up that failed half-way only has the .new variables; destroy with them.
  [ -f "$tfvars" ] || [ ! -f "$tfvars.new" ] || cp "$tfvars.new" "$tfvars"
  if [ -f "$tfvars" ]; then
    tofu_init
    tofu_apply destroy
  fi
  if [ "$kind" = ssh ]; then
    local rdir
    if rdir=$( (remote_env_dir) 2> /dev/null) && "${ssh_cmd[@]}" "rm -f '$rdir/$name.env'"; then
      :
    else
      echo "warning: could not remove the env file copy on $ssh_target (~/.config/ws/$host_id/$name.env there)" >&2
    fi
  fi
  rm -rf -- "$sd"
  echo "Workspace $name deleted (container and home volume). Your env file stays: $env_file"
}

cmd_ls() {
  local names n profile cstate vstate
  echo "Docker endpoint: $endpoint (state: .state/$host_id)"
  names=$( {
    for d in "$state_root"/*/; do [ -d "$d" ] && basename "$d"; done
    docker ps -a --filter label=ws.managed=true --format '{{.Label "ws.name"}}'
    docker volume ls --filter label=ws.managed=true --format '{{.Label "ws.name"}}'
  } 2> /dev/null | sort -u)
  if [ -z "$names" ]; then
    echo "No workspaces."
    return
  fi
  printf '%-24s %-10s %-10s %-8s %s\n' NAME PROFILE CONTAINER VOLUME STATE
  for n in $names; do
    # Another checkout's workspace has no tfvars here; a file that exists but can't be read stops.
    profile=
    if [ -e "$state_root/$n/workspace.tfvars.json" ]; then
      profile=$(sed -n 's/^  "profile": "\(.*\)",$/\1/p' "$state_root/$n/workspace.tfvars.json") ||
        die "cannot read $state_root/$n/workspace.tfvars.json"
    fi
    cstate=$(docker container inspect -f '{{.State.Status}}' "ws-$n" 2> /dev/null || echo -)
    if docker volume inspect "ws-$n-home" > /dev/null 2>&1; then vstate=yes; else vstate=-; fi
    if [ -d "$state_root/$n" ]; then
      printf '%-24s %-10s %-10s %-8s %s\n' "$n" "${profile:--}" "$cstate" "$vstate" "ok"
    else
      printf '%-24s %-10s %-10s %-8s %s\n' "$n" - "$cstate" "$vstate" "no state here (other checkout or lost .state/)"
    fi
  done
}

cmd_shell() {
  running || die "workspace $name is not running (make up NAME=$name)"
  local flags=(-i)
  [ -t 0 ] && flags=(-it)
  exec docker exec "${flags[@]}" -u user "$container" ws-init bash -l
}

cmd_password() {
  [ -f "$env_file" ] || die "no env file for $name on $endpoint ($env_file)"
  local pw
  pw=$(sed -n 's/^PASSWORD=//p' "$env_file" | tail -1)
  [ -n "$pw" ] || die "no PASSWORD in $env_file"
  printf '%s\n' "$pw"
}

"cmd_$cmd"
