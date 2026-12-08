// SPDX-License-Identifier: Apache-2.0
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';

const [context, namespace, release] = process.argv.slice(2);
assert.ok(context?.startsWith('k3d-helmforge-') && namespace && release,
  'Explicit HelmForge lab context, namespace and release required');

const target = ['--context', context, '--namespace', namespace];
const run = args => execFileSync('kubectl', [...target, ...args], {encoding: 'utf8', timeout: 60_000});
const workloads = JSON.parse(run([
  'get', 'deployments', '-l', 'app.kubernetes.io/instance=' + release, '-o', 'json',
])).items;
const deployment = workloads.find(item => item.spec.template.spec.containers.some(container =>
  container.name === 'hoppscotch'));
assert.ok(deployment, 'Hoppscotch deployment is required');

const checks = String.raw`
  import assert from 'node:assert/strict';
  const port = process.env.HOPP_ALTERNATE_PORT;
  assert.match(port ?? '', /^\d+$/, 'AIO listener port');
  const request = route => fetch('http://127.0.0.1:' + port + route, {
    redirect: 'manual', signal: AbortSignal.timeout(10_000),
  });
  async function html(route) {
    const response = await request(route);
    assert.equal(response.status, 200, route);
    assert.match(response.headers.get('content-type') ?? '', /^text\/html\b/, route);
    return response.text();
  }
  assert.equal(await html('/settings'), await html('/'), 'Web application deep-link fallback');
  assert.equal(await html('/admin/users'), await html('/admin/'), 'Admin dashboard deep-link fallback');
  const backend = await request('/backend/ping');
  assert.equal(backend.status, 200, 'Backend health route');
  assert.equal((await backend.text()).trim(), 'Success', 'Expected the Hoppscotch backend response');
`;
run(['exec', 'deployment/' + deployment.metadata.name, '--container', 'hoppscotch', '--',
  'node', '--input-type=module', '-e', checks]);
console.log('Hoppscotch web and admin deep links render their SPA shells and the backend health route responds.');
