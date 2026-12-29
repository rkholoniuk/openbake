#!/usr/bin/env bash
# make test-agent: templates/agent and the checklist against the local Docker daemon.
#
# A stand-in agent (the pinned OpenBao image running `sleep`, UID 100) is applied with the
# module, then checked with openbake.deploy.checklist on the real `docker inspect` output:
#   - without the PID limit C12 fails (the provider has no pids_limit), after
#     `docker update --pids-limit` the deployment is ready;
#   - a second plan shows no changes (the image ID does not drift);
#   - the container is alone on its own network and can write its data volume, not its root;
#   - a second deployment gets its own network and cannot reach the first by name;
#   - running = false keeps the volume and network; destroy removes everything.
# Needs ws-tofu:local and openbake-server-test:local (make test-template, make app-test).
set -euo pipefail
cd "$(dirname "$0")/.."
repo=$(pwd -P)

fail() { echo "FAIL: $*" >&2; exit 1; }
ok() { echo "ok: $*"; }

STANDIN=docker.io/openbao/openbao:2.7.4@sha256:6e7c059d654591ae0bc342e9d86d7f8e8c63ecc3353d1b7ea9087da302969908
STANDIN_DIGEST=${STANDIN##*@}
TOFU_IMAGE=${TOFU_IMAGE:-ws-tofu:local}
CHECK_IMAGE=${CHECK_IMAGE:-openbake-server-test:local}
suffix=$(od -An -N4 -tx1 /dev/urandom | tr -d ' \n')
a=obtest-a-$suffix
b=obtest-b-$suffix
work=$repo/.state/test-agent-$suffix

# The daemon's socket as the tofu container sees it: inside a VM (Colima, Docker Desktop) it is
# /var/run/docker.sock; on Linux it is the host path.
endpoint=${DOCKER_HOST:-$(docker context inspect -f '{{.Endpoints.docker.Host}}')}
[[ "$endpoint" == unix://* ]] || fail "test-agent needs a local unix:// Docker endpoint, not $endpoint"
sock=${endpoint#unix://}
[[ "$sock" == "$HOME"/* ]] && sock=/var/run/docker.sock

cleanup() {
  for n in "$a" "$b"; do
    docker rm -f "agent-$n" > /dev/null 2>&1 || true
    docker network rm "agent-$n-net" > /dev/null 2>&1 || true
    docker volume rm "agent-$n-data" "obtest-tfstate-$n" > /dev/null 2>&1 || true
  done
  rm -rf "$work"
}
trap cleanup EXIT

state_id() {
  local u
  u=$(uuidgen 2> /dev/null || cat /proc/sys/kernel/random/uuid)
  tr '[:upper:]' '[:lower:]' <<< "$u"
}
sid_a=$(state_id)
sid_b=$(state_id)

tofu() { # tofu <name> <state-id> <args...>
  local n=$1 sid=$2
  shift 2
  docker run --rm -v "$repo:/src:ro" -v ws-tofu-plugins:/tmp/tofu-plugins \
    -v "obtest-tfstate-$n:/state" -v "$sock:/var/run/docker.sock" \
    -e DOCKER_HOST=unix:///var/run/docker.sock -e TF_DATA_DIR=/state/.tofu \
    -e TF_PLUGIN_CACHE_DIR=/tmp/tofu-plugins -e TF_IN_AUTOMATION=1 -w /src/templates/agent \
    -e TF_VAR_name="$n" -e TF_VAR_owner=tester -e TF_VAR_agent=hermes -e TF_VAR_state_id="$sid" \
    -e TF_VAR_image="$STANDIN" -e TF_VAR_uid=100 -e TF_VAR_data_path=/openbao/file \
    -e TF_VAR_secrets_dir="$work/agents/$n/secrets" \
    -e 'TF_VAR_entrypoint=["sleep"]' -e 'TF_VAR_command=["3600"]' \
    --entrypoint sh "$TOFU_IMAGE" -euc '
      tofu init -input=false -no-color -lockfile=readonly -backend-config=path=/state/terraform.tfstate > /dev/null
      tofu "$@"' tofu "$@"
}

up() { # up <name> <state-id> [extra tofu args]
  local n=$1 sid=$2
  shift 2
  if [ ! -e "$work/agents/$n/secrets/llm.json" ]; then
    mkdir -p "$work/agents/$n/secrets"
    printf 'not-a-secret\n' > "$work/agents/$n/secrets/llm.json"
    chmod 0755 "$work/agents/$n/secrets"
    chmod 0444 "$work/agents/$n/secrets/llm.json"
  fi
  tofu "$n" "$sid" apply -input=false -no-color -auto-approve "$@" > "$work/apply-$n.log" 2>&1 ||
    { cat "$work/apply-$n.log" >&2; fail "tofu apply for $n"; }
}

check() { # check <name> <state-id>: prints the report, returns the checklist's exit code
  local n=$1 sid=$2 d
  d=$work/check-$n
  mkdir -p "$d"
  docker inspect "agent-$n" > "$d/container.json"
  docker network inspect "agent-$n-net" > "$d/network.json"
  docker image inspect "$(docker inspect -f '{{.Image}}' "agent-$n")" > "$d/image.json"
  cat > "$d/expect.json" << EOF
{"owner": "tester", "name": "$n", "state_id": "$sid", "agent": "hermes",
 "allowed_digests": ["$STANDIN_DIGEST"], "uid": 100, "network": "agent-$n-net",
 "data_volume": "agent-$n-data", "secrets_source": "$work/agents/$n/secrets",
 "telegram_allowlist": [111]}
EOF
  docker run --rm --network none --read-only -v "$repo/app/src:/app:ro" -v "$d:/check:ro" \
    -e PYTHONPATH=/app --entrypoint python "$CHECK_IMAGE" -m openbake.deploy.checklist \
    /check/expect.json /check/container.json --network /check/network.json --image /check/image.json \
    --format summary
}

failed() { awk '$2 == "fail" { printf "%s ", $1 }' <<< "$1"; }
status_of() { awk '{ printf "%s=%s ", $1, $2 } END { print "" }' <<< "$1"; }
is() { grep -q "^$2 $3\( \|$\)" <<< "$1"; } # is <report> <id> <status>

mkdir -p "$work"
docker pull -q "$STANDIN" > /dev/null

echo "== apply"
up "$a" "$sid_a"
ok "the module applies on a real daemon"

echo "== checklist before the PID limit"
set +e
report=$(check "$a" "$sid_a")
rc=$?
set -e
status_of "$report"
[ "$rc" = 1 ] || { echo "$report" >&2; fail "the checklist should fail without a PID limit (rc=$rc)"; }
[ "$(failed "$report")" = "C12 " ] || { echo "$report" >&2; fail "only C12 should fail before docker update"; }
ok "only C12 fails before the PID limit is applied"

echo "== checklist after docker update --pids-limit"
docker update --pids-limit 512 "agent-$a" > /dev/null
report=$(check "$a" "$sid_a") || { echo "$report" >&2; fail "the checklist should pass"; }
status_of "$report"
if ! { is "$report" ready true && is "$report" C01 pass && is "$report" C07 pass &&
  is "$report" C12 pass && is "$report" C15 skip; }; then
  echo "$report" >&2
  fail "ready, C01, C07 and C12 pass, C15 skipped"
fi
ok "a module deployment with the PID limit is ready"

echo "== no drift on a second plan"
set +e
tofu "$a" "$sid_a" plan -input=false -no-color -detailed-exitcode > "$work/plan-$a.log" 2>&1
rc=$?
set -e
[ "$rc" = 0 ] || { cat "$work/plan-$a.log" >&2; fail "a second plan shows changes (rc=$rc)"; }
ok "a second plan shows no changes"

echo "== inside the container"
docker exec "agent-$a" sh -c 'touch /openbao/file/probe && rm /openbao/file/probe' ||
  fail "the agent UID cannot write its data volume"
if docker exec "agent-$a" sh -c 'touch /probe' 2> /dev/null; then fail "the root filesystem is writable"; fi
if docker exec "agent-$a" sh -c 'touch /run/secrets/probe' 2> /dev/null; then fail "/run/secrets is writable"; fi
[ "$(docker exec "agent-$a" id -u)" = 100 ] || fail "not running as UID 100"
ok "data volume writable; root filesystem and secrets read-only; UID 100"

echo "== a second deployment is isolated"
up "$b" "$sid_b"
docker update --pids-limit 512 "agent-$b" > /dev/null
[ "$(docker network inspect -f '{{len .Containers}}' "agent-$a-net")" = 1 ] || fail "$a's network has other members"
# Positive control first: the lookup tool must resolve the container's own name. Names end in
# a dot so the host's DNS search domains (GitHub runners have one) are not appended.
resolves() { docker exec "agent-$1" nslookup "agent-$2." > /dev/null 2>&1; }
for _ in 1 2 3 4 5; do resolves "$b" "$b" && break; sleep 1; done
resolves "$b" "$b" || fail "name lookup does not work in the stand-in"
if resolves "$b" "$a"; then fail "$b resolves $a"; fi
check "$b" "$sid_b" > /dev/null || fail "the second deployment's checklist"
ok "two deployments, two networks; neither resolves the other"

echo "== running = false keeps the data, destroy removes it"
up "$a" "$sid_a" -var running=false
docker inspect "agent-$a" > /dev/null 2>&1 && fail "the container still exists"
docker volume inspect "agent-$a-data" > /dev/null || fail "the data volume was removed"
docker network inspect "agent-$a-net" > /dev/null || fail "the network was removed"
tofu "$a" "$sid_a" destroy -input=false -no-color -auto-approve > /dev/null 2>&1 || fail "destroy"
docker volume inspect "agent-$a-data" > /dev/null 2>&1 && fail "the data volume survived destroy"
docker network inspect "agent-$a-net" > /dev/null 2>&1 && fail "the network survived destroy"
docker image inspect "$STANDIN" > /dev/null || fail "destroy removed the image (keep_locally)"
ok "stop keeps volume and network; destroy removes them and keeps the image"

echo "test-agent: all checks passed"
