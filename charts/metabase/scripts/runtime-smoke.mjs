// SPDX-License-Identifier: Apache-2.0
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';

const [context, namespace, release] = process.argv.slice(2);
assert.ok(context?.startsWith('k3d-helmforge-') && namespace && release);

function kubectl(...args) {
  return JSON.parse(execFileSync('kubectl', [
    '--context', context, '--namespace', namespace, '--request-timeout=30s', ...args,
  ], { encoding: 'utf8', timeout: 35000 }));
}

const selector = `app.kubernetes.io/name=metabase,app.kubernetes.io/instance=${release}`;
const [deployment] = kubectl('get', 'deployments', '-l', selector, '-o', 'json').items;
const [service] = kubectl('get', 'services', '-l', selector, '-o', 'json').items;
assert.ok(deployment && service, 'Metabase Deployment and Service are required');

const container = deployment.spec.template.spec.containers.find(({ name }) => name === 'metabase');
assert.match(container.image, /:v0\.65\.10$/);
const listenerPort = container.ports.find(({ name }) => name === 'http').containerPort;
const servicePort = service.spec.ports.find(({ name }) => name === 'http');
assert.equal(servicePort.targetPort, 'http');

const proxyPath = `/api/v1/namespaces/${namespace}/services/${service.metadata.name}:${servicePort.port}/proxy/api/health`;
assert.equal(kubectl('get', '--raw', proxyPath).status, 'ok');
console.log(`Metabase v0.65.10 completed startup and responded through Service port ${servicePort.port} to HTTP listener ${listenerPort}.`);
