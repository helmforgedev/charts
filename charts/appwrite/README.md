<!-- SPDX-License-Identifier: Apache-2.0 -->
# Appwrite Helm Chart

Self-hosted backend-as-a-service platform for web, mobile, and Flutter developers. This chart deploys Appwrite with MariaDB and Redis on Kubernetes.

## Features

- Appwrite API server, console, and realtime WebSocket service
- Side-effect-free API health probes using `/v1/health/version`
- 15 background workers for jobs, screenshots, executions, notifications, webhooks, deletes, databases, builds, certificates, functions, mails, messaging, migrations, and stats
- Schedulers for functions, messages, and executions
- Maintenance task for automated housekeeping
- MariaDB subchart (HelmForge) or external database
- Redis subchart (HelmForge) or external cache
- Shared PVC volumes for uploads, cache, certificates, functions, builds, and sites
- Ingress with path-based routing (API, console, realtime)
- Configurable SMTP for outgoing emails
- Auto-generated encryption key and JWT secret

## Quick Start

```bash
helm install appwrite oci://ghcr.io/helmforgedev/helm/appwrite
```

With ingress:

```bash
helm install appwrite oci://ghcr.io/helmforgedev/helm/appwrite \
  --set ingress.enabled=true \
  --set ingress.hosts[0].host=appwrite.example.com \
  --set ingress.hosts[0].paths[0].path=/ \
  --set ingress.hosts[0].paths[0].pathType=Prefix
```

## Architecture

This chart deploys Appwrite as multiple Kubernetes Deployments, each running a different entrypoint of the same `appwrite/appwrite` image:

| Component | Entrypoint | Replicas |
|-----------|-----------|----------|
| API | `app/http.php` | Configurable |
| Console | `appwrite/new` image | 1 |
| Realtime | `app/realtime.php` | Configurable |
| Workers (15) | Official `worker-*` entrypoints | Configurable per worker |
| Schedulers | Official `schedule-*` entrypoints | 1 per enabled scheduler |
| Maintenance | `maintenance` | 1 |

> **Note:** The openruntimes-executor, assistant, and browser services are not included in this alpha release. Functions execution requires a separate executor setup.

The [architecture guide](docs/architecture.md) describes component ownership,
data flows, persistence, and external-service boundaries in detail. The chart's
[design document](DESIGN.md) records production and security trade-offs.

## Ingress Routing

When ingress is enabled, requests are routed by path:

- `/v1/realtime` → Realtime service (WebSocket)
- `/v1/*` → API service
- `/*` → Console (web UI)

## Default Values

| Key | Default | Description |
|-----|---------|-------------|
| `image.repository` | `docker.io/appwrite/appwrite` | Appwrite server image |
| `image.tag` | `2.8.0` | Image tag |
| `console.image.repository` | `docker.io/appwrite/new` | Console image |
| `console.image.tag` | `1.2.401-self-hosted` | Console image tag |
| `appwrite.locale` | `en` | Application locale |
| `appwrite.domain` | `""` (auto-detected) | Appwrite domain |
| `appwrite.openSslKeyV1` | `""` (auto-generated) | 64-char hex encryption key |
| `appwrite.jobsSecret.existingSecret` | empty (auto-generated) | Secret for the external orchestrator API credential |
| `workers.executions.enabled` | `false` | Deploy the Rust execution worker when an external ClickHouse DSN is configured |
| `api.replicaCount` | `1` | API server replicas |
| `realtime.replicaCount` | `1` | Realtime server replicas |
| `persistence.enabled` | `true` | Enable shared PVCs |
| `persistence.uploads.size` | `10Gi` | Uploads PVC size |
| `ingress.enabled` | `false` | Enable ingress |
| `ingress.ingressClassName` | `traefik` | Ingress class |
| `mariadb.enabled` | `true` | Deploy MariaDB subchart |
| `redis.enabled` | `true` | Deploy Redis subchart |

See [`values.yaml`](values.yaml) for the full configuration reference.

## Security

The chart disables ServiceAccount token automount by default, drops Linux
capabilities, disables privilege escalation, applies RuntimeDefault seccomp,
and enables listener-specific NetworkPolicies by default. Token automount is
configurable for Appwrite application workloads, but backup Pods always disable
it. Appwrite credentials can be read from existing Secrets; plaintext values
are intended only for development.

The official Appwrite image requires writable runtime paths and is not forced to
a non-root UID. Restrict `networkPolicy.egress` to the SMTP, OAuth, webhook,
database, Redis, object-storage, and integration endpoints used by your
installation. Use TLS at Ingress or Gateway API, keep the generated encryption
Secret across upgrades, and back up both MariaDB and every shared PVC.

See the [security guide](docs/security.md) for the trust boundary and a
production checklist.

## Upgrade Notes

### Appwrite 2.8.0

The [upstream 2.8 release](https://github.com/appwrite/appwrite/releases/tag/2.8.0)
replaces the PHP mails and execution workers with two Rust worker images. The
chart retains its MariaDB engine and existing data layout, and updates the
Console image to 1.2.401-self-hosted. When using a custom image repository, mirror
both `2.8.0-worker-mails` and `2.8.0-worker-executions` alongside the server image.
If you explicitly pinned `image.repository` or `image.tag`, update those pins for
2.8.0 or remove them to use the defaults. Both upgrade commands below retain
explicit pins. Verify the rendered server and worker image references exist
before the upgrade.
The executions worker requires an external ClickHouse HTTP DSN. It is disabled
by default and can be enabled via `workers.executions.enabled=true` with either
`_APP_CONNECTIONS_DB_EXECUTIONS` or `_APP_CONNECTIONS_DB_USAGE` in
`appwrite.extraEnv` or `extraEnv`. An explicitly enabled worker without a DSN
fails validation. If the previous release relied on the old enabled default, the
upgrade removes the executions worker Deployment unless you explicitly enable
it and configure the external ClickHouse HTTP DSN. Check the previous effective
`workers.executions.enabled` with `helm get values RELEASE -n NAMESPACE --all`
before choosing the new settings.

Appwrite 2.8 requires `_APP_JOBS_SECRET` for the external orchestrator. The chart
creates and reuses a dedicated jobs Secret, separate from the existing
application encryption Secret. If integrating an external orchestrator, provide
the same value with `appwrite.jobsSecret.existingSecret` and
`appwrite.jobsSecret.key`. An explicitly configured `_APP_JOBS_SECRET` in the
existing extra environment values takes precedence when nonempty. Blank legacy
entries are ignored. Releases without the new jobs Secret settings receive the
generated credential under the default key `appwrite-jobs-secret`.

Argo CD and other template-only renderers must set `appwrite.jobsSecret.existingSecret`
to a Secret managed outside the chart. A local render cannot read the live
Secret to preserve the generated value.

The generated Secret is kept when Helm removes it from the release, including
during rollback or transition to an existing Secret. Back it up with the other
application credentials and remove it deliberately when retiring the release.
Renaming the key of a generated Secret adds the new key with the same retained
credential and keeps the previous aliases so Pods from an incomplete rollout
can still start. If existing entries have different credentials and the new
key does not already exist, select the current credential key explicitly or
supply an externally managed Secret.

Back up MariaDB, shared volumes, Redis and application credentials, pause
traffic, and run the documented Appwrite `migrate` command after updating the
release. Passwordless sign-in responses, SDK requirements, origin checks and
MFA behavior change in 2.8 and should be reviewed against the upstream notes.
The bundled Redis chart moves from 3.2.2 (Redis 8.10.3) to 4.0.1 (Redis 8.12.2).
Preserve Redis credentials and PVC. Confirm the Redis version, queue operation,
worker startup and the application after the migration. If newer data formats
were written, restore backups before rolling back the Redis image.

For Helm 3.14 or later, use `helm upgrade --reset-then-reuse-values` to retain
explicit overrides while applying new image and worker defaults. For earlier
versions, export overrides with `helm get values RELEASE -n NAMESPACE -o yaml > overrides.yaml` and apply them using
`helm upgrade RELEASE CHART -n NAMESPACE --reset-values -f overrides.yaml`.
Create the export as a new file in a private directory (on POSIX, set
`umask 077` before exporting), since overrides may contain credentials.
Remove the file when no longer needed, including after an interrupted upgrade.
Review any explicit execution worker settings before upgrading.

### Appwrite 2.7.5

The [2.7.5 patch](https://github.com/appwrite/appwrite/releases/tag/2.7.5)
requires a key and limits mounted volumes for the upstream Compose
orchestrator. This chart delegates executor and orchestrator services to
the operator. Review the upstream guidance for those separately managed
services and run Appwrite migration checks after upgrading.

The HelmForge MariaDB subchart moves from 2.2.2 to 3.0.1. The chart pins
`mariadb.image.tag` to 13.0.2 and retains the standalone default. Preserve
database PVCs and credentials.
Deployments using application-owned MariaDB replicas should review the
[MariaDB replica bootstrap migration guide](https://github.com/helmforgedev/charts/blob/main/charts/mariadb/docs/replica-bootstrap.md).

Chart pods use Kubernetes DNS. Set `enableServiceLinks: true` if legacy
workloads rely on injected Service environment variables.

### Appwrite 2.7.4

The [2.7.4 patch release](https://github.com/appwrite/appwrite/releases/tag/2.7.4)
rebuilds on PHP 8.5.13 fixing OPcache DateTime worker crashes and upgrades the function executor to 1.3.7. Upgrading from 2.7.x requires no data schema changes. Run `migrate` after upgrading.

### Appwrite 2.7.2

The [2.7 release](https://github.com/appwrite/appwrite/releases/tag/2.7.2)
ships Console 1.2.181-self-hosted (was 1.2.74-self-hosted) and upstream Appwrite 2.7.2.
Run `migrate` after upgrading.

### Appwrite 2.5.0

The [2.5 release](https://github.com/appwrite/appwrite/releases/tag/2.5.0)
ships Console 1.2.74-self-hosted (was 1.1.159) and upstream Appwrite 2.5.0.
The database migration remains on V25, adding function interval and Android
fingerprint columns while widening the webhook HTTP password column;
run `migrate` after upgrading.

### Appwrite 2.3.0

The [2.3 release](https://github.com/appwrite/appwrite/releases/tag/2.3.0)
removes development keys, consolidates generated Console links under
`_APP_CONSOLE_URL`, and ships Console 1.1.159-self-hosted. Its migration touches
every project's `users` and `identities` collections, removes the `devKeys`
collection and strips obsolete dev-key scopes; run `migrate` after upgrading.
Remove `_APP_CONSOLE_URL_SCHEME` from retained environment values. When the
Console uses a different host from the API, set `_APP_CONSOLE_URL` to the full
Console origin through `extraEnv` before upgrading.

Function and site executions now require ClickHouse through
`_APP_CONNECTIONS_DB_EXECUTIONS`; they are no longer read from the project
MariaDB database. Provision that external backend before enabling execution
features. Preserve/export legacy execution history before upgrading: records
stored only in the old project database will no longer be listed. This chart
does not provision the executor/orchestrator or migrate historical executions.
Remove `_APP_EXECUTIONS_DUAL_WRITE`, `_APP_MAINTENANCE_RETENTION_USAGE_HOURLY`
and `_APP_CONNECTIONS_DB_LOGS` from retained environment values. Usage retention
belongs to the external ClickHouse deployment.

### Earlier 2.1.0 changes

The [2.1 release](https://github.com/appwrite/appwrite/releases/tag/2.1.0) fixes
password-protected Redis queue publishers and consumers, including ACL users and
reserved characters in passwords. It adds the S3-compatible API at `/v1/s3` using
project API keys; the existing storage backend and bucket permissions still apply.
Automatic crop gravity remains unconfigured unless an external service is provided
through `_APP_AUTOGRAVITY_HOST`. This chart does not deploy that optional service.

Error reporting now supports only `sentry://` DSNs through
`appwrite.logging.sentryDsn`. `appwrite.logging.format` selects `pretty` or `json`
container logs. The old `logging.provider` field is retained only for compatible
empty/default/sentry values and no longer emits the removed environment variable.
Remove `_APP_LOGGING_PROVIDER`, `_APP_LOGGING_CONFIG_REALTIME` and experimental
logging provider/config variables from custom environment values before upgrading.
The bundled Redis chart is 3.0.0, retaining its image, credentials and storage.

The following [2.0 migration](https://github.com/appwrite/appwrite/releases/tag/2.0.0)
requirements also apply when upgrading directly from 1.9.x.

Back up MariaDB, all shared PVCs and the application Secret before upgrading from
1.9.x. Keep traffic paused during the upgrade and migration. This chart retains
MariaDB explicitly; the upstream installer's new PostgreSQL default does not move
existing data between engines.

With Helm 3.14 or newer, use
`helm upgrade <release> <chart-ref> --reset-then-reuse-values` to apply the new
chart defaults and retain explicit overrides. With Helm 3.13 or earlier, export
the overrides with `helm get values <release> -n <namespace> -o yaml > appwrite-overrides.yaml`
and apply them using `helm upgrade <release> <chart-ref> -n <namespace> --reset-values -f appwrite-overrides.yaml`.
Create the export as a new file in a private directory (on POSIX, set
`umask 077` before exporting), since overrides may contain credentials.
Remove the file when no longer needed, including after an interrupted upgrade.
Then run `kubectl exec -n <namespace> deploy/<api-deployment> -c api -- migrate`.
Verify the API, worker logs and existing projects before restoring traffic. To
roll back to 2.2, stop new queue receives and drain or recover every in-flight
reservation before removing the 2.3 workers. Then restore the database, volumes,
Secret and matching old images together.

Console IV uses `appwrite/new:1.2.74-self-hosted` on port 3000 with the API on the same origin;
the console Service still exposes port 80. `worker-audits` was removed upstream:
set `workers.audits.enabled=false` in retained values. Jobs, screenshots,
executions and notifications now have separate worker toggles, alongside the
remaining workers. Disabled workers do not process their respective queues.

Generated encryption and JWT Secret entries are retained on upgrade. Supplying a
new `appwrite.openSslKeyV1` overrides the retained key and requires an application
key-rotation procedure; it is not an automatic data re-encryption mechanism.

DocumentsDB, VectorsDB and embeddings remain disabled.
This chart does not provision the extra engines, embedding server, executor or
orchestrator needed for those features and Functions/Sites execution. Provision
and configure those dependencies separately before opting in through extraEnv.

The `stats-resources` task is deployed only when `appwrite.usageStats=enabled`
and `tasks.statsResources.enabled=true`; upstream exits immediately when usage
is disabled. This avoids restarting an intentionally inactive process.

Usage statistics now require ClickHouse. `appwrite.usageStats` defaults to
`disabled`; to retain or enable usage reporting, provision a private ClickHouse
service (the HelmForge ClickHouse chart can provide it) and supply its TLS-enabled HTTP DSN
through a Secret:

```yaml
appwrite:
  usageStats: enabled
  extraEnv:
    - name: _APP_CONNECTIONS_DB_USAGE
      valueFrom:
        secretKeyRef:
          name: appwrite-usage
          key: dsn
    - name: _APP_CONNECTIONS_DB_EXECUTIONS
      valueFrom:
        secretKeyRef:
          name: appwrite-executions
          key: dsn
```

Use a DSN such as `https://<user>:<password>@clickhouse.example.com:8443/appwrite?secure=true`.
The `secure=true` query parameter enables TLS in the Appwrite ClickHouse adapter;
the scheme alone is insufficient. URL-encode credentials containing reserved
characters. Use a DNS hostname matching the server certificate and a certificate
chain trusted by the Appwrite container. The client verifies peers and hostnames;
for a private CA, install its root into the container trust store before deployment. In 2.2, `usage-setup` initializes and
checks both usage and execution schemas, so configure both connections before
running it in the API pod. Verify schema readiness before enabling traffic. Plan retention of historical
usage data separately from new usage schema setup. Back up external ClickHouse
and shared volumes independently. The chart's S3 backup uploads the MariaDB
archive after the dump and compression both complete successfully.

## External Database

To use an external MariaDB instead of the subchart:

```yaml
mariadb:
  enabled: false
database:
  mode: external
  external:
    host: mariadb.example.com
    rootUser: root
    rootPassword: "secret"
    name: appwrite
```

Or with an existing secret:

```yaml
mariadb:
  enabled: false
database:
  mode: external
  external:
    host: mariadb.example.com
    existingSecret: my-db-secret
    existingSecretPasswordKey: mariadb-root-password
```

## External Redis

```yaml
redis:
  enabled: false
cache:
  mode: external
  external:
    host: redis.example.com
    password: "secret"
```

## Workers

All 15 workers are enabled by default. Disable unused workers to save resources:

```yaml
workers:
  builds:
    enabled: false
  functions:
    enabled: false
  certificates:
    enabled: false
```

## Examples

- [Standalone with ingress](examples/standalone.yaml)
- [External database](examples/external-database.yaml)
- [Production with external services](examples/production.yaml)

## Operations and troubleshooting

The [operations guide](docs/operations.md) covers readiness, migrations,
backup scope, recovery, and routine validation. Useful first checks are:

```bash
kubectl get pods,pvc -n <namespace> -l app.kubernetes.io/instance=<release>
kubectl get events -n <namespace> --sort-by=.lastTimestamp
kubectl logs -n <namespace> -l app.kubernetes.io/component=api \
  --all-containers --tail=100
```

The Console, API, and realtime endpoint must share one browser origin. If the
Console loads but API calls fail, verify the `/v1` and `/v1/realtime` routes and
their Service endpoints before debugging application credentials.

### Security Scan: `appwrite`

| Framework | Score |
|---|---|
| MITRE + NSA + SOC2 | **87.85%** |

Kubescape v4.0.9; default manifests including MariaDB and Redis.

<!-- @AI-METADATA
type: chart-readme
path: charts/appwrite/README.md
date: 2026-03-31
relations:
  - charts/appwrite/values.yaml
  - charts/appwrite/docs/architecture.md
-->
