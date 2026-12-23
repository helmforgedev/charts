# MediKeep Helm Chart

Deploy [MediKeep](https://github.com/afairgiant/MediKeep), a self-hosted personal medical records application built with React and FastAPI.

This chart packages the official `ghcr.io/afairgiant/medikeep:v0.76.1` image with PostgreSQL, persistent uploads and backups,
Kubernetes Ingress, Gateway API, NetworkPolicy, and External Secrets Operator integration.

## Upgrade Notes

MediKeep [0.76.0](https://github.com/afairgiant/MediKeep/releases/tag/v0.76.0)
and [0.76.1](https://github.com/afairgiant/MediKeep/releases/tag/v0.76.1) introduce
DICOM imaging studies, optional read-only MCP preview and 11 automatic database
migrations. Database backups now use `.dump`; older `.sql` backups remain
supported when the restore client implements restricted mode. Make a tested
backup of the database and uploads before these migrations. Configure larger
reverse-proxy upload limits for DICOM imports, and keep MCP disabled unless
intentionally enabled using `app.env` and the upstream access controls.
The PostgreSQL subchart advances to 3.0.0 while keeping the established 18.7
server image and storage. A separate PostgreSQL 19 upgrade must use the
[major-version migration guide](https://github.com/helmforgedev/charts/blob/main/charts/postgresql/docs/migration-18-to-19.md).
The parent Pod uses DNS-based Service discovery by default; set
`enableServiceLinks: true` if legacy Service environment variables are required.

MediKeep `v0.72.0` adds visit relationships, broader advanced search and report
controls, and fixes health responses, SSO user identification, user-scoped tag
reads and attachment filenames. It does not change the service port, uploads
path or authentication environment contract. See
[authentication configuration](docs/authentication.md) and the
[upstream release](https://github.com/afairgiant/MediKeep/releases/tag/v0.72.0).
Back up PostgreSQL and uploaded records before upgrading.

The legacy `app.port` value has been removed. The pinned upstream entrypoint
always starts Uvicorn on container port `8000`, so that value changed only
Kubernetes metadata and could break traffic. Do not use `--reuse-values` for
this migration because it can retain the removed default. Export the
user-supplied values, remove `app.port` from the exported file, and reset old
defaults during the upgrade:

```bash
helm get values medikeep --namespace medikeep -o yaml > medikeep-user-values.yaml
# Remove app.port from medikeep-user-values.yaml if it is present.
helm upgrade medikeep helmforge/medikeep --namespace medikeep \
  --reset-values -f medikeep-user-values.yaml
```

Use `service.port` when clients need a different Kubernetes Service port; the
Service continues to target the fixed named `http` listener.

## Install

```bash
helm repo add helmforge https://repo.helmforge.dev
helm install medikeep helmforge/medikeep
```

MediKeep exposes HTTP on port `8000`. For local access:

```bash
kubectl port-forward svc/medikeep 8000:8000
```

## Configuration

The chart keeps the fixed upstream listener separate from the Kubernetes
Service port. This example exposes Service port `8080` while MediKeep continues
to listen on container port `8000`:

```yaml
service:
  port: 8080

app:
  timezone: America/New_York
  logLevel: INFO
  debug: false
  enableApiDocs: false
```

Common configuration groups are:

- `image`, `app`, and `probes` for the pinned image and application runtime.
- `secrets` and `medikeep.sso` for authentication and stable credentials.
- `postgresql` or `database.external` for the database topology.
- `persistence` for uploads, generated backups, and optional persistent logs.
- `service`, `ingress`, and `gatewayAPI` for exposure.
- `networkPolicy`, `resources`, `securityContext`, and `podSecurityContext` for
  production controls.

See [Authentication and Secrets](docs/authentication.md),
[Exposure](docs/exposure.md), [Production](docs/production.md), and
[Storage](docs/storage.md) for complete examples and operational boundaries.

## Security and Production Notes

MediKeep stores personal health data. Treat the database, uploads PVC, backups PVC, logs, and Kubernetes Secrets as sensitive.

On fresh installs, upstream creates an `admin` user with the default password
`admin123` unless `ADMIN_DEFAULT_PASSWORD` is set before first startup. For
production, set a strong `secrets.adminDefaultPassword` during the first install
or provide `secrets.existingSecret` with the key configured by
`secrets.adminDefaultPasswordKey`, then rotate the password in the UI. The chart
rejects an inline `admin123` value for public exposure. Helm cannot inspect the
contents of an existing Secret, so operators must ensure that its administrator
password key exists and contains a strong value. For public exposure, the pod
will not start when that key is missing.

```yaml
secrets:
  existingSecret: medikeep-runtime
  secretKeyKey: secret-key
  adminDefaultPasswordKey: admin-password
```

The Secret must contain:

```yaml
apiVersion: v1
kind: Secret
metadata:
  name: medikeep-runtime
type: Opaque
stringData:
  secret-key: replace-with-a-long-random-secret
  admin-password: replace-with-a-strong-initial-password
```

## PostgreSQL

The chart enables the HelmForge PostgreSQL subchart by default:

```yaml
postgresql:
  enabled: true
  auth:
    database: medical_records
    username: medapp
    existingSecret: medikeep-postgresql
    existingSecretPostgresPasswordKey: postgres-password
    existingSecretUserPasswordKey: user-password
```

The referenced Secret must contain the PostgreSQL superuser and application
password keys shown above.

To use an external PostgreSQL instance:

```yaml
postgresql:
  enabled: false

database:
  external:
    host: postgres.example.com
    name: medical_records
    username: medapp
    existingSecret: medikeep-db
    existingSecretPasswordKey: password
```

## Persistence

MediKeep writes to three paths:

- `/app/uploads` for uploaded lab files, patient photos, and record attachments.
- `/app/backups` for backups generated by the app dashboard or CLI.
- `/app/logs` for application logs.

Uploads and backups are persisted by default. Logs use `emptyDir` by default to avoid retaining sensitive data unless explicitly requested.

```yaml
persistence:
  uploads:
    size: 20Gi
  backups:
    size: 20Gi
  logs:
    enabled: true
    size: 2Gi
```

## Exposure

Ingress:

```yaml
ingress:
  enabled: true
  ingressClassName: traefik
  hosts:
    - host: medikeep.example.com
      paths:
        - path: /
          pathType: Prefix
```

Gateway API:

```yaml
gatewayAPI:
  enabled: true
  httpRoutes:
    - parentRefs:
        - name: public
          namespace: gateway-system
      hostnames:
        - medikeep.example.com
```

## Validation

```bash
make validate-chart CHART=medikeep
```

## Security Scan: `medikeep`

| Framework | Score |
|---|---|
| MITRE + NSA + SOC2 | **92.42424%** |

> Security posture acceptable.

## Documentation

- [Authentication and Secrets](docs/authentication.md)
- [Exposure](docs/exposure.md)
- [Production](docs/production.md)
- [Storage](docs/storage.md)
