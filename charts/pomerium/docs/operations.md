# Production operations

## Design an availability target

Choose one of three Core storage modes before creating a production route.
Memory is disposable, file storage is durable on one Pod, and PostgreSQL is
shared across replicas. A Kubernetes replica count is not a data durability
setting. For continuity of sessions, preserve the backend and the same
cookie and shared authentication keys.

| Mode | Core replica limit | Restore source |
| --- | --- | --- |
| Memory | One | Route and Secret configuration only |
| File | One | Consistent volume snapshot and the original Secrets |
| PostgreSQL | Multiple | Database restore and the original Secrets |

Document the acceptable session interruption, the exact database/Snapshot
recovery procedure, and who controls the keys. Exercise recovery in an
isolated namespace before changing the storage backend in production.

## PostgreSQL setup

Provision a dedicated database and database role. A managed database or the
[HelmForge PostgreSQL chart](https://helmforge.dev/docs/charts/postgresql/)
can supply the backend. Pomerium needs permission to initialize or migrate its
own schema. Keep that account out of administrative roles in shared databases.

Use TLS with server verification. Store the DSN in the external Secret under
`connection` unless you choose a different `storage.secretKey`.

```text
postgresql://pomerium:<encoded-password>@database.example.net:5432/pomerium?sslmode=verify-full
```

Ensure the trust chain used by the Pomerium image trusts the database endpoint.
If you need native client or CA parameters, use an externally authored config
and mount the corresponding resources with the approved deployment approach.
The same database and authentication Secret must be visible to every replica.

```yaml
replicaCount: 2
auth:
  existingSecret: pomerium-session-keys
storage:
  type: postgres
  existingSecret: pomerium-postgres
pdb:
  enabled: true
  maxUnavailable: 1
```

Use the [PostgreSQL HA example](../examples/postgres-ha.yaml) as a starting
point. It includes preferred anti-affinity for a release named `pomerium`.
Use strict topology placement only when the cluster can satisfy it
during maintenance.

## Enable autoscaling deliberately

Core's HPA requires PostgreSQL and stable authentication keys. CPU
utilization targets depend on requests, so size the CPU request before
choosing a percentage. Verify the cluster Metrics API has data. An HPA with
an unknown metric leaves the minimum replica count in effect but cannot select
a useful scale-out decision.

```yaml
autoscaling:
  enabled: true
  minReplicas: 2
  maxReplicas: 5
  targetCPUUtilizationPercentage: 70
```

Test the loss of one replica and check client login and upstream requests
while the remaining replica serves traffic. A disruption budget applies to
voluntary eviction. It does not preserve sessions if the database or all
Pods are lost. Review database connections, memory, and latency before
increasing the upper bound.

## File-backed storage

Use file mode for a single durable installation and a storage class with
appropriate latency, access controls, backup tooling, and encryption at rest.
The chart uses an exclusively consumed ReadWriteOnce claim. With an existing
claim, the operator manages provision and retention. A chart-created claim
uses the Helm keep policy, so uninstall does not automatically delete it.

```yaml
storage:
  type: file
  storageClassName: encrypted-rwo
  size: 8Gi
```

File mode uses `Recreate` so a rollout does not open the data with two Core
Pods. Plan downtime at upgrade and snapshot time. Do not switch the same
volume back and forth between unrelated revisions without checking upstream
data-format compatibility.

Single-replica PostgreSQL also uses `Recreate` when no external authentication
or native configuration Secret is supplied. Session continuity through rolling
updates requires a shared database and stable shared and cookie keys.

## Secret lifecycle

Treat the shared secret and cookie key as separate controls. Generating a new
cookie key can invalidate active sessions. Generating a new shared key can
break internal authentication or transport when components mix old and new
material. Use a coordinated rollout with a consistent configuration across
all Pods. Document which key versions are needed to roll back.

The chart checksum triggers a rollout for generated Core configuration changes.
Common annotations do not change the application configuration checksum. When
changing an externally managed Secret, check the app's reload mechanism or
roll out Pods explicitly. Once the change is visible, validate that both a
permitted and denied user have the expected outcomes.

## External Secrets Operator

Use `externalSecrets.items[].spec.target.name` to connect an upstream secret
to the exact name expected by `auth.existingSecret`, `storage.existingSecret`,
or `config.existingSecret`. A provider object key and a Kubernetes Secret key
can be different. Explicit mapping makes rotation and audit readable.

```yaml
auth:
  existingSecret: pomerium-session-keys
externalSecrets:
  enabled: true
  refreshInterval: 15m
  items:
    - name: auth
      spec:
        secretStoreRef:
          name: production-secrets
          kind: ClusterSecretStore
        target:
          name: pomerium-session-keys
          creationPolicy: Owner
        data:
          - secretKey: shared-secret
            remoteRef:
              key: platform/pomerium
              property: shared_secret
          - secretKey: cookie-secret
            remoteRef:
              key: platform/pomerium
              property: cookie_secret
```

Check readiness without displaying secret contents:

```bash
kubectl -n pomerium get externalsecrets
kubectl -n pomerium wait externalsecret/pomerium-auth \
  --for=condition=Ready --timeout=60s
kubectl -n pomerium rollout status deployment/pomerium
```

## Network policy

Select the allowed proxy clients with `networkPolicy.clientPeers`. An empty
list leaves the client port open to CNI-visible sources, so constrain it if
the proxy sits behind a dedicated edge. Under this policy, metrics are denied
until `metricsPeers` explicitly matches the scraper. Keep a separate rule
for egress to a managed identity provider and any cloud service endpoints.

A restricted egress policy needs routing to all required dependencies.

- DNS for Service discovery, OIDC, and database resolution.
- HTTPS to the identity issuer and hosted Authenticate when applicable.
- Protected backend Services and namespace selectors.
- PostgreSQL over the configured port when selecting shared storage.
- The Kubernetes API when enabling native controller mode.
- OTLP or other telemetry endpoints when configured.

Use complete Kubernetes NetworkPolicy peers and port rules in
`networkPolicy.extraEgress`. Do not assume an empty list implicitly permits
DNS or any other dependency when egress is restricted. Validate your CNI's
treatment of external network addresses and service translation.

## Monitoring and diagnostics

Configure a scrape grant from Prometheus to the private metrics Service.
Metrics may contain deployment and upstream metadata. Audit access to the
monitoring namespace and avoid a public endpoint for metric collection.

```yaml
metrics:
  enabled: true
  servicePort: 9090
  serviceMonitor:
    enabled: true
    labels:
      release: monitoring
```

Use the appropriate logging and OTLP options for the pinned Core version.
Send telemetry to a trusted destination and review data-handling obligations
for usernames, email, route paths, and identifiers before expanding retention.

Alert on upstream errors separately from policy denials. During a rollout,
watch readiness, connection errors from the data broker, and an end-to-end
canary route with a synthetic identity.

## Backup and restore

Back up the database or file volume with the respective platform's tooling.
For PostgreSQL, record the backup timestamp and the schema/application version,
then test that both data and credentials are usable after a restore. Consider
whether an incident requires discarding affected sessions rather than
restoring them.

For file storage, coordinate quiescence or follow the CSI snapshot guarantees
provided by your storage system. A live filesystem copy is not a proof of a
consistent database. Kubernetes YAML exports containing Secret material must
be encrypted and access-controlled just like the live keys.

Recommended restore sequence:

1. Restore configuration and TLS references in an isolated namespace.
2. Restore the storage backend and verify its state independently.
3. Attach the intended authentication key versions.
4. Bring up a single Core replica and wait for readiness.
5. Verify a login, a policy denial, and access to the real upstream.
6. Increase replicas only for a supported shared backend.
7. Cut over client DNS or the load balancer after recording the evidence.

Test the original restore procedure from scratch. A restore that relies on
credentials still present in the current cluster does not prove you can recover
after losing that cluster.

## Upgrade checklist

- Confirm the published chart and application release notes.
- Check CRD owners and review upstream changes before controller upgrades.
- Review the effective Helm values and the expected Pod strategy.
- Verify availability of the old credentials and last recoverable backup.
- Use a canary route or staged DNS cutover for multi-system migrations.
- Verify health, login, route-policy decisions, and storage after the rollout.
- Keep the rollback path available until the new version is stable.

For rollback, expect tight coupling between the application and stored schema.
Check the upstream downgrade policy before rolling back to a binary that may
not understand data written by a newer version.

## Troubleshooting

### Startup is not ready

Inspect `/startupz` and the application logs. No Data Broker, missing Secrets,
misconfigured listeners, unwritable directories, and unstable mount access are
different failures. Check the rendered configuration and the process address.

### The browser reports a certificate mismatch

Verify request SNI, the certificate SAN list, and the load balancer's
termination mode. At a shared edge, ensure the correct certificate is selected
for the protected route host and the Authenticate host.

### Login enters a redirect loop

Compare actual HTTPS hosts with the advertised URLs and callback registration.
Ensure every replica has the same key material, the browser accepts the
session cookie, and the edge preserves the host and scheme appropriately.

### A valid identity receives a 403

Check the particular route and the claims supplied to authorization. Compare
the configured policy criteria with what the identity provider asserts. Avoid
making the whole route public while diagnosing missing claims.

### An unauthenticated request reaches an application

Inspect application-side exposure and enforce that clients cannot bypass
Pomerium. Check for an explicit public route or a direct edge-to-backend rule.
Reproduce on an isolated request path before exposing the application again.

### An authorized request receives a 502

Verify backend DNS, port, endpoints, protocol scheme, and TLS trust. Compare
connectivity from the Pomerium Pod namespace with what the backend expects.
Review NetworkPolicy before changing route configuration.

### ExternalSecret is Ready but configuration is wrong

Verify target key names, consumed mount paths and the expected format.
Standalone Core's shared and cookie key files contain base64 text. The native
controller's bootstrap Secret contains raw 32-byte values. A correct Kubernetes
Secret sync does not imply the application accepts the payload.

### PostgreSQL connections fail

Check the application's TLS trust, DSN encoding, database role/schema rights,
and network path. Keep sslmode verification enabled in production. Check DB
and Pomerium logs together for the first failing stage of connection setup.

### Session state is lost after a restart

Confirm the storage mode and whether the original keys were mounted. Memory
state is intentionally volatile. For file storage, verify the claim and mount
path are unchanged. For PostgreSQL, check that all Pods use the same database.

### An Ingress is ignored

Verify the selected IngressClass, its identifier, the controller watch scope,
Secret references, and backend Service. Inspect the global Pomerium resource
and Ingress events for reconciliation errors.

### A Gateway route is not accepted

Check the opt-in controller flag, GatewayClass ownership, HTTPS listener,
route parent binding, backend and PolicyFilter references. Consult the
upstream support matrix when a Kubernetes-valid match is not implemented.

### HTTP works and tunneling fails

Inspect the full chain for proxy support of CONNECT or CONNECT-UDP, TLS
termination behavior, and client protocol versions. Try a direct approved L4
route in a test environment so the intermediary can be evaluated separately.
