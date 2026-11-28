# Production Guide

This chart supports `architecture=standalone` (default) and
`architecture=replicated` with ClickHouse Keeper or external ZooKeeper.

## Standalone

Do not increase `replicaCount` above `1` in standalone mode. The chart blocks
that because simply scaling a StatefulSet does not create a valid ClickHouse
cluster.

## Replicated

For multi-node clusters set:

```yaml
architecture: replicated
replicated:
  clusterName: default
  shards: 1
  replicasPerShard: 3
  keeper:
    enabled: true
    replicaCount: 3
```

Use Replicated* table engines and `ON CLUSTER <clusterName>` DDL so replicas
stay consistent. Confirm `system.clusters` and Keeper quorum before cutting
over production traffic.

### External coordination and NetworkPolicy

`replicated.externalZookeeper.servers` points the chart at an external
Keeper/ZooKeeper ensemble. NetworkPolicy rules are generated only for the
in-chart Keeper. When `networkPolicy.egress.enabled` is set, external
coordinator endpoints must be allowed explicitly under
`networkPolicy.egress.extraEgress`, because NetworkPolicy accepts IP blocks or
pod selectors, not DNS names:

```yaml
networkPolicy:
  enabled: true
  egress:
    enabled: true
    extraEgress:
      - to:
          - ipBlock:
              cidr: 10.0.0.0/16
        ports:
          - protocol: TCP
            port: 2181
```

## Storage

ClickHouse stores data under `/var/lib/clickhouse`. Keeper stores coordination
data under the same path inside Keeper pods. Use fast block storage and confirm
that the StorageClass supports expansion before production.

## Upgrades

Pin a full image version. Back up data before changing `image.tag`, run the new
version in staging, and watch logs during merges and mutations after startup.

<!-- @AI-METADATA
type: chart-docs
title: ClickHouse Production Guide
description: Production operating notes for the ClickHouse chart
keywords: clickhouse, production, storage, replication, keeper
purpose: Explain production boundaries
scope: Chart
relations:
  - charts/clickhouse/values.yaml
path: charts/clickhouse/docs/production.md
version: 1.1
date: 2026-11-26
-->
