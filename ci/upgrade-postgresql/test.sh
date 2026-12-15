#!/bin/bash

set -eux
set -o pipefail

# Upgrade from the PostgreSQL version which this scenario's
# compose.yaml starts on, to the one in the top-level compose.yaml.
# That is what a deployment does after checking out a release which
# changes the PostgreSQL version; matches
# docs/how-to/compose-upgrading.md.

sql() {
    "${docker[@]:?}" exec database psql -U zulip -tAc "$1"
}

"${manage[@]:?}" create_realm 'Testing Realm' admin@example.com 'Test Admin' --password very-secret
[ "$(sql 'SHOW server_version' | cut -d. -f1)" = "14" ]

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

# From here on, use the configuration without this scenario's
# compose.yaml, as if the new release had just been checked out.
export COMPOSE_FILE=compose.yaml:ci/base.yaml
docker=("docker" "compose")
manage=("${docker[@]}" "exec" "-u" "zulip" "zulip"
    "/home/zulip/deployments/current/manage.py")
new_version=$("${docker[@]}" config --images database | sed 's/.*://')
[ "$new_version" != "14" ]

./upgrade-postgresql

# The data made the trip, and Zulip can log in to the database.
[ "$(sql 'SHOW server_version' | cut -d. -f1)" = "$new_version" ]
"${manage[@]}" list_realms | grep "Testing Realm"
[ "$(sql "SELECT rolpassword LIKE 'SCRAM-SHA-256%' FROM pg_authid WHERE rolname = 'zulip'")" = "t" ]

# The search data is rebuilt in the background.
timeout 120 bash -c \
    "until [ \"\$(docker compose exec database psql -U zulip -tAc 'SELECT count(*) FROM zulip.zerver_message WHERE search_tsvector IS NULL')\" = 0 ]; do sleep 2; done"

# There is nothing left to upgrade.
if ./upgrade-postgresql; then
    exit 1
fi
