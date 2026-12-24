# Pomerium

Pomerium authenticates users, evaluates a policy for each route, and proxies
permitted traffic to private applications. A typical deployment uses OIDC for
identity, Pomerium Policy Language (PPL) for authorization, and Kubernetes
Services for application discovery.

## Installation

```bash
helm repo add helmforge https://repo.helmforge.dev
helm repo update helmforge
helm upgrade --install pomerium helmforge/pomerium --namespace pomerium --create-namespace
```

The OCI package is available at
`oci://ghcr.io/helmforgedev/helm/pomerium`. The default deployment runs
standalone Core and creates a ClusterIP. It defines no application routes and
does not make protected applications public.

## Licensing and compatibility

The HelmForge chart and the upstream source use Apache-2.0. Official Pomerium
images from v0.34 use the Pomerium Community Edition License. Review the
[upstream license](https://github.com/pomerium/pomerium/blob/v0.34.3/licenses/POMERIUM-COMMUNITY-LICENSE-1.0.txt)
and the [publisher's announcement](https://www.pomerium.com/blog/we-are-changing-how-we-license-pomerium-builds)
before choosing the prebuilt images. Enterprise or hosted service terms and
entitlements are separate from installing this chart.

## Architecture

The default process runs Authenticate, Authorize, Proxy, and Data Broker. Its
probes use an independent HTTP listener. The client Service routes to a named
target port, so changing the Service port does not change the process listener.
See [DESIGN.md](DESIGN.md) for topology and operating boundaries.

## Deployment scenarios

| Scenario | Use when | Guide |
| --- | --- | --- |
| Single Core behind private networking | An operator manages routes and starts with one instance | [Core and OIDC](docs/core.md) |
| Core with PostgreSQL | Sessions need persistence and multiple Core replicas share a database | [Production deployment and recovery](docs/operations.md) |
| Native Kubernetes controller | Application teams configure Ingress or the experimental Gateway provider | [Native controller](docs/controller.md) |
| Core with persistent file backend | One durable Pod is sufficient and a PostgreSQL service is not warranted | [File backend example](examples/file-storage.yaml) |

## Capability matrix

| Capability | Core | Native controller |
| --- | --- | --- |
| HTTP, WebSocket, OIDC, policy, and identity headers | Native YAML | Global configuration and application route annotations or policies |
| HTTPS and upstream TLS | TLS Secret or native settings | Global or Ingress TLS Secrets and upstream service settings |
| Hosted and self-hosted Authenticate | Native configuration | Global Pomerium resource |
| Kubernetes Ingress | Existing edge may target Core | Controller reconciles matching application Ingresses |
| Gateway API | HTTPRoutes target Core through an existing edge | Experimental provider reconciles HTTPS Gateways and HTTPRoutes |
| TCP and UDP tunnels | Native routes and a compatible L4 edge | Native route/configuration support varies by protocol |
| Native SSH | Native config and dedicated TCP exposure | Optional TCP Service port and native config |
| MCP | Native config and route policy | Upstream features vary by configuration and storage mode |
| Data Broker persistence | Local PVC for one replica or PostgreSQL for shared state | PostgreSQL configured in the external global resource |
| Enterprise or hosted control planes | Upstream product and license boundary | Upstream product and license boundary |

See the deployment guides for explicit unsupported combinations. A chart
installation alone does not grant commercial feature entitlements.

## Configure a protected route

Define a stable DNS name for the proxy and use a certificate that covers the
route. A route's `from` is the public URL and its `to` is the reachable
upstream URL. In Kubernetes, use the upstream Service DNS name. Do not point
the public DNS name directly at the application or give the application a
second public endpoint that bypasses its policy.

```yaml
tls:
  existingSecret: pomerium-proxy-tls
config:
  routes:
    - from: https://grafana.example.com
      to: http://grafana.monitoring.svc.cluster.local:80
      policy:
        - allow:
            and:
              - email:
                  is: operator@example.com
```

An unauthenticated client is redirected to Authenticate or denied according
to the protocol and the route policy. A redirect only verifies the initial
decision. Test an allowed identity and a denied identity with your provider
before exposing production routes.

## Secrets and native options

When `auth.existingSecret` is set, supply `shared-secret` and `cookie-secret`
as base64-encoded 32-byte values in the Secret's string fields. Generate them
separately and store them securely. Pomerium expects the decoded Kubernetes
Secret to contain the base64 text. Keep both values stable across rollouts.

`config.options` accepts native non-sensitive Core YAML. If your deployment
needs a complete configuration with confidential settings, create a Secret
outside Helm and reference it with `config.existingSecret`. The chart mounts
that file. Process listener and probe ports remain chart-managed.

## Security

Both workloads run as non-root with a read-only root filesystem, dropped
capabilities, and an explicit writable temporary volume. Only native controller
mode needs a Kubernetes API token. The native controller reads Kubernetes
Secrets to reconcile TLS and authentication settings. Review the ClusterRole
before enabling it on a shared cluster.

## TLS and exposure

For direct HTTPS, set `tls.existingSecret` to a Kubernetes TLS Secret and
keep `config.insecureServer` disabled. Pomerium can also use its native
certificate configuration in a Secret-backed config file. When a trusted
edge terminates TLS, use HTTP between the edge and Core only if that hop is
private and appropriately controlled. Keep the externally advertised URL HTTPS.

## Operating the deployment

Check readiness, the client Service and route DNS first. Authentication and
policy logs identify whether a request reached the proxy or was denied.
Service annotations apply only to the client Service. Common annotations are
applied to resource metadata, and changes to generated application config
trigger a Pod rollout.

## Observability

Enable `metrics.enabled` for a private Prometheus Service. A cluster with
Prometheus Operator can enable `metrics.serviceMonitor.enabled` and set
`metrics.serviceMonitor.labels` to match the Prometheus resource selector.
Pomerium's native log and tracing settings remain available in Core's generated
options or in the external configuration used by Kubernetes controller mode.

The upstream health endpoints report startup, readiness, and liveness separately.
Use them internally. Do not publish them through the identity proxy or assume
they evaluate the behavior of a specific route.

## Storage and recovery

Memory storage makes local evaluation easy. Use one replica only and expect
sessions to be lost on restart. File-backed storage uses a Retain-on-uninstall
PVC and a single Pod. PostgreSQL is the Core backend for persistent shared
state. Back it up at the database layer and rehearse restoration separately
from this release. Preserve the Secret material that signs and encrypts
sessions together with the database.

## Upgrade and migration

Pomerium 0.34.3 hardens internal gRPC authorization and upstream MCP OAuth
callbacks. In split-service installations, upgrade every Proxy before
Authorize. MCP clients must authorize again, and explicitly configured HTTP
and gRPC listener addresses must differ. PostgreSQL storage now serializes
record-change writes to prevent missed synchronization events. See the
[upstream release](https://github.com/pomerium/pomerium/releases/tag/v0.34.3)
and the [upgrade guide](https://www.pomerium.com/docs/deploy/upgrading).

Move from the archived upstream Helm chart by creating and testing a new
release. Confirm which upstream resources have existing owners and map the
old routes, authentication settings, and database references to the new
release. Do not use `--reuse-values` across two different charts. Keep the
original release and credentials available until the destination returns the
expected allow and deny decisions. See the [operations guide](docs/operations.md).

## Troubleshooting

Use the [troubleshooting runbook](docs/operations.md#troubleshooting) for
probes, certificate errors, route selection, denied requests, login loops,
PostgreSQL, Secret rotation, and Gateway reconciliation.

## Values

| Setting | Default | Purpose |
| --- | --- | --- |
| `image.tag` | `nonroot-v0.34.3` | Pinned official Core image |
| `enableServiceLinks` | `false` | Re-enable legacy Kubernetes Service environment variables |
| `containerPorts.http` | `8443` | Client-facing listener inside the Pod |
| `containerPorts.health` | `28080` | Kubelet health listener |
| `service.type` | `ClusterIP` | Client Service type |
| `service.port` | `443` | Service port |
| `config.existingSecret` | empty | Optional externally owned native configuration |
| `config.routes` | empty | Native route definitions |
| `auth.existingSecret` | empty | External shared and cookie credentials |
| `tls.existingSecret` | empty | Client-facing TLS Secret |

## Validation scenarios

The local k3d suite covers the default Core release, protected and public
fixture routes on a custom listener, dual-stack Service, private metrics,
Ingress/HTTPRoute manifests, External Secrets, file-backed startup,
multiple Core Pods sharing PostgreSQL, and native controller routing over
verified TLS. The controller fixture requires the pinned upstream CRDs in the
lab and OpenSSL to issue the fixture certificate.

Run the full suite with `make validate-chart CHART=pomerium` from HelmForge
Ops. It applies profile fixtures automatically. For a standalone install check
with `test.sh`, provision the matching PVC or PostgreSQL fixture first.
Run the following from the charts repository with the lab context selected.

```bash
profile=file-storage-values # Alternatively, use postgres-ha-values.
namespace=hf-test-pomerium
kubectl create namespace "$namespace" --dry-run=client -o yaml | kubectl apply -f -
kubectl -n "$namespace" apply -f "charts/pomerium/ci/fixtures/$profile.yaml"
./test.sh pomerium --runtime --namespace "$namespace" --values "charts/pomerium/ci/$profile.yaml"
```

### Security Scan: `pomerium`

| Framework | Score |
| --- | --- |
| MITRE + NSA + SOC2 | **95.45%** |

Rendered-resource scan of the default Core configuration with Kubescape 4.0.13.
Review `networkPolicy` for the placement of clients, metrics, DNS, OIDC,
storage, and route backends in your cluster.

## Upstream resources

- [Core deployment](https://www.pomerium.com/docs/deploy/core)
- [Kubernetes deployment](https://www.pomerium.com/docs/deploy/k8s/quickstart)
- [Architecture and configuration](https://www.pomerium.com/docs/internals/configuration)
- [Non-HTTP protocols](https://www.pomerium.com/docs/capabilities/non-http)

## Chart development

The [research comparison](docs/RESEARCH.md) records the upstream baseline and
the Helm chart comparison. The [implementation plan](docs/PLAN.md) records the
ordered validation and release gates. See the [operations guide](docs/operations.md)
for the operational behavior in the resulting chart.
