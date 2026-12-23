# Komga Helm Chart

Deploy [Komga](https://komga.org) on Kubernetes — a media server for comics, mangas, BDs, magazines, and eBooks with OPDS support.

## Features

- **SQLite Database** — zero database configuration, persistent via PVC
- **Dual Persistent Volumes** — separate PVCs for config (`/config`) and library data (`/data`)
- **Java Tool Options** — configurable JVM tuning via `JAVA_TOOL_OPTIONS`
- **Timezone Support** — configurable via `TZ` environment variable
- **Ingress** — optional with TLS and cert-manager support
- **Gateway API** — optional HTTPRoute for clusters using Gateway API
- **External Secrets** — optional ExternalSecret for S3 backup credentials
- **S3 Backup** — scheduled CronJob with consistent SQLite exports, static credentials or workload identity, and config archive upload
- **Common Annotations** — chart-wide metadata with resource-specific precedence

## Design

See [DESIGN.md](DESIGN.md) for the chart architecture, production boundary, and
explicit non-goals.

## Installation

### HTTPS Repository

```bash
helm repo add helmforge https://repo.helmforge.dev
helm repo update
helm install komga helmforge/komga
```

### OCI Registry

```bash
helm install komga oci://ghcr.io/helmforgedev/helm/komga
```

## Quick Start

```yaml
persistence:
  config:
    enabled: true
    size: 2Gi
  data:
    enabled: true
    size: 100Gi
```

After deploying, port-forward to access the web interface and create your admin account:

```bash
kubectl port-forward svc/<release>-komga 25600:80
```

## Upgrade Notes

Komga 1.30.3 fixes UI session cleanup, access visibility, and Lucene resource release.
The chart listener, storage paths, and configuration interface are unchanged.
Back up the configuration PVC before updating.
See the [upstream release notes](https://github.com/gotson/komga/releases/tag/1.30.3).

Komga [1.30.2](https://github.com/gotson/komga/releases/tag/1.30.2) fixes
handling of the configured session cookie properties and binds session
transactions to the session data source. The chart's `/config` PVC covers both
the main database and the session database. Back up that PVC before upgrading.

Chart-owned pods use DNS for Service discovery. Set `enableServiceLinks: true`
only when an integration depends on legacy Kubernetes Service environment
variables.

Chart upgrades preserve the root UID/GID behavior used by previous releases.
The container now drops all Linux capabilities, so verify that existing
`/config` and `/data` files are accessible to the configured `runAsUser`,
`runAsGroup`, or `fsGroup` before upgrading. Set `podSecurityContext.fsGroup`
to the storage group when an existing PVC is not root-readable. Both regular
upgrades and `--reuse-values` upgrades retain the PVC claims.

```bash
helm upgrade komga helmforge/komga --namespace komga --reset-then-reuse-values
```

`--reset-then-reuse-values` applies new chart defaults while retaining explicit
values from the previous release; those explicit values still take precedence.

## Production Example

```yaml
komga:
  timezone: "UTC"
  javaToolOptions: "-Xmx2g -XX:+UseG1GC"
  sessionTimeout: "7d"

persistence:
  config:
    size: 5Gi
  data:
    size: 500Gi

ingress:
  enabled: true
  ingressClassName: traefik
  annotations:
    cert-manager.io/cluster-issuer: letsencrypt
  hosts:
    - host: komga.example.com
      paths:
        - path: /
          pathType: Prefix
  tls:
    - hosts:
        - komga.example.com
      secretName: komga-tls

backup:
  enabled: true
  schedule: "0 3 * * *"
  s3:
    endpoint: https://s3.amazonaws.com
    bucket: my-backups
    prefix: komga
    existingSecret: komga-s3-credentials
```

## Values

### Common Metadata

| Key | Default | Description |
|-----|---------|-------------|
| `commonLabels` | `{}` | Labels added to every rendered resource |
| `commonAnnotations` | `{}` | Annotations added to every rendered resource; resource-specific annotations take precedence |

### Image

| Key | Default | Description |
|-----|---------|-------------|
| `image.repository` | `docker.io/gotson/komga` | Image repository |
| `image.tag` | `"1.30.1"` | Image tag |
| `image.pullPolicy` | `IfNotPresent` | Pull policy |

### Komga Configuration

| Key | Default | Description |
|-----|---------|-------------|
| `komga.port` | `25600` | Container port |
| `komga.contextPath` | `/` | Base URL path for reverse proxy |
| `komga.sessionTimeout` | `30m` | Session timeout |
| `komga.timezone` | `UTC` | Timezone |
| `komga.javaToolOptions` | `""` | Value passed to `JAVA_TOOL_OPTIONS` |
| `komga.javaMemory` | `""` | Deprecated alias for `komga.javaToolOptions` |
| `komga.extraEnv` | `[]` | Extra environment variables |

### Persistence

| Key | Default | Description |
|-----|---------|-------------|
| `persistence.config.enabled` | `true` | Persist /config (database) |
| `persistence.config.size` | `2Gi` | Config PVC size |
| `persistence.config.existingClaim` | `""` | Existing config PVC |
| `persistence.data.enabled` | `true` | Persist /data (libraries) |
| `persistence.data.size` | `50Gi` | Data PVC size |
| `persistence.data.existingClaim` | `""` | Existing data PVC |

### Service

| Key | Default | Description |
|-----|---------|-------------|
| `service.type` | `ClusterIP` | Service type |
| `service.port` | `80` | Service port |
| `service.ipFamilyPolicy` | `""` | Optional Service IP family policy |
| `service.ipFamilies` | `[]` | Optional Service IP families |

### Ingress

| Key | Default | Description |
|-----|---------|-------------|
| `ingress.enabled` | `false` | Enable ingress |
| `ingress.ingressClassName` | `traefik` | Ingress class (`traefik`, `nginx`, etc.) |
| `ingress.hosts` | `[]` | Ingress host rules |
| `ingress.tls` | `[]` | TLS configuration |

### Gateway API

| Key | Default | Description |
|-----|---------|-------------|
| `gateway.enabled` | `false` | Create an HTTPRoute |
| `gateway.parentRefs` | `[]` | Gateway parent references |
| `gateway.hostnames` | `[]` | HTTPRoute hostnames |
| `gateway.path` | `/` | HTTPRoute path match |
| `gateway.pathType` | `PathPrefix` | HTTPRoute path match type |

### External Secrets

| Key | Default | Description |
|-----|---------|-------------|
| `externalSecrets.enabled` | `false` | Render an ExternalSecret for backup credentials |
| `externalSecrets.refreshInterval` | `1h` | Default sync interval for items without `spec.refreshInterval` |
| `externalSecrets.items` | `[]` | ExternalSecret definitions with complete `spec` blocks |

Example projecting S3 backup credentials:

```yaml
backup:
  enabled: true
  s3:
    endpoint: https://s3.amazonaws.com
    bucket: my-backups
    existingSecret: komga-backup-s3

externalSecrets:
  enabled: true
  items:
    - name: backup-s3
      spec:
        secretStoreRef:
          name: platform-secrets
          kind: ClusterSecretStore
        target:
          name: komga-backup-s3
          creationPolicy: Owner
        data:
          - secretKey: access-key
            remoteRef:
              key: komga/backup
              property: access-key
          - secretKey: secret-key
            remoteRef:
              key: komga/backup
              property: secret-key
```

### Backup

| Key | Default | Description |
|-----|---------|-------------|
| `backup.enabled` | `false` | Enable S3 backup CronJob |
| `backup.schedule` | `0 2 * * *` | Cron schedule |
| `backup.includeLogs` | `true` | Include `/config/logs` when present |
| `backup.podSecurityContext` | `{}` | Backup pod overrides merged over `podSecurityContext`; use `fsGroup` for shared PVC access |
| `backup.serviceAccount.create` | `true` | Create a dedicated ServiceAccount for workload identity backups |
| `backup.serviceAccount.name` | `""` | Existing backup ServiceAccount name when creation is disabled |
| `backup.serviceAccount.annotations` | `{}` | Workload identity annotations for the backup ServiceAccount |
| `backup.s3.endpoint` | `""` | S3 endpoint URL |
| `backup.s3.bucket` | `""` | S3 bucket |
| `backup.s3.region` | `""` | AWS region for ambient workload identity |
| `backup.s3.credentialsFromPodIdentity` | `false` | Use EKS Pod Identity or IRSA instead of static keys |
| `backup.s3.accessKey` | `""` | S3 access key |
| `backup.s3.secretKey` | `""` | S3 secret key |
| `backup.s3.existingSecret` | `""` | Existing S3 credentials secret |

## Backup Behavior

The backup CronJob exports each SQLite database found in `/config` using
`sqlite3 VACUUM INTO`, then packages those exported databases together with
top-level application config files and optional logs before uploading the
archive to S3. Search indexes are intentionally excluded because Komga can
rebuild them.

## Security

The default Pod does not receive a Kubernetes API token. Komga and the backup
containers run with privilege escalation disabled and the runtime-default
seccomp profile. The upstream image currently starts as root, and the chart
preserves that UID and its filesystem access by default so upgrades can continue
reading existing SQLite databases even when an older custom UID created
restrictive files. Set `runAsUser`, `runAsGroup`, `runAsNonRoot`, or capability
overrides only after confirming ownership and access on `/config` and `/data`.

Use TLS for external routes and an existing Secret or ExternalSecret for backup
credentials. NetworkPolicy, storage encryption, and image admission are cluster
responsibilities.

## Security Scan

### Security Scan: `komga`

| Framework | Score |
|---|---|
| MITRE + NSA + SOC2 | **81.818184%** |

> Security posture acceptable.

## Architecture

Komga runs as a single Deployment with a Java-based server on port 25600. It uses SQLite for its database (stored in `/config`) and serves comic/manga libraries from `/data`.

The chart creates two separate PVCs:

- **config** — small volume for SQLite database and application settings
- **data** — large volume for comic/manga library files

## Documentation

- [Design](DESIGN.md)
- [Backup Guide](docs/backup.md)
- [Komga Official Docs](https://komga.org/docs/introduction)

## Troubleshooting

```bash
kubectl get pods,pvc -n komga
kubectl logs deployment/komga-komga -n komga
kubectl get events -n komga --sort-by=.lastTimestamp
```

If Komga cannot open its SQLite database after setting a custom UID or GID,
restore the prior security context and correct ownership on the `/config` PVC
before retrying. If a probe fails behind a subpath, ensure
`komga.contextPath` and the probe paths describe the same route.

<!-- @AI-METADATA
type: chart-readme
title: Komga Helm Chart
description: Komga media server chart with SQLite persistence, ingress, and S3 backup
keywords: komga, comics, manga, media-server, opds, helm
purpose: Installation guide, values reference, and architecture overview
scope: Chart
relations:
  - charts/komga/values.yaml
  - charts/komga/docs/backup.md
path: charts/komga/README.md
version: 1.0
date: 2026-03-23
-->
