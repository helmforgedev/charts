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
assert.equal(previousApp, '11.4.14');
assert.equal(currentApp, '12.0.1');
assert.ok(chartRepo);

const namespace = 'drupal-upgrade-' + randomUUID().slice(0, 8);
const release = 'drupal-upgrade';
const siteName = 'HelmForge persistent Drupal site';
const accountName = 'migration-fixture-admin';
const password = 'helmforge-lab-drupal-fixture';
const contentMarker = 'HelmForge persisted upload';
const kube = ['--context', context, '--namespace', namespace];
const helm = ['--kube-context', context, '--namespace', namespace, '--wait', '--timeout', '7m'];

function command(program, args, timeout = 450_000) {
  return execFileSync(program, args, { encoding: 'utf8', timeout, windowsHide: true }).trim();
}

const baseline = command('git', ['-C', chartRepo, 'show', 'origin/main:charts/drupal/Chart.yaml']);
const previousChart = baseline.match(/^version:\s*["']?([^"'\s]+)/m)?.[1];
assert.match(previousChart ?? '', /^\d+\.\d+\.\d+$/);
assert.equal(baseline.match(/^appVersion:\s*["']?([^"'\s]+)/m)?.[1], previousApp);

function php(source) {
  // Encode the fixture to avoid the nested shell quoting of PHP strings on Windows.
  const payload = Buffer.from(source).toString('base64');
  return command('kubectl', [...kube, 'exec', 'deployment/' + release, '-c', 'drupal',
    '--', 'runuser', '-u', 'www-data', '--', 'php', '-r', "eval(base64_decode('" + payload + "'));"]);
}

function assertVersion(version) {
  assert.equal(php('require "/var/www/html/core/lib/Drupal.php"; echo Drupal::VERSION;'), version);
}

const bootstrap = String.raw`
chdir('/var/www/html');
$loader = require 'autoload.php';
$request = Symfony\Component\HttpFoundation\Request::create('http://localhost/');
$kernel = Drupal\Core\DrupalKernel::createFromRequest($request, $loader, 'prod');
$kernel->boot();
$kernel->preHandle($request);
`;

function installApplication(databaseHost, databasePort) {
  const result = php(String.raw`
    chdir('/var/www/html');
    $_SERVER['HTTP_HOST'] = 'localhost';
    $_SERVER['SERVER_PORT'] = '80';
    $_SERVER['REQUEST_METHOD'] = 'GET';
    $_SERVER['SCRIPT_NAME'] = '/core/install.php';
    $loader = require 'autoload.php';
    require_once 'core/includes/install.core.inc';
    install_drupal($loader, [
      'parameters' => ['profile' => 'minimal', 'langcode' => 'en'],
      'forms' => [
        'install_settings_form' => [
          'driver' => 'Drupal\\mysql\\Driver\\Database\\mysql',
          'Drupal\\mysql\\Driver\\Database\\mysql' => [
            'database' => 'drupal',
            'username' => 'drupal',
            'password' => '${password}',
            'host' => '${databaseHost}',
            'port' => '${databasePort}',
            'prefix' => '',
          ],
        ],
        'install_configure_form' => [
          'site_name' => '${siteName}',
          'site_mail' => 'migration-fixture@example.test',
          'account' => [
            'name' => '${accountName}', 'mail' => 'migration-fixture@example.test',
            'pass' => ['pass1' => '${password}', 'pass2' => '${password}'],
          ],
          'date_default_timezone' => 'UTC',
        ],
      ],
    ]);
    echo 'installation complete';
  `);
  assert.match(result, /installation complete/);
  php(String.raw`
    chdir('/var/www/html');
    file_put_contents('sites/default/files/helmforge-migration.txt', '${contentMarker}');
  `);
}

function verifyApplication(version) {
  assertVersion(version);
  const state = php(bootstrap + String.raw`
    $users = Drupal::entityTypeManager()->getStorage('user')->loadByProperties(['name' => '${accountName}']);
    echo json_encode([
      Drupal::config('system.site')->get('name'),
      count($users),
      file_get_contents('sites/default/files/helmforge-migration.txt'),
    ]);
  `);
  assert.deepEqual(JSON.parse(state), [siteName, 1, contentMarker]);
}

async function withDrupalService(cookies, action) {
  const service = JSON.parse(command('kubectl', [...kube, 'get', 'service', release, '-o', 'json']));
  const port = service.spec.ports.find(candidate => candidate.name === 'http').port;
  const forward = spawn('kubectl', [...kube, 'port-forward', 'svc/' + release, ':' + port, '--address=127.0.0.1'],
    { stdio: ['ignore', 'pipe', 'pipe'], windowsHide: true });
  try {
    const localPort = await new Promise((resolve, reject) => {
      let output = '';
      const timer = setTimeout(() => reject(new Error('Port-forward timeout')), 20_000);
      forward.once('error', error => { clearTimeout(timer); reject(error); });
      forward.once('exit', code => { clearTimeout(timer); reject(new Error('Port-forward exited ' + code)); });
      forward.stdout.on('data', chunk => {
        output += chunk;
        const match = output.match(/127\.0\.0\.1:(\d+) ->/);
        if (match) { clearTimeout(timer); resolve(match[1]); }
      });
      forward.stderr.resume();
    });
    const base = new URL('http://127.0.0.1:' + localPort);
    async function request(path, form) {
      let url = new URL(path, base);
      for (let attempt = 0; attempt < 10; attempt++) {
        assert.equal(url.origin, base.origin);
        const response = await fetch(url, {
          method: form ? 'POST' : 'GET', body: form,
          headers: { Cookie: [...cookies.values()].join('; ') },
          redirect: 'manual', signal: AbortSignal.timeout(30_000),
        });
        for (const cookie of response.headers.getSetCookie()) {
          const pair = cookie.split(';', 1)[0];
          cookies.set(pair.split('=', 1)[0], pair);
        }
        if (response.ok) return { url, html: await response.text() };
        assert.ok([301, 302, 303].includes(response.status), 'Update HTTP ' + response.status + ' ' + url.pathname);
        url = new URL(response.headers.get('location'), url);
        form = undefined;
      }
      throw new Error('Drupal update redirect loop');
    }
    return await action(request);
  } finally {
    if (forward.pid && forward.exitCode === null && forward.signalCode === null) {
      if (process.platform === 'win32') {
        try { command('taskkill', ['/PID', String(forward.pid), '/T', '/F'], 10_000); }
        catch { forward.kill(); }
      } else {
        forward.kill();
      }
    }
  }
}

async function signIn(cookies) {
  await withDrupalService(cookies, async request => {
    const page = await request('/user/login');
    const buildId = page.html.match(/name="form_build_id" value="([^"]+)"/)?.[1];
    assert.ok(buildId, 'Missing Drupal login form build ID');
    const form = new URLSearchParams({
      name: accountName, pass: password, form_build_id: buildId,
      form_id: 'user_login_form', op: 'Log in',
    });
    const result = await request('/user/login', form);
    assert.equal(result.url.pathname, '/user/1', 'Drupal administrator login did not complete');
    assert.ok(cookies.size, 'Drupal did not establish an authenticated session');
  });
}

async function updateDatabase(cookies, expectPending) {
  await withDrupalService(cookies, async request => {
    const selection = await request('/update.php/selection?continue=1');
    const pending = !/No pending updates\./.test(selection.html);
    assert.ok(pending || !expectPending, 'Expected schema updates from the Drupal 11.4 baseline');
    if (pending) {
      const runLink = selection.html.match(/href=["']([^"']*\/update\.php\/run[^"']*)["']/);
      assert.ok(runLink, 'Expected Apply pending updates link in selection');
      let current = await request(runLink[1].replaceAll('&amp;', '&'));
      const batchId = current.url.searchParams.get('id');
      assert.ok(batchId, 'No update batch ID');
      for (let i = 0; i < 120; i++) {
        if (current.url.pathname.endsWith('/results')) {
          const failure = current.html.match(/update process was aborted prematurely while running <strong>([^<]+)<\/strong>/);
          assert.ok(!failure, 'Database batch aborted at ' + failure?.[1]);
          assert.ok(/Updates were attempted/.test(current.html), 'Drupal database updates did not complete');
          assert.ok(!/<strong>Failed:<\/strong>/.test(current.html), 'Drupal reported a failed schema update');
          break;
        }
        const refresh = current.html.match(/<meta\b[^>]*\bcontent="0; URL=([^"]+)"/i)?.[1];
        assert.ok(refresh, 'Missing Drupal update progress link');
        const next = new URL(refresh.replaceAll('&amp;', '&'), current.url);
        assert.equal(next.origin, current.url.origin);
        assert.equal(next.searchParams.get('id'), batchId);
        current = await request(next.pathname + next.search);
        if (i === 119) throw new Error('Drupal update batch did not finish');
      }
    }
    const finalSelection = await request('/update.php/selection?continue=1');
    assert.match(finalSelection.html, /No pending updates\./);
    const frontPage = await request('/');
    assert.match(frontPage.html, new RegExp(siteName));
  });
}

command('kubectl', ['--context', context, 'create', 'namespace', namespace]);
try {
  command('helm', ['install', release, 'oci://ghcr.io/helmforgedev/helm/drupal', '--version', previousChart,
    ...helm, '--set-string', 'mysql.auth.password=' + password]);
  assertVersion(previousApp);
  const services = JSON.parse(command('kubectl', [...kube, 'get', 'services', '-o', 'json'])).items;
  const mysql = services.find(candidate => candidate.spec.ports.some(port => port.port === 3306)
    && candidate.spec.clusterIP !== 'None');
  assert.ok(mysql, 'Missing MySQL Service');
  installApplication(mysql.metadata.name, 3306);
  verifyApplication(previousApp);
  const cookies = new Map();
  await signIn(cookies);

  // Drupal requires updating to 11.5 before any 12.x rollout.
  for (const [version, image] of [
    ['11.5.1', '11.5.1-php8.5-apache-trixie'],
    [currentApp, '12.0.1-php8.5-apache-trixie'],
  ]) {
    command('helm', ['upgrade', release, '.', '--reset-then-reuse-values', ...helm, '--set-string', 'image.tag=' + image]);
    assertVersion(version);
    try {
      await updateDatabase(cookies, version !== currentApp);
    } catch (error) {
      console.error('Drupal ' + version + ' migration failed:', error.message);
      try {
        const logs = command('kubectl', [...kube, 'logs', 'deployment/' + release, '-c', 'drupal', '--tail=80']);
        console.error(logs);
      } catch (logError) {
        console.error('Unable to collect Drupal logs:', logError.message);
      }
      throw error;
    }
    verifyApplication(version);
  }

  console.log('Drupal 11.4.14 -> 11.5.1 -> 12.0.1: retained site configuration, account, upload and completed database updates.');
} finally {
  command('kubectl', ['--context', context, 'delete', 'namespace', namespace, '--wait=true', '--timeout=2m'], 130_000);
}
