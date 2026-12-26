/* SPDX-License-Identifier: Apache-2.0 */
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { gunzipSync } from 'node:zlib';

const [context, namespace, release] = process.argv.slice(2);
assert.ok(context && namespace && release);
const run = (args, options = {}) => execFileSync('kubectl', [
  '--context', context, '-n', namespace, ...args,
], { encoding: 'utf8', timeout: 120_000, ...options });

const cronJobs = JSON.parse(run(['get', 'cronjobs', '-l',
  'app.kubernetes.io/instance=' + release, '-o', 'json'])).items;
if (cronJobs.length === 0) {
  console.log('No scheduled backup in this scenario.');
  process.exit(0);
}
assert.equal(cronJobs.length, 1);
const cronJob = cronJobs[0].metadata.name;
const job = release + '-backup-smoke';
const verifier = release + '-backup-verifier';
const rejectedJob = release + '-backup-reject';
const legacyJob = release + '-backup-legacy';

run(['rollout', 'status', 'deployment/backup-s3', '--timeout=120s']);
try {
  const manifest = JSON.parse(run(['create', 'job', job,
    '--from=cronjob/' + cronJob, '--dry-run=client', '-o', 'json']));
  const upload = manifest.spec.template.spec.containers.find(container => container.name === 'upload');
  if (upload.image.includes('aws-cli')) {
    // Emulate credentials supplied by a workload identity integration in the lab.
    // The chart itself must not contain these static Secret references.
    assert.ok(!upload.env.some(env => env.name === 'S3_ACCESS_KEY' || env.name === 'S3_SECRET_KEY'));
    upload.env.push({
      name: 'AWS_ACCESS_KEY_ID',
      valueFrom: { secretKeyRef: { name: 'backup-s3', key: 'access-key' } },
    }, {
      name: 'AWS_SECRET_ACCESS_KEY',
      valueFrom: { secretKeyRef: { name: 'backup-s3', key: 'secret-key' } },
    });
  }
  run(['apply', '-f', '-'], { input: JSON.stringify(manifest) });
  run(['wait', 'job/' + job, '--for=condition=Complete', '--timeout=120s']);
  run(['run', verifier, '--image=docker.io/helmforge/mc:1.0.0',
    '--restart=Never', '--labels=helmforge.dev/runtime-fixture=true',
    '--env=HOME=/tmp', '--command', '--', 'sleep', '300']);
  run(['wait', 'pod/' + verifier, '--for=condition=Ready', '--timeout=120s']);
  const mc = (...args) => run(['exec', verifier, '--', 'mc', ...args]);
  mc('alias', 'set', 'backup', 'http://backup-s3:9000',
    'fixtureadmin', 'fixture-only-listmonk-backup');
  const objects = mc('find', 'backup/listmonk-backup', '--name', '*.sql.gz')
    .trim().split('\n').filter(Boolean);
  assert.equal(objects.length, 1);
  const bytes = run(['exec', verifier, '--', 'mc', 'cat', objects[0]],
    { encoding: 'buffer', maxBuffer: 32 * 1024 * 1024 });
  const dump = gunzipSync(bytes).toString('utf8');
  assert.match(dump, /CREATE TABLE public\.subscribers/);
  assert.match(dump, /PostgreSQL database dump complete/);
  const databasePods = JSON.parse(run(['get', 'pods', '-l',
    'app.kubernetes.io/instance=' + release + ',app.kubernetes.io/name=postgresql', '-o', 'json'])).items;
  assert.equal(databasePods.length, 1);
  const databasePod = databasePods[0].metadata.name;
  const sql = (database, query, input) => run(['exec', '-i', databasePod, '-c', 'postgresql', '--',
    'sh', '-ec', 'PGPASSWORD="$POSTGRES_PASSWORD" exec psql -h 127.0.0.1 -U postgres -d "$1" -v ON_ERROR_STOP=1 -tA' +
      (query ? ' -c "$2"' : ''), 'sql', database, ...(query ? [query] : [])], { input });
  sql('postgres', 'CREATE DATABASE listmonk_backup_restore');
  sql('listmonk_backup_restore', null, dump);
  assert.equal(sql('listmonk_backup_restore', "SELECT to_regclass('public.subscribers') IS NOT NULL").trim(), 't');

  const rejected = structuredClone(manifest);
  rejected.metadata.name = rejectedJob;
  rejected.spec.backoffLimit = 0;
  const dumpContainer = rejected.spec.template.spec.initContainers.find(container => container.name === 'postgres-backup');
  // Exercise the dump failure before upload without producing an expected FATAL
  // message in the healthy database's log stream.
  dumpContainer.env.find(env => env.name === 'DB_HOST').value = '127.0.0.1';
  dumpContainer.env.find(env => env.name === 'DB_PORT').value = '1';
  run(['apply', '-f', '-'], { input: JSON.stringify(rejected) });
  run(['wait', 'job/' + rejectedJob, '--for=condition=Failed', '--timeout=120s']);
  const failed = JSON.parse(run(['get', 'pods', '-l', 'job-name=' + rejectedJob, '-o', 'json'])).items;
  assert.equal(failed.length, 1);
  const dumpStatus = failed[0].status.initContainerStatuses.find(container => container.name === 'postgres-backup');
  assert.notEqual(dumpStatus.state.terminated.exitCode, 0);
  assert.ok(!(failed[0].status.containerStatuses ?? []).some(container => container.state.terminated?.exitCode === 0));
  assert.deepEqual(mc('find', 'backup/listmonk-backup', '--name', '*.sql.gz').trim().split('\n').filter(Boolean), objects);
  if (!upload.image.includes('aws-cli')) {
    const legacy = structuredClone(manifest);
    legacy.metadata.name = legacyJob;
    const legacyUpload = legacy.spec.template.spec.containers.find(container => container.name === 'upload');
    // An outstanding static Job may mount the updated script without the new
    // configuration-directory environment variable or dedicated tmp volume.
    legacyUpload.env = legacyUpload.env.filter(env => env.name !== 'MC_CONFIG_DIR' && env.name !== 'HOME');
    legacyUpload.env.find(env => env.name === 'S3_PREFIX').value = 'legacy-job';
    legacyUpload.volumeMounts = legacyUpload.volumeMounts.filter(mount => mount.name !== 'tmp');
    legacyUpload.securityContext.readOnlyRootFilesystem = false;
    run(['apply', '-f', '-'], { input: JSON.stringify(legacy) });
    run(['wait', 'job/' + legacyJob, '--for=condition=Complete', '--timeout=120s']);
    const legacyObjects = mc('find', 'backup/listmonk-backup/legacy-job', '--name', '*.sql.gz')
      .trim().split('\n').filter(Boolean);
    assert.equal(legacyObjects.length, 1);
    console.log('Verified the updated uploader can complete a legacy static backup Job.');
  }
  console.log('Verified a complete Listmonk database restore and that a rejected dump never uploaded an archive.');
} finally {
  run(['delete', 'job/' + job, 'job/' + rejectedJob, 'job/' + legacyJob, 'pod/' + verifier, '--ignore-not-found']);
}
