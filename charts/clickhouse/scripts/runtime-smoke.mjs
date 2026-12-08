// SPDX-License-Identifier: Apache-2.0
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';

const [context, namespace, release, requestedVersion, action = 'smoke'] = process.argv.slice(2);
assert.ok(context?.startsWith('k3d-helmforge-') && namespace && release);
const k = args => execFileSync('kubectl', ['--context', context, '-n', namespace, ...args], {
  encoding: 'utf8', timeout: 30000, stdio: ['ignore', 'pipe', 'pipe'],
});
const pods = JSON.parse(k(['get', 'pods', '-l', `app.kubernetes.io/instance=${release}`, '-o', 'json'])).items;
const pod = pods.find(p => !p.metadata.deletionTimestamp && p.status.conditions?.some(c => c.type === 'Ready' && c.status === 'True')
  && p.spec.containers.some(c => c.name === 'clickhouse'));
assert.ok(pod, 'Ready ClickHouse server required');
const container = pod.spec.containers.find(c => c.name === 'clickhouse');
const httpPort = container.ports.find(p => p.name === 'http')?.containerPort;
const tcpPort = container.ports.find(p => p.name === 'tcp')?.containerPort;
assert.ok(httpPort && tcpPort, 'Named HTTP and TCP container ports required');
const versionSource = requestedVersion || container.image.split('@')[0].split(':').at(-1);
const version = versionSource?.match(/^\d+(?:\.\d+){1,3}/)?.[0];
assert.ok(version, 'Numeric ClickHouse image version required');
const exec = args => k(['exec', pod.metadata.name, '-c', 'clickhouse', '--', ...args]).trim();
const database = container.env.find(entry => entry.name === 'CLICKHOUSE_DB')?.value;
assert.ok(database, 'Configured ClickHouse database required');
// The client reads CLICKHOUSE_USER and CLICKHOUSE_PASSWORD from the container environment.
const sql = query => exec(['/usr/bin/clickhouse-client', '--host', '127.0.0.1', '--port', String(tcpPort),
  '--database', database, '--multiquery', '--query', query]);
const serverVersion = sql('SELECT version()');
assert.ok(serverVersion === version || serverVersion.startsWith(`${version}.`));
assert.equal(sql(`SELECT line FROM url('http://127.0.0.1:${httpPort}/ping', 'LineAsString', 'line String')`), 'Ok.');
assert.equal(sql('SELECT count() FROM numbers(5) AS left_rows INNER JOIN numbers(3) AS right_rows ON left_rows.number = right_rows.number'), '3');

if (pods.some(candidate => candidate.spec.containers.some(c => c.name === 'keeper'))) {
  const cluster = sql("SELECT DISTINCT cluster FROM system.clusters WHERE host_name LIKE '%-headless.%'");
  assert.match(cluster, /^[a-zA-Z0-9_-]+$/, 'An in-chart ClickHouse cluster is configured');
  const replicas = pods.filter(candidate => candidate.spec.containers.some(c => c.name === 'clickhouse')).length;
  assert.equal(sql(`SELECT count() FROM clusterAllReplicas('${cluster}', system.one)`), String(replicas));
  assert.match(sql("SELECT count() FROM system.zookeeper WHERE path = '/'"), /^\d+$/);
  sql(`CREATE TABLE helmforge_replication_fixture ON CLUSTER '${cluster}' (id UInt64) ENGINE = ReplicatedMergeTree('/clickhouse/helmforge/{shard}/{uuid}', '{replica}') ORDER BY id`);
  sql(`INSERT INTO helmforge_replication_fixture SETTINGS insert_quorum=${replicas}, insert_quorum_timeout=15000 VALUES (1)`);
  const remoteDatabase = database.replaceAll('\\', '\\\\').replaceAll("'", "\\'");
  assert.equal(sql(`SELECT sum(id) FROM clusterAllReplicas('${cluster}', '${remoteDatabase}', 'helmforge_replication_fixture')`), String(replicas));
  sql(`DROP TABLE helmforge_replication_fixture ON CLUSTER '${cluster}'`);
  console.log('PASS: Keeper coordinated a write to all replicas through their configured native and interserver listeners.');
}
if (action !== 'verify') {
  sql('SET enable_full_text_index=1; CREATE TABLE helmforge_upgrade_fixture (id UInt64, body String, INDEX body_idx body TYPE text(tokenizer = splitByNonAlpha)) ENGINE=MergeTree ORDER BY id');
  sql("INSERT INTO helmforge_upgrade_fixture SELECT number, concat('HelmForge fox ', toString(number)) FROM numbers(5)");
  sql("INSERT INTO helmforge_upgrade_fixture SELECT number+5, concat('HelmForge fox ', toString(number+5)) FROM numbers(5)");
}
assert.equal(sql('SELECT count(), sum(id) FROM helmforge_upgrade_fixture'), '10\t45');
assert.equal(sql("SELECT count() FROM helmforge_upgrade_fixture WHERE hasAnyTokens(body, ['fox']) SETTINGS force_data_skipping_indices='body_idx'"), '10');
if (action === 'verify') sql('ALTER TABLE helmforge_upgrade_fixture MATERIALIZE INDEX body_idx SETTINGS mutations_sync=2');
sql('OPTIMIZE TABLE helmforge_upgrade_fixture FINAL');
assert.equal(sql("SELECT count(), sum(id) FROM helmforge_upgrade_fixture WHERE hasAnyTokens(body, ['fox']) SETTINGS force_data_skipping_indices='body_idx'"), '10\t45');
if (version.startsWith('26.8.')) assert.equal(sql("SELECT value FROM system.merge_tree_settings WHERE name='text_index_serialization_version'"), 'v2_with_positions');
const metrics = container.ports.find(p => p.name === 'metrics');
if (metrics) {
  const output = sql(`SELECT line FROM url('http://127.0.0.1:${metrics.containerPort}/metrics', 'LineAsString', 'line String') WHERE startsWith(line, 'ClickHouseMetrics_') OR startsWith(line, 'ClickHouseProfileEvents_') LIMIT 2`);
  assert.match(output, /^ClickHouse(?:Metrics|ProfileEvents)_/m);
}
if (action === 'smoke') sql('DROP TABLE helmforge_upgrade_fixture');
console.log(`PASS: ClickHouse ${version}, configured SQL authentication, MergeTree writes/aggregation, text-index query before and after merge${metrics ? ', Prometheus metrics' : ''}.`);
