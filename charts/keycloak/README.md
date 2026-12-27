# Keycloak

Keycloak for Kubernetes with explicit `dev` and `production` modes, external database modeling for real deployments, and a clear separation between public traffic and the management interface.

## Install

### HTTPS repository

```bash
helm repo add helmforge https://repo.helmforge.dev
helm repo update
helm install keycloak helmforge/keycloak -f values.yaml
```

### OCI registry

```bash
helm install keycloak oci://ghcr.io/helmforgedev/helm/keycloak -f values.yaml
```

## Supported modes

| Mode | When to use | Document |
|------|-------------|----------|
| `dev` | local testing, bootstrap validation, temporary environments | [docs/dev.md](docs/dev.md) |
| `production` | reverse-proxy deployments with an external database | [docs/production.md](docs/production.md) |

## Architecture guides

- [Production Mode](docs/production.md)
- [Reverse Proxy and Hostname](docs/reverse-proxy.md)
- [Scaling and Clustering](docs/scaling-and-clustering.md)
- [Security and Trust](docs/security-and-trust.md)
- [Extensions and Themes](docs/extensions-and-themes.md)
- [Backup and Restore](docs/backup.md)
- [Scope and Automation Boundaries](docs/scope-and-automation-boundaries.md)
- [Production Capacity](docs/production-capacity.md)

## What this chart covers

- explicit `dev` and `production` runtime modes
- official `quay.io/keycloak/keycloak` image
- bootstrap admin credentials through generated secret or `existingSecret`
- external database as the production path
- explicit hostname and proxy configuration
- separate management service for health and metrics
- optional realm import through `/opt/keycloak/data/import`
- optional provider and theme mounts
- optional separate ingresses for public and admin traffic
- optional Gateway API `HTTPRoute` resources for public and admin traffic
- optional truststore and external database TLS material
- optional External Secrets Operator `ExternalSecret` resources for clusters that already run the operator
- optional IPv4/IPv6 dual-stack Service fields
- optional database-aware S3 backup CronJob for PostgreSQL/MySQL-backed modes
- controlled extension hooks through `extraEnvFrom`, `initContainers`, and `extraContainers`
- optional `ServiceMonitor`
- first-class production options for trusted proxies, management relative path, database pool/schema/timeouts, features, logging, telemetry, and tracing
- rollout strategy, service account token mounting, capacity profiles, and optional egress NetworkPolicy controls

## How to choose the mode

- use `dev` when you need quick startup and disposable local behavior
- use `production` when you need external URLs, reverse proxy correctness, and an external database

Recommended reading before installation:

- [Dev Mode](docs/dev.md)
- [Production Mode](docs/production.md)
- [Reverse Proxy and Hostname](docs/reverse-proxy.md)
- [Scaling and Clustering](docs/scaling-and-clustering.md)
- [Security and Trust](docs/security-and-trust.md)
- [Extensions and Themes](docs/extensions-and-themes.md)
- [Backup and Restore](docs/backup.md)
- [Scope and Automation Boundaries](docs/scope-and-automation-boundaries.md)
- [Production Capacity](docs/production-capacity.md)

## Official product references

- [Keycloak downloads](https://www.keycloak.org/downloads)
- [Keycloak release notes](https://www.keycloak.org/docs/latest/release_notes/index.html)
- [Keycloak production configuration](https://www.keycloak.org/server/configuration-production)
- [Keycloak hostname configuration](https://www.keycloak.org/server/hostname)
- [Keycloak caching and transport stacks](https://www.keycloak.org/server/caching)
- [Keycloak general configuration](https://www.keycloak.org/server/configuration)
- [Keycloak all configuration](https://www.keycloak.org/server/all-config)
- [Kubernetes Gateway API](https://kubernetes.io/docs/concepts/services-networking/gateway/)
- [External Secrets Operator](https://external-secrets.io/latest/)

## Keycloak 26.8.x alignment

This chart tracks the official Keycloak server image `quay.io/keycloak/keycloak:26.8.4`.

Relevant 26.8.x operational changes to account for during rollout:

- review the upstream migration guide and the MySQL history upgrade procedure before production rollout
- multi-cluster v1 (`multi-site`) is deprecated in favor of the `stateless` feature used by multi-cluster v2
- Kubernetes pods expose their pod name as `KC_CACHE_EMBEDDED_NODE_NAME` for stable cache-node observability
- large-table indexes skipped during schema migration can now be created automatically in the background on supported databases
- compatible patch releases within the same minor stream can support rolling updates; consult the
  [rolling update compatibility guide](https://www.keycloak.org/server/update-compatibility) before using that path
- the HTTP stack supports graceful shutdown, so keep `terminationGracePeriodSeconds` aligned with connection draining at the proxy layer
- Kubernetes and OpenShift truststore initialization improved upstream; keep custom `truststore` and database CA mounts explicit when the platform uses private CAs
- database operations and timeout behavior changed in the 26.6 stream; validate startup, migration, and failover logs before widening traffic
- `KCRAW_` is available upstream for preserving literal environment values; continue using `extraEnv` for advanced options that are not first-class chart values yet

## Phase 3 production controls

This chart exposes common Keycloak production options as first-class values:

- `proxy.trustedAddresses` maps to `KC_PROXY_TRUSTED_ADDRESSES`
- `proxy.protocolEnabled` maps to `KC_PROXY_PROTOCOL_ENABLED` and cannot be used with `proxy.headers`
- `management.relativePath` maps to `KC_HTTP_MANAGEMENT_RELATIVE_PATH` and updates probes and ServiceMonitor paths
- `database.external.schema`, `database.external.pool.*`, `database.external.logSlowQueriesThreshold`, and `database.external.transaction.*` map to Keycloak database runtime settings
- `features.enabled` and `features.disabled` map to `KC_FEATURES` and `KC_FEATURES_DISABLED`
- `optimized.enabled` adds `--optimized` for custom pre-built production images
- `metrics.userEvents`, `metrics.cacheHistograms`, `telemetry.*`, `tracing.*`, and `logging.*` map to Keycloak observability settings
- `deployment.progressDeadlineSeconds` and `deployment.strategy.*` control Kubernetes rollout behavior
- `serviceAccount.automountServiceAccountToken` controls whether Kubernetes mounts the service account token and cluster CA files
- `truststore.kubernetes.enabled` maps to `KC_TRUSTSTORE_KUBERNETES_ENABLED`
- `capacity.profile` can render conservative `small`, `medium`, or `large` resource presets when `resources` is not set

Gateway API support is optional and renders only `HTTPRoute` resources. The chart does not create `GatewayClass` or `Gateway` resources.

External Secrets support is optional and intended only for clusters that already have External Secrets Operator and a
`SecretStore` or `ClusterSecretStore`. The chart renders `ExternalSecret` resources that materialize the Kubernetes
Secrets consumed by the existing `admin`, `database`, and `truststore` paths; it does not install the operator or create
provider stores.

## Operational direction

- `production` is the normal path for real environments
- production expects a reverse proxy or ingress in front of Keycloak
- the management interface is kept separate and must not be exposed through the public or admin ingress
- multi-replica runtime is supported, but it must be treated as a cache/discovery concern and not just a Deployment scaling flag

## Quick start

Minimal local example:

```yaml
mode: dev
```

Production with external database:

```yaml
mode: production

hostname:
  hostname: https://sso.example.com

database:
  external:
    vendor: postgres
    host: postgresql-rw.default.svc
    name: keycloak
    username: keycloak
    existingSecret: keycloak-db
```

Production with PostgreSQL subchart:

```yaml
mode: production

hostname:
  hostname: https://sso.example.com

postgresql:
  enabled: true
  auth:
    database: keycloak
    username: keycloak
    password: change-me
```

Dev with PostgreSQL subchart:

```yaml
mode: dev

postgresql:
  enabled: true
  auth:
    database: keycloak
    username: keycloak
    password: devpassword
```

## Best practices

### Security

- use `mode: production` for all real environments
- prefer `admin.existingSecret` and `database.external.existingSecret`
- the built-in database wait init container inherits `securityContext` and is
  non-root with dropped capabilities by default
- keep the management service internal
- restrict admin exposure at the reverse proxy layer when using a dedicated admin hostname
- use [Security and Trust](docs/security-and-trust.md) when database TLS or custom internal CAs are involved
- if `ingress.admin.enabled=true`, always set `hostname.admin` explicitly

### Reverse proxy and hostname

- always set `hostname.hostname` in production mode
- set `hostname.admin` when the admin console should live on a separate host
- align `proxy.headers` with your ingress or reverse proxy behavior
- use the public ingress for user-facing traffic and a separate admin ingress when the admin console should sit behind a different ingress class or internal load balancer
- review [Reverse Proxy and Hostname](docs/reverse-proxy.md) before exposing the chart publicly

### Database and runtime

- treat the external database as part of the critical-path design
- prefer PostgreSQL for production examples and guidance
- enable built-in backup only when the release uses PostgreSQL, MySQL, or MariaDB instead of embedded H2
- do not use `dev` mode as a hidden production shortcut
- review [Scaling and Clustering](docs/scaling-and-clustering.md) before raising `replicaCount`
- review [Scope and Automation Boundaries](docs/scope-and-automation-boundaries.md) before asking the chart to solve autoscaling or operator-style concerns
- review [Production Capacity](docs/production-capacity.md) before choosing explicit `resources` and `priorityClassName`

### Realm import and extensions

- use realm import for bootstrap and lower-environment seeding
- do not treat startup import as a full reconciliation control plane
- mount providers and themes explicitly so restart behavior stays predictable
- review [Extensions and Themes](docs/extensions-and-themes.md) before adding providers, themes, or sidecars

## Production notes

- production mode fails fast when hostname or database configuration is missing
- management health and metrics stay on the management service
- public and admin ingresses both route only to the application service
- the admin ingress exists to separate exposure policy, hostname, and ingress class from the public ingress
- if `replicaCount > 1`, keep cache and cluster expectations explicit in the deployment plan
- if `replicaCount > 1` and no custom scheduling is set, the chart applies soft pod anti-affinity and topology spread defaults
- prefer separate public and admin hostnames when the admin console needs tighter exposure rules
- keep sticky-session behavior aligned with the ingress controller in front of Keycloak
- treat `jdbc-ping` as discovery and cache transport plumbing, not as a substitute for a Keycloak operator
- plan image rollouts and rollbacks together with the external database and reverse-proxy layer
- Helm upgrades with live cluster access preserve chart-generated admin and database passwords through `lookup`
- offline and GitOps renderers cannot preserve generated passwords through `lookup`; set explicit password values, use existing Secrets, or enable External Secrets instead of leaving passwords empty
- the runtime Secret checksum covers explicit chart-managed payload values; externally managed Secret changes still require an explicit rollout or restart
- built-in backup targets the selected Keycloak database and uploads the compressed dump to S3-compatible storage
- externally managed truststore changes still require an explicit rollout or restart
- provider and theme source changes can be rolled forward predictably with `rolloutToken`
- HPA remains intentionally out of scope as a built-in feature for the current chart scope
- `ingress.admin.enabled=true` requires `hostname.admin` in production mode
- `probes.profile=heavy-startup` is available for slower bootstrap profiles with heavier providers or themes

## Main values

| Parameter | Description | Default |
|-----------|-------------|---------|
| `mode` | `dev` or `production` | `dev` |
| `image.repository` | Keycloak image repository | `quay.io/keycloak/keycloak` |
| `image.tag` | Keycloak image tag | `26.8.4` |
| `admin.existingSecret` | Existing secret for bootstrap admin credentials | `""` |
| `https.enabled` | Enable native TLS in production and disable the application HTTP listener | `false` |
| `https.existingSecret` | Existing Secret with PEM keys `tls.crt` and `tls.key` | `""` |
| `https.port` | Actual HTTPS process listener | `8443` |
| `service.port` | Public Service port, zero follows the active process listener | `0` |
| `realmImport.existingSecret` | Existing Secret with private realm JSON files | `""` |
| `enableServiceLinks` | Inject Service environment variables into chart-owned Pods | `false` |
| `http.port` | Application HTTP port | `8080` |
| `http.managementPort` | Management port for health and metrics | `9000` |
| `http.relativePath` | Relative HTTP path | `/` |
| `management.relativePath` | Optional management relative path | `""` |
| `deployment.progressDeadlineSeconds` | Deployment progress deadline for startup and migrations | `600` |
| `deployment.strategy.type` | Deployment strategy | `RollingUpdate` |
| `deployment.strategy.rollingUpdate.maxUnavailable` | Max unavailable pods during rollout | `0` |
| `deployment.strategy.rollingUpdate.maxSurge` | Max surge pods during rollout | `1` |
| `hostname.hostname` | Public hostname or URL | `""` |
| `hostname.admin` | Dedicated admin hostname or URL | `""` |
| `proxy.headers` | Forwarded header format accepted from the reverse proxy | `""` |
| `proxy.trustedAddresses` | Trusted proxy IPs/CIDRs | `""` |
| `proxy.protocolEnabled` | Enable HAProxy PROXY protocol | `false` |
| `database.mysqlSchemaInitialized` | Confirm the schema exists before running multiple replicas with bundled or external MySQL | `false` |
| `database.external.vendor` | External database vendor | `postgres` |
| `database.external.host` | External database host | `""` |
| `database.external.name` | External database name | `keycloak` |
| `database.external.username` | External database username | `keycloak` |
| `database.external.existingSecret` | Existing secret for database password | `""` |
| `database.external.schema` | Database schema | `""` |
| `database.external.pool.maxSize` | Maximum database pool size | `""` |
| `database.tls.enabled` | Enable database TLS settings | `false` |
| `database.tls.mode` | Keycloak database TLS mode | `""` |
| `database.tls.sslMode` | PostgreSQL SSL mode | `verify-full` |
| `database.tls.existingSecret` | Secret with database CA material | `""` |
| `database.tls.existingConfigMap` | ConfigMap with database CA material | `""` |
| `features.enabled` | Keycloak features to enable | `[]` |
| `optimized.enabled` | Add `--optimized` startup arg | `false` |
| `commonAnnotations` | Annotations added to all chart resources; resource-specific annotations take precedence | `{}` |
| `backup.enabled` | Enable built-in S3 backup CronJob for database-backed modes | `false` |
| `backup.schedule` | Backup schedule | `"0 3 * * *"` |
| `backup.s3.endpoint` | S3-compatible endpoint URL | `""` |
| `backup.s3.bucket` | Target bucket name | `""` |
| `backup.s3.region` | AWS region for ambient workload identity | `""` |
| `backup.s3.credentialsFromPodIdentity` | Use ambient workload identity instead of static credentials | `false` |
| `backup.serviceAccount.create` | Create a dedicated backup ServiceAccount | `true` |
| `backup.serviceAccount.annotations` | Workload identity annotations for the backup ServiceAccount | `{}` |
| `backup.securityContext.capabilities.drop` | Linux capabilities removed from backup containers | `[ALL]` |
| `postgresql.enabled` | Enable PostgreSQL subchart | `false` |
| `postgresql.auth.database` | Subchart database name | `keycloak` |
| `postgresql.auth.username` | Subchart database username | `keycloak` |
| `postgresql.auth.password` | Subchart database password | `""` |
| `postgresql.initdb.scripts` | First-boot scripts that prepare Liquibase bookkeeping tables in the default `public` schema | built-in |
| `mysql.enabled` | Enable MySQL subchart; use the explicit staged-bootstrap confirmation before scaling out | `false` |
| `mysql.auth.database` | Subchart database name | `keycloak` |
| `mysql.auth.username` | Subchart database username | `keycloak` |
| `mysql.auth.password` | Subchart database password | `""` |
| `mysql.initdb.scripts` | First-boot scripts that prepare Liquibase bookkeeping tables before the required staged bootstrap | built-in |
| `truststore.enabled` | Enable additional truststore paths | `false` |
| `truststore.existingSecret` | Secret with PEM or PKCS12 trust material | `""` |
| `truststore.existingConfigMap` | ConfigMap with PEM or PKCS12 trust material | `""` |
| `truststore.tlsHostnameVerifier` | Outbound TLS hostname verification mode | `DEFAULT` |
| `truststore.kubernetes.enabled` | Trust Kubernetes/OpenShift service account CAs when mounted | `true` |
| `replicaCount` | Number of Keycloak replicas | `1` |
| `cache.stack` | Cache stack for multi-replica production | `jdbc-ping` |
| `cache.embeddedNetworkBindPort` | Non-privileged cache transport port (1024-15535); failure detection adds 50000; changes require a Recreate rollout | `7800` |
| `cache.multiReplicaDefaults.enabled` | Apply default scheduling hints for multi-replica workloads | `true` |
| `cache.multiReplicaDefaults.podAntiAffinity` | Generated pod anti-affinity mode | `preferred` |
| `resources` | Explicit CPU and memory requests/limits for the main container | `{}` |
| `capacity.profile` | Resource preset: `custom`, `small`, `medium`, `large` | `custom` |
| `serviceAccount.automountServiceAccountToken` | Mount Kubernetes service account token into the pod | `true` |
| `probes.liveness.enabled` | Enable liveness probe | `true` |
| `probes.readiness.enabled` | Enable readiness probe | `true` |
| `probes.startup.enabled` | Enable startup probe | `true` |
| `probes.profile` | Probe timing profile | `default` |
| `extensions.providers.rolloutToken` | Manual rollout token for provider source changes | `""` |
| `extensions.themes.rolloutToken` | Manual rollout token for theme source changes | `""` |
| `extraEnvFrom` | Extra envFrom sources injected into the main container | `[]` |
| `initContainers` | Additional init containers | `[]` |
| `extraContainers` | Additional sidecars or helper containers | `[]` |
| `extraManifests` | Additional Kubernetes manifests rendered with the chart | `[]` |
| `realmImport.enabled` | Enable startup realm import | `false` |
| `ingress.public.enabled` | Enable public ingress for Keycloak | `false` |
| `ingress.public.ingressClassName` | Public ingress class name | `traefik` |
| `ingress.admin.enabled` | Enable separate admin ingress | `false` |
| `ingress.admin.ingressClassName` | Admin ingress class name | `traefik` |
| `gateway.public.enabled` | Enable public Gateway API HTTPRoute | `false` |
| `gateway.admin.enabled` | Enable admin Gateway API HTTPRoute | `false` |
| `metrics.enabled` | Enable Keycloak metrics | `false` |
| `metrics.userEvents` | Enable user event metrics | `false` |
| `metrics.serviceMonitor.enabled` | Enable ServiceMonitor | `false` |
| `telemetry.metricsEnabled` | Enable OpenTelemetry metrics export | `false` |
| `tracing.enabled` | Enable tracing | `false` |
| `logging.access.enabled` | Enable HTTP access logs | `false` |
| `externalSecrets.enabled` | Render ExternalSecret resources for existing ESO installs | `false` |
| `networkPolicy.enabled` | Enable NetworkPolicy | `false` |
| `networkPolicy.egress.enabled` | Add egress NetworkPolicy rules | `false` |

## CI scenarios

The `ci/` scenarios validate the main chart behaviors:

- `minimal.yaml`
- `external-db.yaml`
- `realm-import.yaml`
- `ingress.yaml`
- `metrics.yaml`
- `multi-replica.yaml`
- `relative-path.yaml`
- `database-tls.yaml`
- `dual-stack-values.yaml`
- `gateway-api.yaml`
- `external-secrets.yaml`
- `production-hardening.yaml`
- `lifecycle-security.yaml`
- `networkpolicy-egress.yaml`
- `observability.yaml`
- `extensions.yaml`
- `heavy-startup.yaml`
- `production-capacity.yaml`

## Upgrade from chart 3.1.1

For a deliberate PostgreSQL 19 cutover, also set `backup.images.postgresql.tag: "19.0-trixie"`
and verify a new backup restores against the target server. Match the backup client to custom or external database versions.
Before importing data into the new PostgreSQL target, retain any existing database TLS CA and hostname verification
requirements and establish equivalent network isolation and allowlists. Verify both the restore client and application can connect securely
to the new endpoint before cutover.
Forwarded headers and Kubernetes Service environment injection are disabled by
default. Existing installations that terminate TLS at a proxy should explicitly
set `proxy.headers`, restrict `proxy.trustedAddresses` to their proxy addresses
and verify the public issuer URL. Move consumers of injected variables to Service
DNS or temporarily set `enableServiceLinks: true`.

The bundled PostgreSQL chart is now 3.0.0. This parent chart pins its server and
backup client to PostgreSQL 18.7 so existing PostgreSQL 18 volumes stay on the
same major. That earlier release moved the MySQL chart to 2.4.2 and retained Keycloak 26.8.2.
See the [transport, realm bootstrap and rollback guide](docs/private-bootstrap.md).

## Upgrade Keycloak to 26.8.4 with MySQL

Earlier HelmForge MySQL bootstrap scripts used lowercase Liquibase column
names. Keycloak 26.8.4 can fail to read that history on MySQL. New databases
initialized by this chart use uppercase column names. Existing data
directories keep their original schema when Helm applies new values.

Before upgrading a MySQL-backed install, record the current chart version,
applied values, and effective Keycloak image, including custom tags and digests.
Keep any exported values files private. Close application traffic and pause
autoscaling and deployment reconciliation before stopping all old replicas.
Confirm that their Pods have terminated. Keep them stopped while taking
the database snapshot or dump and through the column renames. Restore the
backup in an isolated instance and verify that the recorded Keycloak version
and configuration can start against it. Connect as a database administrator
to the Keycloak application database and check the Liquibase column names.

```sql
SELECT TABLE_NAME, COLUMN_NAME
FROM information_schema.COLUMNS
WHERE TABLE_SCHEMA = DATABASE()
  AND UPPER(TABLE_NAME) IN ('DATABASECHANGELOG', 'DATABASECHANGELOGLOCK')
ORDER BY TABLE_NAME, ORDINAL_POSITION;
```

When the prior chart-managed bootstrap created the two tables with all
lowercase columns, run these case-only renames once while Keycloak is stopped.
For a mixed-case schema, apply only the clauses whose column names differ
from the uppercase names shown. Skip this step when the names already match.

```sql
ALTER TABLE DATABASECHANGELOG
  RENAME COLUMN id TO ID,
  RENAME COLUMN author TO AUTHOR,
  RENAME COLUMN filename TO FILENAME,
  RENAME COLUMN dateexecuted TO DATEEXECUTED,
  RENAME COLUMN orderexecuted TO ORDEREXECUTED,
  RENAME COLUMN exectype TO EXECTYPE,
  RENAME COLUMN md5sum TO MD5SUM,
  RENAME COLUMN description TO DESCRIPTION,
  RENAME COLUMN comments TO COMMENTS,
  RENAME COLUMN tag TO TAG,
  RENAME COLUMN liquibase TO LIQUIBASE,
  RENAME COLUMN contexts TO CONTEXTS,
  RENAME COLUMN labels TO LABELS,
  RENAME COLUMN deployment_id TO DEPLOYMENT_ID;

ALTER TABLE DATABASECHANGELOGLOCK
  RENAME COLUMN id TO ID,
  RENAME COLUMN locked TO LOCKED,
  RENAME COLUMN lockgranted TO LOCKGRANTED,
  RENAME COLUMN lockedby TO LOCKEDBY;
```

Compare the history row count and column names before and after the rename.
Apply the new chart in the maintenance window, then check discovery, token
issuance and existing realms. If GitOps manages the release, update its
source to the verified chart version, values, and image before resuming
reconciliation. Reopen traffic after the release is healthy.
To roll back after the database changes, keep traffic closed and pause any
autoscaler or reconciler that could restart the newer workload. Stop every
newer replica and confirm the Pods have terminated. Keep them stopped while
restoring and verifying the pre-upgrade backup. Redeploy the recorded chart,
values, and Keycloak image. Point any GitOps reconciler at that same release
configuration before resuming it. Confirm existing realms and client token
requests before reopening traffic. This MySQL procedure does not apply to
PostgreSQL.

## MySQL dependency upgrade

The MySQL subchart advances from 2.4.2 to 3.0.0, both using the MySQL 26.10.0
engine. Existing bundled installations retain their server image and data directory.
Keycloak upstream supports MySQL 8.4 LTS and 8.0; use an upstream-supported
external database for new production installations. Do not run an older MySQL
server against an existing 26.10.0 data directory. Retain database credentials and
claims and make a tested database backup. Before upgrading the database dependency,
stop all Keycloak Pods according to the upstream
[database migration procedure](https://www.keycloak.org/docs/latest/upgrading/#migrating-the-database).
Verify token issuance and existing realms after the dependency upgrade. Chart 4.0.1 kept Keycloak on 26.8.2.
Follow the application upgrade procedure above before moving to 26.8.4. The PostgreSQL
subchart and its existing 18.7 server pin are preserved. On Helm 3.14 or newer, use
`helm upgrade RELEASE CHART -n NAMESPACE --reset-then-reuse-values`; on earlier releases export release overrides using
`helm get values RELEASE -n NAMESPACE -o yaml > retained-values.yaml` and pass them using
`helm upgrade RELEASE CHART -n NAMESPACE --reset-values -f retained-values.yaml`. Keep the exported values file private.

Review retained application and dependency image repository, tag, and digest overrides where supported.
Explicit overrides remain effective with both upgrade commands. To adopt an intended compatible image change, update or remove
only the corresponding stale overrides and keep the selected tag and digest consistent. Preserve deliberate custom engine pins
and storage compatibility, and verify the resolved images in the rendered release before upgrading.

MySQL subchart 3.0.0 separates the client-facing `mysql.service.port` and process listener `mysql.containerPorts.mysql`.
Set `mysql.containerPorts.mysql` explicitly when preserving a non-default listener from an existing installation. MySQL egress policy uses the bundled listener port.

The default MySQL backup client now matches the bundled server at 26.10.0. For an external MySQL 8.4 LTS server,
set `backup.images.mysql.tag: "8.4"` and verify a restore before the upgrade. The database backup Job fails
before upload if the SQL dump or compression fails. The backup workspace must fit both the uncompressed
and compressed dump during compression. MySQL application database dumps omit server-wide GTID history
with `--set-gtid-purged=OFF` while using application-scoped credentials.

### Suspend backup Jobs before changing revisions

If backups are enabled, suspend the CronJob for `RELEASE` in `NAMESPACE` before changing the backup scripts,
client images, credentials, or workload identity. Find the CronJob by release label and select its actual name,
including any resource name override.

```bash
kubectl get cronjobs -n NAMESPACE -l app.kubernetes.io/instance=RELEASE
kubectl patch cronjob BACKUP_CRONJOB -n NAMESPACE --type merge -p '{"spec":{"suspend":true}}'
kubectl get jobs -n NAMESPACE
```

Wait for all pending, running, retrying, and manually started backup Jobs for that release to reach a terminal
state. Keep their Secrets, ServiceAccounts, and identity bindings until they finish. Apply the target chart with
`backup.suspend: true` and verify a manual backup and isolated restore before upgrading again with
`backup.suspend: false`. Use this procedure for rollback as well. A `helm rollback` can restore an unsuspended
CronJob, so apply the desired chart version and retained values with `helm upgrade` while keeping the schedule suspended.

## Rollout guidance

- treat image updates and chart updates as production changes that require a rollback plan
- test ingress, hostname, and relative path behavior together after every rollout
- if providers or themes are mounted, confirm compatibility against the target Keycloak version before rolling out
- when running multiple replicas, roll out behind a stable reverse proxy and validate cluster convergence before widening traffic

## Examples

See `examples/`:

- `minimal.yaml`
- `external-db-ha.yaml`
- `multi-replica-production.yaml`
- `extensions-and-themes.yaml`
- `heavy-startup.yaml`
- `production-capacity.yaml`
- `realm-import.yaml`
- `relative-path.yaml`
- `postgres-tls.yaml`

### Security Scan: `keycloak`

| Framework | Score |
|---|---|
| MITRE + NSA + SOC2 | **81.818184%** |

The native HTTPS CI profile, including bundled PostgreSQL, scored 87/100 in a Kubescape v4.0.13 manifest scan.

<!-- @AI-METADATA
type: chart-readme
title: Keycloak Helm Chart
description: Keycloak IAM chart with dev/production modes, clustering, ingress

keywords: keycloak, iam, sso, oidc, authentication, identity

purpose: Usage guide for the Keycloak Helm chart with dev/production modes and clustering
scope: Chart

relations:
  - charts/keycloak/DESIGN.md
  - charts/keycloak/docs/production.md
  - charts/keycloak/docs/dev.md
  - charts/keycloak/docs/scaling-and-clustering.md
path: charts/keycloak/README.md
version: 1.0
date: 2026-03-31
-->
