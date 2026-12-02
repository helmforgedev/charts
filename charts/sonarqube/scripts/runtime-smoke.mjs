// SPDX-License-Identifier: Apache-2.0
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';

const [context, namespace, release] = process.argv.slice(2);
assert.match(context ?? '', /^k3d-/);
assert.ok(namespace && release);

const kubectl = (args, options = {}) =>
  execFileSync('kubectl', ['--context', context, '-n', namespace, ...args], {
    encoding: 'utf8',
    timeout: 120_000,
    ...options,
  });

const selector = `app.kubernetes.io/instance=${release},app.kubernetes.io/component=sonarqube`;
const services = JSON.parse(kubectl(['get', 'services', '-l', selector, '-o', 'json']));
const service = services.items.find((item) => item.spec?.ports?.some((port) => port.name === 'http'));
assert.ok(service, 'SonarQube Service with named http port not found');

const pods = JSON.parse(kubectl(['get', 'pods', '-l', selector, '-o', 'json']));
const pod = pods.items.find(
  (item) =>
    !item.metadata.deletionTimestamp &&
    item.status.conditions?.some((condition) => condition.type === 'Ready' && condition.status === 'True'),
);
assert.ok(pod, 'Ready SonarQube pod not found');
const container = pod.spec.containers.find((item) => item.name === 'sonarqube');
assert.ok(container, 'SonarQube container not found');
assert.match(container.image, /:26\.11\.0\.134175-community$/);
assert.equal(pod.spec.enableServiceLinks, false, 'enableServiceLinks must default to false');

const expectProductionHardening = pod.metadata.labels?.['helmforge.dev/runtime-expect-production-hardening'] === 'true';
if (expectProductionHardening) {
  const sysctlContainer = pod.spec.initContainers?.find((item) => item.name === 'configure-sysctl');
  assert.ok(sysctlContainer, 'configure-sysctl init container not found');
  assert.equal(sysctlContainer.securityContext?.privileged, true);
  assert.equal(sysctlContainer.securityContext?.runAsUser, 0);
  assert.match(sysctlContainer.args?.[0] ?? '', /flock -x 9/);
  assert.ok(
    sysctlContainer.volumeMounts?.some(
      (item) => item.name === 'sysctl-lock' && item.mountPath === '/var/lock/helmforge',
    ),
    'configure-sysctl node lock mount not found',
  );
  const sysctlLock = pod.spec.volumes?.find((item) => item.name === 'sysctl-lock');
  assert.equal(sysctlLock?.hostPath?.path, '/var/lock/helmforge');
  assert.equal(sysctlLock?.hostPath?.type, 'DirectoryOrCreate');
  const sysctlStatus = pod.status.initContainerStatuses?.find((item) => item.name === 'configure-sysctl');
  assert.equal(sysctlStatus?.state?.terminated?.exitCode, 0, 'configure-sysctl did not complete successfully');
  const expectedSizeLimits = {
    data: '10Gi',
    extensions: '5Gi',
    logs: '2Gi',
    temp: '1Gi',
    tmp: '512Mi',
  };
  for (const [name, sizeLimit] of Object.entries(expectedSizeLimits)) {
    const volume = pod.spec.volumes?.find((item) => item.name === name);
    assert.equal(volume?.emptyDir?.sizeLimit, sizeLimit, `${name} emptyDir sizeLimit mismatch`);
  }
  assert.match(container.livenessProbe?.exec?.command?.[2] ?? '', /status.*DOWN/s);
  assert.match(container.readinessProbe?.exec?.command?.[2] ?? '', /DB_MIGRATION_NEEDED/);
  assert.match(container.readinessProbe?.exec?.command?.[2] ?? '', /DB_MIGRATION_RUNNING/);
}

const httpContainerPort = container.ports?.find((port) => port.name === 'http')?.containerPort;
const webPort = container.env?.find((entry) => entry.name === 'SONAR_WEB_PORT')?.value;
assert.equal(webPort, String(httpContainerPort), 'SONAR_WEB_PORT must match the named HTTP container port');
const httpServicePort = service.spec.ports.find((port) => port.name === 'http');
assert.equal(httpServicePort.targetPort, 'http');
assert.ok(Number.isInteger(httpServicePort.port), 'SonarQube Service http port is not numeric');

const configMap = JSON.parse(kubectl(['get', 'configmap', `${service.metadata.name}-config`, '-o', 'json']));
const sonarProperties = configMap.data?.['sonar.properties'] ?? '';
const contextPath = sonarProperties.match(/^sonar\.web\.context=(.+)$/m)?.[1]?.replace(/\/$/, '') ?? '';
const statusUrl = `http://${service.metadata.name}.${namespace}.svc:${httpServicePort.port}${contextPath}/api/system/status`;
let statusOutput;
let lastError;
for (let attempt = 1; attempt <= 5; attempt += 1) {
  try {
    statusOutput = kubectl([
      'exec',
      pod.metadata.name,
      '-c',
      'sonarqube',
      '--',
      'curl',
      '-fsS',
      '--max-time',
      '20',
      statusUrl,
    ]);
    break;
  } catch (error) {
    lastError = error;
    if (attempt < 5) await new Promise((resolve) => setTimeout(resolve, 500));
  }
}
if (statusOutput === undefined) throw lastError;
const status = JSON.parse(statusOutput);
assert.equal(status.status, 'UP');
assert.equal(status.version, '26.11.0.134175');

const pluginInstaller = pod.spec.initContainers?.find((item) => item.name === 'install-plugins');
if (pluginInstaller?.env?.some((entry) => entry.name === 'HELMFORGE_BRANCH_PLUGIN_JAR_URL')) {
  kubectl([
    'exec',
    pod.metadata.name,
    '-c',
    'sonarqube',
    '--',
    'test',
    '-f',
    '/opt/sonarqube/extensions/plugins/sonarqube-community-branch-plugin-26.11.0.jar',
  ]);
}

let serviceMonitors = { items: [] };
const expectMetrics = pod.metadata.labels?.['helmforge.dev/runtime-expect-metrics'] === 'true';
const serviceMonitorSelector = `app.kubernetes.io/instance=${release},app.kubernetes.io/component=monitoring`;
if (expectMetrics) {
  serviceMonitors = JSON.parse(kubectl(['get', 'servicemonitors', '-l', serviceMonitorSelector, '-o', 'json']));
  assert.equal(serviceMonitors.items.length, 1, 'expected exactly one ServiceMonitor for metrics scenario');
} else {
  try {
    serviceMonitors = JSON.parse(kubectl(['get', 'servicemonitors', '-l', serviceMonitorSelector, '-o', 'json']));
  } catch {
    serviceMonitors = { items: [] };
  }
}
const serviceMonitor = serviceMonitors.items[0];
if (serviceMonitor) {
  const endpoint = serviceMonitor.spec.endpoints?.[0];
  assert.equal(endpoint?.path, `${contextPath}/api/monitoring/metrics`);
  assert.equal(endpoint?.port, 'http');
  const passcodeRef = endpoint?.authorization?.credentials ?? endpoint?.bearerTokenSecret;
  assert.equal(endpoint?.authorization?.type ?? 'Bearer', 'Bearer');
  assert.ok(passcodeRef?.name && passcodeRef?.key, 'ServiceMonitor authentication Secret reference is incomplete');
  const monitoringSecret = JSON.parse(kubectl(['get', 'secret', passcodeRef.name, '-o', 'json']));
  const encodedPasscode = monitoringSecret.data?.[passcodeRef.key];
  assert.ok(encodedPasscode, 'Monitoring passcode key is missing from Secret');
  const passcode = Buffer.from(encodedPasscode, 'base64').toString('utf8');
  const metricsOutput = kubectl([
    'exec',
    '-i',
    pod.metadata.name,
    '-c',
    'sonarqube',
    '--',
    'curl',
    '-fsS',
    '--max-time',
    '20',
    '-H',
    '@-',
    `http://127.0.0.1:${httpContainerPort}${endpoint.path}`,
  ], { input: `Authorization: Bearer ${passcode}\n` });
  assert.match(metricsOutput, /^# HELP /m, 'native Prometheus metrics help text was not returned');
  assert.match(metricsOutput, /^sonarqube_/m, 'native SonarQube metrics were not returned');
}

let jdbcUrl;
try {
  jdbcUrl = kubectl(['exec', pod.metadata.name, '-c', 'sonarqube', '--', 'printenv', 'SONAR_JDBC_URL']).trim();
} catch {
  jdbcUrl = '';
}
if (jdbcUrl) assert.match(jdbcUrl, /^jdbc:postgresql:\/\//);
console.log(
  `PASS SonarQube ${status.version} status=${status.status} listener=${httpContainerPort} service=${httpServicePort.port} database=${jdbcUrl ? 'postgresql' : 'embedded'}`,
);
