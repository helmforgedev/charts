<!-- SPDX-License-Identifier: Apache-2.0 -->

# SonarQube Chart Design

## Scope

This chart operates one SonarQube Community Build application node. It supports
embedded evaluation, a bundled HelmForge PostgreSQL dependency, or an external
PostgreSQL service. It does not claim to provide SonarQube Data Center Edition
clustering.

## Architecture

```mermaid
flowchart LR
  Client[HTTP client] --> Edge[Ingress or Gateway API]
  Edge --> Service[Kubernetes Service]
  Service --> App[SonarQube pod]
  Prometheus[Prometheus Operator] --> Metrics[ServiceMonitor]
  Metrics --> Service
  App --> Config[ConfigMap and Secrets]
  App --> Data[(Data PVC)]
  App --> Extensions[(Extensions PVC)]
  App --> Logs[(Optional logs PVC)]
  App --> Database[(Bundled or external PostgreSQL)]
  Installer[Plugin init container] --> Extensions
  Installer --> Web[Patched web volume]
  Sysctl[Optional privileged sysctl init] --> Node[Node kernel]
  ESO[External Secrets Operator] --> Config
```

The Service always targets the named `http` container port. Changing
`containerPorts.http` also changes `SONAR_WEB_PORT`, so the application listener,
probes, NetworkPolicy, and Service target remain aligned. `service.port` only
controls the client-facing Service port.

## Application and Database Decisions

The Deployment uses the `Recreate` strategy because a single Community Build
instance owns local search state and writable directories. The image is pinned to
`docker.io/library/sonarqube:26.11.0.134175-community`.

`sonarqube.databaseMode=auto` selects external settings first, then bundled
PostgreSQL when `postgresql.enabled=true`, and otherwise embedded evaluation.
Embedded mode is not a durable production database. Production releases should
use bundled or external PostgreSQL and persistent data and extensions volumes.

The bundled PostgreSQL integration includes a TCP readiness init container to
avoid a first-start connection race. Database credentials can come from generated
Secrets, existing Secrets, or External Secrets Operator resources.
The dependency is current while its image stays pinned to PostgreSQL 18.6, which
preserves the existing data-major contract; moving to PostgreSQL 19 requires an
operator-managed database migration.

## Plugin Design

Plugin installation runs in an init container while the application container
remains the official upstream image. Download URLs and optional SHA-256 checksums
are passed as environment variables, preventing shell interpretation of URL
characters. A configured checksum is verified before SonarQube starts.

The community branch plugin is aligned with the application at `26.11.0`. Enabling it
downloads both the plugin JAR and patched web application, persists the JAR in the
extensions volume, and adds the required web and compute-engine Java agents. The
`ci/plugins.yaml` runtime scenario validates this enabled combination.

## Production Boundary

The chart owns Kubernetes resources and application wiring. Operators own:

- PostgreSQL capacity, availability, retention, and restore testing
- preferred node-pool or DaemonSet configuration for Elasticsearch sysctls
- TLS termination, DNS, authentication policy, and ingress-controller lifecycle
- plugin compatibility decisions and internal artifact availability
- backup scheduling and recovery-point objectives

A recoverable backup includes PostgreSQL plus the data and extensions volumes.
The logs volume is optional and is not application state. Backups are not
automatically scheduled by this chart.

## Security Boundary

The pod defaults to UID/GID 1000, a read-only root filesystem, no privilege
escalation, dropped Linux capabilities, RuntimeDefault seccomp, and no service
account token. Writable SonarQube paths are explicit volumes.

`sysctl.enabled=true` is a deliberate exception: the init container runs as root
and privileged because `vm.max_map_count` and `fs.file-max` are node-level kernel
settings. It is disabled by default, only raises values below the configured
minimum, and uses a node-local lock in `/var/lock/helmforge` to serialize releases
before reading or writing the shared kernel values. The privileged init container
and its `hostPath` lock must be admitted explicitly by the cluster security policy.
The application and all other chart-owned containers retain their hardened contexts.

NetworkPolicy is opt-in because CNI behavior and ingress identities vary by
cluster. When enabled, it can restrict ingress and DNS, HTTP, HTTPS, and PostgreSQL
egress. Plugin download destinations and checksums are operator-controlled; the
chart does not establish artifact trust when a checksum is omitted.

Secrets are referenced from Kubernetes Secret resources. Inline values are
supported for evaluation but should not be committed to source control.

## Observability Boundary

Startup calls the system status endpoint. Liveness parses its status and fails
on transport errors, malformed responses, or `DOWN`, while allowing transitional
startup and database-migration states. Readiness accepts the configured exact
status list and defaults to `UP`. The Helm test and runtime smoke test verify the
same product-level API, including the pinned application version and configured
listener port.

An optional ServiceMonitor exposes the native `/api/monitoring/metrics` endpoint
to Prometheus Operator using the same monitoring-passcode Secret as SonarQube.
The chart does not deploy a metrics collector, dashboard, log shipper, or alerting
rules. Platform operators own collection and alerting for SonarQube, PostgreSQL,
Kubernetes events, and persistent-volume capacity.

## Known Gaps

- Community Build is limited to one application node.
- The chart does not automate database or volume backups and restores.
- NetworkPolicy cannot express every external database or plugin mirror without
  operator-supplied rules.
- Plugin downloads require init-time network access unless artifacts are mirrored
  to an accessible internal endpoint.
- Privileged sysctl initialization requires a cluster policy exception and is
  less desirable than platform-owned node configuration.

## Non-goals

- Operating multiple SonarQube application replicas or Data Center Edition
- Managing PostgreSQL outside the optional dependency lifecycle
- Managing node kernel settings outside the explicit opt-in sysctl fallback,
  ingress controllers, certificate issuers, or DNS
- Scheduling backups, restoring state, or choosing plugin compatibility on behalf
  of the operator

## Validation

Unit tests cover database modes, security settings, plugin checksum wiring,
native metrics, exposure resources, persistence, Secrets, and custom ports. Runtime scenarios
exercise embedded, bundled, external-database, plugin, NetworkPolicy, context-path,
and non-default listener configurations. `scripts/runtime-smoke.mjs` verifies the
live `/api/system/status` contract and authenticated metrics rather than relying
only on pod readiness.
