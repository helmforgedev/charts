# Strapi Helm Chart

Deploy [Strapi](https://strapi.io/) on Kubernetes as a headless CMS for APIs, websites, and custom admin experiences.

This chart is designed for a prebuilt Strapi project image. It does not build application source code inside the cluster.

## Features

- **Production-ready base image** — HelmForge's optimized Strapi image with all plugins included
- **SQLite by default** for simple environments
- **PostgreSQL subchart** bundled via HelmForge dependency
- **MySQL subchart** bundled via HelmForge dependency
- **External database** support for existing PostgreSQL or MySQL
- **Application secrets** auto-generated and preserved across upgrades
- **Uploads persistence** using a single PVC with dedicated subpaths
- **Scheduled backups** for SQLite or database dump workflows with S3 upload
- **Ingress support** with `ingressClassName` and TLS

## HelmForge Base Image

This chart uses the official **HelmForge Strapi base image** (`docker.io/helmforge/strapi-base:5.67.0`) which provides:

- **Strapi 5.67.0** with all official plugins pre-installed
- **Multi-database support** — SQLite, PostgreSQL, MySQL ready to use
- **Health check endpoint** — HTTP health checks on `/_health` for proper Kubernetes integration
- **Security hardened** — Non-root user (UID 1000), minimal attack surface
- **Multi-architecture** — Supports both amd64 and arm64 platforms
- **Production optimized** — Pre-built with best practices for Kubernetes deployments

You can use this base image directly for testing or extend it with your own Strapi project configuration.

## Installation

**HTTPS repository:**

```bash
helm repo add helmforge https://repo.helmforge.dev
helm repo update
helm install strapi helmforge/strapi
```

**OCI registry:**

```bash
helm install strapi oci://ghcr.io/helmforgedev/helm/strapi
```

## Basic Example (SQLite)

```yaml
# values.yaml
image:
  repository: ghcr.io/example/my-strapi
  tag: "1.0.0"

persistence:
  enabled: true
  size: 5Gi
```

## PostgreSQL Example

```yaml
image:
  repository: ghcr.io/example/my-strapi
  tag: "1.0.0"

postgresql:
  enabled: true
  auth:
    database: strapi
    username: strapi
    password: "strong-password"

ingress:
  enabled: true
  ingressClassName: traefik
  hosts:
    - host: cms.example.com
      paths:
        - path: /
          pathType: Prefix
  tls:
    - secretName: strapi-tls
      hosts:
        - cms.example.com
```

## External Database Example

```yaml
image:
  repository: ghcr.io/example/my-strapi
  tag: "1.0.0"

database:
  external:
    vendor: postgres
    host: db.example.com
    name: strapi
    username: strapi
    existingSecret: strapi-db-credentials
```

## Key Values

| Key | Default | Description |
|-----|---------|-------------|
| `image.repository` | `helmforge/strapi-base` | Container image for the Strapi project |
| `image.tag` | `5.67.0` | HelmForge Strapi base image version |
| `strapi.url` | `""` | Public URL (auto-detected from ingress if empty) |
| `strapi.port` | `1337` | Container port |
| `strapi.telemetryDisabled` | `true` | Disable telemetry |
| `database.mode` | `auto` | Database mode (auto, sqlite, external, postgresql, mysql) |
| `database.sqlite.directory` | `/opt/app/.tmp` | SQLite directory |
| `database.sqlite.filename` | `data.db` | SQLite filename |
| `database.external.vendor` | `postgres` | External DB vendor (postgres, mysql) |
| `database.external.host` | `""` | External DB host |
| `postgresql.enabled` | `true` | Deploy PostgreSQL subchart |
| `mysql.enabled` | `false` | Deploy MySQL subchart |
| `persistence.enabled` | `true` | Enable uploads and SQLite persistence |
| `persistence.size` | `5Gi` | PVC size |
| `ingress.enabled` | `false` | Enable ingress |
| `backup.enabled` | `false` | Enable S3 backups |
| `secrets.existingSecret` | `""` | Use an existing secret for Strapi app secrets |

## Resources Generated

| Resource | Condition |
|----------|-----------|
| Deployment | Always |
| Service | Always |
| Secret (app) | `secrets.existingSecret` is empty |
| Secret (database) | Database mode is not sqlite and no existing secret |
| Secret (backup) | `backup.enabled` and no `backup.s3.existingSecret` |
| PVC | `persistence.enabled` and no `persistence.existingClaim` |
| Ingress | `ingress.enabled` |
| ServiceAccount | `serviceAccount.create` |
| CronJob (backup) | `backup.enabled` |
| ConfigMap (backup scripts) | `backup.enabled` |

## Notes

- The default image is `helmforge/strapi-base:5.67.0`, HelmForge's production-ready Strapi image. Override it if your deployment uses a custom Strapi build.
- SQLite is supported for simple deployments, but server-based databases are recommended for production workloads.
- Horizontal scaling is intentionally out of scope for this v1 chart because default local uploads persistence is single-writer oriented.
- For ingress, set `ingress.ingressClassName` to the class used in your cluster, such as `traefik`, `nginx`, or another supported controller.

## Upgrade Notes

Strapi `5.67.0` requires Node.js 22.19 or later; the HelmForge base image uses
Node.js 22.23.4. The upgrade also includes Knex 3.3.0. Custom application code
that calls `delete()` with `limit` or `having`, or `truncate()` with `where`,
`having`, or `limit`, must follow the updated database-driver behavior.

Back up the database and uploads PVC before upgrading production workloads.
Review custom upload configuration as `sharp.limitInputPixels` must be a number
or boolean rather than a raw environment-variable string.

For standalone MySQL, use `mysql.standalone.persistence`. For replication, use
`mysql.replication.source.persistence` and
`mysql.replication.readReplicas.persistence`. The former
`mysql.primary.persistence` parent value was not consumed by the HelmForge
MySQL subchart.

Existing standalone releases therefore used the MySQL chart's effective claim
template, normally `8Gi`, even if a different size was set under
`mysql.primary.persistence`. During the chart upgrade, keep
`mysql.standalone.persistence.size` equal to that existing claim-template size;
copying the intended size directly can make Kubernetes reject the immutable
StatefulSet update. Resize or migrate the bound PVC separately according to the
storage class, and only change the claim template through a planned StatefulSet
recreation. Before recreating it, back up the database, set the existing
StatefulSet's `mysql.standalone.persistence.retentionPolicy.whenDeleted` to
`Retain`, and confirm that the StatefulSet owner reference has been removed
from the PVC. Restore the desired retention policy after recreation if needed.

## More Information

- [Database configuration](docs/database.md)
- [Backup and restore](docs/backup.md)
- [Source code](https://github.com/helmforgedev/charts/tree/main/charts/strapi)

### Security Scan: `strapi`

| Framework | Score |
|---|---|
| MITRE + NSA + SOC2 | **87.57576%** |

> Security posture acceptable.

<!-- @AI-METADATA
type: chart-readme
title: Strapi Helm Chart
description: Helm chart for deploying Strapi headless CMS on Kubernetes

keywords: strapi, headless-cms, cms, nodejs, helm, kubernetes

purpose: User-facing chart documentation with install, features, examples, and values reference
scope: Chart

relations:
  - charts/strapi/values.yaml
  - charts/strapi/DESIGN.md
  - charts/strapi/docs/database.md
  - charts/strapi/docs/backup.md
path: charts/strapi/README.md
version: 1.0
date: 2026-06-11
-->

## Upgrade considerations

With Helm 3.14 or newer, use `helm upgrade RELEASE CHART -n NAMESPACE --reset-then-reuse-values` to load the updated
chart defaults and preserve the release overrides. With earlier Helm versions, export only user-supplied values
using `helm get values RELEASE -n NAMESPACE -o yaml > retained-values.yaml` and apply them with
`helm upgrade RELEASE CHART -n NAMESPACE --reset-values -f retained-values.yaml`. Keep the exported values file private.

For a deliberate PostgreSQL 19 cutover, also set `backup.images.postgresql: docker.io/library/postgres:19.0-trixie`
and verify a new backup restores against the target server. Match the backup client to custom or external database versions.
The database backup Job fails before upload if the SQL dump or compression fails.
The backup workspace must fit the uncompressed and compressed dump during compression.
MySQL application database dumps omit server-wide GTID history with `--set-gtid-purged=OFF` to retain application-scoped credentials.

The HelmForge Strapi base image 5.67.0 includes upstream Strapi 5.62 through 5.67 changes. Validate custom content APIs against stricter input
handling, relation updates, and upload provider behavior before production. See [Strapi releases](https://github.com/strapi/strapi/releases) and
[HelmForge base image releases](https://github.com/helmforgedev/strapi-base/releases).

PostgreSQL subchart 3.0.0 defaults to PostgreSQL 19. This parent retains PostgreSQL 18.7 (formerly 18.6) for its existing data directory. Keep
previous custom engine image overrides. For a deliberate PostgreSQL 19 migration, back up the database and restore the logical dump to a new
PostgreSQL 19 data volume following the [migration
guide](https://github.com/helmforgedev/charts/blob/main/charts/postgresql/docs/migration-18-to-19.md). Never attach a PostgreSQL 18 data directory
directly to PostgreSQL 19.

The optional PostgreSQL subchart backup uses a separate cluster-wide dump. Keep
`postgresql.backup.images.postgresql.tag` on the same major as the bundled server, including after an engine override.
Suspend and drain its existing Jobs before changing the backup image. Verify a fresh archive in a separate restore cluster before resuming.

The MySQL subchart moves from 2.4.0 (MySQL 26.7.0) to 3.0.0 (MySQL 26.10.0). Back up the database before upgrading, and allow the MySQL server to
finish its system-table upgrade before starting application traffic.
Keep the pre-upgrade logical dump, previous application version and engine image. If recovery requires MySQL 26.7.0,
restore the dump on a separately provisioned old-version server and claim, retain the upgraded claim, and reconcile
post-upgrade writes before cutover. See the [MySQL recovery procedure](docs/backup.md#mysql-version-recovery).

For AWS S3 backups using ambient pod identity, set `backup.s3.credentialsFromPodIdentity: true` and `backup.s3.region`. Configure the dedicated backup
ServiceAccount via `backup.serviceAccount`. The Kubernetes API token is disabled by default; AWS IRSA and EKS Pod Identity use their own
projected tokens. Ambient identity covers the backup Pod, including dump and archive containers. Scope the role to the required bucket prefix and use
trusted backup images. Existing static S3 credentials remain supported. See [workload identity guidance](docs/backup.md#workload-identity).

Before any chart upgrade or rollback that changes the backup script, client or uploader image, credentials, or workload identity,
suspend the existing backup CronJob and wait for all previously created backup Jobs, including manual Jobs and retries, to finish. Keep their current static Secret, ServiceAccount and identity bindings
available until the Jobs finish. Apply the target chart revision with `backup.suspend: true`, verify a manual backup and its restore, then
resume scheduled backups. Drain outstanding Jobs and keep the target revision's schedule suspended during rollback. This prevents retries from using a changed backup script
or losing their authentication resources.

See the [backup and restore guide](docs/backup.md) for the cutover steps.

Use `commonAnnotations` for chart-owned resource metadata. Resource-specific annotations take precedence.
Apply lifecycle annotations, including Helm hooks and resource retention policies, only to the intended resource. A common annotation
affects all chart-owned resource metadata and can change their lifecycle.
Use `podAnnotations` for Pod template metadata.

Set `enableServiceLinks: true` only for custom workloads that rely on Kubernetes Service environment variables. The chart uses DNS-based discovery by default.

MySQL subchart 3.0.0 separates the client-facing `mysql.service.port` and process listener `mysql.containerPorts.mysql`.
Set `mysql.containerPorts.mysql` explicitly when preserving a non-default listener from an existing installation.
