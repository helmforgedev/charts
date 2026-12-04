# Native TLS and private realm bootstrap

## Select the transport

For direct TLS or passthrough, use a serving certificate issued for the
browser-visible hostname. Install the full PEM certificate chain and its key in a
Kubernetes TLS Secret in the release namespace. The application Service targets
the named HTTPS port. Readiness, liveness and metrics continue using the private
HTTP management Service. Restrict that Service using NetworkPolicy. When a listener
has no permitted peers and same-namespace access is disabled, ingress to that
listener is denied.

```yaml
mode: production
hostname:
  hostname: https://sso.example.com
https:
  enabled: true
  existingSecret: keycloak-serving
  port: 8443
service:
  port: 443
database:
  external:
    host: postgres.database.svc
    existingSecret: keycloak-database
realmImport:
  enabled: true
  existingSecret: keycloak-realms
```

The database Secret uses the key `db-password`. The serving Secret uses
`tls.crt` and `tls.key`. The private realm Secret contains Keycloak export files
named `<realm>-realm.json`. Restrict Secret read access and keep credentials out
of Helm values. A Secret-backed import owns the entire import directory. Remove
inline files and the existing ConfigMap when selecting it. Startup import skips
realms already present in the database. Use the Admin API or your reconciliation
tool for subsequent updates and credential rotation.

For edge termination, leave `https.enabled=false`. Configure a public HTTPS
hostname, enable the appropriate proxy header mode and set trusted proxy CIDRs.
Configure the proxy to replace headers supplied by clients. Native TLS behind
an HTTP proxy additionally needs upstream HTTPS and certificate verification:
configure the Ingress controller's backend TLS settings, or provision a
Gateway API BackendTLSPolicy supported by your controller. An HTTPRoute alone
does not configure the upstream trust anchor. Set the Service port independently
from the listener when the client endpoint and container use different ports.

## Upgrade and rollback

1. Record the release revision, public issuer URL, realm/client identifiers,
   StatefulSet and database PVC identities. Back up the database and Secrets.
2. Merge your overrides with the new defaults. Review the proxy headers,
   trusted networks, Service links and explicit image overrides. Keep an
   existing PostgreSQL 18 data directory on PostgreSQL 18. An intentional
   move to PostgreSQL 19 requires a separate database migration and new storage.
3. Run `helm upgrade RELEASE helmforge/keycloak --reset-then-reuse-values
   -f reviewed-values.yaml --namespace NAMESPACE --wait` using Helm 3.14+ or 4.
   Preserve existing database and admin credentials and the public hostname.
4. Retrieve the realm's OpenID discovery document using a trusted CA, verify
   its issuer matches the public URL and request a token using an existing
   application client. Check Pod readiness on the management listener.
5. To restore the previous manifests, run `helm rollback RELEASE REVISION
   --namespace NAMESPACE --wait`, restore compatible proxy routing and validate
   the same client again. Helm rollback preserves database writes, including
   newly imported realms. Restore a tested backup if those changes also need
   to be reversed. Dev mode with embedded storage is ephemeral.

The k3d migration test in `ci/verify_upgrade.py` installs chart 3.1.1, creates
a realm and client, and exercises upgrade and rollback with the same database
volume. It checks client credentials before and after both transitions, private
realm import, certificate trust and the public OpenID issuer on the new release.

## Comparison

Bitnami exposes serving certificates through existing Secrets and also offers
configuration reconciliation with keycloak-config-cli. Codecentric's keycloakx
chart exposes additional volume mounts and environment configuration. HelmForge
ties a serving Secret to the process, public Service, probes and policy ports,
and keeps confidential startup imports out of rendered ConfigMaps.

- [Bitnami Keycloak chart](https://github.com/bitnami/charts/tree/main/bitnami/keycloak)
- [Codecentric keycloakx chart](https://github.com/codecentric/helm-charts/tree/master/charts/keycloakx)
- [Keycloak server TLS](https://www.keycloak.org/server/enabletls)
- [Reverse proxy configuration](https://www.keycloak.org/server/reverseproxy)
- [Realm import and export](https://www.keycloak.org/server/importExport)
