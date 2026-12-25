// A VPN plan that allows one connection refuses a server test next to the running tunnel. The test then pauses the tunnel
// instead of blaming the servers. A fake docker plays the provider, and a local proxy the tunnel's.
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { createHash } from 'node:crypto';
import { once } from 'node:events';
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import test from 'node:test';
import { setTimeout as sleep } from 'node:timers/promises';
import { executable, workspace, write } from './helpers.js';

const project = `sitehop-alpha-${createHash('sha256').update('Alpha').digest('hex').slice(0, 6)}`;
const addresses = [1, 2, 3, 4].map((n) => `10.0.0.${n}`);

/**
 * A profile Alpha whose tunnel runs on 10.0.0.4. `provider` says what happens to a second connection: `refuses` or
 * `refuses-login` fails the new one, `drops` ends the older one until the new one is gone, `allows` permits it.
 * `dead` lists servers that never connect.
 */
async function setUp(t, provider, dead = []) {
  const { work, data } = workspace(t);
  const docker = path.join(work, 'docker');
  const log = path.join(work, 'docker.log');
  const running = path.join(work, 'running');
  const dropped = path.join(work, 'dropped');
  const block = path.join(work, 'block');
  write(docker, `#!/bin/sh
case "$*" in
  *"up --help"*) echo "--wait-timeout" ;;
  "ps "*) if [ -e '${running}' ]; then echo abc; fi ;;
  *" up -d "*)
    server=$(sed -n 's/^remote \\([^ ]*\\).*/\\1/p' "$SITEHOP_PROFILE_DIR/\${SITEHOP_CONFIG_NAME:-profile.conf}")
    case $3 in *-test-*) kind=test ;; *) kind=vpn ;; esac
    echo "$kind $server" >> '${log}'
    case " ${dead.join(' ')} " in *" $server "*) echo unhealthy; exit 1 ;; esac
    while [ $kind = test ] && [ ! -e '${running}' ] && [ -e '${block}' ]; do sleep 0.1; done
    if [ $kind = vpn ]; then touch '${running}'; exit 0; fi
    if [ -e '${running}' ]; then
      case ${provider} in refuses*) echo unhealthy; exit 1 ;; drops) touch '${dropped}' ;; esac
    fi ;;
  *" logs "*) if [ ${provider} = refuses-login ]; then echo "AUTH: Received control message: AUTH_FAILED"; fi ;;
  *" down "*)
    case $3 in *-test-*) rm -f '${dropped}' ;; *) echo stop >> '${log}'; rm -f '${running}' ;; esac ;;
  *" port gluetun "*) echo "127.0.0.1:$SITEHOP_PORT" ;;
esac
`);
  fs.chmodSync(docker, 0o755);
  const proxy = http.createServer();
  proxy.on('connect', (_, socket) => {
    const up = fs.existsSync(running) && !fs.existsSync(dropped);
    socket.on('error', () => {});
    socket.end(`HTTP/1.1 ${up ? '200 OK' : '503 Service Unavailable'}\r\n\r\n`);
  });
  proxy.listen(0, '127.0.0.1');
  await once(proxy, 'listening');
  t.after(() => proxy.close());

  const env = { ...process.env, SITEHOP_DATA_DIR: data, SITEHOP_DOCKER: docker };
  // Not spawnSync: the proxy answers from this process.
  const run = async (args, input = '') => {
    const child = spawn(executable, args, { env });
    let output = '';
    let errors = '';
    child.stdout.on('data', (text) => { output += text; });
    child.stderr.on('data', (text) => { errors += text; });
    child.stdin.end(input);
    const [code] = await once(child, 'close');
    assert.equal(code, 0, errors);
    return { output, errors };
  };
  const profile = path.join(work, 'alpha.ovpn');
  write(profile, `client\n${addresses.map((address) => `remote ${address} 1194\n`).join('')}`);
  await run(['--import-profile', profile, 'Alpha']);
  await run(['--set-domains', 'Alpha'], '*.com\n');
  const folder = path.join(data, 'profiles', 'Alpha');
  const settings = path.join(folder, 'settings.json');
  write(settings, JSON.stringify({ ...JSON.parse(fs.readFileSync(settings, 'utf8')), port: proxy.address().port }));
  await run(['--print-runtime-config', 'Alpha', '10.0.0.4']);
  write(running, '');
  return {
    run, profile, block, running,
    start: (args) => {
      const child = spawn(executable, args, { env, stdio: 'ignore' });
      t.after(() => { fs.rmSync(block, { force: true }); child.kill('SIGKILL'); });
      return child;
    },
    test: () => run(['--test-servers', 'Alpha']),
    calls: () => {
      const lines = fs.existsSync(log) ? fs.readFileSync(log, 'utf8').split('\n').filter(Boolean) : [];
      fs.rmSync(log, { force: true });
      return lines;
    },
    pool: () => JSON.parse(fs.readFileSync(path.join(folder, 'servers.json'), 'utf8')),
  };
}

const failures = (pool) => pool.servers.filter((server) => server.error).map((server) => server.address);
const alone = (list) => list.flatMap((address) => [`test ${address}`]);

test('two refused tests pause the VPN, and no server is blamed', async (t) => {
  const { test: testServers, calls, pool, run, profile } = await setUp(t, 'refuses');
  const { output, errors } = await testServers();
  assert.deepEqual(calls(), ['test 10.0.0.1', 'test 10.0.0.2', 'stop', ...alone(addresses), 'vpn 10.0.0.4']);
  assert.match(errors, /seems to allow one connection/);
  assert.match(output, /4 servers ticked; using 10\.0\.0\.4/);
  assert.doesNotMatch(output, /failed/);
  assert.deepEqual(failures(pool()), []);
  assert.equal(pool().extraConnection.works, false);

  // The next test knows it and pauses the VPN at once.
  await testServers();
  assert.deepEqual(calls(), ['stop', ...alone(addresses), 'vpn 10.0.0.4']);

  // Another login or profile may allow more.
  await run(['--import-profile', profile, 'Alpha']);
  assert.equal(pool().extraConnection, undefined);
});

test('a refused login pauses the VPN after the first test', async (t) => {
  const { test: testServers, calls, pool } = await setUp(t, 'refuses-login');
  await testServers();
  assert.deepEqual(calls(), ['test 10.0.0.1', 'stop', ...alone(addresses), 'vpn 10.0.0.4']);
  assert.deepEqual(failures(pool()), []);
});

test('a provider that drops the VPN for a test is noticed too', async (t) => {
  const { test: testServers, calls, pool } = await setUp(t, 'drops');
  await testServers();
  assert.deepEqual(calls(), ['test 10.0.0.1', 'stop', ...alone(addresses), 'vpn 10.0.0.4']);
  assert.deepEqual(failures(pool()), []);
  assert.equal(pool().extraConnection.works, false);
});

test('dead servers are blamed, and the VPN comes back after one pause', async (t) => {
  const { test: testServers, calls, pool } = await setUp(t, 'allows', ['10.0.0.1', '10.0.0.2']);
  const { errors } = await testServers();
  assert.deepEqual(calls(), ['test 10.0.0.1', 'test 10.0.0.2', 'stop', 'test 10.0.0.1', 'vpn 10.0.0.4',
    'test 10.0.0.3', 'test 10.0.0.4', 'vpn 10.0.0.4']);
  assert.match(errors, /The VPN is back/);
  assert.deepEqual(failures(pool()), ['10.0.0.1', '10.0.0.2']);
  assert.equal(pool().extraConnection.works, true);

  // A second connection has worked, so dead servers never pause the VPN again.
  await testServers();
  assert.equal(calls().includes('stop'), false);
});

test('stopping a test while the VPN is paused brings the VPN back on its server', async (t) => {
  const { start, calls, pool, block, running } = await setUp(t, 'refuses-login');
  write(block, '');
  const child = start(['--test-servers', 'Alpha']);
  const deadline = Date.now() + 15_000;
  while (fs.existsSync(running)) {
    assert.ok(Date.now() < deadline, 'Timed out waiting for the pause');
    await sleep(50);
  }
  await sleep(500);
  child.kill('SIGINT');
  const [code] = await once(child, 'exit');
  assert.equal(code, 130);
  assert.deepEqual(calls(), ['test 10.0.0.1', 'stop', 'test 10.0.0.1', 'vpn 10.0.0.4']);
  assert.ok(fs.existsSync(running));
  assert.deepEqual(failures(pool()), []);
});
