// SPDX-License-Identifier: Apache-2.0
import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';

const [context, namespace, release] = process.argv.slice(2);
assert.ok(context?.startsWith('k3d-helmforge-') && namespace && release,
  'Explicit HelmForge lab context, namespace, and release are required');

const kubectl = (args) => execFileSync(
  'kubectl',
  ['--context', context, '-n', namespace, ...args],
  { encoding: 'utf8', timeout: 60_000, stdio: ['ignore', 'pipe', 'pipe'] },
);

const pods = JSON.parse(kubectl([
  'get', 'pods', '-l', `app.kubernetes.io/instance=${release}`, '-o', 'json',
])).items;
const pod = pods.find((candidate) => !candidate.metadata.deletionTimestamp
  && candidate.status.conditions?.some((condition) => condition.type === 'Ready' && condition.status === 'True')
  && candidate.spec.containers.some((container) => container.name === 'pihole'));
assert.ok(pod, 'A Ready Pi-hole pod is required');

const container = pod.spec.containers.find((candidate) => candidate.name === 'pihole');
const dnsPort = container.ports.find((port) => port.name === 'dns-tcp')?.containerPort;
const dnsUdpPort = container.ports.find((port) => port.name === 'dns-udp')?.containerPort;
const httpPort = container.ports.find((port) => port.name === 'http')?.containerPort;
const environment = Object.fromEntries(container.env.filter((entry) => 'value' in entry)
  .map((entry) => [entry.name, entry.value]));

assert.equal(dnsPort, dnsUdpPort, 'DNS TCP and UDP listeners must use the same port');
assert.equal(environment.FTLCONF_dns_port, String(dnsPort));
const primaryHttpListener = new RegExp(`^(?:\\+|0\\.0\\.0\\.0:)?${httpPort}o?$`);
assert.ok(
  environment.FTLCONF_webserver_port.split(',').some((listener) => primaryHttpListener.test(listener.trim())),
  `FTLCONF_webserver_port must include pod-reachable primary HTTP listener ${httpPort}`,
);

const check = [
  'set -eu',
  `curl -fsSL --max-time 10 http://127.0.0.1:${httpPort}/admin/ >/dev/null`,
  `dig +notcp +time=5 +tries=1 @127.0.0.1 -p ${dnsPort} pi.hole A | grep -Eq 'status: (NOERROR|NXDOMAIN)'`,
  `dig +tcp +time=5 +tries=1 @127.0.0.1 -p ${dnsPort} pi.hole A | grep -Eq 'status: (NOERROR|NXDOMAIN)'`,
].join('; ');
kubectl(['exec', pod.metadata.name, '-c', 'pihole', '--', 'sh', '-ec', check]);

const exporter = pod.spec.containers.find((candidate) => candidate.name === 'exporter');
if (exporter) {
  const authenticationProbe = container.startupProbe?.exec?.command?.[2];
  assert.match(authenticationProbe ?? '', /\/api\/auth/, 'Metrics must render the authentication startup probe');
  const rejectedAuthentication = spawnSync(
    'kubectl',
    [
      '--context', context, '-n', namespace, 'exec', pod.metadata.name, '-c', 'pihole', '--',
      'sh', '-ec', `FTLCONF_webserver_api_password='helmforge-invalid-probe-password'; ${authenticationProbe}`,
    ],
    { encoding: 'utf8', timeout: 60_000, stdio: ['ignore', 'pipe', 'pipe'] },
  );
  assert.equal(rejectedAuthentication.error, undefined, 'The invalid-credential probe subprocess must complete');
  assert.equal(rejectedAuthentication.signal, null, 'The invalid-credential probe subprocess must not be signaled');
  assert.equal(rejectedAuthentication.status, 4, 'The startup probe must reject an invalid Pi-hole credential');
  kubectl(['exec', pod.metadata.name, '-c', 'pihole', '--', 'sh', '-ec', authenticationProbe]);

  const metricsPort = exporter.ports.find((port) => port.name === 'metrics')?.containerPort;
  assert.ok(Number.isInteger(metricsPort), 'The exporter must expose a named metrics port');
  const metrics = kubectl([
    'exec', pod.metadata.name, '-c', 'pihole', '--',
    'curl', '-fsSL', '--max-time', '15', `http://127.0.0.1:${metricsPort}/metrics`,
  ]);
  assert.match(metrics, /^pihole_status\{/m, 'The exporter must authenticate and expose Pi-hole metrics');
}

console.log(`PASS: live Pi-hole HTTP ${httpPort}, DNS TCP/UDP ${dnsPort}, and optional exporter metrics verified.`);
