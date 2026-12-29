# OpenBake. Needs only Docker >= 25 with buildx (Docker Desktop, OrbStack,
# Colima and Docker Engine all include it). Ansible runs inside the build.
#
#   make image                       build devbox, data and agent for this machine
#   make image PROFILE=agent         build one image (or several: PROFILE="minimal agent")
#   make smoke [PROFILE=devbox]      check images
#   make lint                        yamllint, profiles consistency, ansible-lint, --syntax-check, actionlint, zizmor, shellcheck
#   make check [PROFILE=devbox]      re-apply an image's roles with --check: must report changed=0
#   make scan [PROFILE=devbox]       Trivy (CRITICAL with a fix, secrets) + OSV (malicious packages) gate
#   make ci [PROFILE=devbox]         everything CI runs, in the same order (lint, app-test, test-agent, stack-test, runner-test, image, smoke, check, scan)
#   make refresh [PROFILE=devbox]    rebuild from scratch (pinned base + today's security updates),
#                                    then smoke, check and scan. A plain `make image` reuses cached layers.
#   make custom FROM=agent ROLES=hello_custom [VARS='{"hello_custom_packages":["htop"]}']
#
# Workspaces (OpenTofu applies templates/docker on the current Docker endpoint;
# DOCKER_HOST=ssh://user@host for a remote one). Build the image first.
#   make up PROFILE=devbox [NAME=devbox] [IMAGE=ref] [BIND=127.0.0.1] [WS_ENV='{"TZ":"UTC"}']
#   make up PROFILE=agent NAME=myapp REPO=<git-url> [DIR=myapp]
#                                    clone into ~/workspace/<DIR> once; shells and editors open it
#   make stop NAME=devbox            remove the container, keep the home volume
#   make down NAME=devbox [CONFIRM=yes]  delete container, home volume and state
#   make ls | make shell NAME= | make password NAME=
#   make test-agent                  templates/agent and the checklist on the local daemon
#   make test-template               tofu fmt/validate/test for templates/docker and templates/agent (no daemon needed)
#   make test-workspace [PROFILE=devbox]  lifecycle test against the local daemon (WS_RUNNER=1: through ws-runner)
#
# Control plane (docs/design/implementation-plan.md; built locally, on the local daemon):
#   make start [OPENBAKE_PORT=7080]  start the stack; prints its URL
#   make stack-stop | stack-status | stack-logs
#   make app-test                    pytest for app/ against a throwaway Postgres
#   make stack-test                  start, restart and two installations on this daemon
#   make runner-test                 ws-runner smoke test: tools, hardening, host facts, socket
#   make scan-stack                  Trivy and OSV gates on the server, runner and Postgres images
#   make app-lock                    regenerate app/requirements/*.txt (3-day cooldown)
#
# Images are ws-<profile>:$(WS_TAG). Build settings are WS_* variables, see
# images/docker-bake.hcl, e.g.
#   WS_PYTHON_VERSIONS='["3.13","3.12"]' make image PROFILE=devbox

# bash with pipefail, so a failing command on the left of a pipe fails the
# recipe (docker save | docker run in scan). bash ships with macOS and Linux.
SHELL := bash
.SHELLFLAGS := -o pipefail -c

WS_REGISTRY ?=
WS_TAG      ?= local
BAKE        := docker buildx bake -f images/docker-bake.hcl --load $(BAKE_ARGS)
BAKE_NOLOAD := docker buildx bake -f images/docker-bake.hcl $(BAKE_ARGS)
export WS_REGISTRY WS_TAG
# Exported so tests/workspace.sh's own make calls (run without MAKEFLAGS) see it too.
WS_RUNNER ?=
export WS_RUNNER

ref = $(if $(WS_REGISTRY),$(WS_REGISTRY)/)ws-$(1):$(WS_TAG)

.DEFAULT_GOAL := help
.PHONY: help image smoke lint check check-ci check-custom scan ci refresh custom prune-cache \
	up stop down ls shell password test-template test-workspace test-agent tofu-lock \
	start stack-stop stack-status stack-logs app-test stack-test scan-stack app-lock runner-test

LINT_IMAGE    = $(call ref,lint)
SCAN_IMAGE    = $(call ref,scan)
SCAN_PROFILES ?= minimal devbox data agent
# Lockfiles checked for malicious packages (OSV MAL- advisories) by make scan.
OSV_LOCKFILES = -L /src/ansible/roles/agents/files/package-lock.json \
	-L /src/ansible/roles/data_sample/files/streamlit-dagster/uv.lock \
	-L requirements.txt:/src/images/requirements/ansible.txt \
	-L requirements.txt:/src/images/requirements/lint.txt \
	-L requirements.txt:/src/ansible/roles/runtimes/files/uv-requirements.txt \
	-L requirements.txt:/src/app/requirements/server.txt \
	-L requirements.txt:/src/app/requirements/dev.txt
TRIVY_RUN = docker run --rm -v /var/run/docker.sock:/var/run/docker.sock \
	  -v ws-trivy-cache:/root/.cache/trivy -v "$(CURDIR)/security:/security:ro" \
	  $(SCAN_IMAGE) image --exit-code 1 --no-progress
TRIVY = $(TRIVY_RUN) --ignorefile /security/trivyignore.yaml
# Check-mode policy shared by CI and `make ci`: blocking profiles fail the run;
# report-only profiles only warn (use for a profile whose roles are being reworked).
CHECK_BLOCKING    ?= minimal devbox data agent
CHECK_REPORT_ONLY ?=

help:
	@sed -n '1,/^$$/p' Makefile | sed 's/^# \{0,1\}//'

image:
	$(BAKE) $(or $(PROFILE),default)

smoke:
	CUSTOM_ROLES="$(CUSTOM_ROLES)" bash images/smoke.sh $(PROFILE)

# All tools run in a container built from the Dockerfile `lint` stage.
lint:
	docker buildx bake -f images/docker-bake.hcl --print minimal devbox data agent custom lint check scan tofu server server-test > /dev/null
	$(BAKE) lint server-test
	docker run --rm -v "$(CURDIR):/src:ro" -e ANSIBLE_ROLES_PATH=/src/custom/roles:/src/ansible/roles \
	  -e ANSIBLE_CONFIG=/src/ansible/ansible.cfg -e HOME=/tmp $(LINT_IMAGE) sh -euc '\
	    echo "== yamllint"; yamllint --strict .; \
	    echo "== profiles consistency"; python3 scripts/profiles-consistency.py; \
	    echo "== ansible-playbook --syntax-check"; \
	    ansible-playbook --syntax-check -i localhost, ansible/apply.yml -e ws_roles=base; \
	    ansible-playbook --syntax-check -i localhost, tests/syntax-check.yml; \
	    echo "== ansible-lint"; ansible-lint; \
	    echo "== actionlint"; actionlint; \
	    echo "== zizmor (GitHub workflow security)"; zizmor --offline --min-severity medium .github/workflows; \
	    echo "== npm lockfile"; python3 scripts/check-npm-lock.py; \
	    echo "== no stray osv-scanner.toml"; \
	    if find . -name osv-scanner.toml ! -path ./security/osv-scanner.toml -not -path "./.git/*" | grep .; then \
	      echo "osv-scanner.toml outside security/ could hide findings" >&2; exit 1; fi; \
	    echo "== actions pinned to commit SHAs"; \
	    if grep -rnE "uses: *[^ ]+@" .github/workflows | grep -vE "@[0-9a-f]{40}( |$$)"; then \
	      echo "unpinned action(s) above: pin to a full commit SHA" >&2; exit 1; fi; \
	    echo "== shellcheck"; shellcheck images/smoke.sh tests/*.sh scripts/*.sh runner/ws-runner-init runner/ssh ansible/apply.sh .github/scripts/*.sh \
	      stack/postgres/entrypoint.sh \
	      ansible/roles/base/files/ws-init ansible/roles/base/files/ws-info ansible/roles/base/files/ws-env.sh \
	      ansible/roles/git/files/ws-repo ansible/roles/git/files/git-credential-ws'
	docker run --rm -v "$(CURDIR):/src:ro" -e RUFF_NO_CACHE=true openbake-server-test:$(WS_TAG) sh -euc '\
	    echo "== ruff (app/)"; ruff check --no-cache .; ruff format --no-cache --check .'

# check with the CI policy (blocking vs report-only), limited to PROFILE when given.
CI_SELECTED = $(or $(PROFILE),$(CI_PROFILES))
check-ci:
	$(if $(filter $(CHECK_BLOCKING),$(CI_SELECTED)),$(MAKE) check PROFILE="$(filter $(CHECK_BLOCKING),$(CI_SELECTED))")
	@for p in $(filter $(CHECK_REPORT_ONLY),$(CI_SELECTED)); do \
	  $(MAKE) check PROFILE=$$p || echo "::warning::check mode not clean for $$p (report-only)"; \
	done

# Same steps as .github/workflows/ci.yml; CI only adds runners, caching and the arch matrix.
CI_PROFILES ?= minimal devbox data agent
ci:
	$(MAKE) lint
	$(MAKE) test-template
	$(MAKE) app-test
	$(MAKE) test-agent
	$(MAKE) stack-test
	$(MAKE) runner-test
	$(MAKE) scan-stack
	$(MAKE) image PROFILE="$(CI_SELECTED)"
	$(MAKE) smoke PROFILE="$(CI_SELECTED)"
	$(if $(filter devbox,$(CI_SELECTED)),$(MAKE) test-workspace PROFILE=devbox)
	$(if $(filter devbox,$(CI_SELECTED)),$(MAKE) test-workspace PROFILE=devbox WS_RUNNER=1)
	$(MAKE) check-ci PROFILE="$(CI_SELECTED)"
	$(MAKE) scan PROFILE="$(CI_SELECTED)"
	$(if $(filter devbox,$(CI_SELECTED)),$(MAKE) check-custom)

# Builds the `check` stage on top of the image stage (from the build cache: run make image first).
check:
	@for p in $(or $(PROFILE),minimal devbox data agent); do \
	  test -f "ansible/profiles/$$p.yml" || { echo "make check: no profile ansible/profiles/$$p.yml" >&2; exit 2; }; \
	  echo "== check mode: $$p"; \
	  WS_CUSTOM_FROM=$$p WS_CHECK_PROFILE=$$p $(BAKE_NOLOAD) check || exit 1; \
	done

# Trivy runs in a container and reads images through the Docker socket.
# Two passes, because --severity also filters secret findings: vulnerabilities
# fail on CRITICAL with a fixed version; secrets fail at any severity.
# Accepted findings go in security/trivyignore.yaml (each with a reason and expiry).
scan:
	$(BAKE) scan
	@echo "== osv: malicious packages in lockfiles"
	@docker run --rm --entrypoint sh -v "$(CURDIR):/src:ro" $(SCAN_IMAGE) -c '\
	  osv-scanner scan source --config /src/security/osv-scanner.toml $(OSV_LOCKFILES) \
	    --format json --output-file /tmp/osv.json > /tmp/osv.log 2>&1; rc=$$?; \
	  python3 /src/security/osv-gate.py /tmp/osv.json $$rc lockfiles || { tail -20 /tmp/osv.log; exit 1; }'
	@for p in $(or $(PROFILE),$(SCAN_PROFILES)); do \
	  img="$(if $(WS_REGISTRY),$(WS_REGISTRY)/)ws-$$p:$(WS_TAG)"; \
	  echo "== trivy: $$img"; \
	  $(TRIVY) --scanners vuln --severity CRITICAL --ignore-unfixed "$$img" || exit 1; \
	  $(TRIVY) --scanners secret "$$img" || exit 1; \
	  echo "== osv: malicious packages in $$img"; \
	  docker save "$$img" | docker run -i --rm --entrypoint sh -v "$(CURDIR)/security:/security:ro" $(SCAN_IMAGE) -c '\
	    cat > /tmp/image.tar && \
	    osv-scanner scan image --archive /tmp/image.tar --config /security/osv-scanner.toml \
	      --format json --output-file /tmp/osv.json > /tmp/osv.log 2>&1; rc=$$?; \
	    python3 /security/osv-gate.py /tmp/osv.json $$rc image || { tail -20 /tmp/osv.log; exit 1; }' || exit 1; \
	done

# Patching: --no-cache re-runs the os stage (apt-get upgrade) and every role, so
# the pinned ubuntu:24.04 digest gets today's security updates. The digest itself
# moves only through a reviewed commit (Renovate from M3). Weekly workflow runs this.
REFRESH_PROFILES ?= minimal devbox data agent
refresh:
	$(MAKE) image PROFILE="$(or $(PROFILE),$(REFRESH_PROFILES))" BAKE_ARGS="$(BAKE_ARGS) --pull --no-cache"
	$(MAKE) smoke PROFILE="$(or $(PROFILE),$(REFRESH_PROFILES))"
	$(MAKE) check PROFILE="$(or $(PROFILE),$(REFRESH_PROFILES))" BAKE_ARGS="$(BAKE_ARGS) --pull"
	$(MAKE) scan PROFILE="$(or $(PROFILE),$(REFRESH_PROFILES))"

custom: export WS_CUSTOM_VARS = $(value VARS)
custom:
	@test -n "$(ROLES)" || { echo "usage: make custom FROM=<profile> ROLES=<role>[,<role>]" >&2; exit 2; }
	WS_CUSTOM_FROM=$(or $(FROM),devbox) WS_CUSTOM_ROLES=$(ROLES) $(BAKE) custom

# Exercise JSON role overrides and effective privilege revocation on a derived image.
check-custom:
	$(MAKE) custom FROM=devbox ROLES=base,hello_custom VARS='{"base_passwordless_sudo":false}'
	$(MAKE) smoke PROFILE=custom CUSTOM_ROLES=hello_custom
	docker run --rm $(call ref,custom) sh -ec 'test ! -e /etc/sudoers.d/90-ws-user && ! sudo -n true'

# Workspace lifecycle: scripts/workspace.sh (design 6.4). Values go to the
# script as WS_* variables, unexpanded; none of them may hold a secret. Only
# values given to make count, not same-named environment variables (WSL sets NAME).
WS_TARGETS := up stop down ls shell password
ws_arg = $(if $(filter command line file override,$(origin $(1))),$(value $(1)))
$(WS_TARGETS): export WS_PROFILE = $(call ws_arg,PROFILE)
$(WS_TARGETS): export WS_NAME = $(call ws_arg,NAME)
$(WS_TARGETS): export WS_IMAGE = $(call ws_arg,IMAGE)
$(WS_TARGETS): export WS_REPO = $(call ws_arg,REPO)
$(WS_TARGETS): export WS_DIR = $(call ws_arg,DIR)
$(WS_TARGETS): export WS_BIND = $(call ws_arg,BIND)
$(WS_TARGETS): export WS_CONFIRM = $(call ws_arg,CONFIRM)
# WS_RUNNER=1 runs them in the ws-runner image (scripts/runner.sh; S1 spike, default in T10).
$(WS_TARGETS):
	@$(if $(filter 1,$(WS_RUNNER)),bash scripts/runner.sh bash,env -u OPENBAKE_IN_RUNNER bash) scripts/workspace.sh $@

TOFU_IMAGE = $(call ref,tofu)
TEMPLATES  = docker agent
# fmt, validate and the plan-level tests (mocked Docker provider: no daemon access).
test-template:
	$(BAKE) tofu
	docker run --rm -v "$(CURDIR):/src:ro" -v ws-tofu-plugins:/tmp/tofu-plugins \
	  -e TF_PLUGIN_CACHE_DIR=/tmp/tofu-plugins --entrypoint sh $(TOFU_IMAGE) -euc '\
	    for t in $(TEMPLATES); do \
	      cd /src/templates/$$t; export TF_DATA_DIR=/tmp/tofu-data-$$t; echo "=== templates/$$t"; \
	      tofu init -backend=false -lockfile=readonly -input=false -no-color > /dev/null; \
	      echo "== tofu fmt"; tofu fmt -check -recursive -diff -no-color; \
	      echo "== tofu validate"; tofu validate -no-color; \
	      echo "== tofu test"; tofu test -no-color; \
	    done'

# templates/agent and the security checklist against the local daemon (stand-in agent image).
test-agent:
	$(BAKE) tofu server-test
	bash tests/agent.sh

# Lifecycle against the local daemon, including REPO= (needs ws-<profile>:local).
test-workspace:
	bash tests/workspace.sh $(or $(PROFILE),devbox)

# Regenerate templates/*/.terraform.lock.hcl after a provider version change.
tofu-lock:
	$(BAKE) tofu
	for t in $(TEMPLATES); do \
	  docker run --rm -u "$$(id -u):$$(id -g)" -e HOME=/tmp -e TF_DATA_DIR=/tmp/tofu-data \
	    -v "$(CURDIR)/templates/$$t:/src" -w /src $(TOFU_IMAGE) \
	    providers lock -platform=linux_amd64 -platform=linux_arm64 || exit 1; \
	done

# Control-plane stack (scripts/stack.sh). Always on the local daemon, whatever DOCKER_HOST says.
start:
	@bash scripts/stack.sh start
stack-stop:
	@bash scripts/stack.sh stop
stack-status:
	@bash scripts/stack.sh status
stack-logs:
	@bash scripts/stack.sh logs

app-test:
	$(BAKE) server-test
	bash scripts/app-test.sh

# Regenerate app/requirements/*.txt from the .in files in a container, with the 3-day cooldown
# (supply-chain-policy.md 3.4). uv comes hash-pinned from the runtimes role's requirements; the
# output goes to the host through stdout, so the container never writes into the checkout.
app-lock:
	$(BAKE) server-test
	@for f in server dev; do \
	  docker run --rm -v "$(CURDIR):/src:ro" -w /tmp -e HOME=/tmp --entrypoint sh openbake-server-test:$(WS_TAG) -euc '\
	    python3 -m venv /tmp/uv && /tmp/uv/bin/pip install -q --no-cache-dir --require-hashes --only-binary :all: \
	      -r /src/ansible/roles/runtimes/files/uv-requirements.txt; \
	    cutoff=$$(python3 -c "import datetime as d; print((d.date.today() - d.timedelta(days=3)).isoformat())"); \
	    cd /src && /tmp/uv/bin/uv pip compile -q --no-cache --universal --generate-hashes --python-version 3.12 \
	      --exclude-newer "$$cutoff" app/requirements/'$$f'.in -o /tmp/out.txt && cat /tmp/out.txt' > app/requirements/$$f.txt.new \
	    && mv app/requirements/$$f.txt.new app/requirements/$$f.txt || { rm -f app/requirements/$$f.txt.new; exit 1; }; \
	done

# The stack's images through the same Trivy and OSV gates as the workspace images.
POSTGRES_IMAGE = postgres:18.7-trixie@sha256:5bf055c7e002b432aea71501b03b09c53097f68e4456a87529efb48637fae579
# Pinned the same way in stack/compose.yaml (x-openbao-image) and tests/agent.sh.
OPENBAO_IMAGE = openbao/openbao:2.7.4@sha256:6e7c059d654591ae0bc342e9d86d7f8e8c63ecc3353d1b7ea9087da302969908
STACK_SCAN_IMAGES = openbake-server:$(WS_TAG) openbake-server-test:$(WS_TAG) $(call ref,runner) $(POSTGRES_IMAGE) $(OPENBAO_IMAGE)
scan-stack:
	$(BAKE) scan server server-test runner
	docker pull -q $(POSTGRES_IMAGE) > /dev/null
	docker pull -q $(OPENBAO_IMAGE) > /dev/null
	@for img in $(STACK_SCAN_IMAGES); do \
	  ignore=/security/trivyignore.yaml; \
	  if [ "$$img" = "$(POSTGRES_IMAGE)" ]; then ignore=/security/trivyignore-postgres.yaml; fi; \
	  echo "== trivy: $$img"; \
	  $(TRIVY_RUN) --ignorefile $$ignore --scanners vuln --severity CRITICAL --ignore-unfixed "$$img" || exit 1; \
	  $(TRIVY_RUN) --ignorefile $$ignore --scanners secret "$$img" || exit 1; \
	  echo "== osv: malicious packages in $$img"; \
	  docker save "$$img" | docker run -i --rm --entrypoint sh -v "$(CURDIR)/security:/security:ro" $(SCAN_IMAGE) -c '\
	    cat > /tmp/image.tar && \
	    osv-scanner scan image --archive /tmp/image.tar --config /security/osv-scanner.toml \
	      --format json --output-file /tmp/osv.json > /tmp/osv.log 2>&1; rc=$$?; \
	    python3 /security/osv-gate.py /tmp/osv.json $$rc image || { tail -20 /tmp/osv.log; exit 1; }' || exit 1; \
	done

stack-test:
	bash tests/stack.sh

runner-test:
	bash tests/runner.sh

# BuildKit keeps apt/npm/uv/download caches between builds; this clears them.
prune-cache:
	docker buildx prune --filter type=exec.cachemount -f
