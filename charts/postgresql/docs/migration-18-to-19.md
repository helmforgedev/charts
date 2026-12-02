# Migrating from PostgreSQL 18 to 19

Chart 3.x changes the default PostgreSQL image from 18.7 to 19.0. PostgreSQL
major releases use incompatible data-directory formats. Do not upgrade the
chart against an existing PostgreSQL 18 PVC and do not attach that PVC to a
PostgreSQL 19 pod.

The supported baseline procedure is a logical dump and restore into a new
PostgreSQL 19 release and new storage. For large or low-downtime databases,
design and rehearse a logical-replication or `pg_upgrade` migration separately.

## Before the maintenance window

1. Verify that every required extension supports PostgreSQL 19.
2. Test the migration with a production-like copy of the database.
3. Confirm the PostgreSQL 18 backup is readable and retain the original PVCs.
4. Stop application writes before taking the final dump.
5. Export global roles with `pg_dumpall --roles-only`, review them, and recreate
   every required non-chart role on PostgreSQL 19 before restoring the database.
6. Record role mappings, ownership, grants, connection settings, and the
   rollback plan.

## Logical dump and restore

The following outline deliberately uses a new Helm release and new PVC. Replace
the release names, namespace, database, and credentials for your environment.

```bash
# Source: chart 2.2.3 / PostgreSQL 18.7
kubectl exec -n database postgresql18-postgresql-0 -- \
  bash -ec 'PGPASSWORD="$POSTGRES_PASSWORD" pg_dump \
  --format=custom -U postgres -d app' \
  > app-postgresql18.dump

# Install chart 3.x as a separate PostgreSQL 19 release and wait until ready.
helm upgrade --install postgresql19 oci://ghcr.io/helmforgedev/helm/postgresql \
  --version 3.0.0 --namespace database \
  --set auth.postgresPassword='<postgres-password>' \
  --set auth.password='<application-password>' \
  --wait

# Restore into the new PostgreSQL 19 database.
kubectl exec -i -n database postgresql19-postgresql-0 -- \
  bash -ec 'PGPASSWORD="$POSTGRES_PASSWORD" pg_restore \
  --clean --if-exists -U postgres -d app' \
  < app-postgresql18.dump
```

The chart creates its configured application role before restore. Recreate any
additional source roles first so `pg_restore` can restore object ownership and
grants. If you intentionally map source roles to different target roles, use
`--no-owner --no-privileges` only together with explicit, reviewed `ALTER ...
OWNER TO ...` and `GRANT ...` statements before application validation.

## Validation and cutover

Verify the server major version, row counts, extensions, ownership, grants,
sequences, application queries, metrics, and backups before changing application
traffic. Keep the PostgreSQL 18 release stopped but recoverable until the
rollback window closes. Switching traffic back to the untouched PostgreSQL 18
release is safe only before PostgreSQL 19 accepts writes. After target writes
begin, fence all writers and execute a rehearsed data-reconciliation procedure
before switching traffic back. Neither rollback path may reuse the PostgreSQL 19
data directory with PostgreSQL 18.

The chart-owned `ci/major-upgrade-test.sh` provides an executable reference for
this flow and is run by the HelmForge full chart validation gate.
