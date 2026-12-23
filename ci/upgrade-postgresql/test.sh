#!/bin/bash

set -eux
set -o pipefail

# An existing deployment on the default PostgreSQL version moves to
# PostgreSQL 18, after first setting ZULIP_POSTGRESQL_VERSION without
# running the script.  Matches docs/how-to/compose-upgrading.md, with
# the variable in the environment rather than in .env.

sql() {
    "${docker[@]:?}" exec database psql -U zulip -tAc "$1"
}

"${manage[@]:?}" create_realm 'Testing Realm' admin@example.com 'Test Admin' --password very-secret
[ "$(sql 'SHOW server_version' | cut -d. -f1)" = "14" ]

# upgrade-postgresql runs a plain `docker compose`; use the same
# configuration here.
export COMPOSE_FILE=compose.yaml:ci/base.yaml
docker=("docker" "compose")
manage=("${docker[@]}" "exec" "-u" "zulip" "zulip"
    "/home/zulip/deployments/current/manage.py")

# Nothing to upgrade to, without the variable.
if ./upgrade-postgresql; then
    exit 1
fi

# Setting the variable without running the script starts an empty
# database, which Zulip refuses to use; unsetting it goes back.
"${docker[@]}" exec zulip /sbin/entrypoint.sh app:backup
export ZULIP_POSTGRESQL_VERSION=18
"${docker[@]}" up -d --no-build
instance=$("${docker[@]}" ps --all -q zulip)
[ "$(timeout 600 docker wait "$instance")" = "1" ]
docker logs --since 1m "$instance" 2>&1 | grep "ERROR: The database .* is empty"
unset ZULIP_POSTGRESQL_VERSION
"${docker[@]}" up -d --no-build --wait
[ "$(sql 'SHOW server_version' | cut -d. -f1)" = "14" ]
"${manage[@]}" list_realms | grep "Testing Realm"

# Make this database look like an older one: no search data, and the
# password stored as an MD5 hash, as PostgreSQL 13 and earlier did.
[ "$(sql 'SELECT count(*) FROM zulip.zerver_message')" -gt 0 ]
sql 'UPDATE zulip.zerver_message SET search_tsvector = NULL'
"${docker[@]}" exec -T database psql -U zulip <<'EOF'
SET password_encryption = md5;
\set password `cat "$POSTGRES_PASSWORD_FILE"`
ALTER ROLE zulip PASSWORD :'password';
EOF
[ "$(sql "SELECT rolpassword LIKE 'md5%' FROM pg_authid WHERE rolname = 'zulip'")" = "t" ]

export ZULIP_POSTGRESQL_VERSION=18
./upgrade-postgresql

# The data made the trip, and Zulip can log in to the database.
[ "$(sql 'SHOW server_version' | cut -d. -f1)" = "18" ]
"${manage[@]}" list_realms | grep "Testing Realm"
[ "$(sql "SELECT rolpassword LIKE 'SCRAM-SHA-256%' FROM pg_authid WHERE rolname = 'zulip'")" = "t" ]

# The search data is rebuilt in the background.
timeout 120 bash -c \
    "until [ \"\$(docker compose exec database psql -U zulip -tAc 'SELECT count(*) FROM zulip.zerver_message WHERE search_tsvector IS NULL')\" = 0 ]; do sleep 2; done"

# There is nothing left to upgrade.
if ./upgrade-postgresql; then
    exit 1
fi
