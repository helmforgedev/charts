# WordPress

A Helm chart for deploying [WordPress](https://wordpress.org/) on Kubernetes with the official `wordpress` Apache image,
HelmForge MySQL, external database support, backups, metrics, Gateway API, dual-stack Services, NetworkPolicy,
and External Secrets Operator integration.

## Upgrade considerations

With Helm 3.14 or newer, use `helm upgrade RELEASE CHART -n NAMESPACE --reset-then-reuse-values` to load the updated
chart defaults and preserve the release overrides. With earlier Helm versions, export only user-supplied values
using `helm get values RELEASE -n NAMESPACE -o yaml > retained-values.yaml` and apply them with
`helm upgrade RELEASE CHART -n NAMESPACE --reset-values -f retained-values.yaml`. Keep the exported values file private.

Match the backup client to custom or external database versions.
The database backup Job fails before upload if the SQL dump or compression fails.
The backup workspace must fit the uncompressed and compressed dump during compression.
The application database dump omits server-wide MySQL GTID history with `--set-gtid-purged=OFF` to retain application-scoped credentials.

WordPress 7.2 includes a new default theme, improved editorial collaboration, and updated block design and developer tools. Test existing
themes and plugins before upgrading. See the [upstream 7.2 release notes](https://wordpress.org/news/2026/12/wordpress-vince).

MySQL subchart 3.0.0 uses MySQL 26.10.0. The previous chart already used MySQL 26.10.0.

Optional Redis subchart 4.0.1 uses Redis 8.12.2. Back up Redis persistent data before the upgrade.

MySQL subchart 3.0.0 separates the client-facing `mysql.service.port` and process listener `mysql.containerPorts.mysql`.
Set `mysql.containerPorts.mysql` explicitly when preserving a non-default listener from an existing installation. Match `networkPolicy.egress.databasePort` to the MySQL listener if customizing it.

## Installation

```bash
helm repo add helmforge https://repo.helmforge.dev
helm repo update
helm install wordpress helmforge/wordpress
```

```bash
helm install wordpress oci://ghcr.io/helmforgedev/helm/wordpress
```

## Pod discovery and metadata

Kubernetes Service environment variables are disabled by default. Set
`enableServiceLinks: true` for workloads that need legacy Service environment
variables. Set `commonAnnotations` to add annotations to chart-owned resources.

## Upgrade notes for 7.1.3

WordPress 7.1.3 is a maintenance and security release with seven security fixes
and four bug fixes. The security fixes cover stored XSS, denial of service,
second-order SQL injection, authorization weaknesses, disclosure of comments on
private or unpublished posts, unsafe embeds, and hook action-name collisions.
Back up the database and `wp-content` before upgrading. The chart synchronizes
the core files from the selected image into the persistent volume while
preserving `wp-content`, `wp-config.php`, `.htaccess`, and custom root files.
After upgrading, verify the site, administration pages, comments, embeds,
exports, and scheduled jobs. Custom repositories skip synchronization unless
`coreSync.allowCustomImage=true`; opt in only when the image retains the
official `/usr/src/wordpress` layout and standard shell utilities.

See the [WordPress 7.1.3 release announcement](https://wordpress.org/news/2026/10/wordpress-7-1-3-maintenance-and-security-release/)
for the upstream details.

## Quick Start

The default path is intentionally convenient for development and evaluation: one WordPress Deployment,
a bundled MySQL subchart, a persistent volume for `/var/www/html`, and generated credentials.

```bash
helm install wordpress oci://ghcr.io/helmforgedev/helm/wordpress \
  --set wordpress.adminPassword=change-me \
  --set mysql.auth.password=db-password
```

## Dev vs Production

Defaults are not intended to be a complete production baseline. They provide a fast working install.
For production, enable explicit credentials, TLS at the edge, resource requests and limits, backups, metrics,
restricted network flow, and a storage/database strategy that matches your availability target.

Production-ready options are available through values:

- External or bundled MySQL with existing Secrets or External Secrets Operator.
- Gateway API `HTTPRoute` or classic Ingress.
- Service dual-stack fields (`ipFamilyPolicy`, `ipFamilies`).
- NetworkPolicy ingress and optional egress allow lists.
- PodDisruptionBudget and HorizontalPodAutoscaler.
- Kubernetes CronJob for deterministic `wp-cron.php` execution.
- S3-compatible scheduled backups for database and `wp-content`.
- WP-CLI bootstrap Job for repeatable first-install setup.
- Structured `wp-config.php` settings for SSL admin, file editor lockout, cron, and memory limits.

## Features

- Official WordPress Apache image.
- HelmForge MySQL subchart or external MySQL/MariaDB.
- External Secrets Operator support with `external-secrets.io/v1`.
- Secret preservation across upgrades with `lookup` for chart-managed Secrets.
- Persistent storage for themes, plugins, uploads, and core files.
- Ingress and Gateway API exposure patterns.
- Dual-stack Service support.
- Optional NetworkPolicy for ingress and egress control.
- Optional HPA and PDB for production availability.
- Optional Prometheus metrics through Apache exporter and ServiceMonitor.
- Optional scheduled backups to S3-compatible storage.
- Extensibility through `extraEnv`, `extraEnvFrom`, extra volumes, extra init containers, extra containers, and extra manifests.
- Optional WP-CLI bootstrap Job for initial core installation, permalink setup, locale activation, and multisite install.
- Idempotent post-install/post-upgrade installer for WordPress.org plugins and checksum-verified custom ZIPs.
- Object cache integration with Redis or Memcached provider modes.
- Redis Object Cache integration with HelmForge Redis subchart or external Redis.
- Memcached subchart wiring for custom WordPress images that include the required PHP extension.

## Production Example

```yaml
wordpress:
  siteUrl: https://blog.example.com
  adminEmail: admin@example.com
  forceSSLAdmin: true
  disallowFileEdit: true
  disableWpCron: true
  memoryLimit: 256M
  maxMemoryLimit: 512M

admin:
  existingSecret: wordpress-admin

mysql:
  enabled: false

database:
  external:
    host: mysql.example.com
    port: 3306
    name: wordpress
    username: wordpress
    existingSecret: wordpress-db
    existingSecretPasswordKey: password

persistence:
  enabled: true
  accessMode: ReadWriteMany
  storageClass: nfs-rwx
  size: 20Gi

service:
  ipFamilyPolicy: PreferDualStack
  ipFamilies:
    - IPv4
    - IPv6

gatewayAPI:
  enabled: true
  parentRefs:
    - name: public
      namespace: gateway-system
  hostnames:
    - blog.example.com

autoscaling:
  enabled: true
  minReplicas: 2
  maxReplicas: 5

pdb:
  enabled: true
  minAvailable: 1

wpCron:
  cronJob:
    enabled: true

bootstrap:
  enabled: true
  permalinkStructure: /%postname%/

networkPolicy:
  enabled: true
  ingress:
    extraFrom:
      - namespaceSelector:
          matchLabels:
            kubernetes.io/metadata.name: gateway-system
  egress:
    enabled: true
    allowDNS: true
    allowSameNamespaceDatabase: false
    allowHTTPS: true

backup:
  enabled: true
  schedule: "0 3 * * *"
  s3:
    endpoint: https://s3.amazonaws.com
    bucket: wordpress-backups
    existingSecret: wordpress-s3

resources:
  requests:
    cpu: 250m
    memory: 512Mi
  limits:
    cpu: "1"
    memory: 1Gi
```

## External Secrets Operator

External Secrets is optional. When enabled, the chart renders `ExternalSecret` resources and stops rendering the matching native Secret.

```yaml
externalSecrets:
  enabled: true
  secretStoreRef:
    name: vault
    kind: ClusterSecretStore
  admin:
    enabled: true
    passwordRemoteRef:
      key: prod/wordpress
      property: admin-password
  database:
    enabled: true
    passwordRemoteRef:
      key: prod/wordpress
      property: database-password

mysql:
  enabled: false

database:
  external:
    host: mysql.example.com
    existingSecretPasswordKey: database-password
```

The chart validates that `externalSecrets.apiVersion` is `external-secrets.io/v1`, a SecretStore is configured,
and ExternalSecret-managed credentials are not combined with `existingSecret` for the same credential.

## Plugins

The chart can run an idempotent plugin installer Job after install and upgrade.
The Job mounts the WordPress PVC and skips plugins that already exist, so upgrades do not reinstall the same plugin repeatedly.

```yaml
plugins:
  enabled: true
  installer:
    enabled: true
    image:
      repository: example.com/custom-wordpress-cli
      tag: cli-php8.3-memcached
  items:
    - slug: classic-editor
      activate: true
      skipIfInstalled: true
    - slug: contact-form-7
      activate: true
      skipIfInstalled: true
  custom:
    - name: company-plugin
      url: https://plugins.example.com/company-plugin-1.4.2.zip
      sha256: 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef
      activate: true
      skipIfInstalled: true
      authentication:
        existingSecret: wordpress-plugin-download
        tokenKey: token
```

The installer uses a `post-install,post-upgrade` Helm hook and pod affinity to run on the same node as the WordPress pod
when persistence is enabled. This improves compatibility with `ReadWriteOnce` PVCs.
The default installer deadline is 60 seconds with one retry, so failed official plugin downloads fail quickly during Helm installs.
Because the Job writes plugin files to the WordPress volume, `plugins.installer.enabled` requires `persistence.enabled=true`.

Entries under `plugins.items` remain restricted to official WordPress.org slugs. Entries under `plugins.custom` accept
HTTPS ZIP URLs only, require an exact SHA-256 checksum, and can read a bearer token only from an existing Kubernetes
Secret. The token is exposed to the downloader through an environment variable and is never placed in command
arguments or rendered values. The installer rejects unsafe archive paths and unexpected top-level directories, and
reports distinct download, checksum, archive, and activation failures. Provision authentication Secrets separately;
never put a token in values.

When WordPress core is not installed yet, the Job extracts plugin files into `wp-content/plugins` and defers activation
until a later upgrade. With `skipIfInstalled: true`, an installed plugin is not downloaded again during an upgrade.
The installer runs as `www-data` by default so it can write to the same PVC paths initialized by the official WordPress image.

### WordPress plugins and PHP extensions

A WordPress plugin is PHP application code stored under `wp-content/plugins`; a PHP extension is a native module loaded
by the PHP runtime. Installing a plugin ZIP cannot add an extension such as `pdo_mysql` or `memcached`. The official
WordPress image includes `mysqli`, but workloads that require other extensions must build a derivative runtime image.
If bootstrap, plugin installation, or another WP-CLI operation needs the same extension, build and select a matching
CLI image for that workload too. The chart's WordPress cron CronJob calls the application over HTTP, so its curl image
does not load PHP extensions.

The chart never compiles PHP extensions at container startup. See the
[custom PHP image example](examples/custom-php-image/README.md) for a reusable Dockerfile and GitHub Actions pipeline
that scans before publication and emits an SBOM and provenance.

## Bootstrap

The official WordPress image creates `wp-config.php`, but it does not create the initial site, admin user,
or permalink settings. Enable the bootstrap Job when you want Helm to complete the first install with WP-CLI.

```yaml
wordpress:
  siteUrl: https://blog.example.com
  siteTitle: Example Blog
  adminUser: admin
  adminEmail: admin@example.com

admin:
  existingSecret: wordpress-admin

bootstrap:
  enabled: true
  permalinkStructure: /%postname%/
```

The Job is idempotent by default. It exits successfully when WordPress is already installed.
For multisite installs, enable `wordpress.multisite.enabled` and set `wordpress.multisite.mode` to
`subdirectory` or `subdomain`.

## Object Cache

### Redis

Enable Redis Object Cache with the HelmForge Redis subchart:

```yaml
plugins:
  enabled: true
  installer:
    enabled: true

objectCache:
  enabled: true
  provider: redis
  redis:
    mode: subchart
    subchart:
      enabled: true

redis:
  architecture: standalone
```

Or connect to external Redis:

```yaml
plugins:
  enabled: true
  installer:
    enabled: true

objectCache:
  enabled: true
  provider: redis
  redis:
    mode: external
    external:
      host: redis.example.com
    auth:
      existingSecret: wordpress-redis
      existingSecretPasswordKey: redis-password
```

The chart configures `WP_CACHE`, `WP_REDIS_HOST`, `WP_REDIS_PORT`, `WP_REDIS_DATABASE`, `WP_REDIS_PREFIX`,
`WP_REDIS_CLIENT`, and optional `WP_REDIS_PASSWORD`.
It also installs `redis-cache` and creates `wp-content/object-cache.php`.

For immutable production deployments, prefer a custom WordPress image with required plugins and drop-ins already packaged.
The installer Job is a practical operational convenience for development, labs, and mutable PVC-based installs.

### Memcached

Memcached is available as an advanced provider for teams that already use a WordPress image with the PHP
`memcached` extension installed. The official `docker.io/library/wordpress` image does not ship that extension,
so the chart rejects `provider: memcached` with the official image unless you explicitly acknowledge the limitation.

```yaml
image:
  repository: example.com/custom-wordpress
  tag: 7.0.0-apache-memcached

plugins:
  enabled: true
  installer:
    enabled: true

objectCache:
  enabled: true
  provider: memcached
  memcached:
    mode: subchart
    subchart:
      enabled: true

memcached:
  architecture: standalone
  memcached:
    memoryLimitMB: 128
```

Use Redis for the default plug-and-play path. Use Memcached only when the runtime image and plugin strategy are
validated for your environment.

## Gateway API

Use Gateway API when your cluster exposes applications through Gateway controllers instead of Ingress.

```yaml
gatewayAPI:
  enabled: true
  parentRefs:
    - name: public
      namespace: gateway-system
      sectionName: https
  hostnames:
    - blog.example.com
```

The chart creates an `HTTPRoute` that sends traffic to the WordPress Service.

## Parameters

### Core

| Key | Default | Description |
|-----|---------|-------------|
| `replicaCount` | `1` | WordPress replicas when HPA is disabled |
| `image.configureApachePort` | `null` | Auto-configure non-default ports only for the official image; compatible custom Apache images may opt in |
| `containerPorts.http` | `80` | Apache application listener port, independent from `service.port` |
| `wordpress.siteUrl` | `""` | Full site URL |
| `wordpress.siteTitle` | `WordPress` | Site title |
| `wordpress.adminUser` | `admin` | Initial admin username |
| `wordpress.adminPassword` | `""` | Initial admin password, generated when empty |
| `wordpress.adminEmail` | `admin@example.com` | Admin email |
| `wordpress.tablePrefix` | `wp_` | Database table prefix |
| `wordpress.debug` | `false` | Enables `WP_DEBUG` |
| `wordpress.forceSSLAdmin` | `false` | Sets `FORCE_SSL_ADMIN` |
| `wordpress.disallowFileEdit` | `false` | Sets `DISALLOW_FILE_EDIT` |
| `wordpress.disableWpCron` | `false` | Sets `DISABLE_WP_CRON` |
| `wordpress.multisite.enabled` | `false` | Enables WordPress multisite constants |
| `wordpress.multisite.mode` | `subdirectory` | Bootstrap multisite mode: `subdirectory` or `subdomain` |
| `wordpress.memoryLimit` | `""` | Sets `WP_MEMORY_LIMIT` |
| `wordpress.maxMemoryLimit` | `""` | Sets `WP_MAX_MEMORY_LIMIT` |
| `wordpress.configExtra` | `""` | Extra PHP appended to `wp-config.php` |
| `wordpress.extraEnv` | `[]` | Extra environment variables |
| `wordpress.extraEnvFrom` | `[]` | Extra `envFrom` references |
| `bootstrap.enabled` | `false` | Create a WP-CLI Job for first-install setup |
| `bootstrap.siteUrl` | `""` | Site URL used by bootstrap; defaults to `wordpress.siteUrl` |
| `bootstrap.permalinkStructure` | `""` | Optional permalink structure applied after install |
| `bootstrap.podAnnotations` | `{}` | Annotations for the bootstrap Job pod, for example `linkerd.io/inject: disabled` |

### Database

| Key | Default | Description |
|-----|---------|-------------|
| `database.mode` | `auto` | `auto`, `external`, or `mysql` |
| `database.external.host` | `""` | External MySQL/MariaDB host |
| `database.external.port` | `3306` | External database port |
| `database.external.name` | `wordpress` | Database name |
| `database.external.username` | `wordpress` | Database username |
| `database.external.password` | `""` | Inline password for chart-managed Secret |
| `database.external.existingSecret` | `""` | Existing database Secret |
| `database.external.existingSecretPasswordKey` | `database-password` | Password key |
| `mysql.enabled` | `true` | Deploy HelmForge MySQL subchart |
| `mysql.auth.database` | `wordpress` | Subchart database name |
| `mysql.auth.username` | `wordpress` | Subchart database user |

### Exposure

| Key | Default | Description |
|-----|---------|-------------|
| `service.type` | `ClusterIP` | Service type |
| `service.port` | `80` | HTTP Service port |
| `service.ipFamilyPolicy` | `""` | `SingleStack`, `PreferDualStack`, or `RequireDualStack` |
| `service.ipFamilies` | `[]` | Ordered IP families, for example `["IPv4", "IPv6"]` |
| `ingress.enabled` | `false` | Create an Ingress |
| `gatewayAPI.enabled` | `false` | Create an HTTPRoute |
| `gatewayAPI.parentRefs` | `[]` | Gateway parent references |
| `gatewayAPI.hostnames` | `[]` | HTTPRoute hostnames |

### Production Controls

| Key | Default | Description |
|-----|---------|-------------|
| `serviceAccount.create` | `false` | Create a dedicated ServiceAccount |
| `serviceAccount.automountServiceAccountToken` | `false` | Mount Kubernetes API token |
| `autoscaling.enabled` | `false` | Create HPA |
| `pdb.enabled` | `false` | Create PodDisruptionBudget |
| `wpCron.cronJob.enabled` | `false` | Create deterministic WordPress cron CronJob |
| `wpCron.cronJob.podAnnotations` | `{}` | Annotations for the wp-cron CronJob pods |
| `wpCron.cronJob.nodeSelector` | `{}` | Node selector applied only to wp-cron pods |
| `wpCron.cronJob.affinity` | `{}` | Affinity rules applied only to wp-cron pods |
| `wpCron.cronJob.tolerations` | `[]` | Tolerations applied only to wp-cron pods |
| `networkPolicy.enabled` | `false` | Create NetworkPolicy |
| `networkPolicy.egress.enabled` | `false` | Manage egress allow list |
| `networkPolicy.egress.extraEgress` | `[]` | Append complete custom egress rules with optional ports |
| `coreSync.enabled` | `true` | Synchronize image core files into an existing WordPress volume |
| `coreSync.allowCustomImage` | `false` | Opt a compatible custom repository into core synchronization |
| `metrics.enabled` | `false` | Enable Apache exporter sidecar |
| `metrics.serviceMonitor.enabled` | `false` | Create ServiceMonitor |
| `plugins.enabled` | `false` | Enable plugin installer support |
| `plugins.installer.enabled` | `false` | Create plugin installer Job |
| `plugins.installer.podAnnotations` | `{}` | Annotations for the plugin installer Job pod |
| `plugins.items` | `[]` | Official WordPress.org plugin slugs |
| `plugins.custom` | `[]` | Checksum-verified custom plugin ZIPs |
| `plugins.custom[].authentication.existingSecret` | `""` | Existing Secret containing an optional download token |
| `plugins.custom[].authentication.tokenKey` | `""` | Token key in the existing Secret |
| `objectCache.enabled` | `false` | Enable persistent object cache integration |
| `objectCache.provider` | `redis` | Object cache provider: `redis` or `memcached` |
| `objectCache.redis.mode` | `subchart` | Redis source: `subchart` or `external` |
| `objectCache.memcached.mode` | `subchart` | Memcached source: `subchart` or `external` |
| `objectCache.memcached.allowOfficialImageWithoutExtension` | `false` | Acknowledge official image limitation for Memcached |

### Storage and Backup

| Key | Default | Description |
|-----|---------|-------------|
| `persistence.enabled` | `true` | Create PVC for `/var/www/html` |
| `persistence.accessMode` | `ReadWriteOnce` | PVC access mode |
| `persistence.size` | `5Gi` | WordPress PVC size |
| `backup.enabled` | `false` | Create backup CronJob |
| `backup.schedule` | `0 3 * * *` | Backup schedule |
| `backup.podAnnotations` | `{}` | Annotations for the backup CronJob pods |
| `backup.s3.endpoint` | `""` | S3-compatible endpoint |
| `backup.s3.bucket` | `""` | Backup bucket |
| `backup.s3.existingSecret` | `""` | Existing S3 credentials Secret |

## Resources Generated

| Resource | Condition | Purpose |
|----------|-----------|---------|
| Deployment | Always | WordPress workload |
| Service | Always | Internal HTTP endpoint |
| PersistentVolumeClaim | `persistence.enabled` | WordPress files |
| Secret | Native credentials enabled | Admin, database, or backup credentials |
| ExternalSecret | `externalSecrets.*.enabled` | Sync credentials from external stores |
| Ingress | `ingress.enabled` | Classic HTTP routing |
| HTTPRoute | `gatewayAPI.enabled` | Gateway API routing |
| NetworkPolicy | `networkPolicy.enabled` | Network isolation |
| HorizontalPodAutoscaler | `autoscaling.enabled` | Replica scaling |
| PodDisruptionBudget | `pdb.enabled` | Disruption protection |
| CronJob | `wpCron.cronJob.enabled` | WordPress cron trigger |
| CronJob | `backup.enabled` | Database and content backup |
| Job | `bootstrap.enabled` | WP-CLI first-install bootstrap |
| Job | `plugins.installer.enabled` | Idempotent plugin installation and activation |
| ServiceMonitor | `metrics.serviceMonitor.enabled` | Prometheus scrape configuration |

## Examples

- [Simple](examples/simple.yaml)
- [External database](examples/external-db.yaml)
- [Production](examples/production.yaml)
- [External Secrets](examples/external-secrets.yaml)
- [Gateway API](examples/gateway-api.yaml)
- [Dual stack](examples/dual-stack.yaml)
- [Bootstrap](examples/bootstrap.yaml)
- [Redis Object Cache](examples/redis-object-cache.yaml)
- [Memcached Object Cache](examples/memcached-object-cache.yaml)
- [Custom plugins](examples/custom-plugins.yaml)
- [Custom PHP extension image](examples/custom-php-image/README.md)

## Architecture Guides

- [Design](DESIGN.md)
- [Database Modes](docs/database.md)
- [Backup & Restore](docs/backup.md)
- [Production Guide](docs/production.md)
- [Plugins and PHP Extensions](docs/plugins.md)

## Production Notes

Horizontal scaling requires shared writable storage for uploads/plugins/themes, or an operational model that moves media
to object storage and deploys code/plugins immutably.
With the default `ReadWriteOnce` PVC, keep `replicaCount: 1` and leave autoscaling disabled.

For high-traffic production, prefer an external managed MySQL/MariaDB service or a separately operated database chart
with backup, monitoring, and failover validated for your environment.

### Security Scan: `wordpress`

| Framework | Score |
|---|---|
| MITRE + NSA + SOC2 | **84.84849%** |

> Security posture acceptable.

<!-- @AI-METADATA
type: chart-readme
title: WordPress Helm Chart
description: Deploy WordPress on Kubernetes with MySQL, External Secrets, Gateway API, backups, metrics, and production controls
keywords: wordpress, cms, blog, php, mysql, helm, kubernetes, gateway-api, external-secrets, dual-stack, backup, metrics
purpose: Installation guide, configuration reference, and operational documentation for the wordpress Helm chart
scope: Chart
relations:
  - charts/wordpress/DESIGN.md
  - charts/wordpress/docs/database.md
  - charts/wordpress/docs/backup.md
  - charts/wordpress/docs/production.md
  - charts/wordpress/values.yaml
path: charts/wordpress/README.md
version: 2.0
date: 2026-05-06
-->
