# Listmonk Helm Chart

Deploy [Listmonk](https://listmonk.app), a self-hosted newsletter and mailing
list manager, on Kubernetes with the official
`docker.io/listmonk/listmonk:v6.2.0` image, a PostgreSQL backend, persistent
uploads, and optional S3-compatible database backups.

## Features

- **Ready on first start**: init containers run `listmonk --install
  --idempotent` and `--upgrade`, and create the superadmin from a Secret
- **Hardened pod**: non-root uid 65534, read-only root filesystem, no
  privilege escalation, every capability dropped, `RuntimeDefault` seccomp
- **PostgreSQL backend**: HelmForge PostgreSQL subchart or an external server
- **Configurable listener**: `listmonk.port` changes the real HTTP listener
- **Persistent uploads** mounted at `/listmonk/uploads`
- **Exposure**: Ingress or Gateway API HTTPRoutes
- **S3 backups**: scheduled `pg_dump` archives uploaded to S3-compatible storage
- **External Secrets Operator** integration for credentials

## Installation

**HTTPS repository:**

```bash
helm repo add helmforge https://repo.helmforge.dev
helm repo update
helm install listmonk helmforge/listmonk
```

**OCI registry:**

```bash
helm install listmonk oci://ghcr.io/helmforgedev/helm/listmonk
```

## Quick Start

```bash
helm install listmonk helmforge/listmonk
kubectl rollout status deploy/listmonk --timeout=300s
kubectl get secret listmonk-admin -o jsonpath='{.data.admin-password}' | base64 -d; echo
kubectl port-forward svc/listmonk 9000:80
```

Open `http://localhost:9000/admin` and log in as `admin` with the password
above, then configure SMTP under Settings > SMTP. A release whose name
contains `listmonk` uses it as the resource prefix; other releases use
`<release>-listmonk`.

## Architecture

The pod runs `wait-for-postgresql` (`pg_isready` with a timeout), `db-init`
(idempotent install, superadmin creation on a fresh database, and upgrade),
and the `listmonk` container. See [DESIGN.md](DESIGN.md),
[docs/architecture.md](docs/architecture.md), and
[docs/operations.md](docs/operations.md).

## Configuration

### Application

| Key | Default | Description |
| --- | --- | --- |
| `image.repository` | `docker.io/listmonk/listmonk` | Listmonk image |
| `image.tag` | `"v6.2.0"` | Pinned Listmonk image tag |
| `replicaCount` | `1` | Keep 1: several active instances process the same campaigns |
| `strategy` | `{}` | An empty map omits `spec.strategy` and keeps the Kubernetes default (`RollingUpdate`) |
| `listmonk.port` | `9000` | HTTP listener (`LISTMONK_app__address`), 1024-65535 |
| `listmonk.extraEnv` | `[]` | Extra `LISTMONK_*` variables for the app and `db-init` |
| `listmonk.admin.username` | `admin` | Superadmin created by the first install |
| `listmonk.admin.password` | `""` | Superadmin password (8+ characters); generated once when empty |
| `listmonk.admin.existingSecret` | `""` | Existing Secret with the superadmin password |
| `listmonk.admin.existingSecretPasswordKey` | `admin-password` | Key in that Secret |
| `setup.waitImage` | `docker.io/library/postgres:18.7-alpine` | Image for the PostgreSQL wait |
| `setup.databaseWaitTimeoutSeconds` | `300` | Seconds to wait for PostgreSQL |

### Deployment upgrades

Even with one replica, a rolling upgrade can briefly run two Listmonk pods
that process the same campaigns. If you can accept downtime, use
[`Recreate`](https://kubernetes.io/docs/concepts/workloads/controllers/deployment/#strategy)
to stop the old pod before Kubernetes creates its replacement during a Deployment upgrade.

```yaml
replicaCount: 1
strategy:
  type: Recreate
```

Listmonk is unavailable until the new pod is ready. This strategy only controls
Deployment upgrades and cannot guarantee exactly-once delivery. For an existing
release, see [switching from RollingUpdate](docs/operations.md#switching-from-rollingupdate).

For `RollingUpdate`, you can set `strategy.rollingUpdate.maxSurge` and
`strategy.rollingUpdate.maxUnavailable` to integer pod counts or percentages
such as `"25%"`. Omit `rollingUpdate` when using `Recreate`.

### Database

| Key | Default | Description |
| --- | --- | --- |
| `database.mode` | `auto` | `auto`, `external`, or `postgresql` |
| `postgresql.enabled` | `true` | Deploy the HelmForge PostgreSQL subchart |
| `database.external.host` / `port` | `""` / `5432` | External PostgreSQL endpoint |
| `database.external.name` / `username` | `listmonk` | External database and user |
| `database.external.password` | `""` | Inline password, stored in a chart Secret |
| `database.external.existingSecret` | `""` | Existing Secret with the database password |
| `database.external.sslMode` | `disable` | PostgreSQL SSL mode |

External databases must let the Listmonk user create objects and the
`pgcrypto` extension, or provide it beforehand.

### Exposure, probes, storage, and backups

| Key | Default | Description |
| --- | --- | --- |
| `service.type` / `service.port` | `ClusterIP` / `80` | Service type and port |
| `ingress.enabled` | `false` | Render an Ingress |
| `gatewayAPI.enabled` | `false` | Render Gateway API HTTPRoutes |
| `gatewayAPI.httpRoutes` | `[]` | HTTPRoutes; each requires `parentRefs` |
| `startupProbe.path` / `livenessProbe.path` / `readinessProbe.path` | `/health` | Probe paths |
| `storage.enabled` / `storage.size` | `true` / `5Gi` | Uploads PVC |
| `backup.enabled` | `false` | Scheduled `pg_dump` upload to S3 |
| `backup.images.postgresql` | `docker.io/library/postgres:18.7-alpine` | `pg_dump` image; must not be older than the server |
| `backup.s3.credentialsFromPodIdentity` | `false` | Use ambient identity through a dedicated backup ServiceAccount |
| `backup.s3.region` | `us-east-1` | AWS signing region for the identity uploader |
| `backup.s3.existingSecret` | `""` | Existing S3 credential Secret |
| `externalSecrets.enabled` | `false` | Render ExternalSecret resources |

Every key is documented in `values.yaml` and validated by
`values.schema.json`.

## Examples

- [examples/simple.yaml](examples/simple.yaml): bundled PostgreSQL with persistent uploads
- [examples/ingress.yaml](examples/ingress.yaml): TLS Ingress and explicit resources
- [examples/external-db.yaml](examples/external-db.yaml): managed external PostgreSQL
- [examples/backup.yaml](examples/backup.yaml): S3-compatible PostgreSQL backups

## Security

- The pod runs as uid 65534 with a read-only root filesystem, no privilege
  escalation, no capabilities, `RuntimeDefault` seccomp, and no ServiceAccount
  token. `/tmp` and `/listmonk/uploads` are the only writable paths.
- The superadmin is created from a Secret on a fresh database, so the instance
  never exposes the first-run admin setup page.
- Credentials accept existing Secrets or ExternalSecret resources.
- The generated superadmin password is read back with `lookup` on upgrade.
  Renderers without cluster access (client-side GitOps rendering) generate a
  new value on every render; set `listmonk.admin.password` or
  `listmonk.admin.existingSecret` in those setups.
- Add NetworkPolicies for your cluster; the chart does not render them.

## Troubleshooting

| Symptom | Check |
| --- | --- |
| Pod stuck in `Init:0/2` | `kubectl logs deploy/<name> -c wait-for-postgresql`; the database is unreachable |
| Pod stuck in `Init:1/2` | `kubectl logs deploy/<name> -c db-init`; credentials or privileges are wrong |
| Login rejected after reinstall | The password applies only to a fresh database; read `<name>-admin` from the first install |
| Backup job fails with a version mismatch | Set `backup.images.postgresql` to a client at least as new as the server |

## More Information

- [Listmonk documentation](https://listmonk.app/docs)
- [Listmonk source](https://github.com/knadh/listmonk)
- [HelmForge chart source](https://github.com/helmforgedev/charts/tree/main/charts/listmonk)

### Security Scan: `listmonk`

| Framework | Score |
|---|---|
| MITRE + NSA + SOC2 | **90.90909%** |

> Security posture acceptable.

## PostgreSQL dependency upgrade

The bundled PostgreSQL dependency is now chart 3.0.0 with PostgreSQL 18.7
explicitly pinned through `postgresql.image.tag`. Older releases of this
parent chart used PostgreSQL 18.6. The 18.7 minor upgrade preserves the
existing PostgreSQL 18 data format. Take and restore-test a backup before
upgrading. With Helm 3.14 or later, use `helm upgrade RELEASE CHART -n NAMESPACE --reset-then-reuse-values`
with the reviewed chart and overrides. With earlier Helm versions, export
release overrides using `helm get values RELEASE -n NAMESPACE -o yaml > overrides.yaml`
and apply them with `helm upgrade RELEASE CHART -n NAMESPACE --reset-values -f overrides.yaml`.
Export into a new private directory with `umask 077` in a POSIX shell because
the values file can contain credentials. Remove the file after verification.
Review retained database image repository and tag overrides before either upgrade
command. When adopting PostgreSQL 18.7, change any explicit 18.6 tag override to
`postgresql.image.tag: 18.7-trixie`. Preserve a deliberately compatible override. Inspect the data PVC and the effective
PostgreSQL version after the rollout.

PostgreSQL 19 uses a different major-version data directory. Before moving
an existing PostgreSQL 18 database to 19, validate application support and
follow the [PostgreSQL major-version migration guide](https://www.postgresql.org/docs/18/upgrading.html)
using a tested dump and restore or `pg_upgrade` procedure. The HelmForge
[18-to-19 migration guide](https://github.com/helmforgedev/charts/blob/main/charts/postgresql/docs/migration-18-to-19.md)
describes the bundled database migration process. When moving to PostgreSQL 19,
select a compatible PostgreSQL 19 client for `backup.images.postgresql` before
re-enabling scheduled backups. The backup client must be at least as new as the
database server.

Use `commonAnnotations` to apply chart-owned resource metadata annotations.
Resource-specific
values take precedence. Use `podAnnotations` to annotate Pods.
Keep resource lifecycle annotations, such as `helm.sh/resource-policy: keep`, on
individual resources intended to survive removal. Shared lifecycle annotations
can retain obsolete resources after they are disabled.
Set `enableServiceLinks: true` only for workloads
requiring legacy Service environment-variable discovery.

### Backup workload identity

Existing static S3 credentials continue to use the MinIO client. For EKS
IRSA or EKS Pod Identity, set `backup.s3.credentialsFromPodIdentity: true`
and configure `backup.serviceAccount` with the associated role. Set
`backup.s3.region` and the target bucket. For a pre-provisioned bucket,
set `backup.s3.createBucketIfNotExists: false`. The AWS CLI discovers
credentials from the pod, including injected web identity or container
credentials, and no static S3 Secret is rendered. The backup service
account is separate from the application service account. For IRSA, place the
`eks.amazonaws.com/role-arn` annotation on that account and configure its IAM
trust policy. For EKS Pod Identity, create the cluster/namespace/ServiceAccount
association. The Kubernetes API token is not automatically mounted; the identity
provider injects a purpose-specific token or credential endpoint. See the
[Amazon EKS identity documentation](https://docs.aws.amazon.com/eks/latest/userguide/pod-id-how-it-works.html).

Treat the backup Pod as the identity boundary, including its database dump
init container. Scope its identity to uploads and necessary multipart operations
on the target bucket and prefix; allow bucket creation only when enabled. Keep
restore access separately scoped. If cluster egress is restricted, permit
DNS, the configured database listener and HTTPS to the S3 endpoint (and STS
for IRSA). EKS Pod Identity also needs its agent credential endpoint, normally
`169.254.170.23` or `[fd00:ec2::23]` depending on the cluster address family.
Allow only the actual endpoint CIDRs and ports for that identity provider.

Before upgrading the backup configuration or switching credential modes,
suspend the backup schedule and let active and retrying Jobs finish. Verify a backup and restore with the new mode before
resuming the schedule, and retain the former credentials securely until the
cutover succeeds.

## Optional PostgreSQL cluster backup

The optional subchart backup uses PostgreSQL 18.7 by default. When you
override the database engine major, set
`postgresql.backup.images.postgresql.tag` to a matching client and verify
a fresh archive on a separate restore instance before resuming the schedule.
