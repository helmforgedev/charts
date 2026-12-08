// SPDX-License-Identifier: Apache-2.0
import assert from 'node:assert/strict';
import {execFileSync, spawn} from 'node:child_process';
import {setTimeout as delay} from 'node:timers/promises';

const [context, namespace, release] = process.argv.slice(2);
assert.ok(context?.startsWith('k3d-helmforge-') && namespace && release,
  'Explicit HelmForge lab context, namespace and release required');

const target = ['--context', context, '--namespace', namespace];
const services = JSON.parse(execFileSync('kubectl', [
  ...target, 'get', 'services', '-l', 'app.kubernetes.io/instance=' + release, '-o', 'json',
], {encoding: 'utf8', timeout: 30_000})).items;
const [service] = services.filter(item => item.spec.ports.some(port => port.name === 'http'));
assert.ok(service, 'MCP HTTP Service is required');

const forward = spawn('kubectl', [
  ...target, 'port-forward', 'service/' + service.metadata.name, ':http', '--address=127.0.0.1',
], {stdio: ['ignore', 'pipe', 'pipe'], windowsHide: true});

let output = '';
let forwardError;
forward.stdout.on('data', chunk => { output += chunk; });
forward.stderr.on('data', chunk => { output += chunk; });
forward.on('error', error => { forwardError = error; });

async function request(url, headers, body, status) {
  const response = await fetch(url, {
    method: 'POST', headers, body: JSON.stringify({jsonrpc: '2.0', ...body}),
    signal: AbortSignal.timeout(20_000),
  });
  assert.equal(response.status, status, body.method);
  if (status === 202) {
    await response.arrayBuffer();
    return {};
  }
  const payload = await response.text();
  const data = response.headers.get('content-type')?.includes('text/event-stream')
    ? payload.split(/\r?\n/).find(line => line.startsWith('data:'))?.slice(5)
    : payload;
  assert.ok(data, 'MCP response must contain JSON-RPC data');
  const message = JSON.parse(data);
  assert.equal(message.id, body.id, 'JSON-RPC response ID');
  assert.ok(message.result, body.method + ' must return a result');
  return {headers: response.headers, result: message.result};
}

try {
  for (let attempt = 0; attempt < 150 && !/127\.0\.0\.1:\d+ ->/.test(output); attempt++) {
    if (forwardError) throw forwardError;
    assert.equal(forward.exitCode, null, output);
    await delay(100);
  }

  const localPort = output.match(/127\.0\.0\.1:(\d+) ->/)?.[1];
  assert.ok(localPort, 'MCP port-forward did not become ready: ' + output);
  const url = 'http://127.0.0.1:' + localPort + '/mcp';
  const headers = {'Content-Type': 'application/json', Accept: 'application/json, text/event-stream'};
  const initialized = await request(url, headers, {
    id: 1, method: 'initialize', params: {
      protocolVersion: '2025-11-25', capabilities: {},
      clientInfo: {name: 'helmforge-runtime-smoke', version: '1.0.0'},
    },
  }, 200);
  assert.ok(initialized.result.protocolVersion, 'MCP protocol negotiation is required');
  headers['MCP-Protocol-Version'] = initialized.result.protocolVersion;
  const session = initialized.headers.get('Mcp-Session-Id');
  if (session) headers['Mcp-Session-Id'] = session;
  await request(url, headers, {method: 'notifications/initialized'}, 202);

  const {result} = await request(url, headers, {id: 2, method: 'tools/list'}, 200);
  assert.equal(result.nextCursor, undefined, 'Expected all MCP tools in one response');
  const names = new Set(result.tools.map(tool => tool.name));
  for (const name of ['pods_list', 'namespaces_list']) {
    assert.ok(names.has(name), 'Expected read-only MCP tool: ' + name);
  }
  for (const name of [
    'projects_list', 'pods_delete', 'pods_exec', 'resources_create_or_update',
    'resources_delete', 'resources_scale',
  ]) {
    assert.ok(!names.has(name), 'Unexpected tool for a read-only Kubernetes target: ' + name);
  }
  console.log('MCP handshake and discovery returned read-only Kubernetes tools.');
} finally {
  if (forward.exitCode === null && forward.pid) {
    if (process.platform === 'win32') {
      try {
        execFileSync('taskkill', ['/PID', String(forward.pid), '/T', '/F'], {stdio: 'ignore'});
      } catch (error) {
        let gone = false;
        try {
          process.kill(forward.pid, 0);
        } catch (checkError) {
          if (checkError.code !== 'ESRCH') throw checkError;
          gone = true;
        }
        if (!gone) throw error;
      }
    } else {
      forward.kill('SIGTERM');
    }
  }
}
