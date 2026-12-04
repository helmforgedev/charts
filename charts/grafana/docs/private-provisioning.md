# Private provisioning, sign-in and clustered alerting

## Configure sign-in

Register the browser-visible Grafana URL plus `/login/generic_oauth` as a callback
at the OAuth provider. Preserve any configured subpath. Create the credential Secret
in the release namespace with keys `client-id` and `client-secret`. Grant the
Grafana Pod egress to the token and user information endpoints when isolating egress.

```yaml
grafana:
  rootUrl: https://grafana.example.com/
oauth:
  enabled: true
  existingSecret: grafana-oauth
  authUrl: https://login.example.com/authorize
  tokenUrl: https://login.example.com/token
  apiUrl: https://login.example.com/userinfo
  allowSignUp: false
provisioning:
  datasourcesSecret: grafana-datasources
  alertingSecret: grafana-alerting
```

PKCE is enabled and the profile requires HTTPS endpoints. Account creation is opt-in.
Match the provider scopes and user attributes to your tenant through
`grafana.ini["auth.generic_oauth"]`. Review Grafana's account linking and
role-mapping settings before enabling sign-up. Test login with a non-admin user
and keep a working administrator credential for recovery.

## Provision private files

Each key in the referenced datasource or alerting Secret is a filename such as
`prometheus.yaml` or `contacts.yaml`. Each value is a complete Grafana
provisioning document with `apiVersion: 1`. Use `secureJsonData` for datasource
credentials. An external secret manager can populate both Secrets. Restrict
namespace Secret read permissions to the intended operators.

Each directory has one owner. Remove inline `provisioning.datasources` before
selecting `datasourcesSecret`. Remove inline `provisioning.alerting` before
selecting `alertingSecret`. Keep datasource UIDs and alerting object UIDs stable.
After rotating the Secret, restart the Deployment and verify the datasource or
contact point through Grafana. The chart tracks changes to referenced names;
updates under an existing name require a rollout or Grafana provisioning reload.
OAuth credentials supplied as environment variables require a rollout.

## Cluster alert notifications

Enable `alertingHA.enabled` on two or more replicas using the same PostgreSQL or
MySQL database. The chart creates a headless Service, publishes peer addresses
during startup and configures memberlist on TCP and UDP (default 9094). Its
NetworkPolicy permits gossip between Pods matching this release. Allow DNS
resolution for the peer Service when defining custom egress rules. Keep the
gossip port distinct from the HTTP listener. See the [production
example](../examples/production.yaml).

Check `grafana_alertmanager_cluster_members` on each replica's `/metrics`
endpoint after convergence. Each should report the expected number of peers.
Configure a test notification and verify delivery through your contact point.
Network partitions can still produce duplicate notifications.

## Migrate and roll back

1. Back up the metadata database, effective overrides and external Secrets.
   Record the Helm revision, PVC identity and a dashboard UID. For a SQLite file
   copy, stop Grafana or take an application-consistent snapshot.
2. Replace injected Service environment variables with DNS, or temporarily set
   `enableServiceLinks: true`. Existing chart users can keep their current OAuth
   INI or environment configuration while this profile is disabled. Move legacy
   overrides of profile-managed settings before enabling it.
3. Render the new chart with your overrides. Install it using the upgrade command
   in the [README](../README.md#upgrade). Verify administrator access, dashboards,
   datasource connectivity and OAuth against your provider. Verify peer membership
   on every replica when using clustered alerting.
4. To return to the previous chart, use `helm rollback RELEASE REVISION --wait`.
   Keep previous Secrets and the original database available throughout. Rollback
   restores the previous manifests. Grafana provisioning can change database
   contents; restore an appropriate backup if you also need to revert those changes.

The chart upgrade keeps the pinned Grafana application version. The k3d regression
in `ci/verify_upgrade.py` exercises upgrade and rollback from chart 1.0.0 with a
persisted dashboard, the original PVC and administrator credentials.

## Runtime verification

On k3d, two replicas using PostgreSQL and a custom gossip port each reported
`grafana_alertmanager_cluster_members 2`. A separate test used Dex 2.46.1
over a trusted lab CA. The authorization code flow completed with PKCE, and
Grafana returned the expected non-administrator identity from `/api/user`.
The migration test also verified the private datasource credential through
`secureJsonFields` and retrieved the provisioned contact point by UID.

## Chart comparison

The Bitnami Grafana chart accepts datasource files from an existing Secret.
The Grafana Community chart documents file-backed OAuth credentials and
headless-Service discovery for alerting HA. HelmForge combines these deployment
patterns with an HTTPS/PKCE profile, mutually exclusive provisioning sources,
and a single HA setting that configures the process, Service and network rules.

- [Bitnami Grafana values](https://github.com/bitnami/charts/blob/main/bitnami/grafana/values.yaml)
- [Grafana Community chart configuration](https://github.com/grafana-community/helm-charts/tree/main/charts/grafana)
- [Grafana generic OAuth configuration](https://grafana.com/docs/grafana/latest/setup-grafana/configure-access/configure-authentication/generic-oauth/)
- [Grafana Alerting high availability](https://grafana.com/docs/grafana/latest/alerting/set-up/configure-high-availability/)
