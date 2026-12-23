# Redis

Redis for Kubernetes with explicit support for `standalone`, `replication`, `sentinel`, and `cluster` topologies.

## Install

### HTTPS repository

```bash
helm repo add helmforge https://repo.helmforge.dev
helm repo update
helm install redis helmforge/redis -f values.yaml
```

### OCI registry

```bash
helm install redis oci://ghcr.io/helmforgedev/helm/redis -f values.yaml
```

## What this chart covers

- topology selection with `architecture`
- password authentication through generated, inline, existing, or externally reconciled secrets
- optional External Secrets Operator integration
- persistence settings by topology
- internal service DNS customization with `clusterDomain`
- dual-stack service fields through `service.ipFamilyPolicy` and `service.ipFamilies`
- optional TLS file wiring for Redis server configuration
- startup, readiness and liveness probes use the configured Redis port and TLS transport, authenticate through `REDISCLI_AUTH`, and require `PONG`
- optional Redis exporter sidecar and `ServiceMonitor`
- optional `PodDisruptionBudget`
- topology-specific Services, StatefulSets, and Redis Cluster bootstrap Job
- dedicated metrics Service so Prometheus `ServiceMonitor` targets do not duplicate the headless/client Services
- `extraEnv`, `extraVolumes`, `extraVolumeMounts`, and `extraManifests` extension points

## Supported architectures

| Architecture | Contract | Primary resources | Document |
|-------------|----------|-------------------|----------|
| `standalone` | One Redis pod, lowest operational complexity, no HA contract | headless Service, client Service, StatefulSet | [docs/standalone.md](docs/standalone.md) |
| `replication` | One fixed primary with read replicas, no automatic promotion | headless Service, primary Service, replica Service, primary and replica StatefulSets | [docs/replication.md](docs/replication.md) |
| `sentinel` | Role-neutral Redis nodes plus Sentinel discovery and automatic failover | node StatefulSet, Sentinel Service, Sentinel StatefulSet | [docs/sentinel.md](docs/sentinel.md) |
| `cluster` | Redis Cluster sharding and HA for Redis Cluster-compatible clients | headless Service, client Service, cluster StatefulSet, cluster init Job | [docs/cluster.md](docs/cluster.md) |

## How to choose the architecture

- Use `standalone` for development, simple workloads, and systems that do not need Redis-level HA.
- Use `replication` when applications can tolerate a fixed primary endpoint and only need read replicas.
- Use `sentinel` when clients can query Sentinel and need automatic primary discovery after failover.
- Use `cluster` when clients support Redis Cluster and data must be sharded across nodes.

Read the topology document before production use:

- [Standalone](docs/standalone.md)
- [Replication](docs/replication.md)
- [Sentinel](docs/sentinel.md)
- [Cluster](docs/cluster.md)

## Quick start

Minimal standalone deployment with an existing password Secret:

```yaml
architecture: standalone

auth:
  enabled: true
  existingSecret: redis-auth
  existingSecretPasswordKey: redis-password

standalone:
  persistence:
    enabled: true
    size: 8Gi
```

Install:

```bash
helm install redis helmforge/redis -f redis-values.yaml
```

## Authentication

The chart supports four credential patterns:

| Pattern | Values | Notes |
|---------|--------|-------|
| Generated password | `auth.enabled=true`, empty `auth.password`, empty `auth.existingSecret` | Useful for quick starts. The generated value is stored in the chart-managed Secret. |
| Inline password | `auth.password` | Acceptable for local testing. Avoid committing real credentials. |
| Existing Secret | `auth.existingSecret` and `auth.existingSecretPasswordKey` | Recommended for production when another process owns the Secret. |
| ExternalSecret | `externalSecrets.enabled=true` and `auth.existingSecret` | Recommended when External Secrets Operator reconciles the Secret from an external provider. |

When `externalSecrets.enabled=true`, set `auth.existingSecret` to the same target Secret name. This avoids drift between a chart-managed Secret and an externally reconciled Secret.

Example:

```yaml
auth:
  enabled: true
  existingSecret: redis-auth
  existingSecretPasswordKey: redis-password

externalSecrets:
  enabled: true
  secretStoreRef:
    name: platform-secrets
    kind: ClusterSecretStore
  data:
    - secretKey: redis-password
      remoteRef:
        key: redis/auth
        property: password
```

## Networking

The chart creates a headless Service for stable StatefulSet pod DNS and topology-specific client Services.

| Mode | Client-facing service |
|------|-----------------------|
| `standalone` | `<release>-redis-client` |
| `replication` | `<release>-redis-primary` for writes, `<release>-redis-replicas` for reads |
| `sentinel` | `<release>-redis-sentinel`; Sentinel-aware clients discover the elected master |
| `cluster` | `<release>-redis-client` |

Application listeners and Service ports are separate contracts. Change
`containerPorts.redis`, `containerPorts.sentinel`,
`containerPorts.clusterBus`, or `containerPorts.metrics` to move the actual
process listener. Change `service.ports.*` only to alter the client-facing
Service port. Services use named target ports, while headless peer discovery
uses the container listener directly.

For example, this keeps the Service on 6379 while Redis listens on 6380:

```yaml
containerPorts:
  redis: 6380

service:
  ports:
    redis: 6379
```

Cluster mode explicitly configures and announces the cluster bus listener.
Keep `containerPorts.clusterBus` distinct from `containerPorts.redis`.

Enable ingress isolation when the cluster network plugin enforces
NetworkPolicy:

```yaml
networkPolicy:
  enabled: true
  ingress:
    allowSameNamespace: false
    extraFrom:
      - namespaceSelector:
          matchLabels:
            kubernetes.io/metadata.name: applications
```

The generated policies always preserve required Redis and Sentinel peer
traffic. If same-namespace access is disabled, list every external client and
metrics scraper explicitly. In cluster mode without TLS, restrict the cluster
bus port to trusted Redis peers because the bus protocol is not authenticated.

### Cluster domain

Set `clusterDomain` when the Kubernetes cluster does not use `cluster.local`:

```yaml
clusterDomain: corp.internal
```

The value is used for internal FQDNs rendered into Redis replication, Sentinel, Redis Cluster announce hostnames, cluster bootstrap commands, and `NOTES.txt`.

### Dual-stack services

Service dual-stack fields are available through:

```yaml
service:
  ipFamilyPolicy: PreferDualStack
  ipFamilies:
    - IPv4
    - IPv6
```

Leave these values empty to use the cluster defaults.

## Persistence

Persistence is configured under each topology:

- `standalone.persistence`
- `replication.primary.persistence`
- `replication.replica.persistence`
- `node.persistence` for role-neutral Sentinel data nodes
- `sentinel.persistence`
- `cluster.persistence`

Use persistent volumes for production stateful modes. Disable persistence only for ephemeral tests and short-lived environments.

## Observability

Enable the Redis exporter sidecar with:

```yaml
metrics:
  enabled: true
```

When metrics are enabled, the chart creates a dedicated `<release>-redis-metrics`
Service with `app.kubernetes.io/component=metrics`. The built-in
`ServiceMonitor` selects only that Service, which avoids duplicate scrape
targets from the headless and client-facing Services.

When Prometheus Operator is installed, enable a `ServiceMonitor`:

```yaml
metrics:
  enabled: true
  serviceMonitor:
    enabled: true
    labels:
      prometheus: monitoring
```

Monitor memory usage, connected clients, command latency, replication lag, Sentinel state, and Redis Cluster health depending on the selected topology.

## Scheduling and availability

For HA-oriented modes, configure:

- `pdb.enabled=true`
- `affinity` or pod anti-affinity
- `topologySpreadConstraints`
- resource requests and limits
- a storage class with the required availability profile

The chart exposes scheduling knobs but does not enforce a single cluster layout. Match these values to your node topology and maintenance policy.

### Helper container resources

Besides the main Redis containers, two short-lived helper containers accept their own resources:

- `sentinel.waitForMaster.resources`: the `wait-for-master` init container on each Sentinel data node
- `cluster.initJob.resources`: the `redis-cli` container of the Redis Cluster bootstrap Job

Both default to `{}`, so no `resources` block is rendered. Set them when a namespace `ResourceQuota` or `LimitRange` requires every container to declare requests and limits:

```yaml
sentinel:
  waitForMaster:
    resources:
      requests:
        cpu: 50m
        memory: 64Mi
      limits:
        cpu: 200m
        memory: 128Mi

cluster:
  initJob:
    resources:
      requests:
        cpu: 50m
        memory: 64Mi
      limits:
        cpu: 200m
        memory: 128Mi
```

## Extension points

Use the generic extension values when platform-specific integration is needed:

- `commonLabels`
- `commonAnnotations`
- `podLabels`
- `podAnnotations`
- `annotations`
- `extraEnv`
- `extraVolumes`
- `extraVolumeMounts`
- `extraManifests`

`extraManifests` are rendered with `tpl`.

## Main values

| Parameter | Description | Default |
|-----------|-------------|---------|
| `architecture` | Redis topology: `standalone`, `replication`, `sentinel`, or `cluster` | `standalone` |
| `clusterDomain` | Kubernetes cluster DNS domain used for internal service FQDNs | `cluster.local` |
| `image.repository` | Redis image repository | `docker.io/library/redis` |
| `image.tag` | Redis image tag | `8.12.1` |
| `enableServiceLinks` | Inject legacy Service environment variables | `false` |
| `auth.enabled` | Enable password authentication | `true` |
| `auth.password` | Inline Redis password | `""` |
| `auth.existingSecret` | Existing Secret containing the Redis password | `""` |
| `auth.existingSecretPasswordKey` | Secret key used for the Redis password | `redis-password` |
| `auth.sentinel` | Require password authentication on the Sentinel control plane | `false` |
| `tls.enabled` | Enable Redis TLS settings. Requires `tls.existingSecret`. | `false` |
| `standalone.persistence.enabled` | Enable persistence for standalone mode | `true` |
| `replication.replicaCount` | Number of replica pods in replication mode | `2` |
| `node.replicaCount` | Number of role-neutral Redis data nodes in Sentinel mode | `3` |
| `node.persistence.enabled` | Persist Sentinel data-node AOF/RDB data | `true` |
| `sentinel.replicaCount` | Number of Sentinel pods | `3` |
| `sentinel.masterSet` | Sentinel master set name used by Sentinel clients | `mymaster` |
| `sentinel.quorum` | Sentinel quorum | `2` |
| `sentinel.gracefulFailover.enabled` | Request failover before voluntary master shutdown | `true` |
| `sentinel.gracefulFailover.replicaSyncTimeoutSeconds` | Seconds the master keeps trying to hand over to an in-sync replica that Sentinel accepts | `15` |
| `sentinel.startupFailoverGuard.enabled` | Prevent an empty recreated node from resuming as master | `true` |
| `sentinel.waitForMaster.resources` | Resource requests and limits for the `wait-for-master` init container on Sentinel data nodes | `{}` |
| `cluster.nodes` | Number of Redis Cluster nodes | `6` |
| `cluster.replicasPerMaster` | Redis Cluster replicas per master | `1` |
| `cluster.initJob.resources` | Resource requests and limits for the `redis-cli` container in the Redis Cluster bootstrap Job | `{}` |
| `containerPorts.redis` | Redis process listener port | `6379` |
| `containerPorts.sentinel` | Sentinel process listener port | `26379` |
| `containerPorts.clusterBus` | Redis Cluster bus listener port | `16379` |
| `containerPorts.metrics` | redis_exporter listener port | `9121` |
| `service.type` | Client Service type where applicable | `ClusterIP` |
| `service.ports.redis` | Client-facing Redis Service port | `6379` |
| `service.ports.sentinel` | Client-facing Sentinel Service port | `26379` |
| `service.ports.metrics` | Client-facing metrics Service port | `9121` |
| `service.ipFamilyPolicy` | Service IP family policy for dual-stack clusters | `null` |
| `service.ipFamilies` | Service IP families for dual-stack clusters | `[]` |
| `networkPolicy.enabled` | Create ingress-only Redis and Sentinel NetworkPolicies | `false` |
| `networkPolicy.ingress.allowSameNamespace` | Allow application clients from the release namespace | `true` |
| `networkPolicy.ingress.extraFrom` | Additional client ingress sources | `[]` |
| `networkPolicy.metrics.enabled` | Allow metrics ingress through the policy | `false` |
| `metrics.enabled` | Enable redis_exporter sidecar | `false` |
| `metrics.serviceMonitor.enabled` | Create ServiceMonitor | `false` |
| `pdb.enabled` | Create PodDisruptionBudget for HA modes | `false` |
| `externalSecrets.enabled` | Render an ExternalSecret for the auth Secret | `false` |
| `externalSecrets.secretStoreRef.name` | SecretStore or ClusterSecretStore name | `""` |
| `extraManifests` | Extra Kubernetes manifests rendered with `tpl` | `[]` |

## CI scenarios

The `ci/` scenarios validate chart behavior across common configurations:

- `standalone.yaml`
- `replication.yaml`
- `sentinel.yaml`
- `cluster.yaml`
- `existing-secret.yaml`
- `external-secrets.yaml`
- `metrics.yaml`
- `dual-stack.yaml`
- `custom-ports.yaml`

Local validation should include:

```bash
helm dependency build charts/redis
helm lint charts/redis --strict
helm unittest charts/redis
helm template redis charts/redis
for f in charts/redis/ci/*.yaml; do helm template redis charts/redis -f "$f" >/dev/null; done
```

## Examples

See `examples/`:

- `standalone-simple.yaml`
- `replication-production.yaml`
- `cluster.yaml`

## Operational notes

Redis 8.12.2 fixes several authorization and availability security issues in scripts, ACL
handling, Sentinel configuration and vector queries. Back up persistent data and verify
failover and application connectivity after upgrading.
See the [upstream release notes](https://github.com/redis/redis/releases/tag/8.12.2).

- `replication` and `sentinel` are different operational contracts.
- `sentinel` requires Sentinel-compatible clients for automatic primary discovery.
- Upgrading Sentinel deployments from 1.x is breaking; follow [UPGRADING.md](UPGRADING.md).
- `cluster` requires Redis Cluster-compatible clients.
- If `auth.password` is not set and `auth.existingSecret` is not used, the chart generates a password automatically.
- If your cluster domain is not `cluster.local`, set `clusterDomain` before installing stateful topologies.
- For production, verify storage, credentials, scheduling, network policy, monitoring, backup strategy, and client compatibility before exposing Redis to applications.

[Redis 8.12.0](https://github.com/redis/redis/releases/tag/8.12.0) adds new
data structures and encodings and updates Cluster migration reporting.
[Redis 8.12.1](https://github.com/redis/redis/releases/tag/8.12.1)
fixes TLS connection handling under concurrency. Back up persistent data
before upgrading. Confirm TLS connectivity and replication or Cluster
health after the rollout where those features are enabled. Keep the
pre-upgrade backup for rollback before enabling new 8.12 data features.

Redis 8.12 also verifies the certificate identity used by chart-owned
`redis-cli` probes and bootstrap checks. Ensure the Secret certificate has
the appropriate Subject Alternative Names. Set `tls.expectedPeerName` to a
DNS name or IP address present in the certificate when the mounted certificate
uses a shared identity. With the default empty value, probes verify the
loopback address and the bootstrap Job verifies the individual peer endpoints.

Redis 8.12 requires an authenticated or network-isolated Cluster bus. Enable
`tls.enabled` with certificates trusted by a dedicated cluster CA whenever
possible. To retain plaintext in an existing Cluster, enable
`networkPolicy.enabled` before upgrading and confirm your CNI enforces
Kubernetes NetworkPolicy. The chart then allows the bus listener only from
Redis pods of the same release. Client peers retain their access to the client
listener according to the configured client ingress rules. Keep the namespace
restricted to trusted workloads and verify that other policies do not permit
additional bus access. Standalone, replication, and Sentinel do not use the
Cluster bus.

Set `enableServiceLinks: true` if custom containers or scripts rely on
legacy Kubernetes Service environment variables.

Redis 8.10.3 is an upstream security release that closes an ACL transaction
authorization gap and crash paths in TimeSeries RDB loading, RedisSearch KNN
queries and deeply nested Vector Set JSON. Cluster nodes also warn when the
cluster bus is unauthenticated and expose an opt-in protected-mode setting.
Back up data and complete a controlled rollout promptly.

## Official product references

- Redis Sentinel: <https://redis.io/docs/latest/operate/oss_and_stack/management/sentinel/>
- Redis Cluster: <https://redis.io/docs/latest/operate/oss_and_stack/management/scaling/>
- Redis security: <https://redis.io/docs/latest/operate/oss_and_stack/management/security/>
- Redis 8.10.3 security release: <https://github.com/redis/redis/releases/tag/8.10.3>

### Security Scan: `redis`

| Framework | Score |
|---|---|
| MITRE + NSA + SOC2 | **86.36364%** |

> ✅ Security posture acceptable.

<!-- @AI-METADATA
type: chart-readme
title: Redis Helm Chart
description: Redis chart with standalone, replication, sentinel, and cluster architectures

keywords: redis, cache, in-memory, replication, sentinel, cluster, dual-stack, external-secrets

purpose: Usage guide for the Redis Helm chart with authentication, networking, observability, and topology guidance
scope: Chart

relations:
  - charts/redis/DESIGN.md
  - charts/redis/docs/standalone.md
  - charts/redis/docs/replication.md
  - charts/redis/docs/sentinel.md
  - charts/redis/docs/cluster.md
path: charts/redis/README.md
version: 1.1
date: 2026-05-05
-->
