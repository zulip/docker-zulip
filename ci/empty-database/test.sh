#!/bin/bash

set -eux
set -o pipefail

# A deployment which has lost its database, but not its /data, must
# refuse to start rather than come up as a fresh install.  That is the
# state which starting a release with a new PostgreSQL version, without
# running upgrade-postgresql, leaves behind.

"${manage[@]:?}" create_realm 'Testing Realm' admin@example.com 'Test Admin' --password very-secret

# Lose the database volume, and nothing else.
"${docker[@]:?}" down
docker volume ls --quiet --filter label=com.docker.compose.project=docker-zulip \
    | grep postgresql | xargs docker volume rm

in_data_volume() {
    "${docker[@]}" run --rm --no-deps --entrypoint sh zulip -c "$1"
}

# Zulip exits with an error which points at the documentation, and
# leaves the empty database alone.
refuses_to_start() {
    "${docker[@]}" up -d --no-build
    local instance
    instance=$("${docker[@]}" ps --all -q zulip)
    [ "$(timeout 600 docker wait "$instance")" = "1" ]
    docker logs --since 1m "$instance" 2>&1 | grep "ERROR: The database"
    docker logs --since 1m "$instance" 2>&1 | grep "$1"
    docker logs --since 1m "$instance" 2>&1 | grep "how-to/compose-upgrading.html#upgrading-postgresql"
    [ "$("${docker[@]}" exec database psql -U zulip -tAc "SELECT count(*) FROM pg_tables WHERE tablename = 'django_migrations'")" = "0" ]
}

# The marker which the first boot left is enough...
in_data_volume 'test -e /data/.database-initialized && ! ls -A /data/backups | grep -q .'
refuses_to_start "/data/.database-initialized"

# ...as is a database backup, for deployments from before the marker...
in_data_volume 'rm /data/.database-initialized && touch /data/backups/backup.sql'
refuses_to_start "/data/backups/"

# ...or an uploaded file.
in_data_volume 'rm /data/backups/backup.sql && mkdir -p /data/uploads/files && touch /data/uploads/files/upload'
refuses_to_start "/data/uploads/"

# With ALLOW_EMPTY_DATABASE, it starts as the fresh install it would be.
"${docker[@]}" -f ci/empty-database/allow-empty-database.yaml up -d --no-build --wait
if "${manage[@]}" list_realms | grep "Testing Realm"; then
    exit 1
fi
