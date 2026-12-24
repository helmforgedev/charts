<!-- SPDX-License-Identifier: Apache-2.0 -->
# Flowise backup and restore

The built-in CronJob backs up PostgreSQL to S3-compatible object storage. It
does not back up SQLite or external object-storage contents.

## Enable PostgreSQL backups

```yaml
backup:
  enabled: true
  schedule: "0 3 * * *"
  database:
    pgDumpArgs:
      - --no-owner
      - --no-acl
  s3:
    endpoint: https://s3.example.com
    bucket: platform-backups
    prefix: flowise
    existingSecret: flowise-backup-s3
```

The S3 Secret must contain `access-key` and `secret-key` unless key names are
overridden. Each `pgDumpArgs` item is passed directly to `pg_dump`; shell
expansion is not used.

For AWS, the backup can use EKS Pod Identity or IRSA instead of static S3
credentials. Enable `backup.s3.credentialsFromPodIdentity`, set
`backup.s3.region`, and annotate the dedicated backup ServiceAccount as required
by the selected identity mechanism:

```yaml
backup:
  enabled: true
  serviceAccount:
    annotations:
      eks.amazonaws.com/role-arn: arn:aws:iam::123456789012:role/flowise-backup
  s3:
    endpoint: https://s3.us-east-1.amazonaws.com
    bucket: platform-backups
    region: us-east-1
    credentialsFromPodIdentity: true
```

Legacy releases accepted a space-delimited string for `pgDumpArgs`. That form
remains supported for upgrades, but new configurations should use the array
form so every argument boundary is explicit.

## Upgrade and rollback backup Jobs

Backup Jobs use the release-managed script ConfigMap. A pending or retrying Job
may start after that ConfigMap has changed. Before any upgrade or rollback that
changes the dump or upload script, image, credentials, or workload identity, suspend
the active CronJob and wait for all its pending and running Jobs, including manual
Jobs and retries, to reach terminal states. Preserve their credentials and identity
bindings until they finish.

```bash
kubectl patch cronjob RELEASE-flowise-backup -n NAMESPACE --type merge \
  -p '{"spec":{"suspend":true}}'
kubectl get jobs -n NAMESPACE
```

Use the correct CronJob name from `kubectl get cronjobs -n NAMESPACE` if the release
uses name overrides. Keep the target chart configuration at `backup.suspend: true`
while changing the chart revision. A Helm rollback can restore an unsuspended
schedule; instead install the previous chart with `helm upgrade` and its retained
values plus `backup.suspend: true`. If the target chart has no suspend setting,
disable its CronJob with `backup.enabled: false` during recovery. Verify a manually
controlled backup and an isolated restore before resuming the schedule.

## Verify a backup

Create an ad-hoc Job from the CronJob and inspect the result:

```bash
kubectl create job --from=cronjob/flowise-backup flowise-backup-manual
kubectl logs job/flowise-backup-manual --all-containers
```

Verify the uploaded object independently with the object-storage provider.
Retention, versioning, encryption, and cross-region replication are provider
responsibilities.

## Restore

Restoration is intentionally manual. Scale Flowise main and worker Deployments
to zero, download and decompress the selected dump, restore it into an empty or
approved PostgreSQL database with `psql`, then scale Flowise back up. Confirm the
application version is compatible with the restored schema and test login,
chatflows, credentials, and queue processing before reopening traffic.

Standalone SQLite installations should snapshot or copy the PVC while Flowise
is stopped. S3-backed installations also require an independent backup policy
for objects referenced by the database.
