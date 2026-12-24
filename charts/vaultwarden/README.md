# Vaultwarden

Vaultwarden for Kubernetes with explicit storage-mode selection, ingress-oriented deployment, and clear modeling for admin token and SMTP.

## Install

### HTTPS repository

```bash
helm repo add helmforge https://repo.helmforge.dev
helm repo update
helm install vaultwarden helmforge/vaultwarden -f values.yaml
```

### OCI registry

```bash
helm install vaultwarden oci://ghcr.io/helmforgedev/helm/vaultwarden -f values.yaml
```

## What this chart covers

- single-instance Vaultwarden deployment
- persistent `/data` storage through PVC
- storage modes for `sqlite`, external database, local PostgreSQL chart, or local MySQL chart
- optional ingress with `ingressClassName`
- optional SMTP configuration
- optional admin token through inline value or `existingSecret`
- websocket notifications on the same HTTP service
- explicit Rocket bind settings for secure non-root containers

## Architecture guides

- [SQLite Mode](docs/sqlite.md)
- [Database Modes and Migrations](docs/database-modes-and-migrations.md)
- [External Database Backup](docs/external-database-backup.md)
- [Backup Automation](docs/backup-automation.md)
- [Ingress and Domain](docs/ingress-and-domain.md)
- [SMTP and Email](docs/smtp-and-email.md)
- [Backup and Restore](docs/backup-and-restore.md)
- [Data Restore Patterns](docs/data-restore-patterns.md)
- [Admin Access and Hardening](docs/admin-access-and-hardening.md)
- [SSO and OIDC Guidance](docs/sso-and-oidc.md)
- [Scope and Automation Boundaries](docs/scope-and-automation-boundaries.md)
- [Runtime Configuration and config.json](docs/runtime-configuration-and-config-json.md)

## Operational direction

- this chart is intentionally single-instance in v1
- persistent `/data` is the normal path
- production should prefer an external database or one of the optional database subcharts
- SQLite is the fallback mode when no external database or subchart is configured
- built-in backup can archive `/data` for SQLite or run database dumps for DB-backed modes
- S3 backup endpoints signed by a private CA can use a mounted CA Secret without disabling TLS verification
- ingress and `domain` should be aligned for attachment links and client behavior
- websocket traffic uses the same HTTP service and ingress path as the web vault
- the pod binds Vaultwarden/Rocket to non-privileged container port `8085` by default while keeping the Kubernetes Service on port `80`

## Official product references

- Vaultwarden repository: <https://github.com/dani-garcia/vaultwarden>
- Vaultwarden configuration template: <https://raw.githubusercontent.com/dani-garcia/vaultwarden/main/.env.template>
- Vaultwarden 1.37.0 security release: <https://github.com/dani-garcia/vaultwarden/releases/tag/1.37.0>
- Vaultwarden 1.37.4 release: <https://github.com/dani-garcia/vaultwarden/releases/tag/1.37.4>

## Upgrade notes for 1.37.4

Vaultwarden 1.37.4 fixes high- and medium-severity authorization issues affecting
revoked organization members, two-factor recovery, invitations, attachments,
event logs and cipher sharing. If untrusted organization admins existed before
the upgrade, rotate the organization API key afterward.

When `IP_HEADER=X-Forwarded-For`, configure every proxy hop in
`IP_HEADER_TRUSTED_PROXIES`; client IP selection now uses the rightmost untrusted
address. Remove retired client feature flags and `DUO_USE_IFRAME` from custom
configuration before saving settings. Review the
[upstream release](https://github.com/dani-garcia/vaultwarden/releases/tag/1.37.4)
and back up `/data` and the database before upgrading.

## Best practices

### Persistence

- keep `data.persistence.enabled=true` for real environments
- back up `/data` regularly
- do not treat SQLite plus one PVC as HA
- use `data.persistence.existingClaim` or `selectorLabels` deliberately during restore workflows, not casually during normal install paths
- review [Backup and Restore](docs/backup-and-restore.md) before declaring the deployment production-ready
- review [Data Restore Patterns](docs/data-restore-patterns.md) before binding restored storage into a live release
- if you use PostgreSQL or MySQL, also review [External Database Backup](docs/external-database-backup.md)

### Built-in backups

- enable `backup.enabled` only after confirming the selected storage mode and S3 endpoint contract
- in `sqlite` mode the chart archives `/data` and uploads it to the configured bucket
- the SQLite archive reads live files and is not transactionally consistent with concurrent writes; quiesce Vaultwarden or use a SQLite-aware snapshot/backup process for production recovery points
- in `external`, `postgresql`, and `mysql` modes the chart runs a database dump and uploads the compressed result
- the built-in backup path is intentionally focused on backup creation, not restore orchestration
- prefer `backup.s3.caSecret` for private or self-signed certificate authorities; use `backup.s3.insecureSkipVerify` only as a temporary compatibility escape hatch
- review [Backup Automation](docs/backup-automation.md) before enabling the CronJob in production

### Database selection

- for production, prefer `database.external` or one of the optional subcharts
- optional local database subcharts are vendored from HelmForge dependencies: PostgreSQL chart `2.1.1` and MySQL chart `2.1.1`
- `database.mode=auto` uses this precedence:
- `database.external.host` or `database.external.existingSecret`
- `postgresql.enabled=true`
- `mysql.enabled=true`
- fallback to SQLite
- if you use `database.external.existingSecret`, store a complete `DATABASE_URL` value in that secret
- if you use `postgresql.enabled=true` or `mysql.enabled=true`, define the application password explicitly so Vaultwarden can build the connection URL
- enable only one database source at a time; the chart fails rendering when external database, PostgreSQL subchart, and MySQL subchart settings are ambiguous
- review [Database Modes and Migrations](docs/database-modes-and-migrations.md) before changing storage mode in a live environment

### Ingress and domain

- configure `domain` for real deployments
- terminate TLS at ingress or reverse proxy
- keep ingress hosts and `domain` aligned
- if Vaultwarden is exposed behind a path or non-default HTTPS port, keep that full external URL in `domain`
- health probes automatically include the path component from `domain`
- keep `vaultwarden.proxy.ipHeader` aligned with your ingress controller or reverse proxy behavior
- review ingress/controller timeouts if websocket notifications are important for your users

### Runtime port and websocket notifications

- Vaultwarden is built on Rocket and reads bind settings from `ROCKET_ADDRESS` and `ROCKET_PORT`
- the upstream container defaults to port `80`, but this chart runs the container as non-root and drops Linux capabilities
- binding to port `80` inside a non-root container can fail with `PermissionDenied`
- the chart therefore sets `ROCKET_ADDRESS=0.0.0.0` and `ROCKET_PORT` from `service.targetPort`
- keep `service.targetPort` at the default `8085` unless your platform has a concrete reason to use another non-privileged port
- `service.port` remains `80`, so in-cluster clients and ingress backends do not need to target `8085` directly
- websocket notifications use the same HTTP listener and Service; no separate websocket Service is required

### SQLite and runtime database settings

- keep `database.sqlite.enableWal=true` unless you have a specific reason to change it and understand the tradeoff
- review `database.connection.*` before applying very small or very large resource profiles
- remember that SQLite and `/data` persistence remain part of the same operational boundary in this chart

### Security

- keep signups disabled unless the instance is intended for self-service use
- prefer a hashed `ADMIN_TOKEN` value
- expose the admin panel carefully and only behind trusted access patterns
- enable `networkPolicy` in clusters where traffic should be explicitly restricted
- keep `runAsNonRoot`, dropped capabilities, and `RuntimeDefault` seccomp unless the platform proves a concrete incompatibility
- application and backup pods do not automount Kubernetes API credentials because neither workload calls the API
- keep `showPasswordHint=false` on publicly reachable deployments
- review `orgCreationUsers`, `orgEventsEnabled`, and `emergencyAccessAllowed` instead of relying on product defaults you did not document
- review [Admin Access and Hardening](docs/admin-access-and-hardening.md) before enabling the admin page in production

### Important mapped settings

This chart intentionally maps the most important operational settings from the official Vaultwarden environment model:

- `DOMAIN`
- `SIGNUPS_ALLOWED`
- `SIGNUPS_VERIFY`
- `SIGNUPS_VERIFY_RESEND_TIME`
- `SIGNUPS_VERIFY_RESEND_LIMIT`
- `SIGNUPS_DOMAINS_WHITELIST`
- `INVITATIONS_ALLOWED`
- `INVITATION_ORG_NAME`
- `INVITATION_EXPIRATION_HOURS`
- `SENDS_ALLOWED`
- `EMERGENCY_ACCESS_ALLOWED`
- `EMAIL_CHANGE_ALLOWED`
- `ORG_EVENTS_ENABLED`
- `ORG_CREATION_USERS`
- `PASSWORD_ITERATIONS`
- `PASSWORD_HINTS_ALLOWED`
- `SHOW_PASSWORD_HINT`
- `ENABLE_WEBSOCKET`
- `ROCKET_ADDRESS`
- `ROCKET_PORT`
- `IP_HEADER`
- `IP_HEADER_TRUSTED_PROXIES`
- `UNAUTHENTICATED_RATELIMIT_SECONDS`
- `UNAUTHENTICATED_RATELIMIT_MAX_BURST`
- `ENABLE_DB_WAL`
- `DB_CONNECTION_RETRIES`
- `DATABASE_TIMEOUT`
- `DATABASE_IDLE_TIMEOUT`
- `DATABASE_MIN_CONNS`
- `DATABASE_MAX_CONNS`
- `DATABASE_CONN_INIT`
- `ADMIN_TOKEN`
- `SMTP_*`

For advanced settings that are not first-class values in this chart yet, use `extraEnv` and keep the official template nearby:

- <https://raw.githubusercontent.com/dani-garcia/vaultwarden/main/.env.template>

### Admin token guidance

The admin page should not use a plain-text `ADMIN_TOKEN` in real environments. Prefer an Argon2 PHC string.

Simple generation options:

```bash
docker run --rm -it vaultwarden/server:1.37.4 /vaultwarden hash
```

```bash
echo -n 'change-me' | argon2 "$(openssl rand -base64 32)" -e -id -k 65540 -t 3 -p 4
```

Use the resulting PHC string directly in `admin.token` or store it in `admin.existingSecret`.

When using Helm values, quote the PHC string exactly as generated. Unlike `.env`-style Docker Compose examples, you do not need to escape `$` characters for YAML itself.

Official reference:

- <https://github.com/dani-garcia/vaultwarden/wiki/Enabling-admin-page#secure-the-admin_token>

## Production notes

- v1 does not support multiple replicas
- v1 does not claim HA
- this chart now supports `sqlite`, external database configuration, and optional local PostgreSQL or MySQL subcharts
- production should normally prefer `database.external`
- SSO and OIDC remain advanced integration topics; this chart documents them but does not model them as first-class values in v2
- SMTP in production should use explicit timeout, security mode, and certificate validation choices instead of relying on provider defaults you did not document
- built-in backup is now available directly in the chart and should be preferred over ad-hoc sidecar or detached copy jobs for this product line
- if you disable persistence, the deployment becomes disposable and data loss is expected
- part of the effective runtime configuration can be persisted in `/data/config.json`
- backup and restore must treat `/data` as a full state boundary, not only a SQLite file
- for detached backup automation, validate your PVC access pattern before assuming a separate backup pod can mount the same claim safely
- if a restore uses pre-provisioned storage, validate `existingClaim` or PVC selector behavior before starting traffic
- review [Scope and Automation Boundaries](docs/scope-and-automation-boundaries.md) before expecting this chart to behave like an operator or HA platform

## Main values

| Parameter | Description | Default |
|-----------|-------------|---------|
| `image.repository` | Vaultwarden image repository | `docker.io/vaultwarden/server` |
| `image.tag` | Vaultwarden image tag | `1.38.0` |
| `domain` | Public Vaultwarden domain | `""` |
| `database.mode` | `auto`, `sqlite`, `external`, `postgresql`, or `mysql` | `auto` |
| `database.external.vendor` | External database vendor | `postgres` |
| `database.external.host` | External database host | `""` |
| `database.external.name` | External database name | `vaultwarden` |
| `database.external.username` | External database username | `vaultwarden` |
| `database.external.existingSecret` | Existing secret containing a complete `DATABASE_URL` | `""` |
| `database.external.existingSecretUrlKey` | Secret key containing the `DATABASE_URL` value | `database-url` |
| `postgresql.enabled` | Enable the local PostgreSQL subchart (`helmforge/postgresql` `3.0.0`) | `false` |
| `mysql.enabled` | Enable the local MySQL subchart (`helmforge/mysql` `3.0.0`) | `false` |
| `vaultwarden.signupsAllowed` | Allow new user signups | `false` |
| `vaultwarden.signupsVerify` | Require email verification for new signups | `false` |
| `vaultwarden.signupsVerifyResendTime` | Seconds before another verification email can be sent | `3600` |
| `vaultwarden.signupsVerifyResendLimit` | Maximum number of verification re-sends triggered by login attempts | `6` |
| `vaultwarden.signupsDomainsWhitelist` | Signup allowlist when signups are generally disabled | `[]` |
| `vaultwarden.invitationsAllowed` | Allow invitation flows | `true` |
| `vaultwarden.invitationOrgName` | Fallback invitation organization name | `Vaultwarden` |
| `vaultwarden.invitationExpirationHours` | Hours before invitation and verification tokens expire | `120` |
| `vaultwarden.sendsAllowed` | Allow Bitwarden Send | `true` |
| `vaultwarden.emergencyAccessAllowed` | Allow emergency access features | `true` |
| `vaultwarden.emailChangeAllowed` | Allow users to change their email | `true` |
| `vaultwarden.orgEventsEnabled` | Enable organization event logging | `false` |
| `vaultwarden.orgCreationUsers` | Which users may create organizations | `""` |
| `vaultwarden.passwordIterations` | Default number of password hashing iterations | `600000` |
| `vaultwarden.passwordHintsAllowed` | Allow password hints | `true` |
| `vaultwarden.showPasswordHint` | Show password hints directly in the web UI | `false` |
| `vaultwarden.websocket.enabled` | Enable websocket notifications | `true` |
| `vaultwarden.proxy.ipHeader` | Header used to detect the client IP behind a reverse proxy | `X-Real-IP` |
| `vaultwarden.proxy.trustedProxies` | Addresses allowed to supply the configured client IP header | `local` |
| `vaultwarden.rateLimit.unauthenticated.seconds` | Average seconds between rate-limited unauthenticated requests from one IP | `60` |
| `vaultwarden.rateLimit.unauthenticated.maxBurst` | Shared burst budget for rate-limited unauthenticated endpoints | `50` |
| `admin.token` | Inline admin token | `""` |
| `admin.existingSecret` | Existing secret containing the admin token | `""` |
| `smtp.enabled` | Enable SMTP configuration | `false` |
| `smtp.host` | SMTP host | `""` |
| `smtp.from` | SMTP sender address | `""` |
| `smtp.timeout` | SMTP timeout in seconds | `15` |
| `smtp.authMechanism` | Comma-separated SMTP auth mechanisms | `""` |
| `smtp.heloName` | HELO name sent to the SMTP server | `""` |
| `smtp.embedImages` | Embed images in email messages | `true` |
| `smtp.existingSecret` | Existing secret containing the SMTP password | `""` |
| `data.persistence.enabled` | Persist `/data` | `true` |
| `data.persistence.existingClaim` | Existing PVC for `/data` | `""` |
| `data.persistence.selectorLabels` | PVC selector labels for restore or pre-bound PV flows | `{}` |
| `data.persistence.size` | PVC size | `5Gi` |
| `service.port` | Kubernetes Service HTTP port | `80` |
| `service.targetPort` | Non-privileged Vaultwarden/Rocket container port and `ROCKET_PORT` value | `8085` |
| `backup.enabled` | Enable built-in backup CronJob | `false` |
| `backup.schedule` | Backup schedule | `"0 0 * * *"` |
| `backup.s3.endpoint` | S3-compatible endpoint URL | `""` |
| `backup.s3.bucket` | Target bucket name | `""` |
| `backup.s3.caSecret` | Secret containing the CA certificate trusted for the S3 endpoint | `""` |
| `backup.s3.caKey` | Key containing the CA certificate in `backup.s3.caSecret` | `ca.crt` |
| `backup.s3.insecureSkipVerify` | Disable TLS certificate verification for all `mc` operations; mutually exclusive with `caSecret` | `false` |
| `backup.s3.existingSecret` | Existing secret with S3 credentials | `""` |
| `database.sqlite.enableWal` | Enable SQLite WAL mode on startup | `true` |
| `database.connection.retries` | Number of startup retries while connecting to the database | `15` |
| `database.connection.timeout` | Database acquisition timeout in seconds | `30` |
| `database.connection.idleTimeout` | Idle database connection timeout in seconds | `600` |
| `database.connection.minConnections` | Minimum database connection pool size | `2` |
| `database.connection.maxConnections` | Maximum database connection pool size | `10` |
| `database.connection.init` | Optional SQL run for each new connection | `""` |
| `ingress.enabled` | Enable ingress | `false` |
| `ingress.ingressClassName` | Ingress class name | `traefik` |
| `networkPolicy.enabled` | Enable NetworkPolicy rendering | `false` |
| `networkPolicy.extraEgress` | Additional native egress rules when `networkPolicy.egress.enabled=true` | `[]` |
| `resources` | Pod resources | `{}` |
| `deployment.strategy.type` | Select the deployment strategy type. Could be RollingUpdate or Recreate | `RollingUpdate` |
| `deployment.strategy.rollingUpdate.maxSurge` | Set the maxSurge for RollingUpdate strategy | `25%` |
| `deployment.strategy.rollingUpdate.maxUnavailable` | Set the maxUnavailable for RollingUpdate strategy | `25%` |

## CI scenarios

The `ci/` scenarios validate the main chart behaviors:

- `minimal.yaml`
- `persistent.yaml`
- `smtp.yaml`
- `smtp-complete.yaml`
- `existing-secret.yaml`
- `existing-claim.yaml`
- `restore-selector.yaml`
- `ingress.yaml`
- `ingress-tls.yaml`
- `database-external.yaml`
- `database-external-secret.yaml`
- `database-postgresql.yaml`
- `database-mysql.yaml`
- `hardening.yaml`
- `backup-sqlite.yaml`
- `backup-tls.yaml`
- `backup-postgresql.yaml`
- `backup-mysql.yaml`

## Examples

See `examples/`:

- `minimal.yaml`
- `persistent.yaml`
- `existing-claim.yaml`
- `restore-selector.yaml`
- `smtp.yaml`
- `smtp-complete.yaml`
- `ingress-tls.yaml`
- `domain-with-path.yaml`
- `database-external.yaml`
- `database-external-secret.yaml`
- `database-postgresql.yaml`
- `database-mysql.yaml`
- `hardening.yaml`
- `backup-sqlite.yaml`
- `backup-postgresql.yaml`
- `backup-mysql.yaml`

### Security Scan: `vaultwarden`

| Framework | Score |
|---|---|
| MITRE + NSA + SOC2 | **78.78788%** |

> Local default-manifest scan, 2026-09-15 (Kubescape 4.0.14). Production deployments should configure resource limits and NetworkPolicy and use an existing Secret for sensitive settings.

## Upgrade considerations

With Helm 3.14 or newer, use `helm upgrade RELEASE CHART -n NAMESPACE --reset-then-reuse-values` to load the updated
chart defaults and preserve the release overrides. With earlier Helm versions, export only user-supplied values
using `helm get values RELEASE -n NAMESPACE -o yaml > retained-values.yaml` and apply them with
`helm upgrade RELEASE CHART -n NAMESPACE --reset-values -f retained-values.yaml`. Keep the exported values file private.

Vaultwarden 1.38.0 requires clients 2026.10.1 or newer for new accounts and V2-encrypted accounts. Upgrade the server for clients 2026.12.0
or newer. The account recovery setting `ENFORCE_SINGLE_ORG_WITH_RESET_PW_POLICY` now defaults to true. Existing Managers are converted to
the Custom role when permissions change. Review [upstream upgrade notes](https://github.com/dani-garcia/vaultwarden/releases/tag/1.38.0).

PostgreSQL subchart 3.0.0 defaults to PostgreSQL 19. This parent retains PostgreSQL 18.7 to keep the existing PostgreSQL 18 data directory
compatible. Preserve any previous image overrides. For a deliberate engine major migration, follow the [PostgreSQL migration
guide](https://github.com/helmforgedev/charts/blob/main/charts/postgresql/docs/migration-18-to-19.md) to restore a logical backup onto a
fresh claim. Set `backup.images.postgresql.tag: "19.0-trixie"` for Vaultwarden application backups when cutting over to PostgreSQL 19.
If you also enable the PostgreSQL subchart's separate cluster-wide backup, match its client to the engine using
`postgresql.backup.images.postgresql.tag`. Verify an archive from each enabled backup restores successfully before resuming its schedule.

MySQL subchart 3.0.0 uses MySQL 26.10.0. The previous chart used MySQL 26.7.0. Back up before upgrading and allow the system table upgrade
to complete. The bundled backup clients match these default server versions; select the corresponding client tag for a custom or
external server. Application database dumps omit server-wide MySQL GTID history with
`--set-gtid-purged=OFF` to keep backup credentials scoped to the application database. See [Backup Automation](docs/backup-automation.md).

Before the MySQL engine upgrade, quiesce Vaultwarden writers and retain a logical dump from the 26.7.0 server, the previous chart and
application image, private release values and the `/data` backup. Recovery to 26.7.0 requires a separate old-version database instance
with a new persistent claim and a tested import of that dump. Retain the upgraded 26.10.0 claim and reconcile any newer writes,
including attachment metadata and corresponding `/data` files, before redirecting traffic. A Helm rollback does not convert the upgraded
database files to an older engine.

Set `enableServiceLinks: true` only for custom integrations relying on legacy Service environment variables. Default discovery uses DNS.

<!-- @AI-METADATA
type: chart-readme
title: Vaultwarden Helm Chart
description: Vaultwarden password manager with SQLite/PostgreSQL/MySQL, backup, ingress

keywords: vaultwarden, bitwarden, password-manager, backup, sqlite

purpose: Usage guide for the Vaultwarden Helm chart with SQLite/PostgreSQL/MySQL support
scope: Chart

relations:
  - charts/vaultwarden/DESIGN.md
  - charts/vaultwarden/docs/sqlite.md
  - charts/vaultwarden/docs/database-modes-and-migrations.md
  - charts/vaultwarden/docs/backup-and-restore.md
  - charts/vaultwarden/docs/ingress-and-domain.md
path: charts/vaultwarden/README.md
version: 1.0
date: 2026-03-20
-->

MySQL subchart 3.0.0 separates the client-facing `mysql.service.port` and process listener `mysql.containerPorts.mysql`.
Set `mysql.containerPorts.mysql` explicitly when preserving a non-default listener from an existing installation.
