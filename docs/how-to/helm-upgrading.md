# Helm: Upgrading

You can upgrade your Zulip installation by updating the chart's image tag
and running `helm upgrade`. When the upgraded container boots, it will
automatically run the necessary database migrations.

## Upgrading the Zulip version

1. Check the {doc}`Zulip upgrade notes <zulip:overview/changelog>`
   for any breaking changes in the target version.

1. (Optional) Back up your data before upgrading; see {doc}`helm-persistence`.

1. Update the image tag in your values file:

   ```yaml
   image:
     tag: "{{ DOCKER_VERSION }}"
   ```

   Or pass it on the command line:

   ```bash
   helm upgrade zulip oci://ghcr.io/zulip/helm-charts/zulip \
       -f values-local.yaml --set image.tag={{ DOCKER_VERSION }}
   ```

1. Wait for the pod to restart and become ready:

   ```bash
   kubectl rollout status statefulset/zulip
   ```

## Upgrading the chart version

Upgrade to a newer chart version by specifying the target `--version`:

```bash
helm upgrade zulip oci://ghcr.io/zulip/helm-charts/zulip \
    --version <new-version> -f values-local.yaml
```

(helm-upgrading-postgresql)=

## Upgrading PostgreSQL

The bundled PostgreSQL subchart runs PostgreSQL 14, unless you select
PostgreSQL 18 in your values file. PostgreSQL 14 reached its end of life
in November 2026, and gets no more security fixes. We recommend that you
upgrade to PostgreSQL 18 soon; you can do so at any time, together with
an upgrade of the chart or on its own. Installations which set
`postgresql.enabled: false` and use an external PostgreSQL server are
not affected.

PostgreSQL cannot read the data directory of a different major version:
with the values below, but without moving the data by hand, the
PostgreSQL 18 pod fails to start on the volume written by PostgreSQL 14.
Your data is still in that volume; remove the values again to go back.

To move to PostgreSQL 18, dump the database, replace the PostgreSQL
volume with an empty one, and restore the dump. Zulip is offline from
the second step until the restore completes. These commands assume
the release is named `zulip`, as in {doc}`helm-getting-started`.

1. Take a database dump, note the name of the newest file, and copy
   the dumps off the cluster:

   ```bash
   kubectl exec zulip-0 -c zulip -- /sbin/entrypoint.sh app:backup
   kubectl exec zulip-0 -c zulip -- ls /data/backups/
   kubectl cp zulip-0:/data/backups/ ./backups/ -c zulip
   ```

1. Stop Zulip and PostgreSQL, and delete the PostgreSQL volume. This
   deletes the PostgreSQL 14 copy of your data; the dump from the
   previous step is what you will restore from.

   ```bash
   kubectl scale statefulset zulip zulip-postgresql --replicas=0
   kubectl delete pvc data-zulip-postgresql-0
   ```

1. Select PostgreSQL 18 in your values file. The image comes from a
   different registry, runs PostgreSQL as a different user, and needs
   more memory than the subchart's default limit:

   ```yaml
   postgresql:
     image:
       registry: ghcr.io
       tag: 18
     primary:
       containerSecurityContext:
         runAsUser: 999
         runAsGroup: 999
       resourcesPreset: small
   ```

1. Upgrade the chart, and start PostgreSQL and Zulip again. Zulip
   refuses to start on an empty database when `/data` holds backups, so
   allow it to for the restore with {ref}`allow-empty-database`:

   ```bash
   helm upgrade zulip oci://ghcr.io/zulip/helm-charts/zulip \
       --version <new-version> -f values-local.yaml \
       --set zulip.environment.ALLOW_EMPTY_DATABASE=True
   kubectl scale statefulset zulip zulip-postgresql --replicas=1
   kubectl rollout status statefulset/zulip-postgresql
   kubectl rollout status statefulset/zulip
   ```

1. Restore the dump into the new database:

   ```bash
   kubectl exec zulip-0 -c zulip -- /sbin/entrypoint.sh app:restore <filename>
   ```

1. The new image has the same search dictionary as Zulip installed
   without Docker, which differs from the one in the old image, so the
   restored search data no longer matches some words. Queue every
   message to have its search data rebuilt, which Zulip does in the
   background:

   ```bash
   kubectl exec zulip-postgresql-0 -- psql -U zulip -c \
       "INSERT INTO zulip.fts_update_log (message_id) SELECT id FROM zulip.zerver_message"
   ```

1. Upgrade once more without that setting, so that the check is
   active again:

   ```bash
   helm upgrade zulip oci://ghcr.io/zulip/helm-charts/zulip \
       --version <new-version> -f values-local.yaml
   kubectl rollout status statefulset/zulip
   ```

## Upgrading from chart 1.x to 2.0

Chart 2.0 reshapes several values keys to match the Bitnami
subcharts' own API and to align with broader Helm conventions.
Update your `values-local.yaml` (and any CI / GitOps copies) before
upgrading:

| Old key                              | New key                                                       |
| ------------------------------------ | ------------------------------------------------------------- |
| `postgresql.auth.postgresqlPassword` | `postgresql.auth.postgresPassword`                            |
| `memcached.memcachedUsername`        | `memcached.auth.username`                                     |
| `memcached.memcachedPassword`        | `memcached.auth.password`                                     |
| `zulip.persistence.accessMode` (str) | `zulip.persistence.accessModes` (list)                        |
| `zulip.password`                     | `zulip.environment.SECRETS_secret_key` (supports `valueFrom`) |
| `statefulSetLabels`                  | `commonLabels` (applied to every chart resource)              |

Two of these were silent footguns in chart 1.x:
`postgresql.auth.postgresqlPassword` was ignored by Bitnami's
PostgreSQL subchart (the admin password was random), and the
`memcached.memcachedPassword` flow left the memcached server with
SASL disabled. Installs that copied the chart's own examples were
running unauthenticated against memcached and with a random
PostgreSQL admin password. Confirm the new keys are set before
upgrading.

The 1.x default of `TRUST_GATEWAY_IP: true` was also removed; if
your installation relied on the gateway IP to trust Ingress traffic,
configure `zulip.environment.LOADBALANCER_IPS` instead. See
{doc}`helm-proxy-trust`.

## See also

- {doc}`helm-persistence`
- {doc}`helm-commands`
- {doc}`/reference/versioning`
