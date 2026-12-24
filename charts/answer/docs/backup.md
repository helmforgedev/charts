<!-- SPDX-License-Identifier: Apache-2.0 -->

# Backup and Restore

The chart includes a CronJob-based backup system that uploads archives to S3-compatible storage.

## How It Works

The backup strategy is database-aware:

| Database | Tool | Archive Content |
|----------|------|-----------------|
| SQLite | `tar` | Full `/data` directory |
| PostgreSQL | `pg_dump` | SQL dump (gzipped) |
| MySQL | `mysqldump` | SQL dump (gzipped) |

After the dump, a MinIO client container uploads the archive to the configured S3 bucket.

## Enable Backups

```yaml
backup:
  enabled: true
  schedule: "0 3 * * *"
  s3:
    endpoint: https://s3.amazonaws.com
    bucket: my-backups
    prefix: answer
    accessKey: AKIAIOSFODNN7EXAMPLE
    secretKey: wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY
```

For production, use `backup.s3.existingSecret` instead of inline credentials.

## Workload Identity

Set `backup.s3.credentialsFromPodIdentity: true`, `backup.s3.region` and the dedicated
`backup.serviceAccount` configuration. For IRSA, annotate that ServiceAccount with
`eks.amazonaws.com/role-arn`; for EKS Pod Identity, configure the cluster association for the
backup ServiceAccount and namespace. The default `backup.serviceAccount.automountServiceAccountToken: false`
disables the ordinary Kubernetes API token. EKS uses a separately projected token for AWS
authentication. Set the option to `true` only for an identity provider that explicitly requires
an API token, and grant that account only the necessary RBAC permissions.

All containers in the backup Pod can potentially acquire the ambient AWS identity, including the
dump and archive init containers. Use trusted pinned images and an IAM role scoped to the exact
backup bucket and prefix. Allow S3 list/write operations only as required, and disable bucket
creation with `backup.s3.createBucketIfNotExists: false` when the bucket is provisioned separately.
Restrict node metadata access and allow only the provider's required DNS, HTTPS and credential
endpoint traffic in the cluster's egress policy, including the applicable IPv4 and IPv6 destinations.
See the AWS [IRSA](https://docs.aws.amazon.com/eks/latest/userguide/iam-roles-for-service-accounts.html)
and [EKS Pod Identity](https://docs.aws.amazon.com/eks/latest/userguide/pod-identities.html) documentation.

## Upgrade and rollback backup Jobs

The chart supports both S3 Secret credentials and ambient AWS workload identity. The CronJob, backup scripts and credentials are managed as
part of the Helm release. Before an upgrade or rollback that changes the backup script, client or uploader image, credentials, or workload identity,
finish all outstanding backup Jobs using the existing configuration.

1. Suspend the existing backup CronJob before upgrading the release. Find its name using `kubectl get cronjobs -n NAMESPACE`, then run:

   ```bash
   kubectl patch cronjob BACKUP_CRONJOB -n NAMESPACE --type merge \
     -p '{"spec":{"suspend":true}}'
   kubectl get jobs -n NAMESPACE
   ```

2. Wait for every pending, running or retrying backup Job to reach a terminal state. Check the CronJob and Job ownership, including manually
   created backup Jobs. Do not start manual backups during this drain. Leave the current Secret, ServiceAccount and external identity
   bindings in place until those Jobs finish. Resolve unsuccessful backups before relying on the new configuration.
3. Prepare any changed authentication credentials or identity binding, then apply the target chart with `backup.suspend: true`. For ambient
   AWS authentication, set `backup.s3.credentialsFromPodIdentity: true`, `backup.s3.region` and the backup ServiceAccount configuration.
4. Trigger a manual Job from the updated CronJob, wait for completion, confirm the archive in S3 and test restoration. Resume the schedule
   by applying the same Helm values with `backup.suspend: false`.
5. Before rollback, suspend and drain the currently running generation again. Ensure credentials and bindings required by the target
   revision exist before applying it. A `helm rollback` can restore an earlier unsuspended CronJob;
   install the target chart version with its retained values and `backup.suspend: true` using
   `helm upgrade`, or set `backup.enabled: false` if that version has no suspension option.
   Keep the restored schedule suspended or disabled while verifying a manually controlled backup and restore,
   and enable the schedule only after verification.

## Restore

### SQLite

Quiesce Answer writers before creating an archive that will be used for disaster recovery, because the archive
contains the entire SQLite data directory. Verify the archive in an isolated helper Pod with its own scratch
volume. The running Answer release and its PVC are independent of this verification.

Create a temporary helper in the release namespace using the chart's default archive image:

```yaml
apiVersion: v1
kind: Pod
metadata:
  name: answer-restore-check
spec:
  automountServiceAccountToken: false
  restartPolicy: Never
  securityContext:
    runAsNonRoot: true
    runAsUser: 65532
    runAsGroup: 65532
    fsGroup: 65532
    seccompProfile:
      type: RuntimeDefault
  containers:
    - name: restore-check
      image: docker.io/library/alpine:3.22
      command: ["sh", "-ec", "sleep 3600"]
      securityContext:
        allowPrivilegeEscalation: false
        capabilities:
          drop: ["ALL"]
      volumeMounts:
        - name: scratch
          mountPath: /scratch
  volumes:
    - name: scratch
      emptyDir: {}
```

Save that manifest as `restore-check.yaml`, download the archive and verify the extracted database using
SQLite on a trusted workstation. Keep the recovered files private and account for any SQLite WAL files in the archive.

```bash
umask 077
RESTORE_DIR=$(mktemp -d)
mc cp backup/my-backups/answer/answer-sqlite-20260323T030000Z.tar.gz "$RESTORE_DIR/archive.tar.gz"
kubectl apply -n NAMESPACE -f restore-check.yaml
kubectl wait -n NAMESPACE --for=condition=Ready pod/answer-restore-check --timeout=120s
kubectl cp "$RESTORE_DIR/archive.tar.gz" NAMESPACE/answer-restore-check:/scratch/archive.tar.gz
kubectl exec -n NAMESPACE answer-restore-check -- sh -ec \
  'mkdir /scratch/restored && tar -xzf /scratch/archive.tar.gz -C /scratch/restored'
kubectl cp NAMESPACE/answer-restore-check:/scratch/restored "$RESTORE_DIR/restored"
# Set this to the effective database.sqlite.file for the archived release.
SQLITE_FILE=/data/answer.db
case "$SQLITE_FILE" in
  /data/*) RESTORED_DB="$RESTORE_DIR/restored/${SQLITE_FILE#/data/}" ;;
  *) printf '%s\n' 'The database file must be under /data to be included in the archive.' >&2; exit 1 ;;
esac
if [ ! -f "$RESTORED_DB" ]; then
  printf 'Restored database file not found: %s\n' "$RESTORED_DB" >&2
  exit 1
fi
sqlite3 --readonly "$RESTORED_DB" 'PRAGMA integrity_check;'
kubectl delete pod answer-restore-check -n NAMESPACE
```

An `ok` integrity result and expected application records establish that the archive can be read. For disaster
recovery, provision a separate PVC, mount it in a helper Pod and extract the verified archive to that claim.
Deploy a separate Answer release with `persistence.existingClaim` pointing at the recovered claim, confirm
logins and uploaded content, and switch traffic after quiescing the old writer. Retain the original claim for
recovery and reconciliation.

### PostgreSQL

```bash
mc cp backup/my-backups/answer/answer-postgresql-20260323T030000Z.sql.gz /tmp/
gunzip /tmp/answer-postgresql-20260323T030000Z.sql.gz
psql -h <host> -U answer -d answer < /tmp/answer-postgresql-20260323T030000Z.sql
```

### MySQL

```bash
mc cp backup/my-backups/answer/answer-mysql-20260323T030000Z.sql.gz /tmp/
gunzip /tmp/answer-mysql-20260323T030000Z.sql.gz
mysql -h <host> -u answer -p answer < /tmp/answer-mysql-20260323T030000Z.sql
```

### MySQL version recovery

Before upgrading from bundled MySQL 26.7.0 to 26.10.0, stop application writes and save a logical dump from
the old server with an engine-matched client. Test that dump by importing it into a separate 26.7.0 server
with a new persistent claim and checking the application schema and known records. Record the original
chart version, image tags, private release values and credentials needed for recovery.

If recovery to the old version is required after the upgrade, quiesce the current writers and retain the
upgraded data claim. Provision a separate old-version release and restore the pre-upgrade dump into that
new claim. Validate the old engine, SQL records and application login before redirecting traffic. An in-place
Helm rollback can point the old MySQL process at a data directory already upgraded by the newer engine;
reuse of that directory is unsafe without verified upstream downgrade support.

The pre-upgrade dump represents the point when writes stopped. Preserve newer writes from the upgraded
server and reconcile, export, or replay them using a tested application-level procedure before cutover.

<!-- @AI-METADATA
type: chart-docs
title: Backup and Restore
description: S3 backup strategy and restore procedures for the Apache Answer Helm chart

keywords: backup, restore, s3, cronjob, sqlite, postgresql, mysql, minio

purpose: Help operators configure and use the backup system
scope: Chart

relations:
  - charts/answer/README.md
  - charts/answer/values.yaml
  - charts/answer/docs/database.md
path: charts/answer/docs/backup.md
version: 1.0
date: 2026-03-23
-->
