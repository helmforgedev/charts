// SPDX-License-Identifier: Apache-2.0
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';

const [context, namespace, release] = process.argv.slice(2);
if (!context?.startsWith('k3d-helmforge-') || !namespace || !release) {
  throw new Error('Explicit HelmForge lab context, namespace and release required');
}

const retryableTransportError = /(?:connection reset|forcibly closed|i\/o timeout|unable to upgrade connection|websocket|\bEOF\b)/i;

function kubectl(args, input) {
  for (let attempt = 1; attempt <= 3; attempt += 1) {
    try {
      return execFileSync('kubectl', ['--context', context, '-n', namespace, ...args], {
        encoding: 'utf8',
        input,
        timeout: 60_000,
        stdio: [input === undefined ? 'ignore' : 'pipe', 'pipe', 'pipe'],
      });
    } catch (error) {
      const message = `${error.message ?? ''}\n${error.stderr ?? ''}`;
      if (attempt === 3 || !retryableTransportError.test(message)) throw error;
      Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, attempt * 1_000);
    }
  }
  throw new Error('kubectl retry loop exhausted');
}

const services = JSON.parse(kubectl([
  'get', 'services', '-l', `app.kubernetes.io/instance=${release}`, '-o', 'json',
])).items;
const pods = JSON.parse(kubectl([
  'get', 'pods', '-l', `app.kubernetes.io/instance=${release}`, '-o', 'json',
])).items;

function component(item) {
  return item.metadata.labels?.['app.kubernetes.io/component'];
}

function readyPod(name) {
  return pods.find(item => component(item) === name
    && !item.metadata.deletionTimestamp
    && item.status.conditions?.some(condition => condition.type === 'Ready' && condition.status === 'True'));
}

function service(name) {
  return services.find(item => component(item) === name
    && item.spec.ports?.some(port => port.name === 'http'));
}

function get(serviceName, path) {
  return kubectl([
    'get', '--raw',
    `/api/v1/namespaces/${namespace}/services/http:${serviceName}:http/proxy${path}`,
  ]);
}

const webService = service('webserver');
const webPod = readyPod('webserver');
assert.ok(webService, 'Paperless-ngx Service with named HTTP port required');
assert.ok(webPod, 'Ready Paperless-ngx pod required');
const webContainer = webPod.spec.containers.find(item => item.name === 'paperless');
const webPort = webContainer?.ports?.find(port => port.name === 'http')?.containerPort;
assert.ok(Number.isInteger(webPort), 'Named Paperless-ngx HTTP container port required');
const webServicePort = webService.spec.ports.find(port => port.name === 'http').port;
const conversionEnabled = webContainer.env?.some(item =>
  item.name === 'PAPERLESS_TIKA_ENABLED' && item.value === 'true') ?? false;
const smokePod = `${release}-runtime-smoke`.slice(0, 63).replace(/-+$/, '');
kubectl(['delete', 'pod', smokePod, '--ignore-not-found=true', '--wait=true']);
try {
  let requestScript = `import urllib.request; request = urllib.request.Request("http://${webService.metadata.name}:${webServicePort}/", headers={"Host": "localhost"}); response = urllib.request.urlopen(request, timeout=15); print(response.status); response.close()`;
  if (conversionEnabled) {
    const gotenbergService = service('gotenberg');
    const tikaService = service('tika');
    assert.ok(gotenbergService && tikaService, 'Document conversion services required');
    const gotenbergUrl = `http://${gotenbergService.metadata.name}:${gotenbergService.spec.ports.find(port => port.name === 'http').port}`;
    const tikaUrl = `http://${tikaService.metadata.name}:${tikaService.spec.ports.find(port => port.name === 'http').port}`;
    requestScript += String.raw`
import uuid

rtf = b"{\\rtf1\\ansi HelmForge conversion smoke}"
html = b"<!doctype html><html><body><p>HelmForge conversion smoke</p></body></html>"

def convert(route, filename, mime, data):
    boundary = uuid.uuid4().hex
    header = (f'--{boundary}\r\nContent-Disposition: form-data; name="files"; filename="{filename}"\r\n'
              f'Content-Type: {mime}\r\n\r\n').encode()
    body = header + data + f'\r\n--{boundary}--\r\n'.encode()
    request = urllib.request.Request("${gotenbergUrl}" + route, data=body,
        headers={"Content-Type": f"multipart/form-data; boundary={boundary}"}, method="POST")
    with urllib.request.urlopen(request, timeout=60) as response:
        pdf = response.read()
        assert response.status == 200 and response.headers.get_content_type() == "application/pdf"
        assert pdf.startswith(b"%PDF-") and pdf.rstrip().endswith(b"%%EOF")
        return pdf

chromium_pdf = convert("/forms/chromium/convert/html", "index.html", "text/html", html)
convert("/forms/libreoffice/convert", "fixture.rtf", "application/rtf", rtf)
request = urllib.request.Request("${tikaUrl}/tika", data=chromium_pdf,
    headers={"Content-Type": "application/pdf", "Accept": "text/plain"}, method="PUT")
with urllib.request.urlopen(request, timeout=30) as response:
    extracted = response.read()
    assert response.status == 200 and b"HelmForge conversion smoke" in b" ".join(extracted.split()), repr(extracted)
print("Chromium HTML, LibreOffice RTF PDF conversion and Tika PDF extraction passed")
`;
  }
  const smokeManifest = {
    apiVersion: 'v1',
    kind: 'Pod',
    metadata: {
      name: smokePod,
      labels: {
        'app.kubernetes.io/instance': release,
        'app.kubernetes.io/component': 'runtime-smoke',
      },
    },
    spec: {
      activeDeadlineSeconds: conversionEnabled ? 180 : 60,
      automountServiceAccountToken: false,
      restartPolicy: 'Never',
      securityContext: webPod.spec.securityContext,
      containers: [{
        name: 'runtime-smoke',
        image: webContainer.image,
        imagePullPolicy: webContainer.imagePullPolicy,
        command: ['python', '-c', requestScript],
        securityContext: webContainer.securityContext,
      }],
    },
  };
  kubectl(['apply', '-f', '-'], JSON.stringify(smokeManifest));
  let phase = '';
  for (let attempt = 0; attempt < smokeManifest.spec.activeDeadlineSeconds; attempt += 1) {
    phase = kubectl(['get', 'pod', smokePod, '-o', 'jsonpath={.status.phase}']).trim();
    if (phase === 'Succeeded' || phase === 'Failed') break;
    Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 1_000);
  }
  const webResponse = kubectl(['logs', smokePod]).trim();
  assert.equal(phase, 'Succeeded', `Paperless-ngx smoke pod failed: ${webResponse}`);
  const [webStatus, conversionResult] = webResponse.split(/\r?\n/);
  assert.match(webStatus, /^(?:2|3)\d{2}$/, 'Paperless-ngx success response with allowed Host required');
  if (conversionEnabled) {
    assert.equal(conversionResult, 'Chromium HTML, LibreOffice RTF PDF conversion and Tika PDF extraction passed');
    console.log(conversionResult);
  }
} finally {
  kubectl(['delete', 'pod', smokePod, '--ignore-not-found=true', '--wait=true']);
}

for (const [name, path, expected] of [
  ['tika', '/tika', /tika/i],
  ['gotenberg', '/health', /(?:up|ok)/i],
]) {
  const optionalService = service(name);
  if (conversionEnabled) {
    assert.ok(optionalService, `${name} Service required when PAPERLESS_TIKA_ENABLED=true`);
  }
  if (!optionalService) continue;
  const optionalPod = readyPod(name);
  assert.ok(optionalPod, `Ready ${name} pod required`);
  const optionalContainer = optionalPod.spec.containers.find(item => item.name === name);
  const optionalPort = optionalContainer?.ports?.find(port => port.name === 'http')?.containerPort;
  assert.equal(optionalService.spec.ports.find(port => port.name === 'http').port, optionalPort,
    `${name} Service and container ports must match`);
  assert.match(get(optionalService.metadata.name, path), expected, `${name} HTTP response required`);
}

console.log(`Paperless-ngx runtime smoke passed on container port ${webPort}.`);
