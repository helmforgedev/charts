// SPDX-License-Identifier: Apache-2.0
import assert from 'node:assert/strict';
import { execFileSync, spawn } from 'node:child_process';
import { setTimeout as delay } from 'node:timers/promises';
import { fileURLToPath } from 'node:url';

const [context, namespace, release] = process.argv.slice(2);
assert.ok(context?.startsWith('k3d-helmforge-') && namespace && release, 'HelmForge lab context and release required');
const kubeArgs = ['--context', context, '-n', namespace];
const selector = `app.kubernetes.io/instance=${release},app.kubernetes.io/name=omnigraph`;

function kubectl(args, timeout = 15_000) {
  return execFileSync('kubectl', [...kubeArgs, ...args], { encoding: 'utf8', timeout, windowsHide: true });
}

function get(kind, ...args) {
  return JSON.parse(kubectl(['get', kind, ...args, '-o', 'json']));
}

function activePod() {
  const { items } = get('pods', '-l', selector);
  const running = items.filter(pod => !pod.metadata.deletionTimestamp);
  assert.equal(running.length, 1, 'Expected exactly one live writer Pod');
  assert.ok(running[0].status.conditions.some(condition => condition.type === 'Ready' && condition.status === 'True'));
  return running[0];
}

const pod = activePod();
const scenario = pod.metadata.annotations?.['helmforge.dev/runtime-scenario'] ?? 'default';
const server = pod.spec.containers.find(container => container.name === 'omnigraph');
const reference = server.env.find(variable => variable.name === 'OMNIGRAPH_SERVER_BEARER_TOKENS_JSON').valueFrom.secretKeyRef;
const token = JSON.parse(Buffer.from(get('secret', reference.name).data[reference.key], 'base64'))['act-admin'];
assert.equal(typeof token, 'string', 'Expected the CI operator token');

if (scenario === 'external-secrets') {
  assert.ok(get('externalsecret', reference.name).status.conditions.some(condition =>
    condition.type === 'Ready' && condition.status === 'True' && condition.reason === 'SecretSynced'));
  assert.ok(token === 'helmforge-test-token', 'ExternalSecret did not deliver the fixture token');
}

const service = get('services', '-l', selector).items.find(item => item.spec.ports.some(port => port.name === 'http'));
assert.ok(service, 'Expected the HTTP Service');
if (scenario === 'graph') {
  assert.equal(service.spec.ports.find(port => port.name === 'http').port, 9080);
  assert.equal(server.ports.find(port => port.name === 'http').containerPort, 18080);
}
if (scenario === 'routing') {
  const { clusterIPs, ipFamilies, ports } = service.spec;
  assert.deepEqual(ipFamilies, ['IPv4', 'IPv6']);
  for (const [index, family] of ipFamilies.entries()) {
    const ipv6 = family === 'IPv6';
    const address = ipv6 ? `[${clusterIPs[index]}]` : clusterIPs[index];
    const response = kubectl([
      'exec', pod.metadata.name, '-c', 'omnigraph', '--',
      'curl', '-fgsS', ipv6 ? '-6' : '-4', '--max-time', '8',
      `http://${address}:${ports.find(port => port.name === 'http').port}/healthz`,
    ]);
    assert.ok(response, `Expected a health response through the ${family} Service IP`);
  }
  console.log('IPv4 and IPv6 ClusterIPs both served the native health endpoint.');
}

async function withService(check) {
  const forward = spawn('kubectl', [...kubeArgs, 'port-forward', `service/${service.metadata.name}`, ':http', '--address=127.0.0.1'], {
    windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'],
  });
  let output = '';
  let spawnError;
  forward.stdout.on('data', data => { output += data; });
  forward.stderr.on('data', data => { output += data; });
  forward.on('error', error => { spawnError = error; });
  try {
    for (let attempt = 0; attempt < 60; attempt += 1) {
      if (spawnError) throw spawnError;
      const port = /Forwarding from 127\.0\.0\.1:(\d+)/.exec(output)?.[1];
      if (port) {
        const send = (path, options = {}) => fetch(`http://127.0.0.1:${port}${path}`, {
          ...options,
          signal: AbortSignal.timeout(12_000),
          headers: {
            'Omnigraph-Http-Api': '0.14',
            ...(options.authorized === false ? {} : { Authorization: `Bearer ${token}` }),
            ...options.headers,
          },
        });
        return await check(send);
      }
      if (forward.exitCode !== null) break;
      await delay(250);
    }
    assert.fail(`Service port-forward failed: ${output}`);
  } finally {
    if (process.platform === 'win32' && forward.pid) {
      try {
        execFileSync('taskkill', ['/PID', String(forward.pid), '/T', '/F'], {
          stdio: 'ignore', timeout: 5000, windowsHide: true,
        });
      } catch {
        forward.kill();
      }
    } else {
      forward.kill();
    }
  }
}

async function checkRead(send) {
  const response = await send('/graphs/evidence/query', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({
      query: 'query find() { match { $entry: Evidence { slug: "persisted" } } return { $entry.title as title } }',
      name: 'find',
      params: {},
    }),
  });
  const body = await response.text();
  assert.equal(response.status, 200, body);
  assert.match(body, /persisted across replacement/);
}

const hasGraph = ['graph', 's3'].includes(scenario);
await withService(async send => {
  for (const endpoint of ['/healthz', '/readyz']) {
    assert.equal((await send(endpoint, { authorized: false })).status, 200);
  }
  assert.equal((await send('/graphs', { authorized: false })).status, 401);
  const response = await send('/graphs');
  assert.equal(response.status, 200);
  assert.equal((await response.json()).graphs.length, hasGraph ? 1 : 0);
  if (hasGraph) {
    const mutation = await send('/graphs/evidence/load/ndjson', {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-ndjson' },
      body: JSON.stringify({ type: 'Evidence', data: { slug: 'persisted', title: 'persisted across replacement' } }) + '\n',
    });
    assert.ok(mutation.ok, await mutation.text());
    await checkRead(send);
  }
});

if (hasGraph) {
  const deployment = get('deployments', '-l', selector).items[0].metadata.name;
  kubectl(['rollout', 'restart', `deployment/${deployment}`]);
  kubectl(['rollout', 'status', `deployment/${deployment}`, '--timeout=95s'], 105_000);
  assert.notEqual(activePod().metadata.uid, pod.metadata.uid, 'Expected a replacement writer Pod');
  await withService(checkRead);
}

if (scenario === 'default') {
  const chartPath = fileURLToPath(new URL('../', import.meta.url));
  const upgrade = ['upgrade', release, chartPath, '--kube-context', context, '-n', namespace, '--reuse-values'];
  const options = { encoding: 'utf8', timeout: 60_000, windowsHide: true, stdio: 'pipe' };
  assert.throws(
    () => execFileSync('helm', [...upgrade, '--dry-run=server', '--set-string', 'bootstrap.actor=act-other'], options),
    error => /generated Secret has no token for bootstrap.actor/.test(error.stderr ?? ''),
  );
  const previousTokenMap = get('secret', reference.name).data[reference.key];
  try {
    execFileSync('helm', [...upgrade, '--set-string', `auth.existingSecret=${reference.name}`], options);
    assert.ok(get('secret', reference.name).data[reference.key] === previousTokenMap, 'Expected the retained token map');
  } finally {
    execFileSync('helm', [...upgrade, '--set-string', 'auth.existingSecret='], options);
  }
  assert.ok(get('secret', reference.name).data[reference.key] === previousTokenMap, 'Expected the restored generated Secret');
  console.log('Helm rejected a missing bootstrap actor, preserved the token map and restored release-managed credentials.');
}

console.log(hasGraph
  ? `Authenticated graph write and read persisted across ${scenario} writer replacement.`
  : `HTTP health, readiness and authenticated graph inventory verified (${scenario}).`);
