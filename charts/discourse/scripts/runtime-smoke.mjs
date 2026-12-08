// SPDX-License-Identifier: Apache-2.0
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';

const [context, namespace, release] = process.argv.slice(2);
if (!context?.startsWith('k3d-helmforge-') || !namespace?.startsWith('hf-') || !release) {
  throw new Error('Explicit HelmForge lab context, namespace, and release required');
}

const kubectl = (args, timeout = 30_000) => execFileSync('kubectl', [
  '--context', context, '-n', namespace, ...args,
], { encoding: 'utf8', timeout, stdio: ['ignore', 'pipe', 'pipe'] });

const selector = `app.kubernetes.io/name=discourse,app.kubernetes.io/instance=${release}`;
const list = resource => JSON.parse(kubectl(['get', resource, '-l', selector, '-o', 'json'])).items;
const deployments = list('deployments');
const services = list('services');
assert.equal(deployments.length, 1, 'Expected one Discourse Deployment');
assert.equal(services.length, 1, 'Expected one Discourse Service');
const [deployment] = deployments;
const [service] = services;
const container = deployment.spec.template.spec.containers.find(item => item.name === 'discourse');
const hostname = container.env.find(item => item.name === 'DISCOURSE_HOSTNAME')?.value;
assert.ok(hostname, 'Expected the configured Discourse hostname');
const listener = container.ports.find(port => port.name === 'http')?.containerPort;
const servicePort = service.spec.ports.find(port => port.name === 'http');
assert.ok(Number.isInteger(listener) && servicePort, 'Expected Discourse HTTP listener and Service');
assert.equal(servicePort.targetPort, 'http');

const probeImage = deployment.spec.template.spec.initContainers.find(item => item.name === 'wait-for-services').image;
const probe = 'discourse-service-smoke';
const url = `http://${service.metadata.name}:${servicePort.port}/srv/status`;
kubectl([
  'run', probe, '--restart=Never', `--image=${probeImage}`, '--labels=helmforge.dev/runtime-fixture=true',
  '--overrides={"apiVersion":"v1","spec":{"automountServiceAccountToken":false}}', '--command', '--',
  'wget', '-O', '/dev/null', '-T', '12', '--header', `Host: ${hostname}`, url,
]);
try {
  kubectl(['wait', `pod/${probe}`, '--for=jsonpath={.status.phase}=Succeeded', '--timeout=45s'], 55_000);
  console.log(`Discourse status passed through Service ${service.metadata.name}:${servicePort.port} to Nginx ${listener}.`);
} catch (error) {
  try {
    console.error(kubectl(['logs', probe]));
  } catch {
    console.error(kubectl(['describe', 'pod', probe]));
  }
  throw error;
} finally {
  kubectl(['delete', 'pod', probe, '--ignore-not-found', '--timeout=30s'], 40_000);
}
