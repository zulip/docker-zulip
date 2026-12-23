#!/bin/bash

set -eux
set -o pipefail

# A new installation on PostgreSQL 18, set up as in
# docs/how-to/compose-getting-started.md, with the variable in the
# environment rather than in .env.  The other scenarios run on the
# default version.

"${docker[@]:?}" down -v
export ZULIP_POSTGRESQL_VERSION=18
"${docker[@]}" run --rm zulip app:init | grep "=== End Initial Configuration Phase ==="
"${docker[@]}" up -d --no-build --wait

version=$("${docker[@]}" exec database psql -U zulip -tAc 'SHOW server_version')
[ "${version%%.*}" = "18" ]

# The database is on the volume, and survives a new container.
"${manage[@]:?}" create_realm 'Testing Realm' admin@example.com 'Test Admin' --password very-secret
"${docker[@]}" exec zulip /sbin/entrypoint.sh app:backup
"${docker[@]}" down
"${docker[@]}" up -d --no-build --wait
"${manage[@]}" list_realms | grep "Testing Realm"

# Backups of this version can be restored.
"${manage[@]}" create_realm 'Other Realm' admin@example.com 'Test Admin' --password very-secret --string-id other
backup_file=$("${docker[@]}" exec zulip ls /data/backups/ | sort | head -n1)
"${docker[@]}" exec zulip /sbin/entrypoint.sh app:restore "$backup_file"
"${manage[@]}" list_realms | grep "Testing Realm"
if "${manage[@]}" list_realms | grep "Other Realm"; then
    exit 1
fi
