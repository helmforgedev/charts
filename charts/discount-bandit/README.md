# Discount Bandit Helm Chart

Deploy [Discount Bandit](https://github.com/Cybrarist/Discount-Bandit) on Kubernetes using the
[cybrarist/discount-bandit](https://hub.docker.com/r/cybrarist/discount-bandit) container image.

Discount Bandit is a self-hosted price tracker for products across multiple stores. It provides a web UI, scheduled crawling,
price history, currency conversion, multi-user management, and notifications through services such as Ntfy, Telegram, and
Gotify.

## Features

- MySQL primary deployment path through the `helmforge/mysql` subchart
- SQLite development mode for small single-replica installs
- External MySQL/MariaDB support
- Gateway API `HTTPRoute` and classic Kubernetes Ingress
- Service dual-stack fields (`ipFamilyPolicy`, `ipFamilies`)
- External Secrets Operator v1 integration for `APP_KEY`, exchange-rate key, and external database password
- Optional NetworkPolicy for HTTP ingress, crawler egress, notification egress, DNS, and database egress
- Optional persistent logs volume mounted at `/logs`
- Optional PodDisruptionBudget
- Kubernetes-safe Supervisor base config that removes the upstream unauthenticated Supervisor HTTP endpoint
- Conservative runtime defaults with service account token automount disabled, RuntimeDefault seccomp, privilege escalation
  disabled, and explicit resources
- Production example with MySQL, Gateway API, NetworkPolicy, and resources

## Installation

```bash
helm repo add helmforge https://repo.helmforge.dev
helm repo update
helm install discount-bandit helmforge/discount-bandit -n discount-bandit --create-namespace
```

OCI registry:

```bash
helm install discount-bandit oci://ghcr.io/helmforgedev/helm/discount-bandit -n discount-bandit --create-namespace
```

Default values deploy Discount Bandit with the HelmForge MySQL subchart.

Ready-to-use examples are available in `examples/production.yaml`, `examples/sqlite.yaml`,
`examples/external-mysql.yaml`, `examples/external-secrets.yaml`, and `examples/gateway-api.yaml`.

## Access

```bash
kubectl port-forward -n discount-bandit svc/discount-bandit 8080:80
```

Open `http://localhost:8080` and create the first admin account.

## Application Listener

The FrankenPHP listener and Kubernetes Service port are independent:

| Purpose | Process listener | Service port |
| --- | --- | --- |
| Discount Bandit HTTP | `containerPorts.http` (default `80`) | `service.port` (default `80`) |

Changing `containerPorts.http` sets Laravel Octane's FrankenPHP `--port`
option in the Supervisor configuration, updates the container port and
NetworkPolicy, and keeps probes on the named `http` port. The Service targets
that named port, so its public port can be changed separately. Custom listener
ports require `supervisor.configMap.enabled=true`.

```yaml
containerPorts:
  http: 18080
service:
  port: 18081
```

## Production Example

```yaml
discountBandit:
  appUrl: https://deals.example.com
  assetUrl: https://deals.example.com
  timezone: UTC
  themeColor: Stone

mysql:
  enabled: true
  standalone:
    persistence:
      enabled: true
      size: 20Gi

gatewayAPI:
  enabled: true
  parentRefs:
    - name: public-gateway
      namespace: gateway-system
  hostnames:
    - deals.example.com

networkPolicy:
  enabled: true
  egress:
    enabled: true
    allowDNS: true
    allowHTTPS: true
    allowSameNamespaceDatabase: true

serviceAccount:
  automountServiceAccountToken: false

resources:
  requests:
    cpu: 250m
    memory: 512Mi
  limits:
    cpu: 1000m
    memory: 1Gi
```

## Database Modes

### MySQL Subchart

MySQL is the primary default:

```yaml
mysql:
  enabled: true
  auth:
    database: discount_bandit
    username: discount_bandit
```

The application reads the generated MySQL user password from the subchart Secret.

### External MySQL

```yaml
mysql:
  enabled: false

database:
  mode: external
  external:
    type: mysql
    host: mysql.example.com
    port: 3306
    name: discount_bandit
    username: discount_bandit
    existingSecret: discount-bandit-db
    existingSecretPasswordKey: database-password
```

### SQLite Development Mode

```yaml
mysql:
  enabled: false

database:
  mode: sqlite
  sqlite:
    enabled: true

persistence:
  database:
    enabled: true
    size: 5Gi
```

Keep `replicaCount=1` with SQLite.

## External Secrets

```yaml
mysql:
  enabled: false

database:
  mode: external
  external:
    host: mysql.example.com
    name: discount_bandit
    username: discount_bandit

externalSecrets:
  enabled: true
  secretStoreRef:
    name: cluster-secrets
    kind: ClusterSecretStore
  app:
    enabled: true
    appKeyRemoteRef:
      key: discount-bandit/app
      property: app-key
    exchangeRateApiKeyRemoteRef:
      key: discount-bandit/app
      property: exchange-rate-api-key
  database:
    enabled: true
    passwordRemoteRef:
      key: discount-bandit/mysql
      property: password
```

The chart renders `external-secrets.io/v1` resources.

## Gateway API

```yaml
gatewayAPI:
  enabled: true
  parentRefs:
    - name: public-gateway
      namespace: gateway-system
  hostnames:
    - deals.example.com
```

Use Gateway API when the cluster has a Gateway controller. Use `ingress.enabled=true` for classic Ingress controllers.

## NetworkPolicy

Discount Bandit needs outbound network access for product crawling, exchange-rate API calls, and user-configured notification
services. Start with `networkPolicy.enabled=false`, then enable egress rules once you understand the required destinations.

```yaml
networkPolicy:
  enabled: true
  egress:
    enabled: true
    allowDNS: true
    allowHTTPS: true
    allowSameNamespaceDatabase: true
```

## Key Values

| Key | Default | Description |
|-----|---------|-------------|
| `mysql.enabled` | `true` | Deploy HelmForge MySQL as the primary database. |
| `mysql.standalone.resources.requests.cpu` | `250m` | Default CPU request for the bundled MySQL pod. |
| `mysql.standalone.resources.requests.memory` | `512Mi` | Default memory request for the bundled MySQL pod. |
| `mysql.standalone.resources.limits.cpu` | `1000m` | Default CPU limit for the bundled MySQL pod. |
| `mysql.standalone.resources.limits.memory` | `1Gi` | Default memory limit for the bundled MySQL pod. |
| `database.mode` | `auto` | Database mode: `auto`, `mysql`, `external`, or `sqlite`. |
| `database.sqlite.enabled` | `false` | Enables explicit SQLite development mode. |
| `discountBandit.appUrl` | `""` | Public application URL (`APP_URL`). |
| `discountBandit.assetUrl` | `""` | Public asset URL (`ASSET_URL`). |
| `discountBandit.cron` | `*/5 * * * *` | Product crawl schedule. |
| `discountBandit.themeColor` | `Stone` | UI theme color. |
| `discountBandit.exchangeRateApiKey` | `""` | ExchangeRate API key; prefer Secret/ExternalSecret. |
| `containerPorts.http` | `80` | FrankenPHP HTTP application listener. |
| `service.port` | `80` | Kubernetes Service port targeting the named HTTP listener. |
| `service.ipFamilyPolicy` | `""` | Optional dual-stack Service policy. |
| `service.ipFamilies` | `[]` | Optional Service IP families. |
| `gatewayAPI.enabled` | `false` | Render Gateway API HTTPRoute. |
| `externalSecrets.enabled` | `false` | Enable External Secrets Operator resources. |
| `networkPolicy.enabled` | `false` | Render NetworkPolicy. |
| `serviceAccount.automountServiceAccountToken` | `false` | Disable Kubernetes API token mount by default. |
| `resources.requests.cpu` | `250m` | Default CPU request for the Discount Bandit container. |
| `resources.requests.memory` | `512Mi` | Default memory request for the Discount Bandit container. |
| `resources.limits.cpu` | `1000m` | Default CPU limit for the Discount Bandit container. |
| `resources.limits.memory` | `1Gi` | Default memory limit for the Discount Bandit container. |
| `podSecurityContext.seccompProfile.type` | `RuntimeDefault` | Use the Kubernetes RuntimeDefault seccomp profile. |
| `securityContext.allowPrivilegeEscalation` | `false` | Disable privilege escalation for the application container. |
| `persistence.logs.enabled` | `false` | Persist `/logs` instead of using `emptyDir`. |
| `supervisor.configMap.enabled` | `true` | Replace the upstream Supervisor base config with a Kubernetes-safe config. |
| `pdb.enabled` | `false` | Render PodDisruptionBudget. |

## Security Scan

Security Scan: `discount-bandit`

| Framework | Score |
|-----------|-------|
| MITRE + NSA + SOC2 | **91.21%** |
| MITRE | **100.00%** |
| NSA | **87.50%** |
| SOC2 | **92.00%** |

The remaining expected findings are tied to the upstream root runtime, writable application filesystem needs, and
NetworkPolicy/firewall decisions that depend on crawler and notification destinations.

## Operational Notes

- The upstream container runs FrankenPHP, Laravel scheduler, queue worker, and Chromium-based crawlers under Supervisor.
- Some stores require Chromium headless; review pod logs when validating product crawling.
- The chart waits for MySQL before starting the application container in MySQL and external database modes.
- By default the chart mounts a sanitized Supervisor base config without the upstream unauthenticated `inet_http_server`.
- SQLite is suitable for development and small personal installs only.
- Production deployments should use the MySQL subchart or external MySQL/MariaDB.
- Enable NetworkPolicy carefully because product crawling and notifications need outbound internet access.
- See the [operations guide](docs/operations.md) for runtime, database, crawler
  egress, routing, and validation guidance.

## More Information

- [Discount Bandit source](https://github.com/Cybrarist/Discount-Bandit)
- [Discount Bandit documentation](https://discount-bandit.cybrarist.com)
- [HelmForge chart source](https://github.com/helmforgedev/charts/tree/main/charts/discount-bandit)

## Dependency upgrade considerations

The bundled MySQL subchart upgrades to 3.0.0, changing the engine from 26.7.0 to 26.10.0 within the same
calendar-version compatibility lineage. Follow the [MySQL supported upgrade
paths](https://dev.mysql.com/doc/refman/26.10/en/upgrade-paths.html), back up and restore-test data before the upgrade,
and verify application connectivity and database integrity after the rollout.

With Helm 3.14 or newer, use `helm upgrade RELEASE CHART -n NAMESPACE --reset-then-reuse-values` with reviewed overrides. Earlier Helm versions can
export release overrides with `helm get values RELEASE -n NAMESPACE -o yaml > overrides.yaml` and apply them with
`helm upgrade RELEASE CHART -n NAMESPACE --reset-values -f overrides.yaml`.
Store the exported overrides securely because they can contain sensitive values. Use `commonAnnotations` for resource metadata
annotations. Resource-specific settings take precedence. Use `podAnnotations` to annotate Pods.
Keep resource lifecycle annotations, such as `helm.sh/resource-policy: keep`, on
individual resources intended to survive removal. Shared lifecycle annotations
can retain obsolete resources after they are disabled.
Enable `enableServiceLinks` only when a workload requires
legacy Service environment-variable discovery.

The official application starts its own supervisor and listens on HTTP port 80.
The default container security context drops all Linux capabilities and adds
only `NET_BIND_SERVICE` for the configured listener.
