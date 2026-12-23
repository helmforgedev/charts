<!-- SPDX-License-Identifier: Apache-2.0 -->

# Drupal

A production-ready Helm chart for deploying [Drupal](https://new.drupal.org/home) on Kubernetes with seeded `sites/` persistence, scheduled S3 backups, and safe horizontal scaling guardrails.

Important runtime note:

- This chart uses `docker.io/library/drupal`.
- Drupal upstream does not currently publish its own upstream-maintained runtime container image.
- HelmForge pins the Docker Official Apache image explicitly to `12.0.1-php8.5-apache-trixie`, which is published by the Docker Official Drupal image repository.
- The chart prepares runtime, persistence, ingress, backup automation, and database connectivity, then guides the final site installation through Drupal's web installer.

## Install

### HTTPS repository

```bash
helm repo add helmforge https://repo.helmforge.dev
helm repo update
helm install drupal helmforge/drupal
```

### OCI registry

```bash
helm install drupal oci://ghcr.io/helmforgedev/helm/drupal
```

## Quick Start

```bash
helm install drupal oci://ghcr.io/helmforgedev/helm/drupal \
  --set ingress.enabled=true \
  --set ingress.hosts[0].host=drupal.example.com \
  --set ingress.hosts[0].paths[0].path=/ \
  --set ingress.hosts[0].paths[0].pathType=Prefix
```

Then:

1. Wait for the Drupal pod and the MySQL subchart to become ready.
2. Open the Drupal URL.
3. Follow the installer.
4. Use the database details printed in `NOTES.txt`.

## Features

- **Pinned production image** — uses `drupal:12.0.1-php8.5-apache-trixie`, keeping the Drupal release, PHP runtime, and Debian base explicit
- **Seeded `sites/` persistence** — preserves installer output and uploads without masking Drupal core files from the image
- **Built-in backup automation** — archives `sites/` and backs up either MySQL or SQLite to S3-compatible storage
- **Safe scaling model** — single replica by default, with fail-fast guardrails for multi-replica or HPA use
- **Installer-aware database paths** — bundled MySQL, external MySQL-compatible database, or SQLite
- **Production knobs included** — default resource requests/limits, optional HPA, optional PDB, ingress, and custom PHP configuration
- **Real listener configuration** — `containerPorts.http` updates both the Pod
  declaration and the official image's Apache configuration
- **Secure Kubernetes defaults** — API token automount disabled, privilege
  escalation blocked, `RuntimeDefault` seccomp, and optional NetworkPolicy

## Architecture

Users reach Drupal through an optional Ingress and a Service whose named
`targetPort` selects the configurable Apache listener. The Deployment mounts
only `/var/www/html/sites` from persistent storage, preserving mutable site
state without shadowing Drupal core from the pinned image. The default MySQL
2.4.0 subchart can be replaced with an external MySQL-compatible service or,
for a single replica, SQLite within the sites volume. An optional CronJob
archives the sites volume and database to S3-compatible storage.

See [DESIGN.md](DESIGN.md) for the Mermaid topology, trust boundaries,
observability boundary, and known limitations.

## Upstream Version Notes

### Required migration from Drupal 11 to Drupal 12

Drupal 12 requires Drupal 11.5 or later as the upgrade starting point. Take
a verified backup of the application database, sites volume, custom modules,
and Composer-managed code. Rehearse the following procedure in staging:

1. Keep the current chart version and upgrade the image to 11.5.1-php8.5-apache-trixie.
   Apply all pending database updates through the authenticated update.php workflow.
2. Review the [11.5.0 release notes](https://www.drupal.org/project/drupal/releases/11.5.0).
   The [11.5.1 security release](https://www.drupal.org/project/drupal/releases/11.5.1)
   supersedes 11.5.0.
   Migrate deprecated core extensions (Search, Settings Tray, Shortcut,
   Toolbar, Text with summary, Claro and Olivero) to supported replacements
   or their compatible contributed projects before proceeding.
3. With writers stopped and the site in maintenance mode, upgrade to the new
   chart using 12.0.1-php8.5-apache-trixie. Apply database updates and verify
   the site, account access, uploads and custom extensions before restoring traffic.
4. Keep the database and sites backups for rollback. Restore them together
   with the previous image and matching extension code if the migration fails.

The Docker Official image now uses Debian Trixie to supply SQLite 3.45 or
later while retaining PHP 8.5. Drupal 12 also requires MariaDB 10.11 or later
when using the external MariaDB option; MySQL 8.0 or later is supported.
Review the [Drupal 12.0.0 release requirements](https://www.drupal.org/project/drupal/releases/12.0.0).
Drupal 12.0.1 includes security fixes over 12.0.0.
The chart prepares runtime and persistence; it does not automatically update
a site's database or remove deprecated extensions.

### Previous release notes

Drupal `11.4.14` is a security release and resolves a theme registry
regression in the previous patch. Review the
[official release notes](https://www.drupal.org/project/drupal/releases/11.4.14).

Before upgrading production workloads, test the site in staging with the same
PHP extensions, Composer dependency set, storage class, and database mode used
in production. Follow upstream Drupal guidance for database updates and review
any independently managed Symfony dependencies.

The MySQL Helm chart moves from 2.4.2 to 3.0.0 while keeping engine image
`26.10.0` and the default database port `3306`. Preserve the database PVC and
credentials. Drupal's installer settings and backup use `mysql.service.port`.
`mysql.containerPorts.mysql` controls the MySQL process listener. To keep a
legacy non-default port for both, set both values to the previous port. If you
enable database egress policy, set `networkPolicy.egress.databasePort` to the
process listener port. See the
[MySQL chart upgrade notes](https://github.com/helmforgedev/charts/tree/main/charts/mysql#upgrade-from-2x-and-inspect-slow-queries).

Drupal chart pods use Kubernetes DNS. Set `enableServiceLinks: true` if a
legacy workload requires injected Service environment variables.

## Production Example

```yaml
ingress:
  enabled: true
  ingressClassName: nginx
  hosts:
    - host: drupal.example.com
      paths:
        - path: /
          pathType: Prefix

persistence:
  accessMode: ReadWriteMany
  size: 20Gi

autoscaling:
  enabled: true
  minReplicas: 2
  maxReplicas: 6

pdb:
  enabled: true
  minAvailable: 1

backup:
  enabled: true
  s3:
    endpoint: https://minio.example.com
    bucket: drupal-backups
    existingSecret: drupal-backup-s3
```

## Minimal Example

```yaml
replicaCount: 1

mysql:
  enabled: true
  auth:
    database: drupal
    username: drupal

persistence:
  enabled: true
  size: 8Gi
```

## SQLite Example

```yaml
database:
  mode: sqlite

mysql:
  enabled: false
```

In the Drupal installer, choose SQLite and use:

```text
sites/default/files/.ht.sqlite
```

## External Database Example

```yaml
database:
  mode: external
  external:
    host: db.example.com
    port: 3306
    name: drupal
    username: drupal

mysql:
  enabled: false
```

## Main Parameters

| Key | Default | Description |
|-----|---------|-------------|
| `replicaCount` | `1` | Number of Drupal replicas. |
| `image.repository` | `docker.io/library/drupal` | Drupal image repository. |
| `image.tag` | `12.0.1-php8.5-apache-trixie` | Drupal image tag. |
| `image.configureApachePort` | `null` | Auto-configure Apache for a non-default port on the official image; custom compatible images must opt in. |
| `containerPorts.http` | `80` | Actual Apache listener and Pod container port. |
| `service.port` | `80` | Service-facing port; its named target resolves to `containerPorts.http`. |
| `database.mode` | `auto` | Database mode: `auto`, `external`, `mysql`, or `sqlite`. |
| `mysql.enabled` | `true` | Deploy bundled MySQL. |
| `mysql` dependency | `2.4.0` | Pinned HelmForge MySQL subchart version. |
| `mysql.auth.database` | `drupal` | Database name created by the MySQL subchart. |
| `mysql.auth.username` | `drupal` | Database username created by the MySQL subchart. |
| `mysql.standalone.persistence.enabled` | `true` | Enable persistence for the bundled standalone MySQL subchart. |
| `mysql.standalone.persistence.size` | `8Gi` | Bundled standalone MySQL PVC size. |
| `persistence.enabled` | `true` | Enable persistence for `/var/www/html/sites`. |
| `persistence.accessMode` | `ReadWriteOnce` | Use `ReadWriteMany` for safe multi-replica Drupal. |
| `persistence.size` | `8Gi` | Sites PVC size. |
| `autoscaling.enabled` | `false` | Enable HPA when using RWX storage and a MySQL-compatible database. |
| `pdb.enabled` | `false` | Enable a PodDisruptionBudget for higher-availability deployments. |
| `backup.enabled` | `false` | Enable scheduled `sites/` + database backups to S3-compatible storage. |
| `backup.s3.credentialsFromPodIdentity` | `false` | Use workload identity instead of static S3 keys. |
| `backup.s3.region` | `""` | AWS region required for identity-based S3 credentials. |
| `backup.serviceAccount.create` | `true` | Create the dedicated identity-bound backup ServiceAccount. |
| `php.ini` | `""` via `php.ini` | Extra PHP configuration content. |
| `ingress.enabled` | `false` | Enable ingress. |
| `networkPolicy.enabled` | `false` | Restrict Drupal ingress with a Kubernetes NetworkPolicy. |
| `networkPolicy.egress.enabled` | `false` | Add explicit DNS, database, HTTPS, SMTP, or custom egress rules. |
| `serviceAccount.automountServiceAccountToken` | `false` | Mount a Kubernetes API token in Drupal pods. |
| `drupal.sqlitePath` | `sites/default/files/.ht.sqlite` | Suggested SQLite path for installer use. |

## Configuration

### Application and service ports

`containerPorts.http` controls the real Apache listener. `service.port` is the
independent client-facing Service port and targets the named `http` container
port. With the official Drupal image, the chart automatically prepares Apache
configuration when the listener differs from 80:

```yaml
containerPorts:
  http: 8080

service:
  port: 80
```

Custom images retain their own entrypoint contract. A custom image using the
official `/etc/apache2` layout must set `image.configureApachePort=true`; the
chart rejects an ambiguous non-default port otherwise.

### Network isolation

NetworkPolicy is opt-in because Drupal commonly reaches update services, SMTP,
external databases, and integrations. Start with ingress isolation, then enable
egress only after enumerating every required destination:

```yaml
networkPolicy:
  enabled: true
  ingress:
    allowSameNamespace: false
    extraFrom:
      - namespaceSelector:
          matchLabels:
            kubernetes.io/metadata.name: ingress-nginx
        podSelector:
          matchLabels:
            app.kubernetes.io/name: ingress-nginx
            app.kubernetes.io/component: controller
  egress:
    enabled: true
    allowDNS: true
    allowSameNamespaceDatabase: true
    allowHTTPS: true
```

The cluster CNI must enforce NetworkPolicy. Adjust namespace and pod selectors
to match the ingress controller and database placement in your cluster.

## Operational Notes

- The chart does not auto-run the Drupal installer.
- Backup automation requires S3-compatible storage credentials and `persistence.enabled=true`.
- The default MySQL backup uses a transactional dump and skips tablespace
  metadata and server GTID state. Keep `--no-tablespaces` and
  `--set-gtid-purged=OFF` in customized `backup.database.mysqldumpArgs`
  when the backup account has database-scoped privileges.
- Multi-replica Drupal requires `ReadWriteMany` storage and a MySQL-compatible database; the chart blocks unsafe combinations.
- SQLite is supported for single-replica installs, including automated backups, but it is still not the preferred production path for most Drupal sites.
- Fresh volumes receive a writable `sites/default/files` directory owned by
  Apache UID and GID 33. On an existing volume, ensure that the same web user
  can write to the directory that contains `drupal.sqlitePath`. The chart
  preserves the ownership and mode of existing directories.

## Troubleshooting

Inspect the workload, application logs, and the persistent sites directory:

```bash
kubectl get pods -l app.kubernetes.io/name=drupal
kubectl logs deploy/<release>-drupal -c drupal --tail=100
kubectl exec deploy/<release>-drupal -- ls -la /var/www/html/sites
```

For a non-default listener, confirm the init container completed and Apache is
listening on the configured port:

```bash
kubectl logs deploy/<release>-drupal -c configure-apache-port
kubectl exec deploy/<release>-drupal -c drupal -- apache2ctl -S
```

If a NetworkPolicy blocks traffic, verify the ingress controller namespace and
database selectors, then inspect the rendered policy with `kubectl describe
networkpolicy <release>-drupal`.

## Additional Reading

- [docs/database.md](docs/database.md)
- [docs/backup.md](docs/backup.md)
- [docs/persistence.md](docs/persistence.md)
- [docs/scaling.md](docs/scaling.md)

### Security Scan: `drupal`

| Framework | Score |
|---|---|
| MITRE + NSA + SOC2 | **87.878784%** |

> Security posture acceptable.

Rendered-manifest scan using Kubescape 4.0.9. Review application and database security settings, filesystem permissions and network isolation for the production deployment.
