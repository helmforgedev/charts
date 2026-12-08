// SPDX-License-Identifier: Apache-2.0
import assert from 'node:assert/strict';
import { execFileSync, spawn } from 'node:child_process';
import { randomUUID } from 'node:crypto';

const {
  HELMFORGE_KUBE_CONTEXT: context,
  HELMFORGE_CHARTS_DIR: chartRepo,
  HELMFORGE_PREVIOUS_APP_VERSION: previousApp,
  HELMFORGE_CURRENT_APP_VERSION: currentApp,
} = process.env;
assert.match(context ?? '', /^k3d-helmforge-[a-z0-9-]+$/);
assert.ok(chartRepo, 'The chart repository is required to identify the published baseline');
assert.match(previousApp ?? '', /^5\./);
assert.match(currentApp ?? '', /^6\./);

const namespace = `matomo-upgrade-${randomUUID().slice(0, 8)}`;
const release = 'matomo-upgrade';
const marker = 'HelmForge persistent Matomo site';
const fixturePassword = 'helmforge-lab-matomo-test';
const kube = ['--context', context, '--namespace', namespace];
const helm = ['--kube-context', context, '--namespace', namespace, '--wait', '--timeout', '7m'];

function command(program, args, timeout = 450_000) {
  return execFileSync(program, args, { encoding: 'utf8', timeout, windowsHide: true }).trim();
}

const baseline = command('git', ['-C', chartRepo, 'show', 'origin/main:charts/matomo/Chart.yaml']);
const previousChart = baseline.match(/^version:\s*["']?([^"'\s]+)/m)?.[1];
const baselineApp = baseline.match(/^appVersion:\s*["']?([^"'\s]+)/m)?.[1];
assert.match(previousChart ?? '', /^\d+\.\d+\.\d+$/);
assert.equal(baselineApp, previousApp, 'Published baseline must match the app version used by the migration gate');

function invoke(...args) {
  return command('kubectl', [...kube, 'exec', `deployment/${release}`, '-c', 'matomo', '--', ...args]);
}

function assertVersion(expected) {
  const version = invoke('php', '-r', 'require "/var/www/html/core/Version.php"; echo Piwik\\Version::VERSION;');
  assert.equal(version, expected);
}

function attributes(tag) {
  return Object.fromEntries(
    [...tag.matchAll(/([\w:-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))/g)]
      .map(([, key, doubleQuoted, singleQuoted, plain]) => [
        key.toLowerCase(),
        (doubleQuoted ?? singleQuoted ?? plain).replaceAll('&amp;', '&').replaceAll('&quot;', '"').replaceAll('&#039;', "'"),
      ]),
  );
}

function formValues(html, supplied) {
  const values = new URLSearchParams(supplied);
  for (const [input] of html.matchAll(/<input\b[^>]*>/gi)) {
    const { name, type, value = '' } = attributes(input);
    if (name && !values.has(name) && ['hidden', 'submit'].includes(type)) values.set(name, value);
  }
  for (const [, select, content] of html.matchAll(/<select\b([^>]*)>([\s\S]*?)<\/select>/gi)) {
    const { name } = attributes(select);
    if (!name || values.has(name)) continue;
    const options = [...content.matchAll(/<option\b[^>]*>/gi)];
    const chosen = options.find(([option]) => /\bselected(?:\s|=|>)/i.test(option)) ?? options[0];
    if (chosen) values.set(name, attributes(chosen[0]).value ?? '');
  }
  return values;
}

async function installApplication() {
  const service = JSON.parse(command('kubectl', [...kube, 'get', 'service', release, '-o', 'json']));
  const port = service.spec.ports.find((candidate) => candidate.name === 'http').port;
  const forward = spawn('kubectl', [...kube, 'port-forward', `svc/${release}`, `:${port}`, '--address=127.0.0.1'], {
    stdio: ['ignore', 'pipe', 'pipe'],
    windowsHide: true,
  });
  try {
    const localPort = await new Promise((resolve, reject) => {
      let output = '';
      const timer = setTimeout(() => reject(new Error('Matomo port-forward readiness timed out')), 20_000);
      forward.once('error', (error) => { clearTimeout(timer); reject(error); });
      forward.once('exit', (status) => { clearTimeout(timer); reject(new Error(`Matomo port-forward exited with ${status}`)); });
      forward.stdout.on('data', (chunk) => {
        output += chunk;
        const match = output.match(/127\.0\.0\.1:(\d+) ->/);
        if (match) { clearTimeout(timer); resolve(match[1]); }
      });
      forward.stderr.resume();
    });
    const base = new URL(`http://127.0.0.1:${localPort}/index.php`);
    const cookies = new Map();
    async function request(url, body) {
      for (let redirects = 0; redirects < 6; redirects++) {
        assert.equal(url.origin, base.origin, 'Installer redirected outside the local fixture');
        const headers = { Cookie: [...cookies.values()].join('; ') };
        if (body) headers['Content-Type'] = 'application/x-www-form-urlencoded';
        const response = await fetch(url, {
          method: body ? 'POST' : 'GET', body, headers, redirect: 'manual', signal: AbortSignal.timeout(30_000),
        });
        for (const value of response.headers.getSetCookie()) {
          const pair = value.split(';', 1)[0];
          cookies.set(pair.split('=', 1)[0], pair);
        }
        if (response.ok) return { html: await response.text(), url };
        assert.ok([301, 302, 303].includes(response.status), `Installer HTTP ${response.status}: ${url.search}`);
        url = new URL(response.headers.get('location'), url);
        body = undefined;
      }
      throw new Error('Too many redirects during the Matomo setup wizard');
    }
    function page(action) {
      const url = new URL(base);
      url.search = new URLSearchParams({ module: 'Installation', action });
      return url;
    }

    async function submit(action, fields, nextAction) {
      const url = page(action);
      const { html } = await request(url);
      for (const field of Object.keys(fields)) {
        assert.match(html, new RegExp(`name=["']${field}["']`), `Expected installer field ${field}: ${action}`);
      }
      const result = await request(url, formValues(html, fields));
      assert.equal(result.url.searchParams.get('action'), nextAction, `Unexpected installer page after ${action}`);
    }

    await request(page('welcome'));
    await request(page('systemCheck'));
    await submit('databaseSetup', {
      host: invoke('printenv', 'MATOMO_DATABASE_HOST'),
      username: invoke('printenv', 'MATOMO_DATABASE_USERNAME'),
      password: fixturePassword,
      dbname: invoke('printenv', 'MATOMO_DATABASE_DBNAME'),
      tables_prefix: 'matomo_',
    }, 'tablesCreation');
    await submit('setupSuperUser', {
      login: 'upgrade-fixture-admin',
      password: fixturePassword,
      password_bis: fixturePassword,
      email: 'upgrade-fixture@example.test',
    }, 'firstWebsiteSetup');
    await submit('firstWebsiteSetup', {
      siteName: marker,
      url: 'https://migration.example.test',
      timezone: 'Europe/London',
    }, 'trackingCode');
    const finish = page('finished');
    const { html } = await request(finish);
    await request(finish, formValues(html, {}));
  } finally {
    if (forward.pid && forward.exitCode === null && forward.signalCode === null) {
      if (process.platform === 'win32') {
        try {
          command('taskkill', ['/PID', String(forward.pid), '/T', '/F'], 10_000);
        } catch {
          forward.kill();
        }
      } else {
        forward.kill();
      }
    }
  }
}

function checkDatabase(expectedVersion) {
  const result = invoke('php', '-r', `
    $settings = parse_ini_file('/var/www/html/config/config.ini.php', true);
    $config = $settings['database'];
    $dsn = 'mysql:host=' . $config['host'] . ';port=' . ($config['port'] ?? 3306) . ';dbname=' . $config['dbname'];
    $database = new PDO($dsn, $config['username'], $config['password']);
    $site = $database->query("SELECT name FROM matomo_site ORDER BY idsite LIMIT 1")->fetchColumn();
    $version = $database->query("SELECT option_value FROM matomo_option WHERE option_name = 'version_core'")->fetchColumn();
    $table = $database->query("SELECT TABLE_NAME FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'matomo_log_page_view_time'")->fetchColumn();
    echo json_encode([$site, $version, (bool)$table, empty($settings['General']['installation_in_progress'])]);
  `);
  assert.deepEqual(JSON.parse(result), [marker, expectedVersion, expectedVersion === currentApp, true]);
}

function checkConfiguredHealth() {
  const result = invoke('php', '-r', `
    $file = '/var/www/html/config/config.ini.php';
    $lines = file($file);
    $host = 'analytics.fixture.test';
    $trustedHosts = 0;
    foreach ($lines as &$line) {
      if (str_starts_with(trim($line), 'trusted_hosts[]')) {
        $line = 'trusted_hosts[] = ' . chr(34) . $host . chr(34) . PHP_EOL;
        $trustedHosts++;
      }
    }
    if (!$trustedHosts || file_put_contents($file, implode('', $lines)) === false) {
      exit(1);
    }
    $podIp = gethostbyname(gethostname());
    if (!filter_var($podIp, FILTER_VALIDATE_IP)) {
      exit(2);
    }
    $responses = [];
    foreach ([$podIp, $host] as $requestHost) {
      foreach (['/index.php?module=Login', '/matomo.js'] as $path) {
        $context = stream_context_create(['http' => [
          'header' => 'Host: ' . $requestHost,
          'follow_location' => 0,
          'ignore_errors' => true,
          'timeout' => 10,
        ]]);
        unset($http_response_header);
        file_get_contents('http://127.0.0.1:80' . $path, false, $context);
        $responses[] = explode(' ', $http_response_header[0] ?? '')[1] ?? '';
      }
    }
    echo json_encode($responses);
  `);
  assert.deepEqual(JSON.parse(result), ['200', '200', '200', '200'], 'Configured health check with Pod IP and trusted host');
}

command('kubectl', ['--context', context, 'create', 'namespace', namespace]);
try {
  command('helm', [
    'install', release, 'oci://ghcr.io/helmforgedev/helm/matomo', '--version', previousChart, ...helm,
    '--set', 'archiver.enabled=false', '--set-string', `mysql.auth.password=${fixturePassword}`,
  ]);
  assertVersion(previousApp);
  await installApplication();
  checkDatabase(previousApp);

  command('helm', ['upgrade', release, '.', '--reset-then-reuse-values', ...helm]);
  assertVersion(currentApp);
  invoke('php', '/var/www/html/console', 'core:update', '--yes');
  checkDatabase(currentApp);
  checkConfiguredHealth();
  console.log(`Matomo ${previousApp} -> ${currentApp}: existing site and application migration verified.`);
} finally {
  command('kubectl', ['--context', context, 'delete', 'namespace', namespace, '--wait=true', '--timeout=2m'], 130_000);
}
