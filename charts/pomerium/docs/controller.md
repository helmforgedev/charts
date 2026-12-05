# Kubernetes Ingress Controller

Use native mode when application teams manage protected application routing
with Kubernetes objects. The controller discovers selected resources and
feeds routes to the embedded Core proxy. The root of its configuration is
one cluster-scoped `Pomerium` custom resource per controller configuration.

## Prerequisites

- An operator-owned installation of the Pomerium CRDs pinned to the controller.
- The bootstrap Secret holding raw shared and cookie keys.
- TLS certificates covering application hostnames and the chosen Authenticate host.
- A platform-approved IngressClass and Kubernetes Service exposure.
- Gateway API CRDs when enabling the experimental native Gateway provider.

Use the upstream CRD kustomization without deploying its workload twice.

```bash
kubectl apply -k 'github.com/pomerium/ingress-controller/config/crd?ref=v0.34.2'
kubectl wait --for=condition=Established crd/pomerium.ingress.pomerium.io --timeout=60s
kubectl wait --for=condition=Established crd/policyfilters.gateway.pomerium.io --timeout=60s
```

Keep those CRDs under one owner independent of the release. Deleting a CRD
deletes its custom resources, including configuration belonging to other
applications. Export the live resources and inspect CRD schema and conversion
changes before applying a replacement version.

## Bootstrap

The controller expects raw 32-byte values in Secret data for `shared_secret`
and `cookie_secret`. That contract differs from the base64 text read by
standalone Core. Generate and store each key independently. For a real
installation, keep keys in a Secret management system across cluster restore.

```bash
kubectl create namespace pomerium
umask 077
openssl rand -out shared_secret 32
openssl rand -out cookie_secret 32
kubectl -n pomerium create secret generic bootstrap \
  --from-file=shared_secret --from-file=cookie_secret
kubectl -n pomerium create secret tls proxy-tls \
  --cert=fullchain.pem --key=privkey.pem
```

Create a cluster-scoped configuration that references namespaced Secrets.
For Hosted Authenticate, explicitly use the hosted mode documented upstream
or omit the Authenticate configuration and retain the upstream default.

```yaml
apiVersion: ingress.pomerium.io/v1
kind: Pomerium
metadata:
  name: global
spec:
  secrets: pomerium/bootstrap
  certificates:
    - pomerium/proxy-tls
  runtimeFlags:
    product_analytics: false
```

```bash
kubectl apply -f global.yaml
helm upgrade --install pomerium helmforge/pomerium \
  --namespace pomerium -f controller.yaml --wait
kubectl get ingressclass
kubectl describe pomerium global
```

Use [the controller values example](../examples/controller.yaml).
If an existing IngressClass is under platform ownership, set
`controller.createIngressClass=false` and configure its existing controller
identifier. The class name on application Ingresses and the controller
identifier in `IngressClass.spec.controller` are different strings.

## A protected Ingress

```yaml
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: reports
  namespace: analytics
  annotations:
    ingress.pomerium.io/policy: |
      - allow:
          and:
            - email:
                is: viewer@example.com
spec:
  ingressClassName: pomerium
  tls:
    - hosts:
        - reports.example.com
      secretName: reports-tls
  rules:
    - host: reports.example.com
      http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service:
                name: reports
                port:
                  number: 8080
```

The backend Service and Ingress TLS Secret belong to the Ingress namespace.
Global certificates may instead be referenced by namespace/name on the
Pomerium resource. Do not rely on the default class in a cluster with other
Ingress providers.

The controller's policy annotation supports native PPL. Review who can
create or edit Ingresses in watched namespaces. In particular, control who may
enable public unauthenticated access, alter traffic destinations, or change
TLS upstream validation. Scope release ownership and application ownership
to separate roles.

## Native Gateway API

Enable `controller.gatewayAPI.enabled` to run the experimental upstream
provider and create a GatewayClass. The chart's standalone
`gatewayAPI.httpRoutes` values do not apply to this mode.

```yaml
mode: controller
controller:
  configName: global
  gatewayAPI:
    enabled: true
    createClass: true
    gatewayClassName: pomerium-gateway
```

Create an HTTPS Gateway, HTTPRoute, and Pomerium PolicyFilter and attach the
filter to the route. Reference an approved TLS Secret in the Gateway.
Attach routes to backend application Services, never back to the proxy Service
of the same controller.

```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata:
  name: application-edge
  namespace: analytics
spec:
  gatewayClassName: pomerium-gateway
  listeners:
    - name: https
      hostname: reports.example.com
      port: 443
      protocol: HTTPS
      tls:
        mode: Terminate
        certificateRefs:
          - name: reports-tls
---
apiVersion: gateway.pomerium.io/v1alpha1
kind: PolicyFilter
metadata:
  name: reports-viewer
  namespace: analytics
spec:
  ppl: |
    allow:
      and:
        - email:
            is: viewer@example.com
---
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: reports
  namespace: analytics
spec:
  parentRefs:
    - name: application-edge
      sectionName: https
  hostnames:
    - reports.example.com
  rules:
    - filters:
        - type: ExtensionRef
          extensionRef:
            group: gateway.pomerium.io
            kind: PolicyFilter
            name: reports-viewer
      backendRefs:
        - name: reports
          port: 8080
```

Follow the [current Gateway API limits](https://www.pomerium.com/docs/deploy/k8s/gateway-api).
Native HTTPRoute support does not confer all Gateway API conformance
capabilities. In particular, do not replace a separate Gateway solely because
its Kubernetes API accepts the same object names.

## Storage and replicas

This chart manages a single controller Pod. PostgreSQL storage can be
configured in the externally owned Pomerium resource, using a namespace/name
Secret reference with a key named `connection`. Use provider TLS settings and
protect the database with its own availability and backup plan.

For a controller architecture using file-backed storage or the upstream MCP
preset, mount an externally owned PVC using `extraVolumes` and
`extraVolumeMounts`, and set the corresponding file path on the global
Pomerium resource. Keep a single writer and review the
[upstream MCP shape](https://github.com/pomerium/ingress-controller/tree/v0.34.2/config/pomerium-mcp).

For clustered Raft storage, use the
[pinned upstream controller variants](https://github.com/pomerium/ingress-controller/tree/v0.34.2/config).
Raft requires stable identities, per-member storage, peer TLS, stable DNS and
quorum-safe upgrades. It is not equivalent to increasing the Deployment replica
count, and the Helm chart does not own that native Raft topology.

## Native SSH, HTTP redirects, and QUIC

The optional controller Service ports expose the corresponding upstream
listener. Routes, host keys, and authorization settings belong to the native
configuration and are not created by toggling a Service port.

For SSH, expose TCP and validate the user and server certificates according to
the native SSH docs. For QUIC and HTTP/3, expose UDP on the same public port as
HTTPS and verify that your cloud load balancer supports mixed protocols.
For HTTP redirects, check that the external HTTPS port is one clients can
reach and that upstream redirects preserve the intended hostname.
The upstream controller always binds its redirect listener.
`controller.redirect.enabled` controls whether the chart publishes that
listener through the client-facing Service.

The all-in-one controller requires a metrics bind address in host:port format.
With `metrics.enabled: false`, its metrics listener binds to Pod loopback and
the chart skips the metrics Service. The metrics port must remain distinct
from the controller's other process ports.

## RBAC and migrations

Native mode uses a dedicated ServiceAccount. Its ClusterRole includes
cross-namespace Secret reads, patches and deletion that upstream uses during
TLS reconciliation. The watched namespace filter controls reconciliation scope
but does not shrink those credentials. The upstream informer requires read
access to Certificate resources when the CRD is present. Enable
`controller.certManager.enabled` for the Certificate create and delete
permissions used by certificate automation, and enable Gateway RBAC only
when using that provider.

Existing upstream installs need a planned handoff. Reuse the operator-owned
CRDs and global configuration, and transition class ownership deliberately.
Avoid starting two controllers for the same class identifier and resource set.
Keep the old proxy available until a canary route passes a browser login,
then migrate DNS or the load-balancer binding.
