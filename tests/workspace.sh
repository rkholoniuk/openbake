#!/usr/bin/env bash
# Workspace lifecycle against the local Docker daemon (make test-workspace).
#
#   tests/workspace.sh [profile]      default devbox; needs ws-<profile>:local (make image)
#
# Covers phase 1 design 6.7 (template) and issue #1 (make up REPO=):
#  1. up with REPO= clones into ~/workspace/<repo>; shells open it; ports on 127.0.0.1 only
#  2. env file values reach the workspace but no log, state, container config or git config
#  3. branch, untracked files and edits survive a repeated up, stop + up and an image change
#  4. a conflicting checkout is refused untouched; an interrupted clone is retried
#  5. a second state directory for the same name is refused (container, then volume only)
#  6. down needs confirmation and removes container, volume and state
# TEST_REPO overrides the public repository (default: octocat/Hello-World on GitHub).
set -euo pipefail
cd "$(dirname "$0")/.."

profile=${1:-devbox}
repo_url=${TEST_REPO:-https://github.com/octocat/Hello-World.git}
repo_dir=${repo_url%/}
repo_dir=${repo_dir%.git}
repo_dir=${repo_dir##*/}
rand() { (set +o pipefail; LC_ALL=C tr -dc 'a-z0-9' < /dev/urandom | head -c "$1"); }
name=wstest-$(rand 8)
sentinel=WS_SENTINEL_$(rand 24)

endpoint=$(bash scripts/docker-endpoint.sh)
case $endpoint in
  unix://*) kind=local ;;
  *) echo "tests/workspace.sh needs a local Docker endpoint, not $endpoint" >&2; exit 2 ;;
esac
sha12() { if command -v sha256sum > /dev/null; then sha256sum; else shasum -a 256; fi | cut -c1-12; }
host_id="$kind-$(printf '%s' "$endpoint" | sha12)"
sd=.state/$host_id/$name
env_dir=$HOME/.config/ws/$host_id
env_file=$env_dir/$name.env
relabeled=ws-test-relabel-$name:local
log=$(mktemp)

cleanup() {
  docker rm -f "ws-$name" > /dev/null 2>&1 || true
  docker volume rm "ws-$name-home" > /dev/null 2>&1 || true
  docker image rm "$relabeled" > /dev/null 2>&1 || true
  rm -rf -- "$sd" "$sd.moved" "$log"
  rm -f -- "$env_file"
}
trap cleanup EXIT

failures=0
ok() { printf '  ok    %s\n' "$1"; }
fail() {
  printf '  FAIL  %s\n' "$1"
  failures=$((failures + 1))
}
check() { # check <description> <command...>
  local what=$1
  shift
  if "$@" > /dev/null 2>&1; then ok "$what"; else fail "$what"; fi
}
# No MAKEFLAGS: `make test-workspace PROFILE=devbox` must not leak PROFILE into the steps.
ws() { env -u MAKEFLAGS -u MAKELEVEL -u MFLAGS make --no-print-directory "$@" NAME="$name"; }
ws_ok() { # ws_ok <description> <make args...>: the command must succeed
  local what=$1
  shift
  if ws "$@" >> "$log" 2>&1; then ok "$what"; else fail "$what"; tail -20 "$log" | sed 's/^/        /'; exit 1; fi
}
ws_refused() { # ws_refused <description> <expected message> <make args...>
  local what=$1 want=$2 out
  shift 2
  if out=$(ws "$@" 2>&1); then
    fail "$what (was not refused)"
  elif grep -q -- "$want" <<< "$out"; then
    ok "$what"
  else
    fail "$what (unexpected message)"
    tail -10 <<< "$out" | sed 's/^/        /'
  fi
  printf '%s\n' "$out" >> "$log"
}
in_ws() { docker exec -u user "ws-$name" bash -c "$1"; }
mode() { stat -c %a "$1" 2> /dev/null || stat -f %Lp "$1"; }
edits_kept() {
  in_ws "cd ~/workspace/$repo_dir && test \"\$(git branch --show-current)\" = wip \
    && test \"\$(cat untracked.txt)\" = local && git status --porcelain | grep -q '^ M README'"
}
container_id() { docker container inspect -f '{{.Id}}' "ws-$name" 2> /dev/null; }

echo "== workspace lifecycle: profile $profile, name $name"

# The user's env file, written before the first up (make up keeps an existing one).
(umask 077 && mkdir -p "$env_dir")
printf 'PASSWORD=%s\nANTHROPIC_API_KEY=%s\nGH_TOKEN=%s\n# comment=ignored\nlower=ignored\n' \
  "$sentinel" "$sentinel" "$sentinel" > "$env_file"

# 1. up with REPO=
ws_ok "make up REPO= clones and starts" up PROFILE="$profile" REPO="$repo_url"
check "container is running" test "$(docker container inspect -f '{{.State.Running}}' "ws-$name")" = true
check "checkout in ~/workspace/$repo_dir" in_ws "test -d ~/workspace/$repo_dir/.git"
check "origin is the REPO URL" in_ws "test \"\$(git -C ~/workspace/$repo_dir remote get-url origin)\" = '$repo_url'"
check "shells open the checkout" test "$(docker exec -u user "ws-$name" ws-init pwd | tr -d '\r')" = "/home/user/workspace/$repo_dir"
check "env file 0644 in a 0700 directory" test "$(mode "$env_file")/$(mode "$env_dir")" = 644/700
check "state directory has ID and tfvars" test -s "$sd/ID" -a -s "$sd/workspace.tfvars.json" -a -s "$sd/terraform.tfstate"
check "make ls lists it" bash -c "make --no-print-directory ls | grep -q '^$name '"
if [ "$profile" = devbox ]; then
  check "code-server published on 127.0.0.1 only" test "$(docker port "ws-$name" 13337/tcp)" = 127.0.0.1:13337
  ready=0
  for _ in $(seq 30); do
    if curl -fsS -o /dev/null --max-time 2 http://127.0.0.1:13337/healthz 2> /dev/null; then ready=1; break; fi
    sleep 1
  done
  check "code-server answers on 127.0.0.1:13337" test "$ready" = 1
fi

# 2. secrets
check "login shells get env file values" in_ws "bash -lc 'test \"\$ANTHROPIC_API_KEY\" = $sentinel'"
check "ws-init passes them to the main command" docker exec -u user "ws-$name" ws-init sh -c "test \"\$PASSWORD\" = $sentinel"
check "invalid env lines are ignored" in_ws "bash -lc 'test -z \"\${lower:-}\"'"
check "make password prints PASSWORD" test "$(ws password 2> /dev/null)" = "$sentinel"
check "credential helper: token for https://github.com" \
  in_ws "printf 'protocol=https\nhost=github.com\n\n' | git credential-ws get | grep -qx 'password=$sentinel'"
check "credential helper: nothing for another host" \
  in_ws "test -z \"\$(printf 'protocol=https\nhost=example.com\n\n' | git credential-ws get)\""
check "credential helper: nothing over plain http" \
  in_ws "test -z \"\$(printf 'protocol=http\nhost=github.com\n\n' | git credential-ws get)\""
check "no secret in .state/" bash -c "! grep -rqF -- '$sentinel' '$sd'"
check "no secret in the container config" bash -c "! docker container inspect 'ws-$name' | grep -qF -- '$sentinel'"
check "no secret in git config" in_ws "! git -C ~/workspace/$repo_dir config --list --show-origin | grep -qF -- '$sentinel'"

# 3. edits survive
in_ws "cd ~/workspace/$repo_dir && git checkout -q -b wip && echo local > untracked.txt && echo edit >> README"
ws_ok "repeated make up REPO= succeeds" up REPO="$repo_url"
check "repeated up keeps the checkout as it is" grep -q "Keeping the existing checkout" "$log"
check "edits kept after repeated up" edits_kept
# The same from a terminal (make up then runs docker exec -it).
in_pty() { # util-linux script (Linux) or BSD script (macOS)
  if script --version > /dev/null 2>&1; then script -qec "$*" /dev/null; else script -q /dev/null "$@"; fi
}
if in_pty env -u MAKEFLAGS -u MAKELEVEL make --no-print-directory up NAME="$name" REPO="$repo_url" < /dev/null > "$log.pty" 2>&1 \
  && grep -q "Keeping the existing checkout" "$log.pty"; then
  ok "make up REPO= from a terminal"
else
  fail "make up REPO= from a terminal"
  tail -10 "$log.pty" | sed 's/^/        /'
fi
cat "$log.pty" >> "$log"
rm -f "$log.pty"
ws_ok "make stop" stop
check "stop removes the container" bash -c "! docker container inspect 'ws-$name'"
check "stop keeps the home volume" docker volume inspect "ws-$name-home"
ws_ok "make up after stop (profile from state)" up
check "edits kept after stop and up" edits_kept
check "shells still open the checkout" test "$(docker exec -u user "ws-$name" ws-init pwd | tr -d '\r')" = "/home/user/workspace/$repo_dir"
before=$(container_id)
# Same filesystem, new image ID (a label change), without a builder.
tmp_cid=$(docker container create "ws-$profile:local")
docker commit --change "LABEL openbake.test=$name" "$tmp_cid" "$relabeled" > /dev/null
docker rm "$tmp_cid" > /dev/null
ws_ok "make up with a new image" up IMAGE="$relabeled"
check "new image recreates the container" test "$(container_id)" != "$before"
check "edits kept after the image change" edits_kept
before=$(container_id)
ws_ok "make stop" stop
ws_ok "make up keeps IMAGE= from the last up" up
check "same image after stop and up" test "$(docker container inspect -f '{{.Config.Image}}' "ws-$name")" = "$(docker image inspect -f '{{.Id}}' "$relabeled")"
ws_ok "make up back to the profile image" up IMAGE="ws-$profile:local"

# 4. conflicts and retries
ws_refused "conflicting checkout is refused" "already holds" up REPO=https://github.com/octocat/Spoon-Knife.git DIR="$repo_dir"
check "refused checkout left untouched" edits_kept
ws_refused "credentials in the URL are refused" "credentials" up REPO="https://user:pw@github.com/octocat/Hello-World.git"
ws_refused "secret-looking WS_ENV keys are refused" "must not contain secrets" up WS_ENV='{"MY_TOKEN":"x"}'
ws_ok "make stop still works after a refused up" stop
ws_ok "make up again" up
# A real interruption: a large clone, stopped with Ctrl-C (SIGINT to make's
# process group) once it has started, then retried into the same DIR.
set -m
ws up REPO="${TEST_BIG_REPO:-https://github.com/git/git.git}" DIR=hw2 > "$log.big" 2>&1 &
big=$!
set +m
started=no
for _ in $(seq 60); do
  if in_ws "test -d ~/workspace/.hw2.ws-clone && pgrep -f '[g]it[ -]remote-http' > /dev/null" 2> /dev/null; then
    started=yes
    break
  fi
  sleep 0.5
done
check "the large clone was seen running before the interruption" test "$started" = yes
sleep 2
kill -INT -- "-$big" 2> /dev/null || true
wait "$big" 2> /dev/null || true
cat "$log.big" >> "$log"
rm -f "$log.big"
check "make up reports the interruption" grep -q "clone interrupted; run make up again to retry" "$log"
check "interrupted clone stops inside the workspace" in_ws "! pgrep -f '[g]it clone' && ! pgrep -f '[g]it[ -]remote-http' && ! pgrep -f '[w]s-repo clone' && flock -n ~/.local/state/ws/repo.lock true"
check "interrupted clone leaves no checkout" in_ws "test ! -e ~/workspace/hw2"
ws_ok "clone retried after the interruption" up REPO="$repo_url" DIR=hw2
check "retried clone is complete, leftovers gone" in_ws "test -d ~/workspace/hw2/.git && test ! -e ~/workspace/.hw2.ws-clone"
# The terminal path: Ctrl-C through a pseudo-terminal reaches ws-repo (git runs in its own
# session), which must stop git and its helpers before it exits.
big_repo=${TEST_BIG_REPO:-https://github.com/git/git.git}
helpers_up="for i in \$(seq 60); do ps -eo comm= | grep -qE '^git-remote-https?\$' && break; sleep 0.5; done"
git_gone="! pgrep -f '[g]it clone' > /dev/null && ! pgrep -f '[g]it[ -]remote-http' > /dev/null && flock -n ~/.local/state/ws/repo.lock true"
check "Ctrl-C on a terminal cancels the clone" in_ws "( $helpers_up; sleep 1; printf '\\003' ) |
  script -qfec 'ws-repo clone $big_repo hwp' /dev/null > /dev/null; test \$? = 130"
check "Ctrl-C on a terminal leaves no git, no staging and a free lock" in_ws "$git_gone && test ! -e ~/workspace/.hwp.ws-clone"
# git dying on its own (its helpers live on) is a failed clone, cleaned up the same way.
check "a clone whose git dies reports a failure" in_ws "ws-repo clone $big_repo hwk > /dev/null 2>&1 & p=\$!
  $helpers_up; pkill -KILL -x git; wait \$p; test \$? = 5"
check "a clone whose git dies leaves no helpers, no staging and a free lock" in_ws "$git_gone && test ! -e ~/workspace/.hwk.ws-clone"
check "shells open the latest checkout" test "$(docker exec -u user "ws-$name" ws-init pwd | tr -d '\r')" = /home/user/workspace/hw2
ws_ok "make up with the first REPO= again" up REPO="$repo_url"
# The main command (tini's child) runs in the checkout: the container restarted.
check "switching back restarts into that checkout" \
  test "$(docker exec -u user "ws-$name" sh -c 'readlink "/proc/$(pgrep -P 1 | head -1)/cwd"')" = "/home/user/workspace/$repo_dir"
check "no secret in make output" bash -c "! grep -qF -- '$sentinel' '$log'"

# 5. a second state for the same name
mv "$sd" "$sd.moved"
ws_refused "second state refused (container exists)" "belongs to the workspace state in" up PROFILE="$profile"
rm -rf -- "$sd" && mv "$sd.moved" "$sd"
ws_ok "make stop" stop
mv "$sd" "$sd.moved"
ws_refused "second state refused (only the volume left)" "belongs to the workspace state in" up PROFILE="$profile"
rm -rf -- "$sd" && mv "$sd.moved" "$sd"

# 6. down
ws_refused "down without CONFIRM=yes is refused" "CONFIRM=yes" down < /dev/null
check "refused down deleted nothing" docker volume inspect "ws-$name-home"
ws_ok "make down CONFIRM=yes" down CONFIRM=yes
check "down removes the volume" bash -c "! docker volume inspect 'ws-$name-home'"
check "down removes the state directory" test ! -e "$sd"

if [ "$failures" -gt 0 ]; then
  echo "$failures check(s) failed"
  exit 1
fi
echo "all workspace checks passed"
