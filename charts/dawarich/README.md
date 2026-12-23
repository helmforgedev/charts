# Dawarich Helm Chart

Private location history with the official Dawarich image, PostGIS and
authenticated Redis. Rails, Sidekiq and the public NGINX proxy run together in a
single Recreate Pod so local attachments and watched imports have consistent
storage ownership and scheduling.

## Features

- Native Rails web and Sidekiq worker processes with an unprivileged NGINX proxy.
- Bundled PostGIS and authenticated Redis, or verified-TLS external services.
- Durable local storage, retained Rails/OTP identity, and native S3 support.
- Closed public registration with native administrator bootstrap.
- Ingress, Gateway API, NetworkPolicy, External Secrets, dual-stack Services,
  authenticated metrics, and Prometheus Operator resources.
- Behavioral validation of login, queued imports, 2FA, recovery, storage, and
  dependency replacement.

## Architecture

The singleton Recreate Pod co-locates Rails, Sidekiq, and NGINX so ReadWriteOnce
storage, watched imports, and identity state cannot be scheduled independently.
PostGIS stores location data and Redis separates Rails cache from Sidekiq queues
through distinct logical databases. See [DESIGN.md](DESIGN.md) for the topology,
trust boundaries, recovery model, and explicit non-goals.

## Installation

Create an administrator password Secret through the cluster's approved secret
management workflow, then configure the stable browser-visible origin:

```yaml
server:
  publicUrl: https://locations.example.com
bootstrap:
  email: owner@example.com
  existingSecret: dawarich-administrator
  passwordKey: password
ingress:
  enabled: true
  ingressClassName: nginx
  annotations:
    nginx.ingress.kubernetes.io/proxy-read-timeout: "3600"
    nginx.ingress.kubernetes.io/proxy-body-size: 100m
  hosts:
    - host: locations.example.com
      paths:
        - path: /
          pathType: Prefix
  tls:
    - secretName: locations-tls
      hosts: [locations.example.com]
networkPolicy:
  ingressFrom:
    - namespaceSelector:
        matchLabels:
          kubernetes.io/metadata.name: ingress-nginx
```

```bash
helm repo add helmforge https://repo.helmforge.dev
helm repo update
helm upgrade --install dawarich helmforge/dawarich \
  --namespace locations --create-namespace --values production-values.yaml
```

The initial password requires at least 16 characters and at most 72 UTF-8 bytes.
If an existing Secret or
explicit password is omitted, the chart generates and retains an initial
credential. It does not reset an existing account when the credential changes.

## Redis 8.12 dependency upgrade

Dawarich 1.25.0 adds security updates and background jobs to rebuild French regional
achievements and remove points without coordinates. Back up PostgreSQL and Redis before
deploying. Review the upgrade log and follow the upstream recovery instructions if either
job cannot be enqueued. Verify Sidekiq job processing before resuming normal imports.
See the [official upstream release notes](https://github.com/Freika/dawarich/releases/tag/1.25.0).

The bundled Redis chart moves from 3.2.2 (Redis 8.10.3) to 4.0.1 (Redis 8.12.2).
Back up Redis data before upgrading and preserve the existing volume and
credentials when authentication is enabled. Verify that the application and
Redis recover after rollout. If newer data formats were written, restore the
pre-upgrade backup before returning to the previous Redis image. See the
[Redis upgrade documentation](https://helmforge.dev/docs/charts/redis).

With Helm 3.14 or later, use `helm upgrade --reset-then-reuse-values` to apply
new image defaults while preserving overrides. For earlier versions, export
existing overrides with `helm get values RELEASE -n NAMESPACE -o yaml > overrides.yaml` and apply them using
`helm upgrade RELEASE CHART -n NAMESPACE --reset-values -f overrides.yaml`.
Create the export as a new file in a private directory (on POSIX, set
`umask 077` before exporting), since overrides may contain credentials.
Remove the file when no longer needed, including after an interrupted upgrade.

## Upgrade to 1.24.0

Dawarich 1.24.0 runs background jobs to re-evaluate imported points that
lack speed data and link localized country names. Expect additional
PostgreSQL and Sidekiq work after deployment, especially on large datasets.
Back up PostgreSQL and preserve the application identity Secret before
upgrading. Follow the upstream scheduling instructions for deferring the
backfill when needed. Review the
[official release notes](https://github.com/Freika/dawarich/releases/tag/1.24.0).

The PostgreSQL subchart moves from 2.2.0 to 3.0.0 and retains the
existing digest-pinned PostGIS 18 image. Redis moves from 3.2.1 to 3.2.2.
Preserve database and Redis Secrets, volume claims, and PostGIS settings.
For a custom bundled Redis port, set `redis.service.ports.redis` for the
application connection and `redis.containerPorts.redis` for the Redis process.
The chart's NetworkPolicy rules follow the process listener.
A separate PostgreSQL major upgrade requires a logical migration.

Chart pods use Kubernetes DNS for Service discovery. Set
`enableServiceLinks: true` only for legacy workloads that require injected
Service environment variables.

## Examples

- [Production Ingress](examples/production-ingress.yaml)
- [Gateway API](examples/gateway-api.yaml)
- [External PostGIS and Redis with verified TLS](examples/external-tls.yaml)
- [Authenticated monitoring](examples/monitoring.yaml)
- [Native S3 storage](examples/s3.yaml)

## Configuration

| Parameter | Default | Description |
| --- | --- | --- |
| `replicaCount` | `1` | Singleton Rails, Sidekiq, and proxy Pod; other values are rejected. |
| `server.port` | `3000` | Public NGINX listener exposed by the named Service target. |
| `server.publicUrl` | `""` | Stable browser-visible origin required for production. |
| `bootstrap.email` | `admin@example.test` | Initial native administrator email. |
| `bootstrap.existingSecret` | `""` | Secret containing the initial administrator password. |
| `persistence.size` | `20Gi` | Shared local files, imports, assets, and identity fingerprint capacity. |
| `runtime.threads` | `5` | Rails thread and database-pool limit. |
| `worker.concurrency` | `3` | Native Sidekiq concurrency; must not exceed runtime threads. |
| `postgresql.enabled` | `true` | Deploy bundled HelmForge PostgreSQL with official PostGIS. |
| `database.host` | `""` | External PostGIS host when the subchart is disabled. |
| `database.tls.enabled` | `true` | Require verified external PostGIS TLS. |
| `redis.enabled` | `true` | Deploy bundled authenticated Redis. |
| `cache.host` | `""` | External Redis host when the subchart is disabled. |
| `cache.tls.enabled` | `true` | Require verified external Redis TLS. |
| `networkPolicy.enabled` | `true` | Isolate application, metrics, and bundled dependencies. |
| `metrics.enabled` | `false` | Expose authenticated native web and worker metrics. |
| `storage.driver` | `local` | ActiveStorage backend: `local` or `s3`. |

Use `helm show values helmforge/dawarich` for the complete contract. Subchart
overrides remain validated by both the parent and dependency schemas.

## Administrator and registration policy

Initialization applies native schema and data migrations, creates the first user
through the native Rails model and its password/API-key callbacks, and only then
runs the upstream seeds. This prevents the known demo account from becoming the
initial public administrator. No HTTP server runs during model provisioning.
An existing unsafe demo credential blocks startup and requires explicit repair.

The public proxy forwards to a Rails listener bound exclusively to loopback. It
denies the native API registration routes and Apple/Google enrollment. The public
signup page remains denied in every configuration. The OAuth web namespace
(`/users/auth`) is denied while `oidc.enabled` is false; with OIDC enabled the
proxy forwards `/users/auth` to Rails so provider sign-in can complete. The chart
implements a local-account policy: OIDC federation opens only that sign-in
round-trip and never public registration.

A chart-owned initializer uses the Rails middleware extension point to reject
Devise account creation after `Rack::MethodOverride` has interpreted HTML form
methods. This preserves the distinction between registration and authenticated
PUT/PATCH/DELETE profile operations. The bootstrap also disables the native cached
registration setting. These are explicit chart adaptations, not an upstream
universal registration flag.

Native administrator user management and trusted Rails console access remain
operator responsibilities. The policy does not attempt to restrict a cluster
administrator with Pod exec access.

## Data and identity

The application PVC contains native local storage, the shared public directory,
imports and an identity fingerprint. Separate bounded emptyDirs provide temporary
files, Rails logs and NGINX scratch space. The application runs as UID/GID 1000 with
a read-only image filesystem, dropped capabilities and no Kubernetes API token.

The retained identity Secret holds `SECRET_KEY_BASE`,
`OTP_ENCRYPTION_PRIMARY_KEY`, `OTP_ENCRYPTION_DETERMINISTIC_KEY` and
`OTP_ENCRYPTION_KEY_DERIVATION_SALT`. An existing user database must match the
fingerprint on its PVC. Preserve all four keys when replacing Pods, upgrading or
restoring data. Changing them is an explicit native key-rotation operation.

Quiesce both Rails and Sidekiq before coordinating a PostGIS dump with a complete
filesystem snapshot or archive. Retain the matching identity and dependency
Secrets. PVC retention alone does not provide an off-cluster backup or prove that
a backup can be restored.

## PostGIS and Redis

The PostgreSQL subchart uses the official PostGIS 18-3.6 image, pinned by digest
and verified with PostgreSQL 18.6, and installs `postgis` and
`pgcrypto` in the application database. The verified bundled image targets amd64;
the database Pod has a matching architecture selector. An ARM application deployment
requires a separately operated, compatible PostGIS database.

Disable `postgresql.enabled` and configure `database.*` for external PostGIS.
The application role needs migration privileges and must own its application
objects; the DBA installs the required extensions first. External TLS uses libpq
`verify-full` and requires an explicit CA Secret.

Disable `redis.enabled` and configure `cache.*` independently for external Redis.
Cache and job queues require distinct logical databases. Redis Cluster is not a
drop-in replacement. Credentials are URL-encoded, including reserved characters
and IPv6 host formatting. Custom Redis CA trust augments the image's system bundle
for Ruby/OpenSSL clients; it does not disable certificate or hostname verification.
That additional trust is process-wide. Rotate trust and credentials through a
controlled restart.

Bundled Redis enables authentication, persistence and `noeviction`. Its NetworkPolicy
accepts only this release's application Pods and denies egress. External connections
need explicit `networkPolicy.extraEgress` rules for their destination addresses and
ports. Reverse-geocoding services are not configured by default.

## Exposure and health

Use Ingress or canonical `gatewayAPI.httpRoutes[]` with explicit parent references.
Controllers must support the selected HTTPS origin, upload limits and WebSocket
upgrades. The internal proxy streams responses without buffering large exports
into its temporary volume. `proxy.bodySize` bounds incoming requests.

Startup and liveness use native HTTP health. Readiness additionally executes a
fresh PostGIS query and authenticated Redis PING. Dependency outages remove
readiness without making database availability a web liveness restart condition.
Actual queued import completion is validated separately from HTTP health.

Worker readiness checks its native Sidekiq heartbeat and rejects stale or quiet
processes. `runtime.threads` sets the native Rails thread/database pool limit and
must cover `worker.concurrency`. The default single Pod deliberately keeps jobs
and local files together; this topology does not provide horizontal scaling or
zero-downtime maintenance.

## Native monitoring and object storage

Optional authenticated web and Sidekiq exporters expose two private targets. The
ServiceMonitor reads credentials from a retained or existing Secret; a
PrometheusRule detects unavailable targets. Restrict `metrics.ingressFrom` to the
monitoring namespace. Public `/metrics` remains inaccessible.

Native S3 storage supports existing credential Secrets, HTTPS endpoints and
verified custom CA trust. It retains the application PVC for shared files and
identity. S3 primary storage is independent of backup retention and recovery.

## Operational guides

- [Identity, administrator and native 2FA](docs/identity.md)
- [PostGIS and Redis dependencies](docs/dependencies.md)
- [Native Prometheus monitoring](docs/monitoring.md)
- [Storage and coordinated recovery](docs/storage-recovery.md)
- [Architecture and supported boundaries](DESIGN.md)

## Validation status

Isolated behavioral scenarios have passed native administrator login, closed
registration, browser profile forms, queued GPX imports, two-factor enrollment,
TOTP and recovery-code replay rejection, verified external PostGIS/Redis TLS,
authenticated Prometheus scraping, S3 storage and Pod replacement. Acceptance
checks original attachment bytes and retained identity keys as well as HTTP health.

Coordinated recovery into a fresh PostGIS database and PVC passed, including a
custom spatial reference, original attachment bytes, exact coordinates and native
2FA. Production acceptance also verifies tokenless dependency Pods and withdrawn
readiness for a quiet worker.

The complete `make validate-chart CHART=dawarich` gate passed on 2026-09-15:
23 validation layers, 36 Helm unit tests and 13 isolated k3d scenarios, including
all CI profiles. It covers real CRD schemas, ESO, dual-stack Services, Ingress,
Gateway API, browser interaction, private Prometheus scraping, external TLS,
coordinated recovery and original S3 object bytes. Application and dependency
Pods had no unexpected restarts or crash terminations in the accepted scenarios.

## Security Scan: `dawarich`

| Framework | Score |
| --- | --- |
| Overall | **99.13%** |
| MITRE | **98.32%** |
| NSA | **98.57%** |
| SOC2 | **94.29%** |

Kubescape 4.0.9, default rendered manifests, 2026-12-08. C-0012 flags the literal
`ALLOW_EMAIL_PASSWORD_REGISTRATION=false` policy setting and TLS admission code
that reads credential environment variables; neither contains a credential value.
No controls were suppressed.

C-0034 identifies a real default limitation in the released Redis subchart: its
Pod does not explicitly disable service-account token mounting. The production
example configures Redis to reuse the chart-created tokenless ServiceAccount.
Rails, Sidekiq and PostgreSQL already disable token mounting. The scan covers
manifests; it does not replace image vulnerability management or application review.

## Troubleshooting

- Check the `bootstrap` init container first when migrations, identity checks,
  extension checks, or administrator provisioning fail.
- A ready HTTP endpoint does not prove worker progress; inspect the `worker`
  container and confirm queued imports reach a completed state.
- For external dependencies, verify CA Secrets, certificate hostnames, PostGIS
  extensions, distinct Redis logical databases, and matching NetworkPolicy egress.
- An identity fingerprint mismatch is a restore-safety failure. Restore the
  matching Rails/OTP identity Secret instead of generating replacement keys.

## Sources

- [Dawarich 1.25.0](https://github.com/Freika/dawarich/tree/1.25.0)
- [Official PostGIS image](https://github.com/postgis/docker-postgis)
- [Official unprivileged NGINX image](https://github.com/nginx/docker-nginx-unprivileged)
