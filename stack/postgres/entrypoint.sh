#!/bin/sh
# Postgres for the OpenBake stack (docs/design/ui-roadmap.md 4.2, 4.4). Replaces the image's
# entrypoint, which exports file-loaded passwords into its environment. initdb reads the
# superuser password from a file; roles that log in over the network get only SCRAM verifiers,
# read inside psql from the key file, never passed as arguments.
#
# Roles created here, once:
#   openbake_owner    NOLOGIN, CREATEROLE; owns the database and every object in it, and the
#                     service login roles it creates
#   openbake_migrate  LOGIN; can only SET ROLE openbake_owner (migrate service)
#
# An empty data directory is initialised only while keygen's init permit for this installation
# exists (setup/keygen.py). Initialisation happens in a side directory that is renamed into
# place when every step has finished, so a crash never leaves a half-initialised cluster that a
# restart would take as complete.
set -eu
: "${PGDATA:?PGDATA must be set}"
: "${OPENBAKE_INSTALLATION:?OPENBAKE_INSTALLATION must be set}"
keys=/keys/postgres
permit=/var/lib/postgresql/openbake-init-permit

if [ -s "$PGDATA/PG_VERSION" ] && [ -f "$permit" ]; then
  # A crash after the rename but before the permit was removed: the cluster is complete.
  if [ "$(cat "$permit")" != "$OPENBAKE_INSTALLATION" ]; then
    echo "postgres: the init permit belongs to another installation" >&2
    exit 1
  fi
  rm -f "$permit"
fi

if [ ! -s "$PGDATA/PG_VERSION" ]; then
  if [ ! -f "$permit" ] || [ "$(cat "$permit")" != "$OPENBAKE_INSTALLATION" ]; then
    echo "postgres: the database volume is empty and there is no init permit for this installation;" \
      "run make stack-restore FILE=... instead of starting a new database" >&2
    exit 1
  fi
  init="$PGDATA.init"
  rm -rf "$init"
  mkdir -p "$(dirname "$PGDATA")"
  initdb -D "$init" --username=postgres --pwfile="$keys/superuser.pw" \
    --auth-local=peer --auth-host=scram-sha-256 --encoding=UTF8 --locale=C > /dev/null
  cat > "$init/pg_hba.conf" << 'HBA'
# The superuser connects only through the local socket, as the container's postgres user.
# Service roles are separated by their credentials; samenet admits any network the server is
# on (docs/design/implementation-plan.md S0).
local  all       postgres  peer
host   all       postgres  all      reject
host   openbake  all       samenet  scram-sha-256
host   all       all       all      reject
HBA
  pg_ctl -D "$init" -o "-c listen_addresses='' -c unix_socket_directories=/tmp -c log_min_error_statement=panic" -w -s start
  psql -X -q -h /tmp -U postgres -d postgres -v ON_ERROR_STOP=1 << 'SQL'
\set verifier `cat /keys/postgres/migrate.scram`
CREATE ROLE openbake_owner NOLOGIN CREATEROLE;
CREATE ROLE openbake_migrate LOGIN NOINHERIT PASSWORD :'verifier';
GRANT openbake_owner TO openbake_migrate WITH INHERIT FALSE, SET TRUE;
CREATE DATABASE openbake OWNER openbake_owner;
REVOKE ALL ON DATABASE openbake FROM PUBLIC;
GRANT CONNECT ON DATABASE openbake TO openbake_migrate;
\c openbake
SET ROLE openbake_owner;
-- Consumed by the first migration (setup/migrate.py); without it, a database without the
-- installation table is treated as lost, not as new.
\getenv installation OPENBAKE_INSTALLATION
CREATE TABLE public.openbake_bootstrap (installation text PRIMARY KEY);
INSERT INTO public.openbake_bootstrap VALUES (:'installation');
SQL
  pg_ctl -D "$init" -w -s stop
  mv "$init" "$PGDATA"
  rm -f "$permit"
fi

# log_min_error_statement=panic: a failed statement is never copied into the log, so a
# statement that carries a verifier cannot leak through an error.
exec postgres -c listen_addresses='*' -c unix_socket_directories=/tmp \
  -c password_encryption=scram-sha-256 -c log_min_error_statement=panic
