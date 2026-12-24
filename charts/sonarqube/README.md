<!-- SPDX-License-Identifier: Apache-2.0 -->

# SonarQube

SonarQube Community Build for Kubernetes using the official Docker image.
It supports embedded evaluation mode, HelmForge PostgreSQL, external PostgreSQL, plugin automation, and the community branch plugin.

## Install

### HTTPS repository

```bash
helm repo add helmforge https://repo.helmforge.dev
helm repo update
helm install sonarqube helmforge/sonarqube -f values.yaml
```

### OCI registry

```bash
helm install sonarqube oci://ghcr.io/helmforgedev/helm/sonarqube -f values.yaml
```

## Features

- official `docker.io/library/sonarqube` image
- `embedded` mode for disposable local validation
- `postgresql` mode backed by the HelmForge PostgreSQL subchart
- `external` mode for PostgreSQL-backed production deployments
- generated, existing, or External Secrets Operator-backed database password handling
- optional monitoring passcode secret handling and Prometheus Operator ServiceMonitor
- plugin download init container with persistent extensions volume
- bundled PostgreSQL wait init container to avoid first-start connection races
- opt-in privileged sysctl init container for autoscaled or managed nodes
- first-class community branch plugin wiring, including Java agents and webapp replacement
- Gateway API `HTTPRoute`, Ingress, and dual-stack Service fields
- default non-root pod security context, dropped Linux capabilities, and read-only root filesystem
- optional NetworkPolicy, PodDisruptionBudget, persistence, extra containers, and extra volumes
- optional extra manifests for small companion resources and self-contained CI fixtures
- Helm test pod that validates the SonarQube system status endpoint

## Architecture

The chart deploys one SonarQube Community Build pod behind a named-port Service.
It connects to embedded evaluation storage, the optional HelmForge PostgreSQL
dependency, or an external PostgreSQL service. Persistent volumes hold data and
extensions; an optional init container installs optionally checksum-verified
plugins before the application starts. See [DESIGN.md](DESIGN.md) for trust
boundaries, backup ownership, observability, and known gaps.

## Examples

Reusable configurations are available in [`examples/`](examples/): bundled
PostgreSQL, external PostgreSQL, production exposure, and the community branch
plugin. The snippets below show the main contracts directly.

## Database Modes

The default `auto` mode uses external settings when provided, then `postgresql.enabled`, and otherwise falls back to embedded evaluation mode. The embedded mode is intentionally scoped to disposable evaluation.

Bundled HelmForge PostgreSQL:

```yaml
sonarqube:
  databaseMode: postgresql

postgresql:
  enabled: true
  auth:
    database: sonarqube
    username: sonar
    password: change-me
```

External PostgreSQL:

```yaml
sonarqube:
  databaseMode: external

database:
  external:
    jdbcUrl: jdbc:postgresql://postgresql.database.svc.cluster.local:5432/sonarqube
    username: sonar
    existingSecret: sonarqube-database
    existingSecretPasswordKey: jdbc-password
```

## External Secrets

```yaml
sonarqube:
  databaseMode: external

database:
  external:
    jdbcUrl: jdbc:postgresql://postgresql.database.svc.cluster.local:5432/sonarqube
    username: sonar

externalSecrets:
  enabled: true
  secretStoreRef:
    name: platform-secrets
    kind: ClusterSecretStore
  database:
    enabled: true
    passwordRemoteRef:
      key: sonarqube/database
      property: password
```

## Community Branch Plugin

The chart can install the community branch plugin and patch the SonarQube web application during startup.

```yaml
communityBranchPlugin:
  enabled: true
  version: "26.11.0"
```

The chart aligns plugin `26.11.0` with the SonarQube 26.11 release line and pins
the upstream JAR and webapp checksums. This combination is covered by the chart's
plugin validation scenario; review upstream compatibility notes before selecting
another plugin or image version.

When selecting another plugin version, set both `jarSha256` and
`webappSha256` to the matching upstream digests. During an upgrade, remove stale
checksum overrides to use the pinned 26.11.0 defaults or update both overrides
together; an old digest intentionally blocks the replacement pod from starting.

See [Community Branch Plugin](docs/community-branch-plugin.md).

Additional plugins accept an optional SHA-256 checksum. URLs are supplied to the
installer through environment variables so shell metacharacters are not
interpreted:

```yaml
plugins:
  enabled: true
  install:
    - name: sonar-auth-oidc
      url: https://artifacts.example.com/sonar-auth-oidc.jar
      sha256: 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef
```

## Exposure

Ingress:

```yaml
ingress:
  enabled: true
  ingressClassName: nginx
  hosts:
    - host: sonarqube.example.com
      paths:
        - path: /
          pathType: Prefix
```

Gateway API:

```yaml
gatewayAPI:
  enabled: true
  parentRefs:
    - name: public-gateway
      namespace: gateway-system
  hostnames:
    - sonarqube.example.com
```

Dual-stack Service:

```yaml
service:
  ipFamilyPolicy: PreferDualStack
  ipFamilies:
    - IPv4
    - IPv6
```

## Network Policy

Enable NetworkPolicy after confirming the required ingress controller, database, DNS, plugin download, and external service paths for your cluster.

```yaml
networkPolicy:
  enabled: true
  egress:
    enabled: true
    extraEgress:
      - to:
          - ipBlock:
              cidr: 10.80.0.0/16
        ports:
          - protocol: TCP
            port: 443
```

## Metrics

SonarQube exposes native Prometheus metrics at `/api/monitoring/metrics`. Enable
the ServiceMonitor and reference the same system-passcode Secret used by the
application:

```yaml
sonarqube:
  existingMonitoringPasscodeSecret: sonarqube-monitoring
  existingMonitoringPasscodeSecretKey: monitoring-passcode

metrics:
  serviceMonitor:
    enabled: true
    additionalLabels:
      release: prometheus
```

The Prometheus Operator reads the passcode through `authorization.credentials`
with the Bearer scheme; the passcode is never rendered into the ServiceMonitor.
Set `metrics.serviceMonitor.authenticationMode=bearerTokenSecret` only when an
older installed CRD does not support `authorization`.

## Configuration

### Main Values

| Key | Default | Description |
|-----|---------|-------------|
| `image.repository` | `docker.io/library/sonarqube` | Official SonarQube image repository |
| `image.tag` | `26.11.0.134175-community` | SonarQube Community Build image tag |
| `enableServiceLinks` | `false` | Inject Kubernetes Service environment variables into chart-owned pods |
| `containerPorts.http` | `9000` | Real SonarQube listener port, wired through `SONAR_WEB_PORT` |
| `service.port` | `9000` | Client-facing Service port; targets the named application port |
| `sonarqube.databaseMode` | `auto` | `auto`, `embedded`, `postgresql`, or `external` |
| `postgresql.enabled` | `false` | Deploy HelmForge PostgreSQL as a subchart |
| `postgresql.image.tag` | `18.6-trixie` | PostgreSQL major preserved for safe in-place chart upgrades |
| `waitForDatabase.enabled` | `true` | Wait for bundled PostgreSQL before starting SonarQube |
| `database.external.jdbcUrl` | `""` | JDBC URL when using external mode |
| `database.external.existingSecret` | `""` | Existing database password Secret |
| `externalSecrets.enabled` | `false` | Render ExternalSecret resources |
| `plugins.enabled` | `false` | Enable plugin download init container |
| `communityBranchPlugin.enabled` | `false` | Install and wire the branch plugin |
| `communityBranchPlugin.jarSha256` | `""` | Uses the pinned 26.11.0 JAR digest; required for other versions |
| `communityBranchPlugin.webappSha256` | `""` | Uses the pinned 26.11.0 webapp digest; required for other versions |
| `metrics.serviceMonitor.enabled` | `false` | Render an authenticated native-metrics ServiceMonitor |
| `metrics.serviceMonitor.authenticationMode` | `authorization` | Modern `authorization` or legacy `bearerTokenSecret` authentication field |
| `sysctl.enabled` | `false` | Run the opt-in privileged node-sysctl init container |
| `sysctl.vmMaxMapCount` | `524288` | Minimum `vm.max_map_count` enforced when sysctl initialization is enabled |
| `readinessProbe.acceptedStatuses` | `["UP"]` | SonarQube statuses accepted by readiness |
| `emptyDir.data.sizeLimit` | `""` | Optional data emptyDir size limit when its PVC is disabled |
| `persistence.data.enabled` | `true` | Persist SonarQube data |
| `persistence.extensions.enabled` | `true` | Persist installed plugins |
| `service.ipFamilyPolicy` | `~` | Optional Kubernetes Service IP family policy |
| `ingress.enabled` | `false` | Render Ingress |
| `gatewayAPI.enabled` | `false` | Render Gateway API HTTPRoute |
| `networkPolicy.enabled` | `false` | Render NetworkPolicy |
| `networkPolicy.egress.extraEgress` | `[]` | Additional complete NetworkPolicy egress rules |
| `pdb.enabled` | `false` | Render PodDisruptionBudget |
| `extraManifests` | `[]` | Additional Kubernetes manifests rendered with the release |

## Production Notes

Before production use, read [Production](docs/production.md).
SonarQube embeds Elasticsearch and requires host kernel settings for production bootstrap checks.
The chart defaults to disabled bootstrap checks for k3d and evaluation;
production clusters should set the host requirements and use bundled or
external PostgreSQL. Prefer configuring a managed node pool or DaemonSet. When
that is unavailable, `sysctl.enabled=true` provides an explicit privileged
init-container fallback for autoscaled nodes.

The default JVM heaps are 1 GiB for web, 2 GiB for the compute engine, and 1 GiB
for search, with a 5 GiB container memory limit. Tune requests, limits, and JVM
options together for the workload and node capacity.

Back up PostgreSQL together with the data and extensions volumes. The logs volume
is optional and is not required to restore application state. The chart does not
schedule backups or restores.

## Troubleshooting

- If the pod remains in `Init`, inspect the database wait or plugin installer init
  container logs with `kubectl logs <pod> -c <container>`.
- If readiness fails, query the configured context path followed by
  `/api/system/status` through the Service and confirm it reports `UP`.
- If plugin installation fails, verify outbound access, artifact compatibility,
  and the configured SHA-256 checksum.
- If production bootstrap checks fail, prepare the node kernel and process limits
  documented in [Production](docs/production.md), or explicitly enable the
  sysctl init container where privileged pods are permitted.

## References

- [SonarQube Community Build](https://docs.sonarsource.com/sonarqube-community-build/)
- [Official SonarQube Docker image](https://hub.docker.com/_/sonarqube)
- [SonarQube Docker source](https://github.com/SonarSource/docker-sonarqube)
- [Community branch plugin](https://github.com/mc1arke/sonarqube-community-branch-plugin)

### Security Scan: `sonarqube`

| Framework | Score |
|---|---|
| MITRE + NSA + SOC2 | **94.95%** |

Security posture acceptable.

## Dependency upgrade considerations

With Helm 3.14 or newer, use `helm upgrade RELEASE CHART -n NAMESPACE --reset-then-reuse-values` to load the updated
chart defaults and preserve the release overrides. With earlier Helm versions, export only user-supplied values
using `helm get values RELEASE -n NAMESPACE -o yaml > retained-values.yaml` and apply them with
`helm upgrade RELEASE CHART -n NAMESPACE --reset-values -f retained-values.yaml`. Keep the exported values file private.

Review retained application and dependency image repository, tag, and digest overrides where supported.
Explicit overrides remain effective with both upgrade commands. To adopt an intended compatible image change, update or remove
only the corresponding stale overrides and keep the selected tag and digest consistent. Preserve deliberate custom engine pins
and storage compatibility, and verify the resolved images in the rendered release before upgrading.

This parent retains the published PostgreSQL 18.6-trixie pin when updating the PostgreSQL subchart to 3.0.0. Preserve custom
engine image overrides. A deliberate PostgreSQL 19 migration requires a logical database backup restored onto a fresh volume, as
described in the [migration guide](https://github.com/helmforgedev/charts/blob/main/charts/postgresql/docs/migration-18-to-19.md).

The optional PostgreSQL subchart backup uses a separate cluster-wide dump. Keep
`postgresql.backup.images.postgresql.tag` on the same major as the bundled server, including after an engine override.
Verify a restore into a separate database cluster before resuming the backup schedule.
