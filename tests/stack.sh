#!/usr/bin/env bash
# make stack-test: the control-plane stack on this daemon (docs/design/implementation-plan.md S0).
#
#   the local endpoint wins over a remote DOCKER_HOST; an unknown context is refused;
#   fresh start, healthy; second start keeps the installation and its keys, and ignores stale
#   exported Compose variables; two installations side by side on one daemon;
#   no key value or verifier in any container's environment, command or logs;
#   a service cannot read another's keys; database roles and ownership;
#   a refused Host is not logged; hardened containers, loopback only;
#   a lost database volume stops the start instead of creating a new database.
#
# Uses temporary state directories and ports 17080/17081, and removes what it created.
set -euo pipefail
cd "$(dirname "$0")/.."

tmp=$(mktemp -d)
state_a=$tmp/a state_b=$tmp/b
port_a=${STACK_TEST_PORT_A:-17080} port_b=${STACK_TEST_PORT_B:-17081} port_stall=${STACK_TEST_PORT_STALL:-17082}
fail() { echo "FAIL: $*" >&2; exit 1; }
ok() { echo "ok: $*"; }

echo "== local endpoint"
local_host=$(bash scripts/stack.sh docker-host) || fail "no local Docker endpoint"
# Baseline from the context alone, so an inherited DOCKER_HOST cannot hide the fallback. When
# the current context is not local (only an explicit local socket works), a remote DOCKER_HOST
# must be refused as well, never used.
if context_host=$(env -u DOCKER_HOST bash scripts/stack.sh docker-host 2> /dev/null); then
  [[ "$(env -u DOCKER_HOST DOCKER_HOST=ssh://nobody@192.0.2.1 bash scripts/stack.sh docker-host 2> /dev/null)" == "$context_host" ]] ||
    fail "a remote DOCKER_HOST was used instead of the local context"
elif env -u DOCKER_HOST DOCKER_HOST=ssh://nobody@192.0.2.1 bash scripts/stack.sh docker-host > /dev/null 2>&1; then
  fail "a remote DOCKER_HOST was accepted without a local context to fall back to"
fi
# Any remote transport, not only ssh://, leaves the stack on the local daemon.
if [[ -n "${context_host:-}" ]]; then
  [[ "$(env -u DOCKER_HOST DOCKER_HOST=tcp://192.0.2.1:2376 bash scripts/stack.sh docker-host 2> /dev/null)" == "$context_host" ]] ||
    fail "a tcp:// DOCKER_HOST stopped the stack from using the local context"
fi
# An endpoint URL with a password is refused and never echoed.
if out=$(env -u DOCKER_HOST DOCKER_HOST=ssh://nobody:openbake-pw-sentinel@192.0.2.1 bash scripts/stack.sh docker-host 2>&1); then
  fail "a DOCKER_HOST with a password was accepted"
fi
[[ "$out" != *openbake-pw-sentinel* ]] || fail "the password in DOCKER_HOST was echoed"
if env -u DOCKER_HOST DOCKER_CONTEXT=openbake-test-no-such-context bash scripts/stack.sh docker-host > /dev/null 2>&1; then
  fail "an unknown Docker context was accepted"
fi
[[ "$(DOCKER_HOST=$local_host DOCKER_CONTEXT=openbake-test-no-such-context bash scripts/stack.sh docker-host)" == "$local_host" ]] ||
  fail "a local DOCKER_HOST did not take precedence over DOCKER_CONTEXT"
export DOCKER_HOST=$local_host
unset DOCKER_CONTEXT
ok "the stack resolves one local endpoint"

mkdir -p "$state_a" "$state_b"
touch "$state_a/stack-test-marker" "$state_b/stack-test-marker" # allows scripts/stack.sh down-test
stack() { local state=$1 port=$2; shift 2; OPENBAKE_STACK_STATE=$state OPENBAKE_PORT=$port bash scripts/stack.sh "$@"; }
project_of() { stack "$1" 0 project; }
compose_of() {
  local state=$1; shift
  docker compose -p "$(project_of "$state")" -f stack/compose.yaml --env-file "$state/compose.env" "$@"
}
cleanup() {
  for s in "$state_a" "$state_b"; do
    [[ -f "$s/compose.env" ]] && stack "$s" 0 down-test > /dev/null 2>&1
  done
  rm -rf "$tmp"
}
trap cleanup EXIT

# Minimal HTTP/1.0 client in Bash (/dev/tcp), so the test needs no curl on the host.
# http <port> <method> <host header> <path> [extra header] -> "<status> <body>"
# Bounded by HTTP_DEADLINE seconds in total; each read waits at most the time left. Bash 3.2's
# read returns 1 on a timeout as on end of file, so a failed read at or after the deadline is a
# timeout. A response counts only if its headers are complete and its body is either exactly
# Content-Length long or, without that header (Uvicorn's small error replies), ended by the
# server closing the connection before the deadline. A stalled or cut-off response fails.
http() {
  local port=$1 method=$2 host=$3 path=$4 extra=${5:-} response status head body length line eof=0
  local LC_ALL=C deadline=$((SECONDS + ${HTTP_DEADLINE:-20})) remaining
  exec 3<> "/dev/tcp/127.0.0.1/$port" || return 1
  printf '%s %s HTTP/1.0\r\nHost: %s\r\n%sContent-Length: 0\r\nConnection: close\r\n\r\n' \
    "$method" "$path" "$host" "${extra:+$extra$'\r\n'}" >&3
  response=
  while :; do
    remaining=$((deadline - SECONDS))
    ((remaining > 0)) || { exec 3>&-; return 1; }
    if IFS= read -r -t "$remaining" -u 3 line; then
      response+="$line"$'\n'
    else
      # A timeout may leave the previous line in $line: nothing is appended unless the
      # read ended before the deadline, which is a real end of file.
      ((SECONDS < deadline)) || { exec 3>&-; return 1; }
      response+="$line"
      eof=1
      break
    fi
  done
  exec 3>&-
  [[ "$response" == *$'\r\n\r\n'* ]] || return 1
  head=${response%%$'\r\n\r\n'*}
  body=${response#*$'\r\n\r\n'}
  length=$(printf '%s\n' "$head" | tr -d '\r' | sed -n 's/^[Cc]ontent-[Ll]ength: *\([0-9][0-9]*\)$/\1/p')
  if [[ -n "$length" ]]; then
    [[ "${#body}" == "$length" ]] || return 1
  else
    ((eof)) || return 1
  fi
  status=${response#HTTP/1.? }
  status=${status%% *}
  printf '%s %s\n' "$status" "$body"
}
healthz() {
  local out
  out=$(http "$1" GET "openbake.localhost:$1" /healthz) || return 1
  [[ "$out" == "200 "* ]] || return 1
  echo "${out#200 }"
}
# The image ID an installation's start recorded; helpers use it rather than a shared tag.
image_of() { sed -n 's/^OPENBAKE_SERVER_IMAGE=//p' "$1/compose.env"; }
key_value() { # one key's value from an installation's keys volume (test only)
  docker run --rm --user 0 -v "$(project_of "$1")_keys:/keys:ro" --entrypoint cat \
    "$(image_of "$1")" "/keys/$2"
}
psql_a() { compose_of "$state_a" exec -T postgres psql -X -qAt -h /tmp -U postgres -d openbake -c "$1"; }

echo "== fresh start"
stack "$state_a" "$port_a" start > /dev/null
[[ "$(healthz "$port_a")" == *'"status": "ok"'* ]] || fail "healthz not ok after a fresh start"
ok "fresh start is healthy"

id_a=$(project_of "$state_a")
secret_before=$(key_value "$state_a" web/secret_key)

echo "== second start, with stale exported variables"
OPENBAKE_SERVER_IMAGE=sha256:0000000000000000000000000000000000000000000000000000000000000000 \
  OPENBAKE_INSTALLATION=ffffffffffffffffffffffffffffffff COMPOSE_PROJECT_NAME=openbake-wrong \
  stack "$state_a" "$port_a" start > /dev/null
[[ "$(project_of "$state_a")" == "$id_a" ]] || fail "the installation changed on a second start"
[[ "$(key_value "$state_a" web/secret_key)" == "$secret_before" ]] || fail "keys were re-created"
keygen_log=$(compose_of "$state_a" logs --no-color keygen)
[[ "$keygen_log" == *"key inventory complete"* ]] || fail "keygen did not report a complete inventory"
[[ "$(healthz "$port_a")" == *'"status": "ok"'* ]] || fail "healthz not ok after a second start"
ok "second start keeps the installation and its keys and ignores stale variables"

echo "== two installations on one daemon"
stack "$state_b" "$port_b" start > /dev/null
[[ "$(project_of "$state_b")" != "$id_a" ]] || fail "second installation reused the first one's project"
healthz "$port_a" > /dev/null || fail "first installation unhealthy after the second started"
healthz "$port_b" > /dev/null || fail "second installation unhealthy"
[[ "$(key_value "$state_b" web/secret_key)" != "$secret_before" ]] || fail "installations share keys"
for s in "$state_a" "$state_b"; do
  recorded=$(image_of "$s")
  [[ "$(docker image inspect --format '{{.Id}}' "openbake-server:$(project_of "$s")")" == "$recorded" ]] ||
    fail "$(project_of "$s")'s own tag does not name the image it recorded"
  [[ "$(docker inspect --format '{{.Image}}' "$(compose_of "$s" ps --quiet web)")" == "$recorded" ]] ||
    fail "$(project_of "$s")'s web container does not run the image it recorded"
done
ok "two installations run side by side, each on the image it recorded"

echo "== the probe fails on a response that stalls after its status line"
stall=$(docker run --rm -d -p "127.0.0.1:$port_stall:8000" --entrypoint python "$(image_of "$state_a")" -u -c '
import socket, time
s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("0.0.0.0", 8000)); s.listen(4)
print("ready")
c, _ = s.accept()
if c.recv(4096).startswith(b"GET /stall"):
    c.sendall(b"HTTP/1.0 200 OK\r\nContent-Length: 1\r\n\r\n")
    print("sent")
time.sleep(30)
')
for _ in $(seq 1 30); do
  [[ "$(docker logs "$stall" 2>&1)" == *ready* ]] && break
  sleep 1
done
[[ "$(docker logs "$stall" 2>&1)" == *ready* ]] || { docker rm -f "$stall" > /dev/null; fail "the stalling server did not start"; }
began=$SECONDS
if out=$(HTTP_DEADLINE=3 http "$port_stall" GET "openbake.localhost:$port_stall" /stall); then
  docker rm -f "$stall" > /dev/null
  fail "the probe accepted a stalled response: $out"
fi
elapsed=$((SECONDS - began))
sent=$(docker logs "$stall" 2>&1)
docker rm -f "$stall" > /dev/null
[[ "$sent" == *sent* ]] || fail "the stalling server never answered the timed request"
((elapsed >= 2 && elapsed <= 6)) || fail "the probe did not wait for its deadline (${elapsed} s)"
ok "a stalled response fails the probe within its deadline"

echo "== refused Host is not logged"
sentinel="openbake-sentinel-$RANDOM$RANDOM"
code=$(http "$port_a" GET "$sentinel.example" "/$sentinel?$sentinel" | head -n 1 | cut -d' ' -f1)
[[ "$code" == 400 ]] || fail "a foreign Host got $code"
code=$(http "$port_a" GET "openbake.localhost:1" /healthz | head -n 1 | cut -d' ' -f1)
[[ "$code" == 400 ]] || fail "the right host with the wrong port got $code"
code=$(http "$port_a" POST "openbake.localhost:$port_a" "/?$sentinel" "Origin: http://$sentinel.example" | head -n 1 | cut -d' ' -f1)
[[ "$code" == 403 ]] || fail "a cross-origin POST got $code"
logs=$(compose_of "$state_a" logs --no-color 2>&1) || fail "cannot read the logs"
if [[ "$logs" == *"$sentinel"* ]]; then
  grep -F "$sentinel" <<< "$logs" | cut -c1-300 >&2
  fail "a client-chosen Host or path reached the logs"
fi
ok "wrong Host or port refused with 400, cross-origin POST with 403, none of it logged"

echo "== no key values or verifiers in environments, commands or logs"
inspect=""
for c in $(compose_of "$state_a" ps --all --quiet); do
  inspect+=$(docker inspect --format '{{range .Config.Env}}{{println .}}{{end}}{{range .Config.Cmd}}{{println .}}{{end}}{{range .Config.Entrypoint}}{{println .}}{{end}}' "$c") ||
    fail "cannot inspect $c"
done
[[ -n "$inspect" ]] || fail "no container configuration read"
for key in postgres/superuser.pw migrate/db.pw web/db.pw web/secret_key postgres/migrate.scram migrate/web_app.scram; do
  value=$(key_value "$state_a" "$key")
  [[ ${#value} -ge 32 ]] || fail "$key is too short"
  [[ "$inspect" != *"$value"* ]] || fail "$key appears in a container's environment or command"
  [[ "$logs" != *"$value"* ]] || fail "$key appears in the logs"
done
ok "no key value or verifier in any environment, command or log"

echo "== each service reads only its own keys"
compose_of "$state_a" exec -T web cat /keys/web/secret_key > /dev/null || fail "web cannot read its own key"
for other in migrate/db.pw postgres/superuser.pw; do
  if compose_of "$state_a" exec -T web cat "/keys/$other" > /dev/null 2>&1; then
    fail "web can read $other"
  fi
done
if compose_of "$state_a" exec -T postgres cat /keys/web/db.pw > /dev/null 2>&1; then
  fail "postgres can read web/db.pw"
fi
ok "services cannot read each other's keys"

echo "== OpenBao: each deployment reads only its own secrets"
# Runs as bao-setup (its UID, the bao network and the keys volume), with this script on stdin.
bao_py() { compose_of "$state_a" run --rm --no-deps -T --entrypoint python bao-setup -; }
out=$(bao_py << 'PY'
from pathlib import Path
from openbake.secrets.openbao import BaoError, Client, Deployment, READER_POLICY

addr = "http://openbao:8200"
admin = Client(addr, Path("/bao-keys/admin-token").read_text().strip())
alice = Deployment("alice", "hermes", "11111111-1111-4111-8111-111111111111")
bob = Deployment("bob", "hermes", "22222222-2222-4222-8222-222222222222")
for d, v in ((alice, "alice-value"), (bob, "bob-value")):
    admin.ensure_deployment(d)
    admin.write_secrets(d, {"telegram_bot_token": v})
# A sibling whose path starts with alice's: the reader policy must not reach it.
admin.call("POST", f"kv/data/{alice.path}-evil", {"data": {"x": "sibling-value"}})
admin.call("POST", f"kv/data/{bob.path}/nested", {"data": {"x": "nested-value"}})

def denied(fn, status=403):
    try:
        fn()
    except BaoError as e:
        return e.status == status
    return False

role_id, secret_id = admin.issue_login(alice)
job = Client(addr).login(role_id, secret_id)
assert job.read_secrets(alice) == {"telegram_bot_token": "alice-value"}, "alice reads her own"
assert denied(lambda: job.read_secrets(bob)), "alice's job must not read bob's path"
assert denied(lambda: job.call("GET", f"kv/data/{alice.path}-evil")), "nor a sibling with her prefix"
assert denied(lambda: admin.read_secrets(alice)), "the admin token must not read values"
assert denied(lambda: Client(addr).login(role_id, secret_id), 400), "a secret ID works once"
assert denied(lambda: job.put_policy("agent-x", 'path "*" { capabilities = ["read"] }')), "jobs cannot write policies"
# The admin token cannot escalate (checked live against OpenBao 2.7.4 when it was written).
everything = 'path "*" { capabilities = ["create", "read", "update", "delete", "list", "sudo"] }'
assert denied(lambda: admin.put_policy("agent-x", everything)), "admin cannot write policies"
assert denied(lambda: admin.put_policy(READER_POLICY, everything)), "nor change agent-reader"
role = f"auth/approle/role/{alice.role}"
assert denied(lambda: admin.call("POST", "auth/approle/role/agent-y", {"token_policies": ["openbake-agents-admin"]})), "admin cannot attach its own policy"
assert denied(lambda: admin.call("POST", role, {"token_policies": [READER_POLICY, "root"]})), "nor add root"
assert denied(lambda: admin.call("POST", role, {"bind_secret_id": False})), "nor unbind the secret ID"
assert denied(lambda: admin.call("POST", f"{role}/role-id", {"role_id": "known"})), "nor set a role ID"
assert denied(lambda: admin.call("POST", f"{role}/custom-secret-id", {"secret_id": "known"})), "nor a secret ID"
assert denied(lambda: admin.call("POST", "auth/token/create", {"policies": ["openbake-agents-admin"]})), "nor create tokens"
lifetimes = {"token_policies": [READER_POLICY], "token_ttl": "10m", "token_max_ttl": "30m",
             "secret_id_ttl": "10m", "secret_id_num_uses": 1, "token_num_uses": 0}
assert denied(lambda: admin.call("POST", role, {**lifetimes, "secret_id_ttl": "0"})), "nor a secret ID that never expires"
assert denied(lambda: admin.call("POST", role, {**lifetimes, "secret_id_num_uses": 0})), "nor one with unlimited uses"
assert denied(lambda: admin.call("POST", "auth/approle/role/agent-y", {"token_policies": [READER_POLICY]})), "nor a role on default lifetimes"
assert denied(lambda: admin.call("POST", f"{role}/policies", {"token_policies": ["root"]})), "nor reach role sub-endpoints"
admin.delete_deployment(bob)
try:
    admin.issue_login(bob)
    raise AssertionError("a deleted deployment has no login")
except BaoError as e:
    assert e.status in (400, 404), f"a deleted role answers 400 or 404, not {e.status}"
assert admin.call("GET", f"kv/metadata/{bob.path}?list=true", ok404=True) is None, "bob's nested secrets are gone"
print("bao-ok")
PY
) || fail "the OpenBao deployment checks failed: $out"
[[ "$out" == *bao-ok* ]] || fail "the OpenBao checks did not finish: $out"
if compose_of "$state_a" exec -T web ls /bao-keys > /dev/null 2>&1; then fail "web can see the OpenBao keys"; fi
if compose_of "$state_a" exec -T web python -c 'import urllib.request; urllib.request.urlopen("http://openbao:8200/v1/sys/health", timeout=3)' > /dev/null 2>&1; then
  fail "web can reach OpenBao"
fi
[[ "$(compose_of "$state_a" exec -T openbao sh -c 'BAO_ADDR=http://127.0.0.1:8200 bao status -format=json' | grep -o '"sealed": *[a-z]*')" == *false ]] ||
  fail "OpenBao is sealed after start"
bao_logs=$(compose_of "$state_a" logs --no-color 2>&1) || fail "cannot read the logs"
for v in alice-value bob-value; do
  [[ "$bao_logs" != *"$v"* ]] || fail "a secret value appears in the logs"
done
bao_sealed() { compose_of "$state_a" exec -T openbao sh -c 'BAO_ADDR=http://127.0.0.1:8200 bao status -format=json' | grep -o '"sealed": *[a-z]*'; }
compose_of "$state_a" restart openbao > /dev/null 2>&1 || fail "cannot restart openbao"
for _ in $(seq 30); do [[ "$(bao_sealed)" == *true ]] && break; sleep 1; done
[[ "$(bao_sealed)" == *true ]] || fail "OpenBao should be sealed after a restart"
stack "$state_a" "$port_a" start > /dev/null || fail "start after an OpenBao restart"
[[ "$(bao_sealed)" == *false ]] || fail "start did not unseal OpenBao"
out=$(bao_py << 'PY'
from pathlib import Path
from openbake.secrets.openbao import Client, Deployment
admin = Client("http://openbao:8200", Path("/bao-keys/admin-token").read_text().strip())
alice = Deployment("alice", "hermes", "11111111-1111-4111-8111-111111111111")
job = Client("http://openbao:8200").login(*admin.issue_login(alice))
assert job.read_secrets(alice) == {"telegram_bot_token": "alice-value"}
print("bao-ok")
PY
) || fail "secrets after an unseal: $out"
[[ "$out" == *bao-ok* ]] || fail "secrets after an unseal: $out"
ok "a login reads only its own path; the admin token reads no values and cannot escalate; secret IDs are single-use; web cannot reach OpenBao; start unseals after a restart"

echo "== database roles"
[[ "$(psql_a "SELECT rolcanlogin FROM pg_roles WHERE rolname = 'openbake_owner'")" == f ]] || fail "the owner role can log in"
[[ "$(psql_a "SELECT rolsuper OR rolcreaterole OR rolcreatedb FROM pg_roles WHERE rolname = 'openbake_migrate'")" == f ]] ||
  fail "openbake_migrate has role or database creation rights"
[[ "$(psql_a "SELECT rolsuper OR rolcreaterole OR rolcreatedb OR rolinherit FROM pg_roles WHERE rolname = 'web_app'")" == f ]] ||
  fail "web_app has more than login"
owners=$(psql_a "SELECT DISTINCT tableowner FROM pg_tables WHERE schemaname = 'public'")
[[ "$owners" == openbake_owner ]] || fail "public tables owned by: $owners"
[[ "$(psql_a "SELECT has_table_privilege('web_app', 'public.installation', 'SELECT')")" == f ]] ||
  fail "web_app can read the installation table"
[[ "$(psql_a "SELECT has_function_privilege('web_app', 'openbake_health()', 'EXECUTE')")" == t ]] ||
  fail "web_app cannot call openbake_health()"
memberships=$(psql_a "SELECT pg_has_role('web_app', 'openbake_owner', 'MEMBER'),
  pg_has_role('openbake_migrate', 'openbake_owner', 'SET'), pg_has_role('openbake_migrate', 'openbake_owner', 'USAGE')")
[[ "$memberships" == "f|t|f" ]] || fail "role memberships are $memberships, expected web_app none, migrate SET only"
web_sql=$(compose_of "$state_a" exec -T web python -c '
import django; django.setup()
from django.db import connection
with connection.cursor() as c:
    c.execute("SELECT session_user, current_user")
    print(*c.fetchone())
    try:
        c.execute("SET ROLE openbake_owner")
        print("set-role-allowed")
    except Exception:
        print("set-role-denied")
')
[[ "$web_sql" == $'web_app web_app\nset-role-denied' ]] || fail "web's database session: $web_sql"
ok "owner cannot log in; migrate and web_app have no extra rights; web_app calls functions only"

echo "== a failed statement is not copied into the Postgres log"
ddl_sentinel="openbake-ddl-sentinel-$RANDOM$RANDOM"
if psql_a "CREATE ROLE web_app PASSWORD '$ddl_sentinel'" > /dev/null 2>&1; then fail "duplicate role creation succeeded"; fi
pg_logs=$(compose_of "$state_a" logs --no-color postgres 2>&1) || fail "cannot read the postgres log"
[[ "$pg_logs" != *"$ddl_sentinel"* ]] || fail "a failed statement's text reached the postgres log"
[[ "$pg_logs" != *"pg_hba.conf rejects"* ]] || fail "the health check produces rejected logins"
ok "failed statements and health checks leave no sensitive or noisy log lines"

echo "== hardened containers"
for c in $(compose_of "$state_a" ps --all --quiet); do
  read -r ro caps nnp < <(docker inspect --format '{{.HostConfig.ReadonlyRootfs}} {{.HostConfig.CapDrop}} {{.HostConfig.SecurityOpt}}' "$c")
  [[ "$ro" == true && "$caps" == *ALL* && "$nnp" == *no-new-privileges* ]] || fail "$c is not hardened ($ro $caps $nnp)"
done
ports=$(docker port "$(compose_of "$state_a" ps --quiet web)")
[[ "$ports" == "8000/tcp -> 127.0.0.1:$port_a" ]] || fail "web publishes more than loopback: $ports"
publishers=$(compose_of "$state_a" ps --format '{{.Service}} {{.Publishers}}')
while read -r service rest; do
  [[ "$service" == web || "$rest" != *"->"* ]] || fail "$service publishes a port"
done <<< "$publishers"
ok "read-only root, all capabilities dropped, no new privileges, loopback only"

echo "== a lost database volume is not replaced by a new database"
compose_of "$state_b" down > /dev/null 2>&1
docker volume rm "$(project_of "$state_b")_pgdata" > /dev/null
if stack "$state_b" "$port_b" start > "$tmp/lost.log" 2>&1; then
  fail "the stack started with a new, empty database under the old keys"
fi
keygen_b=$(compose_of "$state_b" logs --no-color keygen 2>&1)
[[ "$keygen_b" == *"database volume is empty"* ]] || fail "keygen did not explain the refusal"
ok "start refused, pointing to stack-restore"

echo "== a crash after the cluster rename but before the permit was removed"
# shellcheck disable=SC2016 # expanded by the container's shell
compose_of "$state_a" exec -T postgres sh -c 'printf "%s\n" "$OPENBAKE_INSTALLATION" > /var/lib/postgresql/openbake-init-permit'
compose_of "$state_a" restart postgres > /dev/null 2>&1
for _ in $(seq 1 30); do
  [[ "$(docker inspect --format '{{.State.Health.Status}}' "$(compose_of "$state_a" ps --quiet postgres)")" == healthy ]] && break
  sleep 1
done
[[ "$(docker inspect --format '{{.State.Health.Status}}' "$(compose_of "$state_a" ps --quiet postgres)")" == healthy ]] ||
  fail "postgres did not recover from a stale init permit"
if compose_of "$state_a" exec -T postgres test -e /var/lib/postgresql/openbake-init-permit; then
  fail "the stale permit was not removed"
fi
ok "a stale permit after a completed initialisation is cleared on restart"

echo "== a lost schema is not migrated as a new database"
psql_a "DROP TABLE public.installation CASCADE" > /dev/null
migrate_out=$(compose_of "$state_a" run --rm --no-deps migrate 2>&1) && fail "migrate accepted a database without its installation table"
[[ "$migrate_out" == *"no bootstrap record"* ]] || fail "migrate did not explain the refusal: $migrate_out"
ok "migrate refuses a database whose installation table is gone"

echo "== keygen resumes after a crash that left the database volume with postgres"
kv="openbake-stack-test-keys-$$" pv="openbake-stack-test-pg-$$"
keygen_run() {
  docker run --rm --user 0 --cap-drop ALL --cap-add CHOWN --cap-add FOWNER --cap-add DAC_READ_SEARCH \
    --security-opt no-new-privileges:true --network none -e OPENBAKE_INSTALLATION=cccccccccccccccccccccccccccccccc \
    -v "$kv:/keys" -v "$pv:/pgdata" "$(image_of "$state_a")" python -m openbake.setup.keygen
}
keygen_run > /dev/null || fail "keygen failed on fresh volumes"
# Simulate a crash before the marker: the volume is already 0700 and owned by postgres.
docker run --rm --user 0 -v "$kv:/keys" --entrypoint sed "$(image_of "$state_a")" \
  -i 's/"complete"/"incomplete"/' /keys/inventory.json
resumed=$(keygen_run 2>&1) || { docker volume rm "$kv" "$pv" > /dev/null; fail "keygen could not resume: $resumed"; }
docker volume rm "$kv" "$pv" > /dev/null
[[ "$resumed" == *"bootstrap repeated"* ]] || fail "keygen did not repeat the bootstrap: $resumed"
ok "an interrupted bootstrap is repeated with the real container UIDs"

echo "stack-test: all passed"
