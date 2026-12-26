// SPDX-License-Identifier: Apache-2.0
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';

const [context, namespace, release] = process.argv.slice(2);
if (!context?.startsWith('k3d-helmforge-') || !namespace || !release) {
  throw new Error('Explicit HelmForge lab context, namespace and release required');
}
const kubectl = args => execFileSync('kubectl', ['--context', context, '-n', namespace, ...args], {
  encoding: 'utf8', timeout: 30000, stdio: ['ignore', 'pipe', 'pipe'],
});
const pods = JSON.parse(kubectl(['get', 'pods', '-l', `app.kubernetes.io/instance=${release}`, '-o', 'json'])).items;
const pod = pods.find(p => !p.metadata.deletionTimestamp
  && p.status.conditions?.some(c => c.type === 'Ready' && c.status === 'True')
  && p.spec.containers.some(c => c.name === 'drupal'));
assert.ok(pod, 'Ready Drupal pod required');
const drupalContainer = pod.spec.containers.find(container => container.name === 'drupal');
const httpPort = drupalContainer.ports?.find(port => port.name === 'http')?.containerPort;
assert.ok(Number.isInteger(httpPort), 'Named Drupal HTTP container port required');
const services = JSON.parse(kubectl([
  'get', 'services', '-l', `app.kubernetes.io/instance=${release},app.kubernetes.io/component=drupal`, '-o', 'json',
])).items;
assert.equal(services.length, 1, 'Expected exactly one Drupal application Service');
const [service] = services;
const servicePort = service.spec.ports.find(port => port.name === 'http');
assert.equal(servicePort?.targetPort, 'http', 'Drupal Service must target the named Apache listener');
const php = code => kubectl(['exec', pod.metadata.name, '-c', 'drupal', '--', 'php', '-r', code]);
const runtime = JSON.parse(php('require "/var/www/html/core/lib/Drupal.php"; echo json_encode(["drupal" => Drupal::VERSION, "php" => PHP_VERSION, "drivers" => PDO::getAvailableDrivers(), "sqlite" => (new PDO("sqlite::memory:"))->query("select sqlite_version()")->fetchColumn()]);'));
assert.equal(runtime.drupal, '12.0.1');
assert.match(runtime.php, /^8\.5\./);
assert.ok(runtime.drivers.includes('mysql'), 'MySQL PDO driver required');
assert.ok(runtime.drivers.includes('sqlite'), 'SQLite PDO driver required');
const [major, minor] = runtime.sqlite.split('.').map(Number);
assert.ok(major > 3 || (major === 3 && minor >= 45), 'Drupal requires SQLite 3.45 or later');
const installerUrl = `http://${service.metadata.name}:${servicePort.port}/core/install.php`;
const installer = php(`ini_set("default_socket_timeout", "10"); echo file_get_contents("${installerUrl}");`);
assert.match(installer, /Choose language|Select a language/);
console.log(`Drupal 12.0.1 / PHP 8.5: PDO drivers available; installer served through ${service.metadata.name}:${servicePort.port} to Apache ${httpPort}.`);
