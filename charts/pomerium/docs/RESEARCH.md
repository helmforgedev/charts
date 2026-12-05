# Pomerium deployment research

## Upstream baseline

Pomerium is an identity-aware access proxy. Its Authenticate service establishes
identity with OIDC, Authorize evaluates route policies, Proxy handles traffic,
and Data Broker stores authorization context and sessions. The standalone Core
binary can run all services in a Pod or run an individual service. The
Kubernetes Ingress Controller packages Core and its reconciler in the same
official image. The Kubernetes configuration API and Core configuration file
are different interfaces and should have separate chart modes.

Both upstream projects published stable v0.34.2. HelmForge image inspection
confirmed these manifests on Linux amd64 and arm64.

| Workload | Official image | Registry manifest digest |
| --- | --- | --- |
| Standalone Core | `docker.io/pomerium/pomerium:nonroot-v0.34.2` | `sha256:c451b9d0df5205c1e9bc40867e50eb1a01e7c9b1a1900152b43722878c046ea2` |
| Native controller | `docker.io/pomerium/ingress-controller:v0.34.2` | `sha256:1da392b11e5736e74364aef9609927b1dfbfe80088eb96bb0d08d83b86c7c8dd` |

- [Core release](https://github.com/pomerium/pomerium/releases/tag/v0.34.2)
- [Controller release](https://github.com/pomerium/ingress-controller/releases/tag/v0.34.2)
- [Pinned controller configuration](https://github.com/pomerium/ingress-controller/tree/v0.34.2/config)
- [Core image source](https://github.com/pomerium/pomerium/blob/v0.34.2/.github/Dockerfile-release-nonroot)

## Comparison

| Distribution | Configuration model | Operational advantages | Constraints |
| --- | --- | --- | --- |
| Archived official Helm chart | Legacy chart values, old controller integration, and split workloads | Existing Helm release history | Final chart 34.0.1 pins Core v0.22 and is no longer maintained |
| Official controller Kustomize | Native Ingress, global Pomerium resource, optional Gateway API and clustered Data Broker variants | Current pinned upstream reference with explicit CRD ownership variants | Operators manage overlays, cluster resources, credentials, and lifecycle separately |
| Official Core Kustomize and container | Native Core configuration file or environment | Direct feature coverage, including knobs unavailable through the Kubernetes CR | Platform team owns chart integration, exposure, certificates, secrets, and HA |
| Proposed HelmForge chart | Explicit standalone Core and native controller modes | Current official images, guarded values, reusable secret integration, policy/routing tests, and operational docs | Different deployment modes expose only their respective upstream capabilities |

- [Archived Helm repository](https://github.com/pomerium/pomerium-helm)
- [Core manifests](https://github.com/pomerium/install)
- [Native Kubernetes quickstart](https://www.pomerium.com/docs/deploy/k8s/quickstart)
- [Current controller variants](https://www.pomerium.com/docs/guides/helm)

## Capability and production considerations

- Standalone Core should preserve native configuration for route policy, hosted
  and self-hosted Authenticate, OIDC, downstream and upstream TLS, JWT identity,
  non-HTTP tunnels, and version-supported extensions. Licensed control planes
  and separately distributed clients remain separate products.
- HTTPS is required for browser sessions. CONNECT/CONNECT-UDP requires an
  intermediary that supports the corresponding method. Prefer L4 exposure for
  those protocols. Kubernetes Ingress or HTTPRoute must not accidentally direct
  traffic to unprotected upstream Services.
- Core v0.34 uses the Community Edition License for official binaries and
  container images. The same license is embedded in the controller image.
  The upstream free-use eligibility for business entities includes both less
  than USD 10 million in gross revenue and fewer than 100 personnel, including
  affiliates. The source is licensed separately under Apache-2.0. Keep the chart
  license and image terms distinct, and refer operators to the official terms.
- A memory Data Broker is suitable for a single non-durable replica. PostgreSQL
  provides shared persistent state. Raft has different quorum, storage, stable
  identity, transport, and recovery requirements and needs separate evidence.
- Native controller RBAC includes access to monitored Kubernetes resources and
  Secrets. Core needs no Kubernetes API token. Reuse an existing TLS Secret or
  external certificate workflow, and keep sensitive configuration out of
  ConfigMaps. Document credential stability and rotation. A namespace watch
  filter is not a substitute for an RBAC boundary. Native controller bootstrap
  secrets use 32 raw bytes for each of the cookie and shared secret keys.
- Native GatewayClass support is experimental and partial. Keep this distinct
  from exposing standalone Core behind an existing Gateway through HTTPRoute.
- Startup, readiness, and liveness differ by architecture. Expose metrics only
  on the private Service and validate custom listener ports on the real process.

- [Core configuration and service modes](https://www.pomerium.com/docs/internals/configuration)
- [Data Broker storage](https://www.pomerium.com/docs/internals/data-storage)
- [Non-HTTP tunneling](https://www.pomerium.com/docs/capabilities/non-http)
- [Gateway API capability limits](https://www.pomerium.com/docs/deploy/k8s/gateway-api)
- [Official binary licensing change](https://www.pomerium.com/docs/overview/upgrading)
- [Community Edition License](https://github.com/pomerium/pomerium/blob/v0.34.2/licenses/POMERIUM-COMMUNITY-LICENSE-1.0.txt)
- [Controller image license](https://github.com/pomerium/ingress-controller/blob/v0.34.2/licenses/POMERIUM-COMMUNITY-LICENSE-1.0.txt)
- [Official press assets](https://www.pomerium.com/about)
