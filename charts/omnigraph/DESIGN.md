# Omnigraph chart design

## Scope

Run the official Omnigraph server as a single writer on Kubernetes using an
applied local or S3 root. Keep graph configuration and policy changes within
the application's bundle lifecycle.

## Architecture

```mermaid
flowchart LR
  Client --> Edge["Optional Ingress or HTTPRoute"]
  Client --> Service["ClusterIP Service"]
  Edge --> Service
  Service --> Writer["Single Omnigraph writer"]
  Secret["Bearer token Secret"] --> Writer
  ESO["Optional ExternalSecret"] --> Secret
  Config["Bootstrap ConfigMap"] --> Init["One-time local bootstrap"]
  Init --> Disk["Persistent local root"]
  Writer --> Disk
  Writer --> S3["Alternative pre-applied S3 root"]
```

## Decisions

- A `Recreate` Deployment stops the previous Pod on template updates. The
  application still arbitrates root ownership and guards all other writer
  entry points.
- The chart-managed PVC and bearer Secret use Helm retention. A supplied PVC,
  Secret, or S3 root has an independent lifecycle.
- An init container copies mounted ConfigMap entries to regular files because
  Omnigraph validates bundle paths and rejects projected symlinks.
- Use the HTTP Service's named target port. Bind to the Linux dual-stack
  wildcard by default, with an IPv4 fallback for environments that disable
  IPv6. Pass separate flags to the process for listener and shutdown behavior.

## Configuration

The generated bootstrap bundle contains a cluster-scoped operator policy with
separate configuration and inventory rules. A supplied configuration can add
graphs and graph-scoped Cedar policies. The runtime uses only the applied root,
so editing the bootstrap ConfigMap does not change existing graphs.

## Production boundary

Use a unique volume or bucket prefix and a single Omnigraph release per root.
The first release supports clean stop-then-start replacement. Choose a recovery
strategy for local and S3 storage, and prove the restore independently before
relying on it.

## Security boundary

Use explicit numeric UID/GID 999 to match the verified image user and its
volume permissions. Containers use bounded writable /tmp and local volume
mounts as needed. Environment credential injection reads a Kubernetes Secret.
TLS credentials belong at the ingress controller or Gateway. Optional ingress
NetworkPolicy limits clients while leaving egress available for S3 and OTLP.

## Observability boundary

Expose native health and readiness checks and stdout logs. Upstream's
OTLP HTTP export is configurable using its native environment variables.
Graph-level access checks provide stronger evidence than process liveness.

## Upgrade strategy

Use the matching CLI and server versions. Read release notes before changing
the image tag and digest. Quiesce writes, verify a complete-root backup, and
verify the expected graph data after replacement. Review retained admission after
interruptions before taking ownership again.

## Limitations

The official OCI image currently provides Linux amd64. A downgrade may refuse
storage metadata written by newer versions. An empty applied inventory can
report ready. A forced Kubernetes replacement can leave unsettled work that
requires upstream recovery.

## Non-goals

Horizontal writable scaling, Kubernetes-driven graph schema reconciliation,
Azure Blob preview, and automated cluster-root backups are outside this
release.

## Testing

Verify Kubernetes rendering, bootstrap safety, token authorization, graph
read/write behavior, ESO sync, and recovery across non-overlapping writer
replacement. The lab S3 fixture exercises a compatible endpoint.
