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
   revision exist before applying it; then verify backup and restore with the restored configuration.

## Restore Notes

The chart does not automate restore. Recommended restore flow:

1. stop or scale down the Strapi deployment
2. restore uploads content to the PVC or replacement volume
3. restore the SQLite archive or import the SQL dump into PostgreSQL/MySQL
4. start Strapi again and validate the admin and public API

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
