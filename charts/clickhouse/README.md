# ClickHouse

Fast column-oriented OLAP database with standalone and replicated (Keeper) topologies.

## Installation

```bash
helm repo add helmforge https://repo.helmforge.dev
helm install clickhouse helmforge/clickhouse
```

```bash
helm install clickhouse oci://ghcr.io/helmforgedev/helm/clickhouse
```

## Features

- Official ClickHouse image pinned to `26.11.20` from the stable channel.
- `architecture=standalone` (default) or `architecture=replicated`.
- Replicated mode: shards × replicas with in-chart ClickHouse Keeper (or external ZooKeeper).
- StatefulSet with persistent data volume.
- Client Service exposing HTTP `8123` and native TCP `9000` by default.
- Headless Service for stable pod DNS.
- Built-in Prometheus metrics endpoint.
- ServiceMonitor support.
- External Secrets integration for the chart-configured user's password.
- NetworkPolicy and dual-stack Service fields.

## Quick Start

```yaml
persistence:
  size: 20Gi
```

## Replicated Example (3 ClickHouse + 3 Keeper)

```yaml
architecture: replicated
replicated:
  clusterName: default
  shards: 1
  replicasPerShard: 3
  keeper:
    enabled: true
    replicaCount: 3
persistence:
  size: 20Gi
```

## Production Example

```yaml
clickhouse:
  database: analytics
  user: analytics
  existingSecret: clickhouse-auth
persistence:
  size: 200Gi
metrics:
  enabled: true
  serviceMonitor:
    enabled: true
networkPolicy:
  enabled: true
```

## Configuration

| Parameter | Description | Default |
| --- | --- | --- |
| `architecture` | `standalone` or `replicated` | `standalone` |
| `commonAnnotations` | Annotations added to mutable resource metadata except pod and PVC templates | `{}` |
| `replicaCount` | ClickHouse pod count when standalone. Must remain `1` | `1` |
| `replicated.shards` | Shard count when replicated | `1` |
| `replicated.replicasPerShard` | Replicas per shard when replicated | `3` |
| `replicated.keeper.enabled` | Deploy in-chart ClickHouse Keeper | `true` |
| `replicated.keeper.replicaCount` | Keeper pod count (odd) | `3` |
| `replicated.keeper.ports.client` | Keeper client port (ZooKeeper-compatible) | `9181` |
| `replicated.keeper.ports.raft` | Keeper Raft port | `9234` |
| `replicated.keeper.ports.control` | Keeper HTTP control port for `/ready` and `/alive` probes | `9182` |
| `initContainerResources` | Resources for the chart-generated config init containers | `{}` |
| `image.repository` | Official image repository | `docker.io/clickhouse/clickhouse-server` |
| `image.tag` | Official full-version tag | `26.11.20` |
| `clickhouse.database` | Initial database | `default` |
| `clickhouse.user` | User managed by the image entrypoint | `default` |
| `clickhouse.password` | Password managed by the image entrypoint | `""` |
| `persistence.enabled` | Persist data volume | `true` |
| `persistence.size` | Data PVC size | `20Gi` |
| `metrics.enabled` | Built-in Prometheus endpoint | `false` |
| `networkPolicy.enabled` | Render NetworkPolicy | `false` |
| `containerPorts` | Optional process listener overrides | `{}` |
| `service.ipFamilyPolicy` | Service dual-stack policy | `""` |

Set `containerPorts.http`, `containerPorts.tcp`, `containerPorts.interserver`,
or `containerPorts.metrics` to change the ClickHouse process listener.
Regular Services continue to expose the `service.ports` values and route to
named Pod ports. Headless DNS clients and ClickHouse replicas connect
directly to the process ports.

If a listener key is omitted, it inherits its matching legacy
`service.ports` value. Existing values therefore preserve the same
listener and Service configuration. For example, to expose port 8123
while the server listens on 18123:

```yaml
containerPorts:
  http: 18123
service:
  ports:
    http: 8123
```

## Examples

- [Standalone](examples/standalone.yaml)
- [Replicated + Keeper](examples/replicated-keeper.yaml)
- [Production](examples/production.yaml)
- [External Secrets](examples/external-secrets.yaml)
- [Metrics](examples/metrics.yaml)

## Architecture Guides

- [Production](docs/production.md)
- [Observability](docs/observability.md)
- [External Secrets](docs/external-secrets.md)

## Security Scan

### Security Scan: `clickhouse`

| Framework | Score |
|---|---|
| MITRE + NSA + SOC2 | **89.39%** |

Security posture acceptable.

Local details:

- Tool: Kubescape v4.0.9
- Command: `kubescape scan framework mitre,nsa,soc2 .tmp/clickhouse-render.yaml`
- Result: 0 critical failed resources, resource summary score 89.39%.

## Operator Boundary

Standalone mode requires `replicaCount: 1`. For a multi-node cluster, set
`architecture: replicated` and configure `replicated.shards` and
`replicated.replicasPerShard`. Use in-chart ClickHouse Keeper or supply
coordination nodes in `replicated.externalZookeeper.servers`. See the
[production guide](docs/production.md) for operating a replicated cluster.

## Upgrade Notes

ClickHouse 26.11.14 through 26.11.20 backport corrections to query execution,
access control, credential masking, Keeper watches and asynchronous backup.
They also make lightweight-update table settings immutable after creation.
Review the [stable branch changes](https://github.com/ClickHouse/ClickHouse/compare/v26.11.13.2-stable...v26.11.20.21-stable)
and test workloads against the same stable track with a verified backup.

The first upgrade to this release may roll the ClickHouse pod because the
configuration and Secret checksum representation changed. With the default
single replica, plan for brief unavailability. If `persistence.enabled` is
`false`, replacing the pod also discards its `emptyDir` data. This is a
one-time checksum migration; later changes to `commonAnnotations` or other
resource metadata annotations do not trigger a rollout. Changes to
`podAnnotations` still update the pod template and trigger a rollout.

ClickHouse and Keeper 26.11.13 stay on the stable track. ClickHouse 26.11
changes the default JOIN optimizer and defaults for local CLI data and YAML
config lookup. The chart supplies explicit XML configuration and keeps its
existing persistent directories. The chart does not opt into Keeper
LSM storage.

Take a verified backup and test representative queries and your
standalone or replicated topology before allowing the new version to write
production data. Review the
[26.11 changelog](https://clickhouse.com/docs/resources/changelogs/oss/2026)
and [target stable release](https://github.com/ClickHouse/ClickHouse/releases/tag/v26.11.13.2-stable).

Chart pods use Kubernetes DNS for Service discovery. Set
`enableServiceLinks: true` when a legacy workload needs injected Service
environment variables.

ClickHouse 26.8.2 follows the monthly 26.7 release and carries the August LTS
designation. It changes the default text-index disk format to v2 and updates
aggregation, constraint handling, query correctness and merge behavior. Test
existing table engines and application queries, take a verified backup, and
plan rollback before allowing a new version to write production data.
Operators that coordinate mixed-version replicas must review text_index_serialization_version
compatibility before enabling the new format in a replicated deployment.
The experimental disk-backed Keeper feature is not enabled by this chart.
See the [official 26.8 presentation](https://presentations.clickhouse.com/2026-release-26.8/)
and [26.8.2 release](https://github.com/ClickHouse/ClickHouse/releases/tag/v26.8.2.7-lts).

Earlier 26.7 releases moved ClickHouse from 26.6 to 26.7 stable. Review the upstream
[ClickHouse 26.7 release notes](https://github.com/ClickHouse/ClickHouse/releases/tag/v26.7.5.10-stable)
and backward-incompatible changes before upgrading production workloads.
Important changes include explicit credentials for user SQL that accesses S3,
rejection of ZIP/ZIPX backups on object storage, stricter
`AggregatingMergeTree` dimensions, removal of XML `resources` and
`workload_classifiers`, and startup rejection of legacy
`insert_deduplication_version` values. StatefulSet rolling updates reuse the
existing data volume; take a verified backup and test application queries and
restore procedures first.

The Helm test now authenticates through the configured Secret, verifies the
running version, and executes an `EXPLAIN ANALYZE` query introduced in 26.7.

## Troubleshooting

- If readiness fails after a port override, confirm the rendered ConfigMap,
  named Pod ports, and direct DNS clients use the resolved listener ports.
  Clients connecting to the regular Service use its published ports.
- To rotate the chart-configured user, update the referenced Secret and restart
  the StatefulSet. The official image rewrites `users.d/default-user.xml` on
  every start, including with a populated data directory. Test authentication
  after the restart; users managed separately through SQL retain their own
  lifecycle.
- If writes fail, inspect PVC binding, storage permissions for UID/GID `101`,
  available capacity, and ClickHouse server logs.
- If metrics are unavailable, enable `metrics.enabled` before enabling the
  ServiceMonitor and verify that NetworkPolicy permits the scraper.
- If Helm rejects `replicaCount`, keep the standalone value at `1` or migrate
  to an operator-managed topology with Keeper and explicit replication.

<!-- @AI-METADATA
type: chart-readme
title: ClickHouse Chart
description: Production-ready standalone ClickHouse Helm chart
keywords: clickhouse, database, olap, prometheus
purpose: Chart usage documentation
scope: Chart
relations:
  - charts/clickhouse/values.yaml
path: charts/clickhouse/README.md
version: 1.0
date: 2026-07-06
-->
