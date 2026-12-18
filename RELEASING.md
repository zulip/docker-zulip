# Releasing

GitHub Actions publishes the `ghcr.io/zulip/zulip-server` image and
the `ghcr.io/zulip/helm-charts/zulip` Helm chart when a tag is pushed
to `zulip/docker-zulip` (see `.github/workflows/dockerfile-build.yaml`
and `.github/workflows/helm-push.yaml`). The PostgreSQL image is not
published by a workflow: a maintainer builds and pushes it by hand.

## PostgreSQL image release

`compose.yaml` and the Helm chart use `zulip/zulip-postgresql:<major>`
from Docker Hub. It is the [PGroonga](https://pgroonga.github.io/)
image plus Zulip's search dictionaries and database setup scripts. It
is built from
[`Dockerfile-postgresql`](https://github.com/zulip/zulip/blob/main/Dockerfile-postgresql)
in the `zulip/zulip` repository, not from this repository.

Build it:

- when the default PostgreSQL major version changes, after the
  `Dockerfile-postgresql` change is merged to `zulip/zulip` `main`,
  and before the change in this repository that uses the new tag can
  pass CI (CI pulls the image from Docker Hub);
- to pick up PostgreSQL minor releases and Alpine security fixes in
  the PGroonga base image, by rebuilding the current major-version
  tag.

Push only the major-version tag (e.g. `18`); `compose.yaml` and the
Helm chart pin it.

1. You need push access to the `zulip` organization on Docker Hub:

   ```console
   $ docker login
   ```

1. The image is built for `linux/amd64` and `linux/arm64`. On an
   amd64 host, register QEMU emulation for arm64; this lasts until the
   next reboot:

   ```console
   $ docker run --privileged --rm tonistiigi/binfmt --install arm64
   ```

1. The default `docker` build driver cannot build for several
   platforms. Create a builder that can, once per machine, and check
   that it lists `linux/arm64`:

   ```console
   $ docker buildx create --name multiarch --driver docker-container
   $ docker buildx inspect --bootstrap multiarch | grep Platforms
   ```

1. Get the full commit ID of `zulip/zulip` `main`:

   ```console
   $ git ls-remote https://github.com/zulip/zulip.git refs/heads/main
   ```

1. Build that commit and push it. Building from a git URL, not from a
   local checkout, makes sure that local changes do not get into the
   image; `--pull` gets the newest base image:

   ```console
   $ docker buildx build --builder multiarch --pull \
       --platform linux/amd64,linux/arm64 \
       -f Dockerfile-postgresql -t zulip/zulip-postgresql:18 --push \
       'https://github.com/zulip/zulip.git#<commit-id>'
   ```

1. Verify that the tag lists both platforms, and that it has the
   expected PostgreSQL version:

   ```console
   $ docker buildx imagetools inspect zulip/zulip-postgresql:18
   $ docker run --rm --pull always --entrypoint postgres \
       zulip/zulip-postgresql:18 --version
   ```
