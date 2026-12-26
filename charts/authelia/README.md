# Authelia Helm Chart

Deploy [Authelia](https://www.authelia.com) on Kubernetes — an authentication and authorization server with SSO, MFA (TOTP, WebAuthn, Duo), and OpenID Connect provider capabilities.

## Features

- **Forward auth** for Traefik, nginx, Caddy, and Envoy
- **Multi-factor authentication** — TOTP, WebAuthn/FIDO2, Duo
- **OpenID Connect** certified identity provider
- **File or LDAP** authentication backends
- **SQLite, PostgreSQL, or MySQL** storage backends
- **Redis** session storage for stateless deployments
- **Access control rules** with domain, user, group, and network policies
- **Brute force protection** with configurable regulation
- **Prometheus metrics** with optional ServiceMonitor
- **S3 backup** — SQLite tar, pg_dump, or mysqldump with S3 upload
- **Ingress support** with TLS via cert-manager
- **Gateway API** — HTTPRoute via `gateway.enabled=true` (GR-060)
- **External Secrets Operator** — opt-in ExternalSecret via `externalSecrets.enabled=true` (GR-061)
- **Dual-stack** — `service.ipFamilyPolicy` / `service.ipFamilies` (GR-058)

## Architecture

The chart runs the official Authelia image behind a named-port Service and
optional Ingress or HTTPRoute. A rendered configuration Secret and separate
credential/user Secrets are mounted read-only. SQLite uses the application PVC;
production profiles can select bundled or external PostgreSQL/MySQL and optional
Redis session storage. Native health and metrics listeners follow
`containerPorts`, while the ingress-only NetworkPolicy limits reachable Pod
ports without blocking external identity, mail or storage dependencies.

## Dependency upgrade considerations

Review retained application and dependency image repository, tag, and digest overrides where supported.
Explicit overrides remain effective with both upgrade commands. To adopt an intended compatible image change, update or remove
only the corresponding stale overrides and keep the selected tag and digest consistent. Preserve deliberate custom engine pins
and storage compatibility, and verify the resolved images in the rendered release before upgrading.

For a deliberate PostgreSQL 19 cutover, also set `backup.images.postgresql.tag: "19.0-trixie"`
and verify a new backup restores against the target server. Match the backup client to custom or external database versions.
The database backup Job fails before upload if the SQL dump or compression fails.
The backup workspace must fit the uncompressed and compressed dump during compression.
MySQL application database dumps omit server-wide GTID history with `--set-gtid-purged=OFF` to retain application-scoped credentials.

PostgreSQL subchart 3.0.0 defaults to PostgreSQL 19. This parent retains PostgreSQL 18.7, previously PostgreSQL 18.6, to preserve
existing data directory compatibility. Preserve custom engine image overrides. To migrate PostgreSQL 19, follow the [major
migration guide](https://github.com/helmforgedev/charts/blob/main/charts/postgresql/docs/migration-18-to-19.md) and restore a
logical backup onto a fresh claim. Redis subchart 4.0.1 uses Redis 8.12.2, previously Redis 8.10.2. Back up persistent data prior
to upgrade. MySQL subchart 3.0.0 upgrades MySQL from 26.7.0 to 26.10.0. Allow its system-table upgrade to complete before
application startup. Before the MySQL engine upgrade, quiesce application writes and save a logical dump with the old client.
To recover the previous engine, restore this dump into a separate MySQL 26.7.0 server and new claim. Preserve the upgraded claim,
verify the old application with its retained encryption and session secrets, and reconcile newer writes before switching traffic.
Set `enableServiceLinks: true` only for custom integrations needing Service environment variables. Use
`commonAnnotations` for chart-owned resource metadata. Resource-specific annotations take precedence.
Apply lifecycle annotations, including Helm hooks and resource retention policies, only to the intended resource. A common annotation
affects all chart-owned resource metadata and can change their lifecycle.
Use `podAnnotations` for Pod template metadata.

The optional PostgreSQL subchart backup uses a separate cluster-wide dump. Keep
`postgresql.backup.images.postgresql.tag` on the same major as the bundled server, including after an engine override.
Verify a restore into a separate database cluster before resuming the backup schedule.
SQL backup jobs read the same database password Secret and key as the application.
When using `secrets.existingSecret` without an explicit `database.external.existingSecret`, keep the application Secret's
`db-password` key available for the backup Job. Use `database.external.existingSecret` and its password-key setting for a
separately managed database credential.
SQLite backup reads the data claim with the application Pod and container security contexts so it can archive files owned by
the application, including private filesystem notifications.

For AWS S3 backups, set `backup.s3.credentialsFromPodIdentity: true` and `backup.s3.region` and configure the dedicated backup
ServiceAccount in `backup.serviceAccount`. Existing static credentials remain supported. The ordinary Kubernetes API token is
disabled by default via `backup.serviceAccount.automountServiceAccountToken: false`. IRSA uses the `eks.amazonaws.com/role-arn` annotation on the dedicated
ServiceAccount and EKS Pod Identity uses a namespace/ServiceAccount association, both with a separate projected AWS token.
Enable the API token explicitly only when the configured provider requires it. Ambient AWS credentials are available at Pod
scope, including dump and archive containers; use trusted pinned backup images and a role scoped to the exact bucket prefix.
Pre-provision the destination bucket and set `backup.s3.createBucketIfNotExists: false` when the role only has access to
backup objects under the chosen prefix.
Restrict node metadata and allow the provider's required DNS, HTTPS and credential endpoint egress, including appropriate
IPv4 and IPv6 addresses. See [IRSA](https://docs.aws.amazon.com/eks/latest/userguide/iam-roles-for-service-accounts.html)
and [EKS Pod Identity](https://docs.aws.amazon.com/eks/latest/userguide/pod-identities.html).

Before any chart upgrade or rollback that changes the backup script, client or uploader image, credentials, or workload identity,
suspend the existing backup CronJob and wait for all previously created backup Jobs, including manual Jobs and retries, to finish. Keep their current static Secret, ServiceAccount and identity bindings
available until the Jobs finish. Apply the target chart revision with `backup.suspend: true`, verify a manual backup and its restore, then
resume scheduled backups. Drain outstanding Jobs before rollback and keep the target revision's schedule suspended. A Helm rollback may
restore `backup.suspend: false`; use `helm upgrade` with the previous chart version, retained values and `backup.suspend: true`, or
keep `backup.enabled: false` when the target version lacks suspension. Verify a manual backup and restore before enabling the schedule.
This prevents retries from using a changed backup script or losing their authentication resources.

MySQL subchart 3.0.0 separates the client-facing `mysql.service.port` and process listener `mysql.containerPorts.mysql`.
Set `mysql.containerPorts.mysql` explicitly when preserving a non-default listener from an existing installation.

## Installation

**HTTPS repository:**

```bash
helm repo add helmforge https://repo.helmforge.dev
helm repo update
helm install authelia helmforge/authelia -f values.yaml
```

**OCI registry:**

```bash
helm install authelia oci://ghcr.io/helmforgedev/helm/authelia -f values.yaml
```

## Quick Start (SQLite)

`jwtSecret`, `sessionSecret`, and `storageEncryptionKey` are **auto-generated** on first `helm install` and persisted across upgrades via cluster lookup.
No manual configuration required for direct installs.

> **GitOps users (Argo CD, Flux):** set `secrets.jwtSecret`, `secrets.sessionSecret`, and `secrets.storageEncryptionKey` explicitly.
> Client-side rendering cannot perform cluster lookups, so leaving these empty will rotate credentials on every sync.

A disabled placeholder `admin` account is shipped because Authelia requires a non-empty file users database when the file backend is enabled.
Enable it only after setting a strong password hash. Generate one with:

```bash
docker run authelia/authelia:4.39.28 authelia crypto hash generate argon2
```

```yaml
# values.yaml — minimal production example
config:
  session:
    cookies:
      - domain: example.com
        authelia_url: "https://auth.example.com"
  access_control:
    default_policy: one_factor

usersDatabase:
  users:
    admin:
      disabled: false
      displayname: "Admin"
      email: "admin@example.com"
      password: "$argon2id$v=19$m=65536,t=3,p=4$..."  # replace with your hash
      groups:
        - admins
```

Access via `kubectl port-forward svc/<release>-authelia 9091:80`.

## PostgreSQL + Redis Mode

```yaml
database:
  type: postgres

postgresql:
  enabled: true
  auth:
    password: "strong-password"

redis:
  enabled: true
  auth:
    password: "strong-redis-password"
```

## MySQL Mode

```yaml
database:
  type: mysql

mysql:
  enabled: true
  auth:
    password: "strong-password"
```

## External Database

```yaml
database:
  type: postgres
  external:
    host: postgres.example.com
    name: authelia
    username: authelia
    existingSecret: authelia-db-credentials

postgresql:
  enabled: false
```

## Key Values

| Key | Default | Description |
|-----|---------|-------------|
| `config` | (see values.yaml) | Full Authelia configuration rendered as YAML |
| `containerPorts.http` | `9091` | Native Authelia HTTP listener |
| `containerPorts.metrics` | `9959` | Native Prometheus listener |
| `secrets.jwtSecret` | `""` | JWT secret — **auto-generated** on first install if empty |
| `secrets.sessionSecret` | `""` | Session secret — **auto-generated** on first install if empty |
| `secrets.storageEncryptionKey` | `""` | Storage key — **auto-generated** on first install if empty |
| `secrets.existingSecret` | `""` | Use existing secret for credentials |
| `database.type` | `sqlite` | Storage backend: sqlite, postgres, mysql |
| `usersDatabase.enabled` | `true` | Mount file-based users database |
| `usersDatabase.users` | disabled admin placeholder | Inline user definitions. Enable only after setting a strong password hash |
| `persistence.enabled` | `true` | Enable PVC for /data |
| `persistence.size` | `1Gi` | PVC size |
| `ingress.enabled` | `false` | Enable ingress |
| `gateway.enabled` | `false` | Enable Gateway API HTTPRoute (requires Gateway API CRDs) |
| `externalSecrets.enabled` | `false` | Render ExternalSecret for credentials (requires ESO) |
| `service.ipFamilyPolicy` | `~` | Dual-stack policy: SingleStack, PreferDualStack, RequireDualStack |
| `service.ipFamilies` | `[]` | Dual-stack IP families: IPv4, IPv6 |
| `networkPolicy.enabled` | `true` | Restrict ingress to declared listeners |
| `serviceAccount.automountServiceAccountToken` | `false` | Keep Kubernetes API credentials out of the Pod |
| `metrics.enabled` | `false` | Enable metrics service |
| `backup.enabled` | `false` | Enable S3 backups |
| `podSecurityContext.fsGroup` | `1000` | Run with a non-root writable group for persistent data |
| `securityContext.runAsNonRoot` | `true` | Run Authelia without root privileges by default |
| `postgresql.enabled` | `false` | Deploy PostgreSQL subchart |
| `mysql.enabled` | `false` | Deploy MySQL subchart |
| `redis.enabled` | `false` | Deploy Redis subchart |

## Bundled Dependency Versions

The chart uses HelmForge-maintained subcharts for optional stateful services:

| Dependency | Version | Usage |
|------------|---------|-------|
| PostgreSQL | `3.0.0` | Production storage backend |
| MySQL | `3.0.0` | Production storage backend alternative |
| Redis | `4.0.1` | Session storage for distributed/HA deployments |

`containerPorts.http` and `containerPorts.metrics` are the listener source of
truth. The chart generates `server.address` and `telemetry.metrics.address` from
them, so the process, probes and named Service targets remain aligned.

For upgrades from releases before 1.5.18, retained `config.server.address` and
`config.telemetry.metrics.address` values remain supported and take precedence
over the corresponding `containerPorts` values until the legacy addresses are
removed. Remove the matching legacy address before changing a listener through
`containerPorts`.

Do not upgrade from chart 1.5.17 with `--reuse-values` alone. It can omit the
newer `networkPolicy` parent map and make template rendering fail at
`.Values.networkPolicy.enabled`. With Helm 3.14 or later, use
`helm upgrade RELEASE helmforge/authelia -n NAMESPACE --reset-then-reuse-values --dry-run`
to preview the rendered release, then repeat the command without `--dry-run`.
With Helm 3.13 or earlier, export the release overrides with
`helm get values RELEASE -n NAMESPACE -o yaml > retained-values.yaml`, preview with
`helm upgrade RELEASE helmforge/authelia -n NAMESPACE --reset-values -f retained-values.yaml --dry-run`,
then repeat that command without `--dry-run`.
The preview can contain rendered Kubernetes Secrets. Run it only in a trusted
environment and keep its output out of logs. Create `retained-values.yaml` with
permissions restricted to its owner and remove it immediately after the
upgrade.

## Security

Use stable existing Secrets or External Secrets for the JWT, session and storage
encryption keys. Treat those values and the selected database as one recovery
set; losing the storage encryption key permanently makes enrolled TOTP and
WebAuthn data unreadable. Terminate TLS at a trusted proxy, configure trusted
headers explicitly and restrict access to the rendered configuration Secret.
The default read-only root filesystem uses a bounded `/tmp` volume, disables API
token mounting and restricts ingress to the HTTP and optional metrics listeners.
Set explicit `networkPolicy.ingressFrom` peers when the platform owns trusted
proxy namespaces.

## Troubleshooting

- If the Pod does not become ready, inspect `/api/health`, application logs and
  database or Redis endpoints before restarting it.
- If a custom port fails, confirm `containerPorts.http` or
  `containerPorts.metrics`; legacy listener addresses under `config` take
  precedence when retained from an older release.
- If login redirects or cookies fail, verify the public Authelia URL, cookie
  domain, TLS scheme and reverse-proxy forwarded headers.
- If MFA data cannot be decrypted, restore the matching database and original
  storage encryption key. Generating a replacement key does not recover data.

## Forward Auth Configuration

### Traefik

Add a middleware pointing to Authelia's forward-auth endpoint:

```yaml
apiVersion: traefik.io/v1alpha1
kind: Middleware
metadata:
  name: authelia
spec:
  forwardAuth:
    address: http://<release>-authelia.<namespace>.svc.cluster.local/api/authz/forward-auth
    trustForwardHeader: true
    authResponseHeaders:
      - Remote-User
      - Remote-Groups
      - Remote-Email
      - Remote-Name
```

### nginx

Use the `auth_request` directive:

```nginx
auth_request /authelia;
auth_request_set $user $upstream_http_remote_user;
```

## Upgrading to 4.39.28

The 4.39.23-4.39.28 patches fix OIDC client authentication, resource grants,
client-credentials subjects, JARM responses, storage queries and SMTP IPv6
addresses. Remove the obsolete `website` configuration attribute from custom
configuration. Review all intervening releases:
[4.39.23](https://github.com/authelia/authelia/releases/tag/v4.39.23),
[4.39.24](https://github.com/authelia/authelia/releases/tag/v4.39.24),
[4.39.25](https://github.com/authelia/authelia/releases/tag/v4.39.25),
[4.39.26](https://github.com/authelia/authelia/releases/tag/v4.39.26),
[4.39.27](https://github.com/authelia/authelia/releases/tag/v4.39.27), and
[4.39.28](https://github.com/authelia/authelia/releases/tag/v4.39.28).

The bundled dependency baseline is PostgreSQL 2.1.1, MySQL 2.1.1 and Redis
3.1.1. Their documented storage and authentication contracts remain unchanged.

Authelia 4.39.21 changes storage encryption to use HKDF and authenticated
additional data; 4.39.22 fixes the access-token JWT session migration. Back up
the database and retain the storage encryption key before upgrading. Allow
startup migrations to complete before serving traffic. Restore the matching
database backup and key if a rollback requires the previous storage format.

The chart preserves generated credentials through Helm cluster lookup. Use an
existing Secret for GitOps or offline rendering, where lookup cannot retrieve
the installed key. Do not rotate the storage key as part of an image update.
After rollout, run `authelia storage encryption check --config /config/configuration.yml`
inside the Authelia container and verify application health and MFA enrollment.

Release notes: [4.39.21](https://github.com/authelia/authelia/releases/tag/v4.39.21),
[4.39.22](https://github.com/authelia/authelia/releases/tag/v4.39.22).

## More Information

- [Architecture](docs/architecture.md) — deployment model, configuration injection, forward auth setup
- [Authelia Documentation](https://www.authelia.com/configuration/prologue/introduction/)
- [Source Code](https://github.com/helmforgedev/charts/tree/main/charts/authelia)

### Security Scan: `authelia`

| Framework | Score |
|---|---|
| MITRE + NSA + SOC2 | **87.88%** |

Kubescape 4.0.14 scan of rendered Kubernetes resources on 2026-09-15; application authentication and storage
behavior require separate runtime validation.

<!-- @AI-METADATA
@description: README for the Authelia Helm chart
@type: chart-readme
@path: charts/authelia/README.md
@date: 2026-03-23
@relations:
  - charts/authelia/values.yaml
  - charts/authelia/docs/architecture.md
-->
