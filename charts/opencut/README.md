# OpenCut Helm Chart

OpenCut is an open-source video editor. This HelmForge chart deploys the
OpenCut web application with PostgreSQL and Redis dependencies, plus a
Redis-over-HTTP bridge required by the upstream application runtime.

## Features

- HelmForge-maintained `docker.io/helmforge/opencut:v0.3.0` image.
- PostgreSQL and Redis subcharts for a turnkey install.
- `serverless-redis-http` bridge for `UPSTASH_REDIS_REST_*` compatibility.
- External Redis REST endpoint support when the in-cluster bridge is disabled.
- External Secrets Operator integration for external database credentials.
- Gateway API, Ingress, dual-stack Service support, HPA, PDB, NetworkPolicy,
  schema, and Helm tests.
- Production, external-service, and networking guides with runnable examples.

## Architecture

The OpenCut web Deployment listens on `containerPorts.http` and connects to
PostgreSQL plus an Upstash-compatible Redis HTTP endpoint. By default, the
release owns HelmForge PostgreSQL and Redis subcharts and runs a dedicated
`serverless-redis-http` bridge. The Service ports remain independent of both
process listener ports. See [DESIGN.md](DESIGN.md) for trust boundaries and
dependency modes.

## Install

```bash
helm install opencut oci://ghcr.io/helmforgedev/helm/opencut \
  --set opencut.siteUrl=https://opencut.example.com \
  --set opencut.betterAuthSecret="$(openssl rand -hex 32)"
```

## Examples

### External Database

```yaml
postgresql:
  enabled: false

database:
  external:
    host: postgres.example.com
    name: opencut
    username: opencut
    existingSecret: opencut-db
    existingSecretPasswordKey: database-password
```

## Bundled Subcharts

The chart uses the HelmForge PostgreSQL and Redis subcharts by default. OpenCut
derives connection hosts and Secret names from the same `nameOverride`,
`fullnameOverride`, and architecture settings used by those dependencies. Redis
standalone mode connects through the client Service, while Redis replication
mode connects the HTTP bridge to the primary Service.

## Networking

Ingress uses the HelmForge-standard `ingress.ingressClassName` key:

```yaml
ingress:
  enabled: true
  ingressClassName: traefik
  hosts:
    - host: opencut.example.com
      paths:
        - path: /
          pathType: Prefix
```

Gateway API support is exposed through a single `gateway` block:

```yaml
gateway:
  enabled: true
  parentRefs:
    - name: public
  hostnames:
    - opencut.example.com
```

NetworkPolicy can append full custom web egress rules while keeping the generated
DNS, database, Redis HTTP bridge, and HTTPS egress rules:

```yaml
networkPolicy:
  enabled: true
  extraEgress: []
```

`commonAnnotations` applies shared metadata to every chart-owned resource.
Resource-specific annotations for Services, Ingress, Gateway API, and
ServiceAccounts override a shared key when both are set. Pod templates continue
to use `podAnnotations` independently.

## Configuration

| Parameter | Default | Description |
| --- | --- | --- |
| `commonAnnotations` | `{}` | Annotations applied to chart-owned resources; resource-specific values take precedence. |
| `containerPorts.http` | `3000` | OpenCut process HTTP listener. |
| `service.port` | `80` | OpenCut Service port; targets the named HTTP port. |
| `opencut.siteUrl` | `""` | Public URL used by authentication callbacks and browser links. |
| `opencut.betterAuthSecret` | `""` | Stable Better Auth secret; set explicitly for production. |
| `opencut.marbleApiUrl` | `https://api.marblecms.com` | Marble CMS API URL. |
| `opencut.extraEnv` | `[]` | Additional environment variables, excluding chart-managed listener variables. |
| `postgresql.enabled` | `true` | Deploy the bundled HelmForge PostgreSQL chart. |
| `database.external.host` | `""` | External PostgreSQL host when the bundled database is disabled. |
| `redis.enabled` | `true` | Deploy the bundled HelmForge Redis chart. |
| `redisHttp.enabled` | `true` | Deploy the Redis-over-HTTP bridge. |
| `redisHttp.containerPorts.http` | `80` | Redis HTTP bridge process listener (`SRH_PORT`). |
| `redisHttp.service.port` | `80` | Redis HTTP bridge Service port. |
| `redisHttp.external.url` | `""` | External Upstash-compatible endpoint when the bridge is disabled. |
| `ingress.enabled` | `false` | Render an Ingress. |
| `gateway.enabled` | `false` | Render a Gateway API HTTPRoute. |
| `networkPolicy.enabled` | `false` | Isolate OpenCut and the Redis HTTP bridge. |
| `autoscaling.enabled` | `false` | Enable the OpenCut HorizontalPodAutoscaler. |
| `pdb.enabled` | `true` | Render a PodDisruptionBudget. |

`containerPorts.http` and `redisHttp.containerPorts.http` change the real
application listeners through `PORT` and `SRH_PORT`. They do not change
`service.port` or `redisHttp.service.port`.

## Documentation

- [Design](DESIGN.md)
- [Production guide](docs/production.md)
- [External services](docs/external-services.md)
- [Networking](docs/networking.md)
- [Examples](examples/)

## External Secrets

```yaml
postgresql:
  enabled: false

database:
  external:
    host: postgres.example.com
    existingSecret: opencut-db
    existingSecretPasswordKey: database-password

externalSecrets:
  enabled: true
  secretStoreRef:
    name: platform-secrets
  data:
    - secretKey: database-password
      remoteRef:
        key: opencut/database
        property: password
```

## Local Validation

```bash
helm dependency build charts/opencut
helm lint charts/opencut
helm template opencut charts/opencut -f charts/opencut/ci/ci-values.yaml
helm unittest charts/opencut
kubeconform -strict -summary rendered.yaml
```

## Troubleshooting

- If the web pod is healthy but traffic fails, compare `service.port`, the
  named `targetPort`, and `containerPorts.http`.
- If authentication redirects to the wrong origin, set `opencut.siteUrl` to
  the exact externally visible URL.
- If the Redis HTTP bridge is not ready, verify its token, Redis credentials,
  and that `SRH_PORT` matches `redisHttp.containerPorts.http`.
- If NetworkPolicy is enabled, confirm DNS, PostgreSQL, Redis, and required
  HTTPS destinations are allowed.

### Security Scan: `opencut`

| Framework | Score |
| --- | --- |
| MITRE + NSA + SOC2 | **92.85354%** |

Security posture: acceptable.

## Dependency upgrade considerations

With Helm 3.14 or newer, use `helm upgrade RELEASE CHART -n NAMESPACE --reset-then-reuse-values` to load the updated
chart defaults and preserve the release overrides. With earlier Helm versions, export only user-supplied values
using `helm get values RELEASE -n NAMESPACE -o yaml > retained-values.yaml` and apply them with
`helm upgrade RELEASE CHART -n NAMESPACE --reset-values -f retained-values.yaml`. Keep the exported values file private.

Review retained application and dependency image repository, tag, and digest overrides where supported.
Explicit overrides remain effective with both upgrade commands. To adopt an intended compatible image change, update or remove
only the corresponding stale overrides and keep the selected tag and digest consistent. Preserve deliberate custom engine pins
and storage compatibility, and verify the resolved images in the rendered release before upgrading.

PostgreSQL subchart 3.0.0 retains the published PostgreSQL 18.6 engine pin, and Redis advances from 8.10.3 to 8.12.2. Preserve
custom engine image overrides. For a deliberate PostgreSQL 19 migration, restore a verified logical backup onto a fresh volume
following the [major migration
guide](https://github.com/helmforgedev/charts/blob/main/charts/postgresql/docs/migration-18-to-19.md). Set `enableServiceLinks:
true` only for custom integrations needing Service environment variables; the default is DNS discovery.


The optional PostgreSQL subchart backup uses a separate cluster-wide dump. Keep
`postgresql.backup.images.postgresql.tag` on the same major as the bundled server, including after an engine override.
Verify a restore into a separate database cluster before resuming the backup schedule.