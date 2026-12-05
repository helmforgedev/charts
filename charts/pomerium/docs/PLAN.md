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
| P1 foundation | All-in-one Core, typed settings and native configuration, secure container, DNS-first discovery, private Service, named ports, startup/readiness probes and Secret references | Helm lint, rendered contract, and k3d proxy test with a protected route and an isolated echo backend | One implementation session |
| P2 production | TLS and exposure, hosted or self-hosted Authenticate, PostgreSQL HA, security contexts, NetworkPolicy, PDB and HPA ownership, metrics, ServiceMonitor, OTLP configuration, ESO, and documented database backup/restore | k3d with TLS, custom ports, ESO sync, and PostgreSQL-backed multi-replica runtime. Confirm that an unauthenticated request never reaches the protected backend | One or two sessions |
| P3 advanced | Native controller as an opt-in mode, upstream RBAC and CRD lifecycle, native Ingress and experimental GatewayClass policy, Core split-role configuration and upstream-native extensions, Raft maturity assessment | k3d policy and reconciliation tests for supported modes, real CRD schema validation and removal/upgrade behavior, and tests against exact upstream image versions | Two or more sessions depending on upstream behavior |
| Delivery | Chart README and guides, DESIGN with Mermaid, examples, operational NOTES, tests, CI profiles, site catalog and navigation, official icon, playground and companion PR | Chart and site gates, published OCI and Helm artifact verification once merge is approved | One session plus CI |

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
| 5/5 | Two current Kubernetes deployment paths with separate API ownership | Core works without Kubernetes credentials. Controller uses the official classes and reconciles a selected route in an isolated test |
| 5/5 | Production identity and credential lifecycle | External Secrets or existing Secrets work without embedding credentials in a ConfigMap. Shared authentication state is stable across replicas and restarts |
| 5/5 | Verified security behavior and state recovery | Unauthenticated clients are blocked from reaching protected upstreams. A configured client-facing port reaches the real listener. Restore and session behavior are explicitly tested or documented for each storage mode |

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
