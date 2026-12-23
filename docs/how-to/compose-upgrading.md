# Compose: Upgrading

Upgrades work by checking out a newer release of this repository,
which updates `compose.yaml` to reference the new image tag, then
pulling that image and restarting the container. When the upgraded
`zulip` container boots the first time, it runs the necessary database
migrations.

The git ref of this repository is the version-of-record for your
deployment: pinning a specific tag like `{{ DOCKER_VERSION }}` ensures that the
`compose.yaml`, the example override file, and the image tag are all
mutually consistent. See {doc}`/reference/versioning` for a full
explanation of the tag scheme.

If you ever find you need to downgrade your Zulip server, you'll need
to use `manage.py migrate` to downgrade the database schema manually.

:::{tip}
If you're moving from the legacy `zulip/docker-zulip` packaging on
Docker Hub (Zulip Server 11.x and earlier), see
{doc}`compose-upgrading-from-legacy` first — it covers the one-time
configuration changes you'll need to make before you can use this
flow.
:::

## Upgrading to a release

1. (Optional) Upgrading does not delete your data, but it's generally
   good practice to back up before upgrading. Refresh the database
   dump and snapshot the `/data` volume:

   ```bash
   docker compose exec zulip /sbin/entrypoint.sh app:backup
   docker compose run --rm -v zulip:/data -v $(pwd):/backup zulip \
     tar czf /backup/backup.tar.gz -C /data .
   ```

   See {doc}`compose-backups` for the full backup-and-restore flow.

1. Check out the release you want to upgrade to, on a local branch
   that you can re-point at each subsequent release. Tag names match
   the image tag exactly:

   ```bash
   git fetch --tags
   git checkout -B release {{ DOCKER_VERSION }}
   ```

   The
   [GitHub releases page](https://github.com/zulip/docker-zulip/releases)
   lists available tags. We recommend always upgrading to the latest
   minor release within a major release series. We do not publish
   floating tags; see {doc}`/reference/versioning`.

   :::{note}
   `compose.override.yaml` is gitignored, so the checkout will not
   touch your local edits. To pick up any new commented-out options
   that the new release added to the example file, diff them:

   ```bash
   diff compose.override.yaml.example compose.override.yaml
   ```

   Copy any new lines you want into your `compose.override.yaml`.
   :::

1. Pull the new image and restart the container:

   ```bash
   docker compose pull
   docker compose up -d
   ```

   This does not change the version of PostgreSQL, which you
   {ref}`upgrade separately <compose-upgrading-postgresql>`.

(compose-upgrading-postgresql)=

## Upgrading PostgreSQL

The `database` service runs PostgreSQL 14, unless you select
PostgreSQL 18 with `ZULIP_POSTGRESQL_VERSION`. PostgreSQL 14 reached its
end of life in November 2026, and gets no more security fixes. We
recommend that you upgrade to PostgreSQL 18 soon; you can do so at any
time, together with an upgrade of Zulip or on its own.

PostgreSQL cannot read the data directory of a different major
version, so the data has to be dumped from the old version and loaded
into the new one. The `upgrade-postgresql` script in this repository
does that, copying the data into a new Docker volume (`postgresql-18`)
and leaving the old one (`postgresql-14`) untouched. The image comes
from a different place as well: `ghcr.io/zulip/zulip-postgresql`
rather than `zulip/zulip-postgresql` on Docker Hub.

This is only needed for a new major version of PostgreSQL. Minor
releases (18.7 to 18.8, for example) need no extra step: the
`ghcr.io/zulip/zulip-postgresql:18` image is rebuilt every week with
the newest minor release, and the usual `docker compose pull` and
`docker compose up -d` move the `database` service to it, on the same
volume.

Zulip is offline from when the script stops it until the last step
completes; the time this takes grows with the size of your database.

1. Back up, as in the first step of
   [upgrading to a release](#upgrading-to-a-release). If you are
   upgrading Zulip at the same time, check out the release, as in the
   second step.

1. Select PostgreSQL 18, by adding this line to the file named `.env`
   next to `compose.yaml`; create the file if you do not have one:

   ```
   ZULIP_POSTGRESQL_VERSION=18
   ```

   :::{warning}
   Do not run `docker compose up -d` at this point. It would start
   PostgreSQL 18 on a new, empty volume. Zulip then refuses to start,
   with an error which points here, rather than set itself up as a
   fresh installation with no organizations. Your data is still in the
   old volume; see {ref}`compose-upgrading-postgresql-empty`.
   :::

1. Pull the new image, and run the script:

   ```bash
   docker compose pull
   ./upgrade-postgresql
   ```

   The script requires Docker Compose 2.1.1 or later. When it
   finishes, Zulip is running on the new version of PostgreSQL.

1. Leave the line in `.env`; it is what keeps Zulip on the new version.
   18 is the only value which it takes. PostgreSQL 14 is selected by
   leaving the line out, not by setting it to 14.

1. Once you have verified that your data is intact, remove the old
   volume, whose name the script prints as its last line of output:

   ```bash
   docker volume rm <old-volume>
   ```

The new image has the same search dictionary as Zulip installed
without Docker, which differs from the one in the old image, so the
stored search data of existing messages no longer matches some words.
`upgrade-postgresql` queues every message to have its search data
rebuilt. Zulip does that in the background once it is running again,
at several thousand messages a second; until it is done, some searches
miss older messages. Every message is rewritten once, so the database
takes up more disk space for a while.

If your `compose.override.yaml` replaces the volume of the `database`
service, for example to keep the data in a directory on the host,
edit it before running the script. PostgreSQL 18 images keep their
data under `/var/lib/postgresql`, and refuse to start when anything is
mounted at `/var/lib/postgresql/data`; mount a new, empty location at
the new path:

```yaml
services:
  database:
    volumes: !override
      - "./postgresql-18-data:/var/lib/postgresql:rw"
```

The script reads the old location from the running `database`
container, so it does not need to stay in the file.

If the script fails, it leaves your existing data as it was, and
removes the new volume (or asks you to empty the new directory). To go
back to PostgreSQL 14, remove the line from `.env` again, undo any change
to `compose.override.yaml`, and run `docker compose up -d`.

(compose-upgrading-postgresql-empty)=

### Recovering from starting PostgreSQL 18 without upgrading

If you selected PostgreSQL 18 and ran `docker compose up -d` without the
script, the `zulip` container exits with an error about an empty
database, and your data is still in the old volume. Remove the
`ZULIP_POSTGRESQL_VERSION` line from `.env`, which starts PostgreSQL 14
on the old volume again:

```bash
docker compose up -d
```

Then start the upgrade again from the top of this section. The new
volume holds an empty database, which `upgrade-postgresql` loads your
data into.

Zulip cannot see the old database, and recognizes an existing
installation by its `/data` volume: a database backup, an uploaded
file, or the marker which it leaves there once the database is set up;
see {ref}`allow-empty-database`. A deployment with none of these (the
automatic backups turned off, uploads stored elsewhere, and never
started on a release which has this check) does start on PostgreSQL 18,
as a fresh installation. It has then set up a new database in that
volume. Remove the volume before you start the upgrade again, so that
`upgrade-postgresql` has an empty one to load into:

```bash
docker volume ls --filter name=postgresql-18
docker volume rm <new-volume>
```

### Recovering from starting on the old database

After the upgrade, the old volume still holds your data as it was
before. If your configuration points at it again, the `zulip`
container exits with an error about the PostgreSQL version, rather
than run without the messages which were sent since. The usual cause is
that the `ZULIP_POSTGRESQL_VERSION` line is missing from `.env`; put it
back, and run `docker compose up -d`.

If you have moved your data to an older version of PostgreSQL on
purpose, remove the file in which Zulip keeps track of the version
first:

```bash
docker compose run --rm --no-deps --entrypoint rm zulip \
  /data/.database-initialized
```

## Upgrading from a Git repository

You can build the image yourself from a specific Zulip git ref —
useful for testing a development branch or running a local fork.

1. Edit `compose.override.yaml`, and specify the Git commit you'd like
   to build the zulip container from, via the `ZULIP_GIT_REF` build
   argument. For example:

   ```yaml
   services:
     zulip:
       image: ghcr.io/zulip/zulip-server:main
       build:
         args:
           # Change these if you want to build zulip from a different repo/branch
           ZULIP_GIT_URL: https://github.com/zulip/zulip.git
           ZULIP_GIT_REF: main
   ```

   You can set `ZULIP_GIT_URL` to any clone of the zulip/zulip git
   repository, and `ZULIP_GIT_REF` to be any ref name in that
   repository (e.g. `main` or `12.0` or
   `445932cc8613c77ced023125248c8b966b3b7528`).

1. Build the image:

   ```bash
   docker compose build zulip
   ```

1. Update the running Docker Compose instance with that image; this
   will run database migrations, etc:

   ```bash
   docker compose up -d
   ```

## Troubleshooting

### `git checkout` refuses with "local changes would be overwritten"

If you cloned this repository before `compose.override.yaml` became
gitignored, your `compose.override.yaml` is still a tracked file with
local edits, and `git checkout` refuses to overwrite them. Set the
file aside, reset the tracked version so the checkout can proceed,
do the checkout, then move your edits back:

```bash
cp compose.override.yaml compose.override.yaml.local-backup
git checkout HEAD -- compose.override.yaml
git checkout -B release {{ DOCKER_VERSION }}
mv compose.override.yaml.local-backup compose.override.yaml
```

After the new branch is checked out, `compose.override.yaml` is no
longer tracked (the release tag has the file gitignored), so the
final `mv` puts your edits in the right place — untracked on disk,
picked up by `docker compose` like any other override file.

## See also

- {doc}`compose-upgrading-from-legacy`
- {doc}`/reference/versioning`
