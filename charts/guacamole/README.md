# Apache Guacamole Helm Chart

Deploy [Apache Guacamole](https://guacamole.apache.org) on Kubernetes — a clientless remote desktop gateway supporting RDP, VNC, SSH, telnet, and Kubernetes.

## Features

- **guacd Sidecar** — protocol daemon runs as a sidecar container
- **PostgreSQL Subchart** — bundled via HelmForge dependency (default)
- **MySQL Subchart** — bundled via HelmForge dependency
- **External Database** — connect to existing PostgreSQL or MySQL
- **Database Init Job** — automatic schema initialization via post-install hook
- **OpenID Connect** — SSO with Keycloak, Okta, Azure AD, and others
- **SAML** — SSO with any SAML 2.0 identity provider
- **TOTP** — two-factor authentication
- **Reverse Proxy** — Tomcat RemoteIpValve for proper client IP detection
- **Ingress** — TLS with cert-manager
- **S3 Backup** — scheduled CronJob with pg_dump or mysqldump
- **Real Port Overrides** — Tomcat and guacd process listeners follow chart values
- **Immutable Images** — official images pinned by multi-architecture digest
- **Secure Defaults** — non-root, read-only filesystems, seccomp, dropped capabilities, and no API token
- **Ingress Isolation** — NetworkPolicy enabled by default

## Documentation

- [Chart Design](DESIGN.md)
- [Database Configuration](docs/database.md)
- [OIDC with Keycloak](docs/oidc-keycloak.md)
- [Backup Guide](docs/backup.md)
- [Guacamole Official Docs](https://guacamole.apache.org/doc/gug/)

### Security Scan: `guacamole`

| Framework | Score |
|---|---|
| MITRE + NSA + SOC2 | **78.78788%** |

> Security posture acceptable with operator-provided resource limits, security contexts, and network policy.

## Dependency upgrade considerations

With Helm 3.14 or newer, use `helm upgrade RELEASE CHART -n NAMESPACE --reset-then-reuse-values` to load the updated
chart defaults and preserve the release overrides. With earlier Helm versions, export only user-supplied values
using `helm get values RELEASE -n NAMESPACE -o yaml > retained-values.yaml` and apply them with
`helm upgrade RELEASE CHART -n NAMESPACE --reset-values -f retained-values.yaml`. Keep the exported values file private.

Review retained application and dependency image repository, tag, and digest overrides where supported.
Explicit overrides remain effective with both upgrade commands. To adopt an intended compatible image change, update or remove
only the corresponding stale overrides and keep the selected tag and digest consistent. Preserve deliberate custom engine pins
and storage compatibility, and verify the resolved images in the rendered release before upgrading.

For a deliberate PostgreSQL 19 cutover, also set `backup.images.postgresql.tag: "19.0-trixie"`
and verify a new backup restores against the target server. Match the backup client to custom or external database versions.
The database backup Job fails before upload if the SQL dump or compression fails.
The backup workspace must fit the uncompressed and compressed dump during compression.
MySQL application database dumps omit server-wide GTID history with `--set-gtid-purged=OFF` to retain application-scoped credentials.

Subchart PostgreSQL 3.0.0 retains the previous PostgreSQL 18.6 engine pin; MySQL 3.0.0 retains MySQL 26.10.0. Preserve custom
engine image overrides. For a deliberate PostgreSQL 19 migration, restore a verified logical backup onto a fresh volume following
the [major migration guide](https://github.com/helmforgedev/charts/blob/main/charts/postgresql/docs/migration-18-to-19.md). Set
`enableServiceLinks: true` only for custom integrations needing Service environment variables; the default is DNS discovery.

The optional PostgreSQL subchart backup uses a separate cluster-wide dump. Keep
`postgresql.backup.images.postgresql.tag` on the same major as the bundled server, including after an engine override.
Verify a restore into a separate database cluster before resuming the backup schedule.

MySQL subchart 3.0.0 separates the client-facing `mysql.service.port` and process listener `mysql.containerPorts.mysql`.
Set `mysql.containerPorts.mysql` explicitly when preserving a non-default listener from an existing installation.

## Installation

### HTTPS Repository

```bash
helm repo add helmforge https://repo.helmforge.dev
helm repo update
helm install guacamole helmforge/guacamole -f values.yaml
```

### OCI Registry

```bash
helm install guacamole oci://ghcr.io/helmforgedev/helm/guacamole -f values.yaml
```

## Quick Start

```yaml
postgresql:
  auth:
    password: "change-me"
```

After deploying, access the web interface and log in with `guacadmin` / `guacadmin`. Change the default password immediately.

```bash
kubectl port-forward svc/<release>-guacamole 8080:80
```

## Examples

- [Simple bundled PostgreSQL](examples/simple/values.yaml)
- [Production ingress, OIDC, and backups](examples/production/values.yaml)
- [External PostgreSQL](examples/external-postgresql/values.yaml)
- [OIDC with Keycloak](examples/oidc-keycloak/values.yaml)

## Application and Service Ports

`containerPorts.http` changes the real Tomcat connector through the official
image's `entrypoint.d` extension point. `guacd.port` is passed to the guacd
daemon with `-l` and is also supplied to the web application. `service.port`
is an independent client-facing port that targets the named `http` listener.

```yaml
containerPorts:
  http: 18080

guacd:
  port: 14822

service:
  port: 8080
```

The `custom-ports-values.yaml` k3d scenario requires both overridden listeners
to become Ready, proving that these settings change the processes themselves.

## OIDC with Keycloak

```yaml
oidc:
  enabled: true
  authorizationEndpoint: https://keycloak.example.com/realms/master/protocol/openid-connect/auth
  jwksEndpoint: https://keycloak.example.com/realms/master/protocol/openid-connect/certs
  issuer: https://keycloak.example.com/realms/master
  clientId: guacamole

ingress:
  enabled: true
  ingressClassName: traefik
  hosts:
    - host: guacamole.example.com
      paths:
        - path: /
          pathType: Prefix
  tls:
    - hosts:
        - guacamole.example.com
      secretName: guacamole-tls
```

See [OIDC with Keycloak guide](docs/oidc-keycloak.md) for detailed setup instructions.

## Values

### Common metadata

| Key | Default | Description |
|-----|---------|-------------|
| `commonLabels` | `{}` | Labels added to chart-owned resources |
| `commonAnnotations` | `{}` | Annotations added to chart-owned resources; resource-specific annotations take precedence |

### Images

| Key | Default | Description |
|-----|---------|-------------|
| `image.repository` | `guacamole/guacamole` | Web app image |
| `image.tag` | `""` (appVersion) | Web app tag |
| `image.digest` | pinned 1.6.0 digest | Immutable web image manifest |
| `guacd.image.repository` | `guacamole/guacd` | guacd daemon image |
| `guacd.image.tag` | `""` (appVersion) | guacd daemon tag |
| `guacd.image.digest` | pinned 1.6.0 digest | Immutable guacd image manifest |
| `guacd.port` | `4822` | guacd port |
| `guacd.logLevel` | `info` | guacd log level |

### Guacamole

| Key | Default | Description |
|-----|---------|-------------|
| `guacamole.contextPath` | `ROOT` | Web context path (`ROOT` = `/`) |
| `containerPorts.http` | `8080` | Actual Tomcat HTTP listener |

### Database

| Key | Default | Description |
|-----|---------|-------------|
| `database.type` | `postgresql` | Database type (postgresql, mysql) |
| `database.waitForConnection.enabled` | `true` | Wait for successful database connection before starting |
| `database.waitForConnection.resources` | `{}` | Optional resource definitions for waitForConnection |
| `database.external.host` | `""` | External database host |
| `database.external.name` | `guacamole_db` | Database name |
| `database.external.username` | `guacamole_user` | Database username |
| `postgresql.enabled` | `true` | Deploy PostgreSQL subchart |
| `mysql.enabled` | `false` | Deploy MySQL subchart |
| `initDb.enabled` | `true` | Run schema init Job on install |

### OIDC (OpenID Connect)

| Key | Default | Description |
|-----|---------|-------------|
| `oidc.enabled` | `false` | Enable OIDC authentication |
| `oidc.authorizationEndpoint` | `""` | Authorization endpoint URI |
| `oidc.jwksEndpoint` | `""` | JWKS endpoint URI |
| `oidc.issuer` | `""` | Token issuer |
| `oidc.clientId` | `""` | Client ID |
| `oidc.redirectUri` | `""` | Redirect URI (auto-detected from ingress) |
| `oidc.usernameClaim` | `preferred_username` | JWT username claim |
| `oidc.groupsClaim` | `groups` | JWT groups claim |

### SAML

| Key | Default | Description |
|-----|---------|-------------|
| `saml.enabled` | `false` | Enable SAML authentication |
| `saml.idpMetadataUrl` | `""` | IdP metadata URL |
| `saml.entityId` | `""` | SP entity ID (auto-detected from ingress) |
| `saml.callbackUrl` | `""` | Callback URL (auto-detected from ingress) |
| `saml.groupAttribute` | `groups` | Group attribute name |

### Service & Ingress

| Key | Default | Description |
|-----|---------|-------------|
| `service.type` | `ClusterIP` | Service type |
| `service.port` | `80` | Service port |
| `ingress.enabled` | `false` | Enable ingress |
| `ingress.ingressClassName` | `traefik` | Ingress class |
| `networkPolicy.enabled` | `true` | Isolate inbound application traffic |
| `serviceAccount.automountServiceAccountToken` | `false` | Mount the Kubernetes API token |

### Backup

| Key | Default | Description |
|-----|---------|-------------|
| `backup.enabled` | `false` | Enable S3 backup CronJob |
| `backup.schedule` | `0 2 * * *` | Cron schedule |
| `backup.s3.endpoint` | `""` | S3 endpoint URL |
| `backup.s3.bucket` | `""` | S3 bucket |
| `backup.s3.region` | `""` | AWS region required for workload identity |
| `backup.s3.credentialsFromPodIdentity` | `false` | Use ambient workload identity instead of static keys |
| `backup.serviceAccount.create` | `true` | Create a dedicated backup ServiceAccount |
| `backup.serviceAccount.annotations` | `{}` | Workload identity annotations for the backup ServiceAccount |

Before any chart upgrade or rollback that changes the backup script, client or
uploader image, credentials, or workload identity, suspend the existing backup
CronJob and wait for all pending or running backup Jobs, including manual Jobs
and retries, to reach terminal states. Keep their credentials and identity
bindings available until the Jobs finish. Apply the target chart revision with
`backup.suspend: true`. A Helm rollback can restore an unsuspended schedule;
use `helm upgrade` with the target chart version and retained values, or set
`backup.enabled: false` if that version lacks suspension. Verify a manually
controlled backup and isolated restore before resuming the schedule.

### Extra

| Key | Default | Description |
|-----|---------|-------------|
| `extraInitContainers` | `[]` | Additional init containers for the pod |
| `extraVolumes` | `[]` | Additional volumes for the pod |
| `extraVolumeMounts` | `[]` | Additional volume mounts for the container |
| `extraManifests` | `[]` | Extra manifests to deploy alongside the chart |

## Architecture

Guacamole runs as a single Deployment with two containers:

- **guacamole** — Java/Tomcat web application on port 8080
- **guacd** — protocol daemon on port 4822 (sidecar, communicates via localhost)

A post-install Job initializes the database schema. The init job is idempotent and skips schema creation if tables already exist.

## Security

The default application pod uses the non-root users defined by the official
images, `RuntimeDefault` seccomp, a read-only root filesystem, no privilege
escalation, and no Linux capabilities. Writable `/tmp` paths are explicit
`emptyDir` volumes. Kubernetes API token mounting is disabled for the
Deployment, initialization Job, and backup CronJob.

NetworkPolicy isolates ingress while intentionally leaving egress open for
remote desktop targets and identity providers. Add ingress-controller peers to
`networkPolicy.ingressFrom` when they are outside the release. Use existing
Secrets or External Secrets for production database and S3 credentials, and
change the default `guacadmin` password immediately.

## Operations and Troubleshooting

```bash
kubectl -n <namespace> rollout status deployment/<release>-guacamole
kubectl -n <namespace> logs deployment/<release>-guacamole -c guacamole
kubectl -n <namespace> logs deployment/<release>-guacamole -c guacd
kubectl -n <namespace> get events --sort-by=.lastTimestamp
```

If the web container is not Ready, verify database initialization, the active
Tomcat listener, Secret keys, and reverse-proxy headers. If remote sessions
fail while the UI works, verify the guacd logs, target DNS/firewall reachability,
and that `guacd.port` is not overridden by `guacamole.extraEnv`.

<!-- @AI-METADATA
type: chart-readme
title: Apache Guacamole Helm Chart
description: Guacamole remote desktop gateway with guacd sidecar, PostgreSQL/MySQL, OIDC/SAML SSO, and S3 backup
keywords: guacamole, remote-desktop, rdp, vnc, ssh, oidc, saml, keycloak, helm
purpose: Installation guide, values reference, and architecture overview
scope: Chart
relations:
  - charts/guacamole/DESIGN.md
  - charts/guacamole/values.yaml
  - charts/guacamole/docs/database.md
  - charts/guacamole/docs/oidc-keycloak.md
  - charts/guacamole/docs/backup.md
path: charts/guacamole/README.md
version: 1.0
date: 2026-03-23
-->
