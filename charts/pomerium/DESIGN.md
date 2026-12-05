# Pomerium chart design

## Scope

Deploy upstream Pomerium Core or the native Kubernetes Ingress Controller.
The chart owns the application workload and its Kubernetes integration.

## Architecture

```mermaid
flowchart LR
    Client --> Edge["Private Service or TLS edge"]
    Edge --> Proxy["Pomerium Proxy"]
    Proxy --> Authorize["Authorize and PPL"]
    Authorize --> DataBroker["Data Broker"]
    Proxy --> Backend["Private application Service"]
    Client --> Authenticate["Authenticate"]
    Authenticate --> IdP["OIDC identity provider"]
    Authenticate --> DataBroker
```

## Decisions

Core's all-in-one Pod avoids exposing internal gRPC by default. A separate
named container port provides startup, readiness, and liveness health.
Kubernetes client Services target the application listener by name.

The native controller is a separate mode. The platform owns the CRDs and the
cluster-scoped Pomerium object. Managing those independently prevents release
uninstall from removing data shared by multiple controllers.

## Configuration

Generated non-sensitive Core options travel through a ConfigMap. Secret
references supply identity credentials, certificates, or a complete native
config. The Pod config checksum covers only consumed ConfigMap payload.

## Security boundary

The official nonroot image uses UID 65532, no API token, a read-only
root filesystem, dropped Linux capabilities, and dedicated temporary storage.
Legacy Kubernetes Service environment-variable injection is disabled by
default. Route policy and ingress exposure remain operator decisions.

## Production boundary

The default memory Data Broker is ephemeral. Application state is kept in the
protected backend, outside the chart. Preserve the route configuration and
authentication Secrets using your configuration and secret management tooling.
Core can use a single file-backed volume or multiple replicas with shared
PostgreSQL. Native controller data settings belong to its upstream Pomerium CR.

## Upgrade strategy

Keep route hosts, cookie keys, shared keys, and TLS trust stable while rolling
the deployment. Confirm an unauthenticated request is rejected and an approved
identity continues to reach the application after the change.

## Observability boundary

Collect Pomerium and Envoy logs and track route denials, upstream transport
errors, and TLS failures separately. Avoid external exposure of the probe port.

## Limitations

Native Gateway API is experimental and uses the subset implemented upstream.
External OIDC provider registration and public DNS are deployment
prerequisites. Test both successful and unsuccessful identity paths against
the actual provider.

## Non-goals

The chart does not distribute Pomerium's commercial control plane, agent
clients, identity provider, or a public network edge controller. It does not
manage the lifecycle of upstream cluster-scoped CRDs.

## Testing

The k3d route fixture tests a PPL identity requirement and a publicly
accessible test-only route against an isolated upstream. It verifies a
non-default Pomerium listener and confirms an unauthenticated request does not
reach the protected upstream.
