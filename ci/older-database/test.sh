#!/bin/bash

set -eux
set -o pipefail

# Moving to a new PostgreSQL version leaves the old database behind.
# Zulip must refuse to start on it, rather than run without everything
# from after the move.  Pretend that this deployment has made such a
# move, and has been on a later version than the one it is on.

marker=/data/.database-initialized
recorded_version() {
    "${docker[@]:?}" exec zulip cat "$marker"
}

version=$("${docker[@]:?}" exec database psql -U zulip -tAc 'SHOW server_version' | cut -d. -f1)
[ "$(recorded_version)" = "$version" ]

"${docker[@]}" exec zulip sh -c "echo $((version + 1)) >$marker"
"${docker[@]}" stop zulip
"${docker[@]}" up -d --no-build
instance=$("${docker[@]}" ps --all -q zulip)
[ "$(timeout 600 docker wait "$instance")" = "1" ]
docker logs --since 1m "$instance" 2>&1 | grep "ERROR: The database is on PostgreSQL $version"

# Removing the marker overrides the check; the next start records the
# version again.
"${docker[@]}" run --rm --no-deps --entrypoint rm zulip "$marker"
"${docker[@]}" up -d --no-build --wait
[ "$(recorded_version)" = "$version" ]
