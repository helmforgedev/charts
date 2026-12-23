// SPDX-License-Identifier: Apache-2.0
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';

const context = process.env.HELMFORGE_KUBE_CONTEXT;
const chartRepo = process.env.HELMFORGE_CHARTS_DIR;
assert.match(context ?? '', /^k3d-helmforge-[a-z0-9-]+$/);
assert.ok(chartRepo);
const previousApp = '2.16.0';
const currentApp = '2.17.1';
const marker = 'HelmForge migration board';
const id = 'helmforge-upgrade-board';
const password = 'helmforge-lab-homarr-upgrade';
const release = 'homarr-upgrade';

function command(program, args, timeout = 450_000) {
  return execFileSync(program, args, { encoding: 'utf8', timeout, windowsHide: true }).trim();
}

const baseline = command('git', ['-C', chartRepo, 'show', 'origin/main:charts/homarr/Chart.yaml']);
const previousChart = baseline.match(/^version:\s*["']?([^"'\s]+)/m)?.[1];
assert.match(previousChart ?? '', /^\d+\.\d+\.\d+$/);
assert.equal(baseline.match(/^appVersion:\s*["']?([^"'\s]+)/m)?.[1], previousApp);

for (const mode of ['sqlite', 'postgresql']) {
  const namespace = 'homarr-upgrade-' + mode + '-' + randomUUID().slice(0, 8);
  const kube = ['--context', context, '--namespace', namespace];
  const helm = ['--kube-context', context, '--namespace', namespace, '--wait', '--timeout', '7m'];

  function pods() {
    return JSON.parse(command('kubectl', [...kube, 'get', 'pods', '-l', 'app.kubernetes.io/instance=' + release,
      '-o', 'json'])).items.filter(pod => !pod.metadata.deletionTimestamp);
  }

  function application() {
    const pod = pods().find(candidate => candidate.spec.containers.some(container => container.name === 'homarr'));
    assert.ok(pod, 'Homarr pod required');
    return pod;
  }

  function checkImage(version) {
    assert.equal(application().spec.containers.find(container => container.name === 'homarr').image,
      'ghcr.io/homarr-labs/homarr:v' + version);
  }

  function sqlite(source) {
    const payload = Buffer.from(source).toString('base64');
    const code = "eval(Buffer.from('" + payload + "','base64').toString())";
    return command('kubectl', [...kube, 'exec', application().metadata.name, '-c', 'homarr', '--', 'node', '-e', code]);
  }

  function postgres(sql) {
    const pod = pods().find(candidate => candidate.metadata.labels['app.kubernetes.io/name'] === 'postgresql');
    assert.ok(pod, 'PostgreSQL pod required');
    return command('kubectl', [...kube, 'exec', pod.metadata.name, '--', 'env', 'PGPASSWORD=' + password,
      'psql', '-h', '127.0.0.1', '-U', 'homarr', '-d', 'homarr', '-v', 'ON_ERROR_STOP=1', '-tA', '-c', sql]);
  }

  function seed() {
    if (mode === 'sqlite') {
      sqlite("const db=require('node:sqlite').DatabaseSync; const conn=new db('/appdata/db/db.sqlite',{timeout:10000});"
        + "conn.prepare('INSERT INTO board(id, name) VALUES (?, ?)').run(" + JSON.stringify(id) + "," + JSON.stringify(marker) + ");conn.close()");
    } else {
      postgres("INSERT INTO board(id, name) VALUES ('" + id + "', '" + marker + "');");
    }
  }

  function verify(upgraded) {
    if (mode === 'sqlite') {
      const result = JSON.parse(sqlite("const conn=new (require('node:sqlite').DatabaseSync)('/appdata/db/db.sqlite',{timeout:10000});"
        + "const board=conn.prepare('SELECT name FROM board WHERE id=?').get(" + JSON.stringify(id) + ");"
        + "const column=(table,name)=>conn.prepare('SELECT count(*) AS n FROM pragma_table_info(?) WHERE name=?').get(table,name).n;"
        + "const receipt=conn.prepare('SELECT count(*) AS n FROM sqlite_schema WHERE type=? AND name=?').get('table','board_save_receipt').n;"
        + "console.log(JSON.stringify([board.name,column('board','container_opacity'),column('item','instance_id'),receipt]));conn.close()"));
      assert.deepEqual(result, [marker, Number(upgraded), Number(upgraded), Number(upgraded)]);
    } else {
      assert.equal(postgres("SELECT name FROM board WHERE id='" + id + "';"), marker);
      assert.equal(postgres("SELECT count(*) FROM information_schema.columns WHERE table_schema='public' AND "
        + "((table_name='board' AND column_name='container_opacity') OR (table_name='item' AND column_name='instance_id'));"),
        upgraded ? '2' : '0');
      assert.equal(postgres("SELECT count(*) FROM information_schema.tables WHERE table_schema='public' AND table_name='board_save_receipt';"),
        upgraded ? '1' : '0');
    }
  }

  command('kubectl', ['--context', context, 'create', 'namespace', namespace]);
  try {
    const values = ['--set-string', 'database.mode=' + mode];
    if (mode === 'postgresql') values.push('--set', 'postgresql.enabled=true', '--set-string', 'postgresql.auth.password=' + password);
    command('helm', ['install', release, 'oci://ghcr.io/helmforgedev/helm/homarr', '--version', previousChart, ...helm, ...values]);
    checkImage(previousApp);
    seed();
    verify(false);
    command('helm', ['upgrade', release, '.', '--reset-then-reuse-values', ...helm]);
    checkImage(currentApp);
    verify(true);
    console.log('Homarr ' + mode + ': retained board and confirmed all three schema migrations on 2.17.1.');
  } finally {
    command('kubectl', ['--context', context, 'delete', 'namespace', namespace, '--wait=true', '--timeout=2m'], 130_000);
  }
}