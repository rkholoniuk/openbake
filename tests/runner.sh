#!/usr/bin/env bash
# Smoke test of the ws-runner image and its contract (make runner-test; implementation-plan.md S1,
# web-app.md 5.1 and 5.2). Runs on the local daemon; the full workspace lifecycle through the
# runner is `WS_RUNNER=1 make test-workspace`.
set -euo pipefail
cd "$(dirname "$0")/.."

fail() { echo "FAIL: $*" >&2; exit 1; }
ok() { echo "ok: $*"; }

echo "== host facts"
facts=$(bash scripts/host-facts.sh) || fail "host-facts.sh failed"
fact() { sed -n "s/^$1=//p" <<< "$facts"; }
for key in ENDPOINT ENDPOINT_KIND HOST_ID LOCAL_ENDPOINT SOCKET HOST_OS VM_BACKED ROOTLESS RUN_AS \
  SOCKET_GID HOME REPO; do
  grep -q "^OPENBAKE_$key=" <<< "$facts" || fail "OPENBAKE_$key is missing"
done
[[ "$(fact OPENBAKE_REPO)" == "$(pwd -P)" ]] || fail "OPENBAKE_REPO is not this checkout"
[[ "$(fact OPENBAKE_LOCAL_ENDPOINT)" == unix://* ]] || fail "the local endpoint is not a unix socket"
[[ "$(fact OPENBAKE_RUN_AS)" =~ ^[0-9]+:[0-9]+$ ]] || fail "OPENBAKE_RUN_AS is not uid:gid"
# The workspace endpoint and its host id match what workspace.sh computes on the host today.
[[ "$(fact OPENBAKE_ENDPOINT)" == "$(bash scripts/docker-endpoint.sh)" ]] || fail "endpoint differs from docker-endpoint.sh"
# A remote DOCKER_HOST is the workspace endpoint, never the runner's daemon.
remote=$(DOCKER_HOST=ssh://nobody@192.0.2.1 bash scripts/host-facts.sh)
[[ "$(sed -n 's/^OPENBAKE_ENDPOINT_KIND=//p' <<< "$remote")" == ssh ]] || fail "ssh:// is not reported as kind ssh"
[[ "$(sed -n 's/^OPENBAKE_LOCAL_ENDPOINT=//p' <<< "$remote")" == unix://* ]] || fail "a remote DOCKER_HOST became the local endpoint"
if out=$(DOCKER_HOST=ssh://nobody:openbake-pw-sentinel@192.0.2.1 bash scripts/host-facts.sh 2>&1); then
  fail "a DOCKER_HOST with a password was accepted"
fi
[[ "$out" != *openbake-pw-sentinel* ]] || fail "the password in DOCKER_HOST was echoed"
for url in SSH://nobody:openbake-pw-sentinel@192.0.2.1 TCP://nobody:openbake-pw-sentinel@192.0.2.1:2376 \
  ssh:/nobody:openbake-pw-sentinel@192.0.2.1; do
  for cmd in "bash scripts/host-facts.sh" "bash scripts/host-facts.sh --local" "make --no-print-directory ls"; do
    if out=$(DOCKER_HOST=$url $cmd 2>&1); then fail "$cmd accepted a password in $url"; fi
    [[ "$out" != *openbake-pw-sentinel* ]] || fail "$cmd echoed the password in $url: $out"
  done
done
ok "host facts are complete, keep the remote endpoint apart from the local daemon and refuse passwords"

echo "== tools in the runner"
out=$(bash scripts/runner.sh sh -c 'tofu version | head -1; docker --version; docker buildx version; ssh -V 2>&1; python3 --version')
for tool in OpenTofu "Docker version" "github.com/docker/buildx" OpenSSH Python; do
  [[ "$out" == *"$tool"* ]] || fail "$tool is missing in the runner: $out"
done
ok "OpenTofu, Docker CLI with buildx, OpenSSH and Python are present"

echo "== hardening and user"
out=$(bash scripts/runner.sh sh -c 'id -u; id -g; echo "$HOME"; grep CapEff /proc/self/status; grep NoNewPrivs /proc/self/status
  awk '"'"'$2 == "/" { print "root-mount " $4 }'"'"' /proc/mounts')
want_uid=${facts#*OPENBAKE_RUN_AS=}
want_uid=${want_uid%%:*}
[[ "$(sed -n 1p <<< "$out")" == "$want_uid" ]] || fail "the runner does not run as $want_uid: $out"
[[ "$out" == *"/tmp/ws-home"* ]] || fail "HOME is not on the tmpfs: $out"
[[ "$out" == *"root-mount ro,"* ]] || fail "the root file system is not mounted read-only: $out"
[[ "$out" == *"NoNewPrivs:	1"* ]] || fail "no-new-privileges is not set: $out"
[[ "$out" == *"CapEff:	0000000000000000"* ]] || fail "the runner keeps capabilities: $out"
ok "read-only root, no capabilities, no new privileges, runs as $(fact OPENBAKE_RUN_AS), HOME on tmpfs"

echo "== the image the build produced"
# A WS_REGISTRY override with a tag no bare ws-runner image has: catches the regression that ran
# the bare ws-runner:<tag>. (The registry-prefixed tag exists too, so this does not prove the run
# uses the ID; scripts/runner.sh passes the ID with --pull=never.)
tag=runner-test-$$
registry=example.invalid/openbake-runner-test
! docker image inspect "ws-runner:$tag" > /dev/null 2>&1 || fail "ws-runner:$tag exists already"
out=$(WS_REGISTRY=$registry WS_TAG=$tag bash scripts/runner.sh true 2>&1) ||
  fail "the runner did not start with a WS_REGISTRY override: $out"
docker image rm "$registry/ws-runner:$tag" > /dev/null 2>&1 || true
ok "the runner starts under a WS_REGISTRY override without a bare ws-runner tag"

echo "== stdin and ambient facts"
[[ "$(printf 'piped\n' | bash scripts/runner.sh sh -c 'read -r l; echo "got-$l"')" == got-piped ]] ||
  fail "piped stdin does not reach the runner"
host_ls=$(make --no-print-directory ls) || fail "make ls failed"
stale=$(OPENBAKE_HOST_ID=local-000000000000 OPENBAKE_ENDPOINT=unix:///nonexistent OPENBAKE_HOME=/nonexistent \
  make --no-print-directory ls) || fail "make ls failed with stale OPENBAKE_* variables"
[[ "${stale%%$'\n'*}" == "${host_ls%%$'\n'*}" ]] || fail "exported OPENBAKE_* values changed the host path: $stale"
stale=$(OPENBAKE_IN_RUNNER=1 OPENBAKE_HOST_ID=local-000000000000 OPENBAKE_ENDPOINT=unix:///nonexistent \
  OPENBAKE_HOME=/nonexistent make --no-print-directory ls WS_RUNNER=0) || fail "make ls failed with a stale runner marker"
[[ "${stale%%$'\n'*}" == "${host_ls%%$'\n'*}" ]] || fail "an inherited OPENBAKE_IN_RUNNER changed the host path: $stale"
ok "piped stdin reaches the runner; exported OPENBAKE_* values do not change the host path"

foreign_vol='' fake='' guard_sd=''
cleanup() {
  [ -z "$foreign_vol" ] || docker volume rm "$foreign_vol" > /dev/null 2>&1 || true
  [ -z "$fake" ] || rm -rf -- "$fake"
  [ -z "$guard_sd" ] || rm -rf -- "$guard_sd"
  [ -z "${guard_name:-}" ] || {
    docker rm -f "ws-$guard_name" > /dev/null 2>&1 || true
    docker volume rm "ws-$guard_name-home" > /dev/null 2>&1 || true
  }
}
trap cleanup EXIT

echo "== the host's state snapshot decides in the runner"
# A VM file share can show the runner a state the host has just moved or changed. Forge that by
# overriding the snapshot runner.sh passes, and check every refusal of the guard.
guard_name=runner-guard-$(od -An -N6 -tx1 /dev/urandom | tr -d ' \n')
guard_rel=$(fact OPENBAKE_HOST_ID)/$guard_name
guard_sd=$PWD/.state/$guard_rel
id1=11111111-1111-4111-8111-111111111111
id2=22222222-2222-4222-8222-222222222222
runner_image=ws-runner:local # any image on the daemon; the guard refuses before it is used
refused() { # refused <expected text> <snapshot> <command>: the runner refuses and changes nothing
  local out before
  before=$(find "$guard_sd" -print 2> /dev/null | sort; cat "$guard_sd/ID" 2> /dev/null || true)
  out=$(WS_NAME=$guard_name WS_PROFILE=minimal WS_CONFIRM=yes WS_IMAGE=$runner_image bash scripts/runner.sh \
    env OPENBAKE_STATE_IDS="$2" bash scripts/workspace.sh "$3" 2>&1) &&
    fail "$3 went ahead with snapshot '$2': $out"
  [[ "$out" == *"$1"* ]] || fail "$3 with snapshot '$2' did not say '$1': $out"
  [[ "$(find "$guard_sd" -print 2> /dev/null | sort; cat "$guard_sd/ID" 2> /dev/null || true)" == "$before" ]] ||
    fail "$3 with snapshot '$2' changed the state although it was refused"
  ! docker container inspect "ws-$guard_name" > /dev/null 2>&1 || fail "$3 created a container"
  ! docker volume inspect "ws-$guard_name-home" > /dev/null 2>&1 || fail "$3 created a volume"
}
changed="changed on the host a moment ago"
mkdir -p "$guard_sd"
echo "$id1" > "$guard_sd/ID"
# A new file can take a moment to appear through the share; start once the runner sees it.
for _ in $(seq 20); do
  bash scripts/runner.sh test -s "$guard_sd/ID" 2> /dev/null && break
  sleep 0.5
done
for cmd in up stop down; do
  refused "$changed" v1 "$cmd"                        # the host has no such state any more
  refused "$changed" "v1 $guard_rel=$id2" "$cmd"     # the host has another ID
  refused "no valid ID file" "v1 $guard_rel=" "$cmd" # the host's state has no valid ID
done
rm -f "$guard_sd/ID"
for cmd in stop down; do refused "$changed" v1 "$cmd"; done # only the directory is left
mkdir "$guard_sd/ID"                                         # an ID that cannot be read
for cmd in stop down; do refused "Cannot read" "v1 $guard_rel=$id1" "$cmd"; done
rm -rf -- "$guard_sd"
# With the real snapshot the guard stays out of the way (stop then finds no workspace). A fresh
# state name: the share may still show the old one's files for a few seconds (the point above).
guard_name=$guard_name-ok
guard_sd=$guard_sd-ok
mkdir -p "$guard_sd"
echo "$id1" > "$guard_sd/ID"
out=$(WS_NAME=$guard_name bash scripts/runner.sh bash scripts/workspace.sh stop 2>&1) || true
[[ "$out" == *"no workspace $guard_name"* ]] || fail "stop with a matching snapshot: $out"
rm -rf -- "$guard_sd"
guard_sd=''
ok "up, stop and down refuse when the file share disagrees with the host's snapshot"

echo "== a workspace from another checkout"
# Docker names the volume, so no existing volume can be reused or removed; make ls lists by label.
foreign=runner-test-foreign-$(od -An -N6 -tx1 /dev/urandom | tr -d ' \n')
foreign_vol=$(docker volume create --label ws.managed=true --label "ws.name=$foreign")
out=$(make --no-print-directory ls 2>&1) || fail "make ls failed with another checkout's workspace on the daemon: $out"
[[ "$out" == *"$foreign"*"no state here"* ]] || fail "another checkout's workspace is not listed as such: $out"
ok "make ls lists another checkout's workspace without failing"

echo "== ssh in the runner uses the caller's config and known_hosts"
# A synthetic home under the repo (shared with VM-backed daemons); only its .ssh is used.
fake=$(pwd -P)/.tools/runner-test-home-$$
mkdir -p "$fake/.ssh"
printf 'Host openbake-alias\n  HostName 192.0.2.10\n  User alias-user\n' > "$fake/.ssh/config"
printf '192.0.2.10 ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOpenBakeRunnerTestKeyOnlyNotARealHostKey0\n' > "$fake/.ssh/known_hosts"
docker_config=${DOCKER_CONFIG:-$HOME/.docker}
out=$(HOME=$fake DOCKER_CONFIG=$docker_config DOCKER_HOST=ssh://nobody@192.0.2.1 \
  SSH_AUTH_SOCK='' bash scripts/runner.sh ssh -G openbake-alias 2>&1) || fail "ssh -G failed in the runner: $out"
[[ "$out" == *"hostname 192.0.2.10"* && "$out" == *"user alias-user"* ]] || fail "the runner's ssh ignored the caller's config: $out"
[[ "$out" == *"userknownhostsfile /run/openbake/ssh/known_hosts"* ]] || fail "the runner's ssh ignored the caller's known_hosts: $out"
ok "the runner's ssh reads the caller's config and known_hosts"

echo "== the daemon through the mounted socket"
server=$(bash scripts/runner.sh docker version --format '{{.Server.Version}}') || fail "the runner cannot reach the daemon"
[[ "$server" =~ ^[0-9]+\. ]] || fail "unexpected server version: $server"
bash scripts/runner.sh docker buildx ls > /dev/null || fail "buildx does not work with a read-only root"
ok "Docker $server reachable from the runner; buildx works with a read-only root"

echo "== state paths agree with the host"
host_ls=$(make --no-print-directory ls) || fail "make ls failed"
runner_ls=$(make --no-print-directory ls WS_RUNNER=1) || fail "make ls WS_RUNNER=1 failed"
host_ls=${host_ls%%$'\n'*} runner_ls=${runner_ls%%$'\n'*}
[[ "$host_ls" == "$runner_ls" ]] || fail "the runner sees another state directory: '$runner_ls' vs '$host_ls'"
ok "make ls in the runner uses the host's endpoint and state ($host_ls)"

echo "== log lines stream one by one"
# Each line must arrive about a second after the last, not all at exit (web-app.md 3.4).
first='' lines=0 status=''
while IFS= read -r line; do
  case $line in
    rc=*) status=${line#rc=} ;;
    *) lines=$((lines + 1)); [[ -n "$first" ]] || first=$SECONDS; last=$SECONDS ;;
  esac
done < <(bash scripts/runner.sh python3 -c 'import time
for i in range(3):
    print(i); time.sleep(1)' < /dev/null; echo "rc=$?")
[[ "$status" == 0 && "$lines" == 3 ]] || fail "the producer failed or lost lines (exit $status, $lines lines)"
((last - first >= 1)) || fail "log lines arrived together, not as they were written"
ok "log lines from Python in the runner arrive as they are written"

echo "runner-test: all passed"
