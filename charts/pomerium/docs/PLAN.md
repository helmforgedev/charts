# Pomerium HelmForge chart implementation plan

## Scope

Create the `pomerium` chart against Pomerium v0.34.2. Treat standalone Core and
the native Ingress Controller as distinct deployment modes. Default to a
private, all-in-one Core install with no routed applications. Native controller
mode is explicit and uses upstream CRD and TLS prerequisites. Document product,
edition, version, and experimental API boundaries. Open a HelmForge chart
request issue and link it from the chart PR.

## Priority and evidence

| Phase | Deliverables | Evidence | Estimate |
| --- | --- | --- | --- |
| P1 foundation | Standalone Core, private Service, configuration, probes, and named ports | Protected route smoke on k3d | One session |
| P2 production | TLS exposure, PostgreSQL HA, metrics, ESO, and policy | Multi-replica storage and secret sync on k3d | One or two sessions |
| P3 advanced | Native controller, CRD lifecycle, split roles, and experimental Gateway | TLS ingress reconciliation and exact image validation | Two or more sessions |
| Delivery | Chart and site docs, examples, icon, playground, and PRs | Chart and site gates plus published artifact verification | One session plus CI |

- P1 verifies a protected route and an isolated echo backend before building
  the production and advanced layers.
- P2 covers HTTP edge TLS, hosted or self-hosted Authenticate, PostgreSQL,
  security contexts, NetworkPolicy, PDB, HPA, metrics, OTLP options, ESO,
  and backup/restore guidance.
- P3 covers native Ingress, separate lifecycle for CRDs and the global
  resource, experimental GatewayClass, Core split roles, and Raft maturity.
- Delivery includes DESIGN topology, operational NOTES, CI profiles and
  examples in the chart, plus catalog and navigation in the companion site.

P1 must pass the k3d gate before adding P2 or P3. Prefer separately managed
upstream CRDs with a pinned, documented install when co-ownership would risk
replacement or deletion. An optional chart-rendered custom resource requires
policy-compliant validation against its real schema before release.

Treat native Core configuration and the native controller CR as extension
points so that upstream features do not need a duplicate Helm values model.
Use typed chart values for integration and lifecycle: listeners, Services,
replicas, bootstrap credentials, storage, observability, and Kubernetes
exposure. Document a capability matrix for HTTP and WebSocket traffic, TLS and
mTLS, OIDC, PPL, JWT identity forwarding, TCP and UDP tunnels, native SSH and
MCP where supported by v0.34.2, and the edition gates that apply to each. Give
native Gateway and standalone exposure separate examples. Keep sensitive
settings in an existing Secret or ESO and document the scope of the native
controller's Secret permissions.

## High-impact differentiators

| Impact | Differentiator | Acceptance criteria |
| --- | --- | --- |
| 5/5 | Two Kubernetes deployment paths | Tokenless Core and native Ingress reconciliation |
| 5/5 | Production credential lifecycle | External Secrets and stable shared credentials across replicas |
| 5/5 | Verified security behavior and recovery design | Protected-route denial, real port override, and explicit storage recovery |

## Risks and release gates

- The official binaries use the Community Edition License. Confirm the
  maintainer accepts this baseline before implementation.
- Model Core and controller ports, scopes, and health separately. Avoid
  creating a chart-managed Ingress that points directly to protected backends.
- For storage, prefer an external PostgreSQL service for production and use the
  current HelmForge PostgreSQL chart where an embedded dependency is warranted.
  Require persistent storage for production HA and document backups and restore.
- Use explicit opt-ins and test boundaries for Raft and Pomerium-native Gateway
  features. Document upstream unsupported combinations.
- Full release gates are standards and template checks, explicit scoped
  `make contract-check CHART=pomerium`, full `make validate-chart CHART=pomerium`,
  `make preflight`, `make site-sync-check`, `make org-check`, site build/Playwright,
  and CI and review validation for both PRs.
