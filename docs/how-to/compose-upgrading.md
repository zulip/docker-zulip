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

   :::{warning}
   If the release changes the version of PostgreSQL, do not run
   `docker compose up -d`; follow {ref}`compose-upgrading-postgresql`
   instead.
   :::

(compose-upgrading-postgresql)=

## Upgrading PostgreSQL

The `database` service in `compose.yaml` has moved from PostgreSQL 14,
which is no longer supported by the PostgreSQL project, to
PostgreSQL 18. PostgreSQL cannot read the data directory of a
different major version, so the data has to be dumped from the old
version and loaded into the new one. The `upgrade-postgresql` script
in this repository does that, copying the data into a new Docker
volume (`postgresql-18`) and leaving the old one untouched. The image
has moved as well, from `zulip/zulip-postgresql` on Docker Hub to
`ghcr.io/zulip/zulip-postgresql`.

This is only needed for a new major version of PostgreSQL. Minor
releases (18.7 to 18.8, for example) need no extra step: the
`ghcr.io/zulip/zulip-postgresql:18` image is rebuilt every week with
the newest minor release, and the usual `docker compose pull` and
`docker compose up -d` move the `database` service to it, on the same
volume.

:::{warning}
Starting the new release with `docker compose up -d` before running
`upgrade-postgresql` starts PostgreSQL 18 on a new, empty volume. Zulip
then refuses to start, with an error which points here, rather than
set itself up as a fresh installation with no organizations. Your data
is still in the old volume; see
{ref}`compose-upgrading-postgresql-empty` to recover.
:::

To check whether the release you have checked out changes the
PostgreSQL version, compare the image in the configuration with the
one your `database` container is running:

```bash
docker compose config --images database
docker compose images database
```

If they differ, upgrade as follows. Zulip is offline from when the
script stops it until the last step completes; the time this takes
grows with the size of your database.

1. Back up, and check out the release, as in the first two steps of
   [upgrading to a release](#upgrading-to-a-release).

1. Pull the new images, and run the script in place of
   `docker compose up -d`:

   ```bash
   docker compose pull
   ./upgrade-postgresql
   ```

   The script requires Docker Compose 2.1.1 or later. When it
   finishes, Zulip is running the new release on the new version of
   PostgreSQL.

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
back to the release you were running, check it out again and run
`docker compose up -d`.

### Postponing the PostgreSQL upgrade

To take a release without upgrading PostgreSQL yet, keep the
`database` service on its current version and volume in your
`compose.override.yaml`:

```yaml
services:
  database:
    image: "zulip/zulip-postgresql:14"
    volumes: !override
      - "postgresql-14:/var/lib/postgresql/data:rw"
volumes:
  postgresql-14:
```

When you are ready, remove those lines and run `./upgrade-postgresql`.

(compose-upgrading-postgresql-empty)=

### Recovering from starting the new release without upgrading

If you ran `docker compose up -d` on the new release first, the
`zulip` container exits with an error about an empty database, and
your data is still in the old volume. Go back to the release you were
running, which starts PostgreSQL on the old volume again:

```bash
git checkout -B release <previous-release>
docker compose up -d
```

Then start the upgrade again from the top of this section. The volume
which the new release created holds an empty database, which
`upgrade-postgresql` loads your data into.

Zulip cannot see the old database, and recognizes an existing
installation by its `/data` volume: a database backup, an uploaded
file, or the marker which it leaves there once the database is set up;
see {ref}`allow-empty-database`. A deployment with none of these (the
automatic backups turned off, uploads stored elsewhere, and never
started on a release which has this check) does start on the new
release, as a fresh installation. It has then set up a new database
in that volume. Remove the volume before you start the upgrade again,
so that `upgrade-postgresql` has an empty one to load into:

```bash
docker volume ls --filter name=postgresql-18
docker volume rm <new-volume>
```

### Recovering from starting on the old database

After the upgrade, the old volume still holds your data as it was
before. If your configuration points at it again, the `zulip`
container exits with an error about the PostgreSQL version, rather
than run without the messages which were sent since. Correct the
configuration, and run `docker compose up -d`.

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
