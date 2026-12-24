# Strapi Backup & Restore

The Strapi chart can run a scheduled CronJob that uploads backup artifacts to S3-compatible object storage.

## What Gets Backed Up

### SQLite mode

The backup archives the chart PVC contents, which includes:

- uploads data
- SQLite data directory

### PostgreSQL or MySQL mode

The backup creates:

- a SQL dump of the configured database
- an uploads archive when `persistence.enabled=true`

## Minimal Configuration

```yaml
backup:
  enabled: true
  schedule: "0 3 * * *"
  s3:
    endpoint: https://s3.amazonaws.com
    bucket: strapi-backups
    existingSecret: strapi-s3
```

The S3 secret must contain:

- `access-key`
- `secret-key`

## Workload Identity

Set `backup.s3.credentialsFromPodIdentity: true`, `backup.s3.region` and the dedicated
`backup.serviceAccount` configuration. For IRSA, annotate the ServiceAccount with
`eks.amazonaws.com/role-arn`; for EKS Pod Identity, configure the association for its namespace
and name. AWS authentication uses a separate projected token. The default
`backup.serviceAccount.automountServiceAccountToken: false` disables the ordinary Kubernetes API token.
Set it to `true` only when the configured identity provider explicitly requires an API token and assign
only the necessary RBAC permissions.

All containers in the backup Pod can potentially acquire the ambient identity, including the dump
and archive init containers. Use trusted pinned images and an IAM role scoped to the exact backup
bucket and prefix. Allow S3 list/write only as required and disable bucket creation when it is provisioned
separately. Restrict node metadata access and allow the provider's required DNS, HTTPS and credential
endpoint traffic, including the applicable IPv4 and IPv6 destinations. See AWS
[IRSA](https://docs.aws.amazon.com/eks/latest/userguide/iam-roles-for-service-accounts.html) and
[EKS Pod Identity](https://docs.aws.amazon.com/eks/latest/userguide/pod-identities.html).

## Inline Credentials

```yaml
backup:
  enabled: true
  s3:
    endpoint: https://minio.example.com
    bucket: strapi-backups
    accessKey: minio-access-key
    secretKey: minio-secret-key
```

## Database Override

Use the backup database override only when Strapi reads from one endpoint but you want dumps from another:

```yaml
backup:
  database:
    host: postgres-replica.example.com
    port: 5432
    name: strapi
    username: strapi
    existingSecret: strapi-db-backup
```

## Change Backup Authentication

The chart supports both S3 Secret credentials and ambient AWS workload identity. The CronJob, backup scripts and credentials are managed as
part of the Helm release. Before changing `backup.s3.credentialsFromPodIdentity`, changing the associated credentials, or rolling back
across the change, finish all outstanding backup Jobs using the existing configuration.

1. Suspend the existing backup CronJob before upgrading the release. Find its name using `kubectl get cronjobs -n NAMESPACE`, then run:

   ```bash
   kubectl patch cronjob BACKUP_CRONJOB -n NAMESPACE --type merge \
     -p '{"spec":{"suspend":true}}'
   kubectl get jobs -n NAMESPACE
   ```

2. Wait for every pending, running or retrying backup Job to reach a terminal state. Check the CronJob and Job ownership, including manually
   created backup Jobs. Do not start manual backups during this drain. Leave the current Secret, ServiceAccount and external identity
   bindings in place until those Jobs finish. Resolve unsuccessful backups before relying on the new configuration.
3. Prepare the new authentication credentials or identity binding, then upgrade using the new mode and `backup.suspend: true`. For ambient
   AWS authentication, set `backup.s3.credentialsFromPodIdentity: true`, `backup.s3.region` and the backup ServiceAccount configuration.
4. Trigger a manual Job from the updated CronJob, wait for completion, confirm the archive in S3 and test restoration. Resume the schedule
   by applying the same Helm values with `backup.suspend: false`.
5. Before rollback, suspend and drain the currently running generation again. Ensure credentials and bindings required by the target
   revision exist before applying it. A `helm rollback` can restore an unsuspended CronJob. Use
   `helm upgrade` with the target chart version, retained values and `backup.suspend: true`, or set
   `backup.enabled: false` when the target version has no suspension option. Verify a manually controlled
   backup and restore with that configuration before enabling the schedule.

## Restore Notes

The chart does not automate restore. Recommended restore flow:

1. Verify uploaded archives in an isolated temporary helper Pod with its own scratch volume and the
   chart's `backup.images.utility` image. Mount no live application claim. Extract the archive and copy
   the recovered files to a private scratch directory; for SQLite, check `PRAGMA integrity_check`
   and expected application records, including WAL files if present. Quiesce writers before creating
   a SQLite archive intended for disaster recovery.
2. Provision a separate recovery PVC and restore verified uploads and SQLite content there, or import
   the SQL dump into a separate database, preserving the original volumes.
3. Start a separate recovery release with the recovered storage, database and necessary application secrets.
   Validate the admin login, public API and representative media files.
4. Quiesce the original writers, reconcile writes since the backup, and redirect traffic after verification.

## MySQL version recovery

Before upgrading from bundled MySQL 26.7.0 to 26.10.0, stop application writes and capture a logical
dump with an engine-matched client. Test its restore on a separate 26.7.0 instance with a new PVC.
Retain the previous chart and application image, user-supplied values, credentials and uploads archives.

If recovery is required after the upgrade, retain the upgraded MySQL claim, quiesce active writers and
restore the pre-upgrade dump into a separately provisioned 26.7.0 release. Verify the old server,
known SQL records, admin and public API. A Helm rollback can select the old MySQL image while leaving
the upgraded data directory in place; use a separate claim unless upstream downgrade support has been
verified. Preserve newer writes on the upgraded server and reconcile or replay them through a tested
application-specific procedure before routing traffic to the recovered release.

## Important Limits

- if your Strapi project uses external object storage for media, this chart backup only covers what is stored on the chart PVC
- if `persistence.enabled=false`, only the SQL dump is backed up in PostgreSQL/MySQL mode
- SQLite backups require `persistence.enabled=true`

<!-- @AI-METADATA
type: chart-docs
title: Strapi Backup & Restore
description: S3 backup strategy and restore considerations for Strapi uploads and database data

keywords: strapi, backup, restore, s3, sqlite, postgresql, mysql

purpose: Document backup scope, configuration, and restore considerations for the Strapi chart
scope: Chart

relations:
  - charts/strapi/README.md
  - charts/strapi/values.yaml
path: charts/strapi/docs/backup.md
version: 1.0
date: 2026-03-29
-->
