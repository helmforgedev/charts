# Kafka

Apache Kafka for Kubernetes using a KRaft-only design. The chart supports the official
[`apache/kafka`](https://hub.docker.com/r/apache/kafka) JVM runtime by default and the experimental
[`apache/kafka-native`](https://hub.docker.com/r/apache/kafka-native) runtime as an option.

When `runtime=native`, an init container based on `apache/kafka` generates `server.properties` and formats
KRaft storage before the native container starts. Apache currently recommends the native image for local
development and testing rather than production.

This chart intentionally supports two clear topologies:

- `single-broker` for development and simple internal environments
- `cluster` for production-oriented deployments with dedicated controllers and brokers

## Breaking upgrade from 1.x

Review the [security and upgrade guide](docs/security-and-upgrades.md) before applying this release.
The network policy is enabled by default, root filesystems are read-only and the bootstrap Service
is internal. External clients use authenticated per-broker endpoints. Switching the KRaft quorum
to TLS on an existing cluster requires a coordinated maintenance window.

## Install

### HTTPS repository

```bash
helm repo add helmforge https://repo.helmforge.dev
helm repo update
helm install kafka helmforge/kafka -f values.yaml
```

### OCI registry

```bash
helm install kafka oci://ghcr.io/helmforgedev/helm/kafka -f values.yaml
```

## Supported architectures

| Architecture | When to use | Document |
|-------------|-------------|----------|
| `single-broker` | development, CI, demos, and simple internal workloads without node-level broker redundancy | [docs/single-broker.md](docs/single-broker.md) |
| `cluster` | production-oriented Kafka with dedicated KRaft controllers and brokers | [docs/cluster.md](docs/cluster.md) |
| `cluster` (combined mode) | 3-node HA production deployments where each controller also acts as a broker (`brokers.replicaCount: 0`) | [docs/combined-mode.md](docs/combined-mode.md) |

## What this chart covers

- KRaft only
- official Kafka `4.4.0` JVM or native runtime image
- JVM-based setup init container when the native runtime is selected
- persistent storage for single-broker, controllers, and brokers
- automatic cleanup of `lost+found` directories in PVCs (ext4/xfs compatibility)
- stable in-cluster advertised listeners for brokers
- JVM SCRAM-SHA-512 over TLS, mutual TLS for node traffic, and literal topic/group ACL administration
- per-broker NodePort or LoadBalancer listeners, default NetworkPolicy and optional zone-aware placement
- explicit KRaft cluster ID and controller directory ID secret handling
- optional Prometheus metrics through a SHA-256 verified JMX exporter javaagent for the JVM runtime
- optional `ServiceMonitor`
- optional `PodDisruptionBudget`
- support for `extraInitContainers` for custom initialization logic

## Integrations managed separately

- ZooKeeper mode
- automatic certificate issuance or DNS and cloud load balancer provisioning outside Kubernetes
- ecosystem components such as Kafka Connect, MirrorMaker, Schema Registry, or UIs

## Official references

- [Kafka downloads](https://downloads.apache.org/kafka/)
- [Kafka documentation](https://kafka.apache.org/documentation/)
- [Kafka Docker image](https://hub.docker.com/r/apache/kafka)
- [Kafka native Docker image](https://hub.docker.com/r/apache/kafka-native)

## Quick start

Single broker:

```yaml
architecture: single-broker

singleBroker:
  persistence:
    size: 8Gi
```

Native single broker for development/testing:

```yaml
runtime: native
architecture: single-broker
```

Cluster (dedicated controllers and brokers):

```yaml
architecture: cluster

cluster:
  minInSyncReplicas: 2
  controllers:
    replicaCount: 3
    persistence:
      size: 8Gi
  brokers:
    replicaCount: 3
    persistence:
      size: 50Gi

pdb:
  enabled: true
```

Cluster (combined mode - controllers act as brokers):

```yaml
architecture: cluster

cluster:
  minInSyncReplicas: 2
  controllers:
    replicaCount: 3
    persistence:
      size: 50Gi
  brokers:
    replicaCount: 0  # Combined mode: process.roles=broker,controller

pdb:
  enabled: true
```

Metrics:

```yaml
# Metrics require runtime=jvm.
metrics:
  enabled: true
  serviceMonitor:
    enabled: true
```

## Production direction

- use `cluster` in production
- keep dedicated controllers and brokers
- validate topic creation, producer, and consumer flows before promotion
- keep persistence enabled for both controllers and brokers
- configure TLS, SCRAM credentials, allowed peers and client ACLs before admitting production traffic

## Main values

| Parameter | Description | Default |
|-----------|-------------|---------|
| `runtime` | Kafka runtime: `jvm` or `native` | `jvm` |
| `architecture` | `single-broker` or `cluster` | `single-broker` |
| `image.repository` | JVM runtime and native setup image repository | `apache/kafka` |
| `image.tag` | JVM Kafka image tag | `4.4.0` |
| `native.image.repository` | Native runtime image repository | `apache/kafka-native` |
| `native.image.tag` | Native Kafka image tag | `4.4.0` |
| `service.type` | Client bootstrap service type | `ClusterIP` |
| `service.ipFamilyPolicy` | Service IP family policy for client, headless, and metrics Services | `""` |
| `service.ipFamilies` | Service IP families for client, headless, and metrics Services | `[]` |
| `kraft.existingSecret` | Existing secret for cluster ID and controller directory IDs | `""` |
| `enableServiceLinks` | Inject Service environment variables into Kafka Pods. The default uses DNS discovery. | `false` |
| `security.mode` / `security.tlsSecret` | Internal plaintext or JVM SCRAM over TLS using an existing Secret | `plaintext` / empty |
| `security.nodePrincipal` | Certificate DN allowed to administer the cluster | `CN=kafka-node` |
| `networkPolicy` | Client, metrics and external peers, plus extra ingress and egress | Enabled, same-namespace clients and metrics |
| `externalAccess` | Service per broker ordinal, advertised endpoints and traffic policy | Disabled, LoadBalancer, port 9095, Local |
| `rackAwareness` | Set broker rack from a scheduled Pod label | Disabled, `topology.kubernetes.io/zone` |
| `initResources` | CPU and memory requests and limits for chart-owned init containers | `{}` |
| `listeners.client.port` | Kafka client port | `9092` |
| `listeners.controller.port` | KRaft controller port | `9093` |
| `listeners.interBroker.port` | Inter-broker port | `9094` |
| `config.numPartitions` | Default partitions for new topics | `3` |
| `config.autoCreateTopicsEnabled` | Enable automatic topic creation | `false` |
| `singleBroker.persistence.enabled` | Enable PVC in single-broker mode | `true` |
| `cluster.controllers.replicaCount` | Controller replicas in cluster mode | `3` |
| `cluster.brokers.replicaCount` | Broker replicas in cluster mode. Set to `0` for combined mode (controllers act as brokers) | `3` |
| `cluster.minInSyncReplicas` | Minimum ISR in cluster mode | `2` |
| `metrics.enabled` | Enable JMX exporter javaagent metrics | `false` |
| `metrics.agent.url` | JMX exporter javaagent download URL | Maven Central `1.0.1` jar |
| `metrics.agent.sha256` | SHA-256 checksum for the JMX exporter javaagent | `7d61f737...` |
| `metrics.serviceMonitor.enabled` | Create ServiceMonitor resources | `false` |
| `pdb.enabled` | Create PodDisruptionBudgets in cluster mode | `false` |
| `podSecurityContext` | Pod security context | `fsGroup: 1000`, `RuntimeDefault` seccomp |
| `securityContext` | Container security context | uid 1000, `runAsNonRoot`, no escalation, drop `ALL` |
| `automountServiceAccountToken` | Mount the ServiceAccount token | `false` |

Upgrading from a release that omitted `enableServiceLinks` updates the StatefulSet Pod templates
and rolls Kafka Pods. Set `enableServiceLinks: true` if custom containers depend on Kubernetes
Service environment variables. Kafka uses DNS to discover its peers in both modes.

Topics created without an explicit replication factor use
`default.replication.factor`: `1` in single-broker mode and the internal
replication factor (up to `3`) in cluster mode.

## Security

- Pods run as uid 1000 without privilege escalation, with every capability
  dropped, `RuntimeDefault` seccomp, and no ServiceAccount token.
- Internal listeners default to plaintext. Use the JVM SCRAM profile for authentication and encryption.
- NetworkPolicy defaults to same-namespace clients and isolates inter-node ports. Read the
  [access and upgrade guide](docs/security-and-upgrades.md) for grants, rotation, external DNS and rollback.

### Security Scan: `kafka`

| Framework | Score |
|---|---|
| MITRE + NSA + SOC2 (default values) | **93.93939%** |
| MITRE + NSA + SOC2 (cluster-production example) | **100%** |

The default profile leaves CPU and memory limits to the operator. The production example sets explicit budgets.

## CI scenarios

The `ci/` directory covers the main supported paths:

- `single-broker.yaml`
- `cluster.yaml`
- `combined-mode.yaml`
- `metrics.yaml`
- `scram.yaml` with a short-lived TLS fixture and non-default listener ports
- `cluster-tuned.yaml`
- `native-single-broker.yaml`
- `native-cluster.yaml`
- `native-combined-mode.yaml`

## Examples

See `examples/`:

- [single-broker.yaml](examples/single-broker.yaml)
- [cluster-production.yaml](examples/cluster-production.yaml)
- [combined-mode/](examples/combined-mode/)

## Architecture guides

- [Single Broker](docs/single-broker.md)
- [Cluster](docs/cluster.md)
- [Combined Mode](docs/combined-mode.md)

## Important notes

- the bootstrap service is internal-only in v1
- broker advertised listeners use stable StatefulSet pod DNS names
- for production, do not treat this chart as a shortcut around Kafka capacity planning, topic design, and client retry behavior
- the chart automatically removes `lost+found` directories from PVCs during pod initialization to prevent Kafka startup failures on ext4/xfs filesystems
- `metrics.enabled` is supported only with `runtime=jvm`
- keep `image.tag` and `native.image.tag` aligned when using `runtime=native`

<!-- @AI-METADATA
type: chart-readme
title: Kafka Helm Chart
description: Apache Kafka chart with KRaft single-broker and production-oriented cluster modes

keywords: kafka, kraft, streaming, messaging, cluster

purpose: Usage guide for the Kafka Helm chart with supported KRaft topologies
scope: Chart

relations:
  - charts/kafka/docs/single-broker.md
  - charts/kafka/docs/cluster.md
path: charts/kafka/README.md
version: 1.0
date: 2026-03-31
-->
