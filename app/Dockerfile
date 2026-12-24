# The control-plane server image (docs/design/ui-roadmap.md 3, 4.2): web, migrate and keygen
# run from it. Build context is the repo root (images/docker-bake.hcl target `server`).

# Same pinned base as the workspace images (images/Dockerfile).
ARG BASE_IMAGE=ubuntu:24.04@sha256:2198e4c65076e9cb0b3d695219df667c0e3b0072da64ca3c2648aca17dcecaf5

FROM ${BASE_IMAGE} AS server
ENV DEBIAN_FRONTEND=noninteractive LANG=C.UTF-8 LC_ALL=C.UTF-8 \
    PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt/lists,sharing=locked \
    rm -f /etc/apt/apt.conf.d/docker-clean \
 && apt-get update \
 && apt-get -y upgrade \
 && apt-get install -y --no-install-recommends python3 python3-venv ca-certificates
# Pinned by version and sha256, wheels only (app/requirements/server.txt).
RUN --mount=type=cache,target=/root/.cache/pip \
    --mount=type=bind,source=app/requirements/server.txt,target=/tmp/server.txt \
    python3 -m venv /opt/openbake/venv \
 && /opt/openbake/venv/bin/pip install --require-hashes --only-binary :all: --no-deps -r /tmp/server.txt
COPY prototype/app.css /opt/openbake/prototype/app.css
COPY prototype/fonts/ /opt/openbake/prototype/fonts/
COPY app/src/ /opt/openbake/src/
ENV PATH=/opt/openbake/venv/bin:$PATH PYTHONPATH=/opt/openbake/src \
    DJANGO_SETTINGS_MODULE=openbake.server.settings
RUN OPENBAKE_SERVICE=build python -m django collectstatic --noinput -v 0 \
 && python -m compileall -q /opt/openbake/src
# Each service sets its own UID in stack/compose.yaml; this is web's.
USER 10001:10001
WORKDIR /opt/openbake

# server-test: the server plus pytest and ruff, for `make app-test` and `make lint`. The working
# tree is mounted at /src at run time, so tests and lint see uncommitted changes.
FROM server AS server-test
USER root
RUN --mount=type=cache,target=/root/.cache/pip \
    --mount=type=bind,source=app/requirements/dev.txt,target=/tmp/dev.txt \
    /opt/openbake/venv/bin/pip install --require-hashes --only-binary :all: --no-deps -r /tmp/dev.txt
USER 10001:10001
WORKDIR /src/app
