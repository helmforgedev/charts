# n8n Helm Chart

Deploy [n8n](https://n8n.io/) on Kubernetes — a workflow automation platform for technical teams.

## Features

- **SQLite by default** — zero database configuration needed
- **PostgreSQL subchart** — bundled via HelmForge dependency
- **External database** — connect to existing PostgreSQL
- **Queue mode** — Redis-backed horizontal scaling with worker pods
- **Redis subchart** — bundled via HelmForge dependency for queue mode
- **Worker-aware persistence** — queue workers keep the main data PVC by default for upgrade compatibility, with an opt-out for RWO scheduling
- **Scheduled backups** — database-aware CronJob with S3 upload
- **Ingress support** — TLS with cert-manager, auto-detected webhook URL
- **Serialized main upgrades** — `Recreate` prevents concurrent revisions from running database migrations
- **Encryption key** — auto-generated and persisted across upgrades
- **Gateway API** — HTTPRoute for clusters running Envoy Gateway or similar
- **Dual-stack networking** — IPv4/IPv6 service support
- **External Secrets Operator** — ExternalSecret for Vault, AWS Secrets Manager, and more
- **Explicit listener contracts** — configurable HTTP, task broker, and runner health ports
- **Least-privilege pod identity** — Kubernetes API token mounting is disabled by default

## Architecture

The main Deployment serves the editor and webhooks through
`containerPorts.http`. In external task-runner mode, each n8n process hosts a
broker on `containerPorts.runnerBroker` and its same-pod runner sidecar exposes
health on `containerPorts.runnerHealth`. The chart wires the supported
`N8N_PORT`, `N8N_RUNNERS_BROKER_PORT`, broker URI, and runner health variables
to the same values so declarations and real listeners cannot drift.

SQLite is a single-main-pod mode. PostgreSQL is required before enabling Redis
queue mode and worker Deployments. See [Chart design](DESIGN.md) for the full
trust, scaling, and observability boundaries.

## Installation

**HTTPS repository:**

```bash
helm repo add helmforge https://repo.helmforge.dev
helm repo update
helm install n8n helmforge/n8n
```

**OCI registry:**

```bash
helm install n8n oci://ghcr.io/helmforgedev/helm/n8n
```

## Basic Example (SQLite)

```yaml
# values.yaml
persistence:
  enabled: true
  size: 5Gi
```

## PostgreSQL + Queue Mode Example

```yaml
postgresql:
  enabled: true
  auth:
    database: n8n
    username: n8n
    password: "strong-password"

queue:
  enabled: true
  workers: 2

redis:
  enabled: true
  auth:
    password: "redis-password"

ingress:
  enabled: true
  ingressClassName: traefik
  hosts:
    - host: n8n.example.com
      paths:
        - path: /
          pathType: Prefix
  tls:
    - secretName: n8n-tls
      hosts:
        - n8n.example.com
```

## External Database Example

```yaml
database:
  external:
    vendor: postgres
    host: db.example.com
    name: n8n
    username: n8n
    existingSecret: n8n-db-credentials
```

## Dual-Stack Service

```yaml
service:
  ipFamilyPolicy: PreferDualStack
  ipFamilies:
    - IPv4
    - IPv6
```

## Gateway API (HTTPRoute)

Requires Gateway API CRDs and a compatible controller (e.g. Envoy Gateway).

```yaml
gateway:
  enabled: true
  parentRefs:
    - name: envoy-gateway
      namespace: envoy-gateway-system
  hostnames:
    - n8n.example.com
```

> **Note:** `gateway.parentRefs` is required when `gateway.enabled=true`.
> Existing releases that still carry `gatewayAPI.enabled`, `gatewayAPI.gatewayName`,
> and `gatewayAPI.gatewayNamespace` from older chart values remain supported as a
> deprecated upgrade alias. New configuration should use `gateway.parentRefs`.

## External Secrets Operator (ESO)

Set `encryptionKey.existingSecret` so the chart-managed encryption key Secret is suppressed
and the ExternalSecret is the single source of truth.

```yaml
encryptionKey:
  existingSecret: n8n-eso-secret
  existingSecretKey: encryption-key

externalSecrets:
  enabled: true
  secretStoreRef:
    name: vault-backend
    kind: ClusterSecretStore
  data:
    - secretKey: encryption-key
      remoteRef:
        key: n8n/credentials
        property: encryption-key
```

## Key Values

| Key | Default | Description |
|-----|---------|-------------|
| `image.repository` | `docker.io/n8nio/n8n` | n8n container image repository |
| `image.tag` | `3.6.4` | n8n container image tag |
| `commonAnnotations` | `{}` | Annotations added to every chart-owned resource |
| `enableServiceLinks` | `false` | Inject Kubernetes Service environment variables into n8n Pods. The default uses DNS discovery. |
| `containerPorts.http` | `5678` | Main n8n process HTTP listener |
| `containerPorts.runnerBroker` | `5679` | External task-runner broker listener |
| `containerPorts.runnerHealth` | `5680` | External runner sidecar health listener |
| `n8n.encryptionKey` | `""` | Encryption key for credentials (auto-generated) |
| `n8n.webhookUrl` | `""` | Webhook URL (auto-detected from ingress) |
| `n8n.logLevel` | `info` | Log level (info, warn, error, debug) |
| `n8n.diagnosticsEnabled` | `false` | Share anonymous diagnostics with n8n |
| `n8n.gracefulShutdownTimeout` | `60` | Graceful shutdown timeout in seconds for main and workers |
| `database.mode` | `auto` | Database mode (auto, sqlite, external, postgresql) |
| `postgresql.enabled` | `false` | Deploy PostgreSQL subchart (`helmforge/postgresql` `2.2.2`) |
| `postgresql.initdb.scripts` | n8n extension bootstrap | Creates PostgreSQL extensions required by n8n migrations |
| `queue.enabled` | `false` | Enable queue mode (requires Redis and a non-SQLite database) |
| `queue.workers` | `1` | Number of worker replicas |
| `queue.concurrency` | `10` | Concurrent workflows per worker |
| `queue.persistence.shareMainVolume` | `true` | Mount the main n8n data PVC into worker pods |
| `terminationGracePeriodSeconds` | `75` | Kubernetes pod shutdown grace period |
| `redis.enabled` | `false` | Deploy Redis subchart (`helmforge/redis` `4.0.1`) |
| `taskRunners.mode` | `external` | Task runner mode (`internal` or `external`) |
| `taskRunners.image.repository` | `docker.io/n8nio/runners` | External task runner sidecar image repository |
| `taskRunners.image.tag` | `""` | External task runner sidecar tag (defaults to `image.tag`) |
| `taskRunners.autoShutdownTimeout` | `15` | External runner launcher idle shutdown timeout |
| `taskRunners.authToken` | `""` | External runner auth token, auto-generated when empty |
| `taskRunners.nativePython.enabled` | `false` | Enable native Python runner integration |
| `taskRunners.extraEnv` | `[]` | Additional environment variables for external task runner containers in main and worker pods |
| `persistence.enabled` | `true` | Enable persistent storage |
| `persistence.size` | `5Gi` | PVC size |
| `resources.requests.memory` | `512Mi` | Default memory request for the main pod |
| `securityContext.runAsNonRoot` | `true` | Run n8n containers as the upstream non-root node user |
| `ingress.enabled` | `false` | Enable ingress |
| `backup.enabled` | `false` | Enable S3 backups |
| `backup.s3.credentialsFromPodIdentity` | `false` | Use IRSA or EKS Pod Identity instead of static S3 keys |
| `backup.s3.region` | `""` | AWS region required for workload identity |
| `backup.serviceAccount.create` | `true` | Create the dedicated backup ServiceAccount |
| `backup.serviceAccount.name` | `""` | Existing dedicated backup ServiceAccount when creation is disabled |
| `backup.serviceAccount.annotations` | `{}` | Workload identity annotations for the backup ServiceAccount |
| `service.ipFamilyPolicy` | `~` | IP family policy (`SingleStack`, `PreferDualStack`, `RequireDualStack`) |
| `service.ipFamilies` | `[]` | IP families override (`IPv4`, `IPv6`) |
| `gateway.enabled` | `false` | Enable Gateway API HTTPRoute |
| `gateway.parentRefs` | `[]` | Gateway parentRefs (required when `gateway.enabled=true`) |
| `gateway.hostnames` | `[]` | HTTPRoute hostnames |
| `externalSecrets.enabled` | `false` | Render ExternalSecret resource |
| `externalSecrets.apiVersion` | `external-secrets.io/v1` | ExternalSecret API version |
| `serviceAccount.automountServiceAccountToken` | `false` | Mount the Kubernetes API token into main and worker pods |
| `externalSecrets.refreshInterval` | `"0"` | Refresh interval (`"0"` = one-time sync) |
| `externalSecrets.secretStoreRef.name` | `""` | SecretStore name (required when enabled) |
| `externalSecrets.secretStoreRef.kind` | `SecretStore` | SecretStore kind |
| `externalSecrets.data` | `[]` | Remote key mappings (must include `encryption-key` entry) |

## Troubleshooting

- If the editor or readiness probe fails after a port override, confirm that
  `containerPorts.http` renders both as the container port and `N8N_PORT`.
- If Code nodes cannot reach a runner, compare `containerPorts.runnerBroker`
  with `N8N_RUNNERS_BROKER_PORT` and `N8N_RUNNERS_TASK_BROKER_URI` in the same
  pod, then inspect both container logs.
- If a runner is unhealthy, confirm that `containerPorts.runnerHealth` matches
  `N8N_RUNNERS_LAUNCHER_HEALTH_CHECK_PORT`.
- If queue workers do not start, verify PostgreSQL, Redis, the shared encryption
  key, and the worker's `wait-for-main` init-container logs.
- If credentials cannot be decrypted after restore, restore the original
  encryption key before starting n8n.

## Upgrade Notes

For n8n 3.6.4, back up the application database and encryption key, drain
queue workers as described below, and keep main, worker and runner images
on 3.6.4. The intermediate 3.6.0 release makes SQLite migrations with foreign
keys disabled atomic. The 3.6.4 release rejects OAuth2 error responses even
when the server returns HTTP 200. Review the [3.6.0 through 3.6.4 changes](https://github.com/n8n-io/n8n/compare/n8n%403.5.4...n8n%403.6.4).
The bundled Redis chart moves to patch 4.0.1; retain data and credentials.

### Upgrading to 3.5.4

n8n 3.5.4 includes database migrations from the 3.4 and 3.5 release lines and
enables the native expression evaluator and compile cache by default. Back up
your SQLite data volume or PostgreSQL database, retain the n8n encryption key,
and test workflows that use expressions or Code nodes before upgrading.

Keep main, queue worker, and external task runner image tags aligned. An empty
`taskRunners.image.tag` inherits `image.tag`. For an existing release, set
`image.tag=3.5.4` when reusing values and update any separately pinned runner
tag.

In queue mode, drain existing jobs. Run a Helm upgrade using the currently
installed chart version and set `queue.workers=0`. Wait for every old worker
Pod to terminate. Keep `queue.workers=0` during the upgrade to the new chart
while the main process migrates the database. Restore the worker count in a
subsequent Helm upgrade after the new main process is ready.

Bundled Redis uses standalone mode by default. When upgrading an existing
plaintext Redis Cluster, include `redis.networkPolicy.enabled: true` in the
upgrade to this chart and use an enforcing CNI. Redis chart 4.0.0 restricts the
cluster bus to peers when that policy is enabled. When enabled with its default
selectors, the Redis chart 3.2.2 policy allows same-namespace Pods to reach both
the client port and cluster bus until the new policy is applied.

For a Redis Cluster connection, set `QUEUE_BULL_REDIS_CLUSTER_NODES` in
`n8n.extraEnv` to a comma-separated list of reachable `host:port` seed nodes.

For server-authenticated Redis TLS where a password is the sole client credential,
set `QUEUE_BULL_REDIS_TLS` to `"true"` in `n8n.extraEnv`. Ensure both the main
and worker Pods trust the Redis CA and use names that match the Redis server
certificate before switching the client listener to TLS. Review the
[Redis chart upgrade notes](https://helmforge.dev/docs/charts/redis/) for both
transport configurations.

See the [official release notes](https://github.com/n8n-io/n8n/releases/tag/n8n%403.5.4).

### Upgrading to 2.44.4

n8n `2.44.4` is an upstream release containing new features, bug fixes, and stability improvements.
Keep the main application and external task runners images aligned (`docker.io/n8nio/runners:2.44.4`).
Review the [official 2.44.4 release notes](https://github.com/n8n-io/n8n/releases/tag/n8n%402.44.4).

### Upgrading to 2.43.4

n8n `2.43.4` includes the 2.42 and 2.43 maintenance lines and fixes duplicate
Chat Hub segment handling in queue mode and deferred tool-call resumption for
tools loaded by a skill. Agents remain enabled by default; this does not add a
Kubernetes workload or RBAC requirement. Back
up the database and data volume, preserve the encryption key, and validate
workflows and credentials in staging before upgrading. Keep the app and external
runner tags aligned; an empty `taskRunners.image.tag` inherits `image.tag`.

Use `helm upgrade --reset-then-reuse-values` with `image.tag=2.43.4` and update
any separately pinned runner tag. Existing generated encryption keys and runner
tokens are retained through Helm lookup; use existing Secrets for offline
rendering or GitOps. Automatic database migrations require a recoverable backup.

Main Deployment updates use `Recreate` in every database mode to stop the old
revision before the new version runs database migrations. Plan for brief
downtime. Queue workers are a separate Deployment; drain and stop them before
upgrades with incompatible migrations. Set `queue.workers=0` in the upgrade
that deploys the new main version and wait for every worker pod to terminate.
Do not rely on `kubectl scale`, because Helm reapplies the configured worker
count. After the new main pod is ready, run a second Helm upgrade with the
intended `queue.workers` value. The Python toggle
`taskRunners.nativePython.enabled` now controls the n8n 2.x variable
`N8N_PYTHON_ENABLED`; it remains disabled by default and requires external runners.
In internal mode the chart does not set `N8N_PYTHON_ENABLED`, so the n8n default
applies (n8n 1.x keeps the legacy Python Code node available).

The bundled PostgreSQL chart moves to 3.0.0. n8n pins
`postgresql.image.tag` to `18.7-trixie` by default, preserving the database
major for existing volumes. Preserve any PostgreSQL image override used by
your existing release. To migrate PostgreSQL 18 data to 19, follow the
[PostgreSQL migration guide](https://github.com/helmforgedev/charts/blob/main/charts/postgresql/docs/migration-18-to-19.md).
If a custom container relies on Kubernetes Service environment variables,
set `enableServiceLinks: true` for n8n Pods or
`postgresql.enableServiceLinks: true` for bundled PostgreSQL Pods.

The Redis dependency moves to 3.0.0 with unchanged image, storage and
authentication defaults and corrected TLS/custom-port probes. Review each
intervening release from [2.39.0](https://github.com/n8n-io/n8n/releases/tag/n8n%402.39.0)
through [2.43.4](https://github.com/n8n-io/n8n/releases/tag/n8n%402.43.4).
For source-control HTTPS remotes with a private CA, `GIT_SSL_CAINFO` is now
honored; mount the trust file and pass its path through the existing environment
extension when needed.

### MySQL and MariaDB storage migration

n8n removed MySQL/MariaDB storage in version 2.0. Earlier chart releases still
exposed these unsupported options. This chart now rejects `mysql.enabled=true`,
`database.mode=mysql` and non-PostgreSQL external vendors, and no longer bundles
MySQL or MySQL backup jobs. The MySQL workflow node is unaffected.

If an older deployment uses MySQL/MariaDB, stop here and migrate its data using
the upstream migration procedure on a compatible source release. Back up the
database and encryption key, migrate into a separate PostgreSQL instance, and
verify credentials, workflows and executions before switching traffic. Changing
`database.mode` alone does not migrate data. Do not apply this release over an
existing bundled MySQL installation until its data has been migrated and its
backup and PVC recovery have been verified.

See the [2.0 storage migration guidance](https://github.com/n8n-io/n8n-docs/blob/main/docs/changelog/v20-breaking-changes.md)
and [upstream releases](https://github.com/n8n-io/n8n/releases).

The chart defaults to `N8N_RUNNERS_MODE=external`. It creates a shared auth
token, opens the broker port, and runs a `docker.io/n8nio/runners` sidecar next
to the main pod and each queue worker. This avoids the missing-Python warning
produced by internal runner mode in the upstream `n8nio/n8n` image and gives
each queue worker its own runner, as required by n8n external task runner
architecture.

Use `taskRunners.extraEnv` for runner-container settings such as
`GENERIC_TIMEZONE`, `NODE_OPTIONS`, or `N8N_RUNNERS_MAX_OLD_SPACE_SIZE`. In
external mode, Code node module allowlists such as
`NODE_FUNCTION_ALLOW_BUILTIN` and `NODE_FUNCTION_ALLOW_EXTERNAL` must be set as
`env-overrides` in `/etc/n8n-task-runners.json` inside the runner image; setting
them only through `taskRunners.extraEnv` does not configure launched runners.
See the [upstream task runner configuration](https://docs.n8n.io/deploy/host-n8n/configure-n8n/set-up-task-runners/).

Anonymous diagnostics are disabled by default with
`N8N_DIAGNOSTICS_ENABLED=false`, which keeps self-hosted clusters private and
reduces startup log noise. Operators can opt in with
`n8n.diagnosticsEnabled=true`.

## Resources Generated

| Resource | Condition |
|----------|-----------|
| Deployment (main) | Always |
| Deployment (worker) | `queue.enabled` |
| Service | Always |
| Secret (encryption) | `encryptionKey.existingSecret` is empty |
| Secret (database) | Database mode is not sqlite and no existing secret |
| Secret (redis) | `queue.enabled` with Redis password configured |
| Secret (backup) | `backup.enabled`, static credentials, and no `backup.s3.existingSecret` |
| PVC | `persistence.enabled` and no `persistence.existingClaim` |
| Ingress | `ingress.enabled` |
| HTTPRoute | `gateway.enabled` |
| ExternalSecret | `externalSecrets.enabled` |
| ServiceAccount | `serviceAccount.create` |
| ServiceAccount (backup) | `backup.enabled` and `backup.serviceAccount.create` |
| CronJob (backup) | `backup.enabled` |
| ConfigMap (backup scripts) | `backup.enabled` |

## More Information

- [Database configuration](docs/database.md)
- [Queue mode](docs/queue-mode.md)
- [Backup and restore](docs/backup.md)
- [Chart design](DESIGN.md)
- [Source code](https://github.com/helmforgedev/charts/tree/main/charts/n8n)

### Security Scan: `n8n`

| Framework | Score |
|---|---|
| MITRE + NSA + SOC2 | **90.91%** |

Rendered-resource scan with Kubescape 4.0.13. Application and workflow behavior are validated separately.

<!-- @AI-METADATA
type: chart-readme
title: n8n Helm Chart
description: Helm chart for deploying n8n workflow automation platform on Kubernetes

keywords: n8n, workflow, automation, integration, helm, kubernetes, queue, redis, gateway-api, external-secrets, dual-stack

purpose: User-facing chart documentation with install, features, examples, and values reference
scope: Chart

relations:
  - charts/n8n/DESIGN.md
  - charts/n8n/values.yaml
  - charts/n8n/docs/database.md
  - charts/n8n/docs/queue-mode.md
  - charts/n8n/docs/backup.md
path: charts/n8n/README.md
version: 1.2
date: 2026-06-02
-->
