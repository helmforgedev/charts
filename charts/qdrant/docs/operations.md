# Qdrant Operations

## Health Checks

The chart uses TCP startup, liveness, and readiness probes against the HTTP port. After installation, verify the pod, endpoints, and API:

```bash
kubectl get statefulset,pod,svc -l app.kubernetes.io/instance=qdrant
kubectl port-forward svc/qdrant 6333:6333
curl http://127.0.0.1:6333/readyz
```

When API key authentication is enabled:

```bash
curl -H "api-key: $QDRANT_API_KEY" http://127.0.0.1:6333/collections
```

## Configuration

Qdrant supports layered configuration. This chart uses two operator-facing paths:

- `config.localYaml` renders `/qdrant/config/local.yaml`.
- `app.env` accepts explicit `QDRANT__...` environment variables.

Environment variables have the highest priority in Qdrant, so use them for small overrides and `config.localYaml` for structured configuration that should be reviewable in Git.

## Upgrades

Before upgrading:

1. Read the Qdrant release notes for storage or API changes.
2. Create collection or storage snapshots for critical data.
3. Confirm PVC capacity and node disk pressure.
4. Upgrade one environment at a time and verify `/collections` and `/metrics`.

For distributed deployments, plan upgrades more carefully. The chart does not automate Qdrant cluster rebalancing or zero-downtime shard migration.

Qdrant `1.20.2` improves sparse-vector upserts, proxy-segment persistence and
recovery, Raft snapshot concurrency, and several search paths. It also fixes
possible Gridstore write tearing, unfinished-operation flush consistency, and
payload-index crash recovery. Internal gRPC now accepts only read-write API
keys; verify peer credentials before upgrading a distributed deployment.

[Qdrant 1.20.3](https://github.com/qdrant/qdrant/releases/tag/v1.20.3) fixes
WAL recovery, shard transfers, and snapshot consistency for distributed
deployments. When Qdrant TLS is enabled, recovery from HTTPS snapshot URLs
served with a private certificate now requires the issuing CA. Mount the
CA certificate into the Qdrant container and set `tls.ca_cert` to its mounted
file path in `config.localYaml`. See [Snapshots](snapshots.md#restore).

Qdrant pods now discover Services through DNS by default. Set
`enableServiceLinks: true` during upgrade if custom containers or scripts
still depend on the Kubernetes Service environment variables.
