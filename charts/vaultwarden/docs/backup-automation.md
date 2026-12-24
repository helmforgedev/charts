# Backup Automation

## What the built-in backup does

This chart can render a dedicated backup `CronJob`.

The backup behavior depends on the selected Vaultwarden storage mode:

- `sqlite`: archive `/data` and upload it to the configured bucket
- `external`, `postgresql`, `mysql`: dump the database, compress it, and upload it to the configured bucket

This feature is intentionally focused on backup creation, not restore orchestration.

## Why this design

The chart now provides a product-specific backup flow instead of expecting operators to build a separate generic job.

That keeps the backup contract close to the actual Vaultwarden mode in use:

- SQLite backup follows the `/data` boundary
- DB-backed backup follows the database boundary

## S3 contract

Configure:

- `backup.s3.endpoint`
- `backup.s3.bucket`
- either `backup.s3.existingSecret`
- or inline `backup.s3.accessKey` and `backup.s3.secretKey`

The uploader uses an S3-compatible endpoint, so MinIO and similar platforms are valid targets as long as they expose S3-compatible APIs.

### Private certificate authorities

For an HTTPS endpoint signed by a private or self-signed certificate authority, store the CA certificate in a Kubernetes Secret and configure:

```yaml
backup:
  s3:
    endpoint: https://s3.internal.example.com
    caSecret: vaultwarden-s3-ca
    caKey: ca.crt
```

The chart mounts that key as `/mc-config/certs/CAs/ca.crt`, the trust directory used by the MinIO Client (`mc`).
The Secret must contain the CA certificate that signed the S3 endpoint certificate, not merely the endpoint leaf certificate.

As an emergency compatibility option, `backup.s3.insecureSkipVerify=true` passes `--insecure` to every `mc` operation.
This disables TLS certificate verification and should not be used when a trusted CA can be supplied.
`caSecret` and `insecureSkipVerify` are mutually exclusive.

## Database dump behavior

### SQLite

The CronJob archives the mounted `/data` directory and uploads the resulting tarball.
It reads the live filesystem and does not take a SQLite transaction or storage snapshot.
Concurrent Vaultwarden writes can therefore produce an inconsistent or corrupt SQLite backup.
For production recovery points, quiesce Vaultwarden before the job runs or use a
SQLite-aware backup or volume-snapshot workflow, then protect the complete `/data` boundary.

### PostgreSQL modes

The CronJob runs `pg_dump` to a temporary SQL file before compression and upload.
A failed dump or compression prevents the upload container from starting. The
backup workspace must have enough free space for the uncompressed and compressed
files during compression.

The default `backup.images.postgresql.tag` matches the chart's bundled PostgreSQL
18.7 server. For a deliberate PostgreSQL 19 cutover, set it to `19.0-trixie` and
verify that the archive restores on PostgreSQL 19. For external or custom servers,
select a backup client matching the database major version. Check any explicit
`backup.database.*` connection overrides still target the intended database.
See the [pg_dump documentation](https://www.postgresql.org/docs/current/app-pgdump.html).

### MySQL modes

The CronJob runs `mysqldump` to a temporary SQL file before compression and upload.
A failed dump or compression prevents upload. The default backup client is pinned
to MySQL 26.10.0 to match the bundled MySQL server. Select `backup.images.mysql.tag`
for a custom or external server and test restoration against that database version.

For MySQL external databases configured only through an opaque `DATABASE_URL` secret, you may need `backup.database.*` overrides so the chart can build a deterministic dump command.

Before any chart upgrade or rollback that changes the backup script, client or
uploader image, credentials, or workload identity, suspend the existing backup
CronJob and wait for all pending or running backup Jobs, including manual Jobs
and retries, to reach terminal states. Keep their credentials and identity
bindings available until the Jobs finish. Apply the target chart revision with
`backup.suspend: true`. A Helm rollback can restore an unsuspended schedule;
use `helm upgrade` with the target chart version and retained values, or set
`backup.enabled: false` if that version lacks suspension. Verify a manually
controlled backup and isolated restore before resuming the schedule.

Earlier chart revisions could omit the backup ServiceAccount in Secret
credential mode. A Job blocked by a missing ServiceAccount can stay pending
indefinitely without creating a Pod. After suspending the release's CronJob,
inspect the affected Job and its Pods in the release namespace.

```bash
kubectl describe job BACKUP_JOB -n NAMESPACE
kubectl get pods -n NAMESPACE -l batch.kubernetes.io/job-name=BACKUP_JOB
```

Confirm the Job belongs to the release, `FailedCreate` events name the missing
ServiceAccount, its status records no active, succeeded, or failed Pods, and
no associated Pod exists. Cancel only a Job that never started a Pod before
upgrading. This prevents the upgrade from creating the missing ServiceAccount
and starting that old Job with new scripts or credentials.

```bash
kubectl delete job BACKUP_JOB -n NAMESPACE
```

Wait for Jobs that started Pods to reach a terminal state. If in doubt, inspect
the Job and Pod history before canceling it.

## Example

```yaml
backup:
  enabled: true
  schedule: "0 30 2 * * *"
  s3:
    endpoint: https://minio.example.com
    bucket: vaultwarden-backups
    prefix: prod
    existingSecret: vaultwarden-backup-s3
    caSecret: vaultwarden-s3-ca
    caKey: ca.crt
```

## References

- [Backup and Restore](backup-and-restore.md)
- [External Database Backup](external-database-backup.md)

<!-- @AI-METADATA
type: chart-docs
title: Vaultwarden - Backup Automation
description: Automated S3 backup CronJob

keywords: vaultwarden, backup, automation, s3

purpose: Automated S3 backup CronJob setup for Vaultwarden
scope: Chart Architecture

relations:
  - charts/vaultwarden/docs/backup-and-restore.md
path: charts/vaultwarden/docs/backup-automation.md
version: 1.0
date: 2026-03-20
-->
