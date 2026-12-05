// SPDX-License-Identifier: Apache-2.0
import assert from 'node:assert/strict';
import { execFileSync, spawn } from 'node:child_process';
import { request } from 'node:http';
import { request as secureRequest } from 'node:https';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { setTimeout as delay } from 'node:timers/promises';

const [context, namespace, release] = process.argv.slice(2);
assert.ok(context?.startsWith('k3d-helmforge-') && namespace && release, 'HelmForge lab context and release required');
const kubeArgs = ['--context', context, '-n', namespace];
function kubectl(args, input) {
  return execFileSync('kubectl', [...kubeArgs, ...args], { input, encoding: 'utf8', timeout: 15000, windowsHide: true });
}

const query = JSON.parse(kubectl(['get', 'pods', '-l', `app.kubernetes.io/instance=${release}`, '-o', 'json']));
assert.ok(query.items.length > 0, 'Expected chart Pods');
assert.ok(query.items.every(pod => pod.status.conditions?.some(c => c.type === 'Ready' && c.status === 'True')), 'All chart Pods must be ready');
const scenarioKey = 'helmforge.dev/runtime-scenario';
const scenarios = new Set(query.items.map(pod => pod.metadata.annotations?.[scenarioKey] ?? 'readiness'));
assert.equal(scenarios.size, 1, 'Pomerium Pods must agree on the runtime scenario');
const [scenario] = scenarios;
assert.ok(['readiness', 'external-secrets', 'postgres-ha', 'controller-ingress', 'core-proxy'].includes(scenario),
  `Unknown Pomerium runtime scenario: ${scenario}`);
if (scenario === 'external-secrets') {
  const externalSecret = JSON.parse(kubectl(['get', 'externalsecret', 'pomerium-eso-credentials', '-o', 'json']));
  assert.ok(externalSecret.status.conditions.some(c => c.type === 'Ready' && c.status === 'True' && c.reason === 'SecretSynced'));
  const secret = JSON.parse(kubectl(['get', 'secret', 'pomerium-eso-credentials', '-o', 'json']));
  for (const key of ['shared-secret', 'cookie-secret']) {
    const text = Buffer.from(secret.data[key], 'base64').toString();
    assert.equal(Buffer.from(text, 'base64').length, 32);
  }
  assert.notEqual(secret.data['shared-secret'], secret.data['cookie-secret']);
  assert.equal(query.items[0].spec.volumes.find(volume => volume.name === 'credentials').secret.secretName, 'pomerium-eso-credentials');
  console.log('ExternalSecret SecretSynced, two distinct 32-byte keys and a ready Core workload.');
}
if (scenario === 'postgres-ha') {
  assert.ok(query.items.length >= 2, 'Expected HA Pods on the shared database');
  assert.ok(query.items.every(pod => pod.spec.volumes.some(volume => volume.name === 'postgres' && volume.secret.secretName === 'pomerium-ci-database')));
  console.log('Both Core replicas loaded the shared PostgreSQL and key Secrets.');
}
const controller = scenario === 'controller-ingress';
const proxy = scenario === 'core-proxy';
if (!proxy && !controller) {
  console.log(`Verified readiness on ${query.items.length} Pomerium Pod(s).`);
  process.exit(0);
}

const pod = query.items[0];
const port = pod.spec.containers.find(container => container.name === 'pomerium').ports.find(entry => entry.name === 'http').containerPort;
if (proxy) assert.equal(port, 18443);
const publicHost = 'public.pomerium.example.invalid';
const protectedHost = 'protected.pomerium.example.invalid';
let ca;
let temporaryDir;
const child = spawn('kubectl', [...kubeArgs, 'port-forward', `pod/${pod.metadata.name}`, `:${port}`, '--address=127.0.0.1'], {
  windowsHide: true,
  stdio: ['ignore', 'pipe', 'pipe'],
});
let output = '';
child.stdout.on('data', data => { output += data; });
child.stderr.on('data', data => { output += data; });

function send(localPort, host) {
  return new Promise((resolve, reject) => {
    const client = controller ? secureRequest : request;
    const tlsOptions = controller ? { servername: host, ca } : {};
    const req = client({ host: '127.0.0.1', port: localPort, path: '/', headers: { Host: host }, timeout: 5000, ...tlsOptions }, response => {
      response.setEncoding('utf8');
      let body = '';
      response.on('data', data => { body += data; });
      response.on('end', () => resolve({ status: response.statusCode, body, location: response.headers.location }));
    });
    req.on('error', reject);
    req.on('timeout', () => req.destroy(new Error('Pomerium HTTP request timed out')));
    req.end();
  });
}

function setUpNativeIngress() {
  temporaryDir = mkdtempSync(join(tmpdir(), 'pomerium-k3d-'));
  const key = join(temporaryDir, 'key.pem');
  const cert = join(temporaryDir, 'cert.pem');
  execFileSync('openssl', [
    'req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '1',
    '-subj', `/CN=${publicHost}`, '-addext', `subjectAltName=DNS:${publicHost},DNS:${protectedHost}`,
    '-keyout', key, '-out', cert,
  ], { stdio: 'ignore', timeout: 15000, windowsHide: true });
  ca = readFileSync(cert);
  kubectl(['apply', '-f', fileURLToPath(new URL('../ci/fixtures/proxy-values.yaml', import.meta.url))]);
  const tlsSecret = kubectl([
    'create', 'secret', 'tls', 'pomerium-ci-ingress-tls', '--cert', cert, '--key', key, '--dry-run=client', '-o', 'json',
  ]);
  kubectl(['apply', '-f', '-'], tlsSecret);
  const routes = [
    [publicHost, 'pomerium-public-fixture', { 'ingress.pomerium.io/allow_public_unauthenticated_access': 'true' }],
    [protectedHost, 'pomerium-protected-fixture', {
      'ingress.pomerium.io/policy': JSON.stringify([{ allow: { and: [{ email: { is: 'permitted@example.invalid' } }] } }]),
    }],
  ];
  const items = routes.map(([host, name, annotations]) => ({
    apiVersion: 'networking.k8s.io/v1',
    kind: 'Ingress',
    metadata: { name, annotations },
    spec: {
      ingressClassName: 'pomerium-ci',
      tls: [{ hosts: [host], secretName: 'pomerium-ci-ingress-tls' }],
      rules: [{ host, http: { paths: [{
        path: '/', pathType: 'Prefix', backend: { service: { name: 'pomerium-fixture', port: { number: 80 } } },
      }] } }],
    },
  }));
  kubectl(['apply', '-f', '-'], JSON.stringify({ apiVersion: 'v1', kind: 'List', items }));
}

try {
  for (let i = 0; i < 100 && !output.includes('Forwarding from'); i++) await delay(100);
  const localPort = Number(output.match(/127\.0\.0\.1:(\d+) ->/)?.[1]);
  assert.ok(localPort, `Cannot forward Pomerium listener: ${output}`);
  if (controller) setUpNativeIngress();
  let publicRoute;
  for (let attempt = 0; attempt < 25; attempt++) {
    publicRoute = await send(localPort, publicHost).catch(error => ({ status: 0, body: error.message }));
    if (publicRoute.status === 200) break;
    await delay(1500);
  }
  assert.ok(publicRoute, 'Public fixture did not respond');
  assert.equal(publicRoute.status, 200);
  assert.match(publicRoute.body, /Hostname: pomerium-fixture/);
  let protectedRoute = await send(localPort, protectedHost);
  // Native Ingress resources can reach the proxy in separate reconciliations.
  for (let attempt = 0; controller && protectedRoute.status === 404 && attempt < 24; attempt++) {
    await delay(1500);
    protectedRoute = await send(localPort, protectedHost);
  }
  assert.ok([302, 303, 307, 401, 403].includes(protectedRoute.status), `Protected route returned ${protectedRoute.status}`);
  assert.doesNotMatch(protectedRoute.body, /Hostname: pomerium-fixture/);
  console.log(`${controller ? 'Native Ingress with verified TLS' : 'Custom Core listener'} proxied the public fixture and denied the unauthenticated request to the protected upstream.`);
} finally {
  if (temporaryDir) rmSync(temporaryDir, { recursive: true, force: true });
  if (process.platform === 'win32' && child.pid) {
    try {
      execFileSync('taskkill', ['/PID', String(child.pid), '/T', '/F'], { stdio: 'ignore', windowsHide: true, timeout: 5000 });
    } catch {
      child.kill();
    }
  } else {
    child.kill();
  }
}
