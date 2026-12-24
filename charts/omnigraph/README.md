# Omnigraph

Omnigraph is a graph database with typed schemas, versioned branches, stored
queries, and object-storage-native persistence. This chart runs one
mutation-capable server for each applied root. A fresh local installation
creates an empty cluster with an authenticated operator for subsequent graph
deployment.

## Installation

```sh
helm install omnigraph oci://ghcr.io/helmforgedev/helm/omnigraph \
  --namespace omnigraph --create-namespace
kubectl -n omnigraph rollout status deployment/omnigraph
kubectl -n omnigraph port-forward svc/omnigraph 8080:8080
```

The chart is also available from the classic Helm repository.

```sh
helm repo add helmforge https://repo.helmforge.dev
helm repo update helmforge
helm search repo helmforge/omnigraph
```

The upstream image is pinned to `v0.18.1` and its OCI index digest. The official
image currently provides `linux/amd64`. The chart defaults to scheduling on
amd64 nodes. Change both the tag and digest when intentionally selecting a
different image.

## Quick start

Check the unauthenticated readiness route at
`http://127.0.0.1:8080/readyz`. Readiness describes the applied inventory,
which starts empty when using the generated bundle.

The default chart-managed Secret, `omnigraph-auth`, stores an actor-to-token
JSON mapping under `bearer-tokens.json`. Load the value through your approved
Secret access. The default actor is `act-admin`. Send the actor's bearer token
and the `Omnigraph-Http-Api: 0.14` header to `GET /graphs`.

To add a graph, create a bundle with `cluster.yaml`, schema, and graph-scoped
policy. Register a server target in the matching Omnigraph CLI and run
`omnigraph cluster plan --target <target> --config <bundle>` before
`omnigraph cluster apply --target <target> --config <bundle>`. The chart's
initial cluster policy grants configuration management and graph inventory.
A graph needs its own read, change, and schema permissions for the identities
that will use it.

## Configuration

| Value | Default or purpose |
| --- | --- |
| `storage.type` | `local`, with an optional pre-applied `s3` root |
| `storage.mountPath` | `/var/lib/omnigraph`; the root is its `cluster` subdirectory |
| `storage.existingClaim` | Use a PVC managed by the operator |
| `bootstrap.enabled` | `true`; applies a bundle only to an empty local root |
| `bootstrap.actor` | `act-admin`; must match the operator policy and token map |
| `bootstrap.existingConfigMap` | Optional ConfigMap with initial bundle files |
| `auth.existingSecret` | Existing Secret holding the actor-to-token JSON mapping |
| `auth.secretKey` | `bearer-tokens.json` |
| `storage.s3.uri`, `storage.s3.region` | Required for S3, with a dedicated applied prefix |
| `storage.s3.existingSecret` | Optional standard AWS credential keys |
| `serviceAccount.annotations` | Workload identity configuration |
| `listenAddress` | `::` serves both families in a dual-stack Linux Pod; use `0.0.0.0` when IPv6 is disabled |
| `containerPorts.http`, `service.port` | Independent HTTP listener and client port, both default 8080 |
| `networkPolicy` | Optional ingress policy using Kubernetes peers |
| `ingress`, `gatewayAPI` | Optional routes through an existing controller |
| `shutdownGraceSeconds` | Server shutdown budget, default 25 seconds |
| `terminationGracePeriodSeconds` | Pod shutdown budget, default 45 seconds |

See [values.yaml](values.yaml) for the full configuration and
[values.schema.json](values.schema.json) for constraints.

## Deployment scenarios

- [Local PVC and external Secret](examples/local-values.yaml). Use the supplied
  bootstrap bundle or start with the empty default and apply graphs over HTTP.
- [Pre-applied S3 root and workload identity](examples/s3-values.yaml). Prepare
  the root offline, wait for direct apply to release writer admission, and
  grant the workload access to the dedicated prefix.
- [HTTPS Ingress or Gateway](examples/routing-values.yaml). Use TLS termination
  on a controller already installed in your cluster. Coordinate hostname,
  listener, certificates, session timeouts, and body limits with that controller.
- [External Secrets](ci/external-secrets-values.yaml). Replace the lab
  ClusterSecretStore reference and fixture token with your provider settings.

## Security

Every application and bootstrap container runs as UID/GID 999 with a read-only
root filesystem, dropped capabilities, and default seccomp. The release
ServiceAccount does not mount a Kubernetes API token by default. For AWS
storage, attach workload identity to the ServiceAccount or reference a
dedicated credentials Secret. Set bucket permissions and the trust relation on
your provider. The chart does not create IAM authorities or bucket policies.

Use an existing Secret for GitOps, credential rotation, or independent
retention outside Helm. The generated Secret is retained alongside the PVC and
reused across direct Helm upgrades when the Helm client can read it. An upgrade
cannot change the bootstrap actor unless the generated map already contains it.
Changing a Secret's data requires a controlled restart
because the server reads bearer credentials at startup. Use least-privilege
Cedar policies. Protect the unauthenticated health endpoints from unnecessary
public access and terminate TLS at your ingress or Gateway.

## Storage and lifecycle

The local bootstrap applies its bundle once and writes a completion marker on
the volume. It refuses a populated root without a marker. For an existing
applied root, set `bootstrap.enabled=false` and supply the matching Secret.
Preserve the original mount path and `cluster` subdirectory when restoring.
The chart-created claim and Secret are retained on Helm uninstall. Confirm the
resources and namespace retention independently of Helm before uninstalling.

The Deployment uses `Recreate` for replacement on Pod template updates. Use one
release per root and avoid forced Pod deletion during storage operations. Stop
the server before an offline mutation or maintenance operation that takes writer
admission. Read replicas, HPA, and overlapping writable replicas are outside
the supported topology.

## Observability

Use `/healthz` for liveness and `/readyz` for aggregate readiness. Logs go to
stdout. Configure native OTLP traces through `extraEnv` if an OTLP HTTP
collector is available. The chart does not install a metrics scraper. Inspect
the graph inventory with an authorized actor for blocked graph details.

## Backup, recovery, and upgrades

Omnigraph 0.18.1 updates serde_json for two security advisories and changes
Studio links to use graph addresses. Upgrade every CLI reading an operator file
before introducing fields only recognized by newer versions. See the
[upstream release](https://github.com/ModernRelay/omnigraph/releases/tag/v0.18.1).

Back up the complete cluster root while writes are quiesced. Preserve the
policy bundle, all graph state, and retained history together. Restore to an
isolated target, use the required original local path when applicable, and
verify representative committed reads before returning the server to service.
Refer to the [operations guide](docs/operations.md) for shutdown, S3, backup,
and upgrade procedures. Read the upstream release notes when changing image
versions.

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| Pod is pending | Node architecture, PVC status, storage class, and selector |
| Bootstrap refuses a populated root | Applied revision and retained admission before retrying |
| Graph inventory is empty | Apply an authorized bundle with at least one graph |
| HTTP 401 or 403 | Bearer token mapping, API contract header, and graph policy |
| S3 startup fails | Root URI and ledger, credentials, region, endpoint, or outstanding writer |
| Route has no endpoints | Server readiness and controller attachment |
| Replacement times out | Shutdown grace budget and upstream retained admission procedure |

## Validation

The CI values cover default bootstrap, a custom graph bundle on different
listener and Service ports, the ESO fake store, both dual-stack ClusterIPs,
and a pre-applied S3 root in a lab. The graph smoke test reads a
committed record after replacing the writer.

### Security Scan: `omnigraph`

| Framework | Score |
| --- | --- |
| MITRE + NSA + SOC2 | **95.45%** |

Rendered-resource scan of the default deployment with Kubescape 4.0.9. The
default allows in-cluster traffic and egress. Configure `networkPolicy` for
your client placement. See [design](DESIGN.md) for the availability boundary.

## Upstream resources

- [Omnigraph release notes](https://github.com/ModernRelay/omnigraph/releases/tag/v0.18.1)
- [Deployment and writer topology](https://github.com/ModernRelay/omnigraph/blob/v0.18.1/docs/user/deployment.md)
- [Cluster configuration and apply](https://github.com/ModernRelay/omnigraph/blob/v0.18.1/docs/user/clusters/index.md)
- [Server API and authentication](https://github.com/ModernRelay/omnigraph/blob/v0.18.1/docs/user/operations/server.md)
