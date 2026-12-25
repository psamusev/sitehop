// Several servers are tested at once, as many as the VPN plan allows. A fake docker plays a provider that allows a number
// of connections, the VPN's own included, and starts a small proxy for each connected container.
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import fs from 'node:fs';
import net from 'node:net';
import path from 'node:path';
import test from 'node:test';
import { setTimeout as sleep } from 'node:timers/promises';
import { executable, workspace, write } from './helpers.js';

const addresses = [1, 2, 3, 4, 5, 6].map((n) => `10.0.0.${n}`);

/** Answers the app's question whether a tunnel reaches the internet, until its connection's folder is gone. */
const proxySource = `
const [port, connection] = process.argv.slice(2);
const fs = require('node:fs');
const server = require('node:http').createServer();
server.on('connect', (_, socket) => {
  socket.on('error', () => {});
  // Slow enough for tests that run at once to overlap.
  setTimeout(() => socket.end('HTTP/1.1 ' + (fs.existsSync(connection + '/dropped') ? '503 Down' : '200 OK') + '\\r\\n\\r\\n'), 500);
});
server.listen(Number(port), '127.0.0.1', () => fs.writeFileSync(connection + '/ready', ''));
setInterval(() => { if (!fs.existsSync(connection)) process.exit(); }, 100);
`;

async function freePort() {
  const server = net.createServer().listen(0, '127.0.0.1');
  await once(server, 'listening');
  const { port } = server.address();
  server.close();
  await once(server, 'close');
  return port;
}

/**
 * A profile Alpha whose tunnel runs on 10.0.0.6. The provider allows `allowed` connections; one more is refused, with
 * `beyond` 'login' as a refused login, or with 'drop' it ends the VPN's own connection until there is room again.
 * `dead` lists servers that never connect. A second connection is known to work.
 */
async function setUp(t, { allowed, beyond = 'login', dead = [] }) {
  const { work, data } = workspace(t);
  const docker = path.join(work, 'docker');
  const log = path.join(work, 'docker.log');
  const connections = path.join(work, 'connections');
  const block = path.join(work, 'block');
  const proxy = path.join(work, 'proxy.cjs');
  fs.mkdirSync(connections);
  write(proxy, proxySource);
  write(docker, `#!/bin/sh
count() { ls '${connections}' | wc -l | tr -d ' '; }
connection='${connections}'/$3
case "$*" in
  *"up --help"*) echo "--wait-timeout" ;;
  "ps "*) if ls '${connections}' | grep -qv -- -test-; then echo abc; fi ;;
  *" up -d "*)
    server=$(sed -n 's/^remote \\([^ ]*\\).*/\\1/p' "$SITEHOP_PROFILE_DIR/\${SITEHOP_CONFIG_NAME:-profile.conf}")
    case $3 in *-test-*) kind=test ;; *) kind=vpn ;; esac
    case " ${dead.join(' ')} " in *" $server "*) echo "dead $server" >> '${log}'; sleep 0.2; echo unhealthy; exit 1 ;; esac
    if [ $kind = vpn ] && [ -e "$connection" ]; then echo "vpn $server" >> '${log}'; exit 0; fi
    mkdir -p "$connection"
    now=$(count)
    echo "$kind $server $now" >> '${log}'
    if [ $now -gt ${allowed} ]; then
      if [ ${beyond} = drop ]; then
        for vpn in $(ls '${connections}' | grep -v -- -test-); do touch "${connections}/$vpn/dropped"; done
      else rm -rf "$connection"; sleep 0.2; echo unhealthy; exit 1; fi
    fi
    '${process.execPath}' '${proxy}' "$SITEHOP_PORT" "$connection" > /dev/null 2>&1 &
    while [ ! -e "$connection/ready" ]; do sleep 0.05; done
    while [ $kind = test ] && [ -e '${block}' ]; do sleep 0.1; done ;;
  *" logs "*) if [ ${beyond} = login ]; then echo "AUTH: Received control message: AUTH_FAILED"; fi ;;
  *" down "*)
    case $3 in *-test-*) ;; *) echo stop >> '${log}' ;; esac
    rm -rf "$connection"
    if [ $(count) -le ${allowed} ]; then rm -f '${connections}'/*/dropped; fi ;;
  *" port gluetun "*) echo "127.0.0.1:$SITEHOP_PORT" ;;
esac
`);
  fs.chmodSync(docker, 0o755);
  const env = { ...process.env, SITEHOP_DATA_DIR: data, SITEHOP_DOCKER: docker };
  const start = (args, input = '') => {
    const child = spawn(executable, args, { env });
    child.output = '';
    child.errors = '';
    child.stdout.on('data', (text) => { child.output += text; });
    child.stderr.on('data', (text) => { child.errors += text; });
    child.stdin.end(input);
    return child;
  };
  const run = async (args, input) => {
    const child = start(args, input);
    const [code] = await once(child, 'close');
    assert.equal(code, 0, child.errors);
    return child.output;
  };
  // The proxies end once their connection's folder is gone.
  t.after(() => { fs.rmSync(block, { force: true }); fs.rmSync(connections, { recursive: true, force: true }); });

  const profile = path.join(work, 'alpha.ovpn');
  write(profile, `client\n${addresses.map((address) => `remote ${address} 1194\n`).join('')}`);
  await run(['--import-profile', profile, 'Alpha']);
  await run(['--set-domains', 'Alpha'], '*.com\n');
  const folder = path.join(data, 'profiles', 'Alpha');
  const change = (name, values) => {
    const file = path.join(folder, name);
    write(file, JSON.stringify({ ...JSON.parse(fs.readFileSync(file, 'utf8')), ...values }));
  };
  change('settings.json', { port: await freePort() });
  await run(['--print-runtime-config', 'Alpha', '10.0.0.6']);
  await run(['--check-backend', 'Alpha']);
  const pool = () => JSON.parse(fs.readFileSync(path.join(folder, 'servers.json'), 'utf8'));
  change('servers.json', { extraConnection: { works: true, at: '2026-01-01T00:00:00Z' } });
  fs.rmSync(log, { force: true });
  return {
    run, start, pool, profile, block, folder,
    connections: () => fs.readdirSync(connections),
    test: (atOnce) => run(['--test-servers', 'Alpha', '-ServersTestedAtOnce', String(atOnce)]),
    /** What docker was asked for since the last call: `lines`, and the most connections at once, the VPN's included. */
    calls: () => {
      const lines = fs.existsSync(log) ? fs.readFileSync(log, 'utf8').split('\n').filter(Boolean) : [];
      fs.rmSync(log, { force: true });
      return { lines, most: Math.max(...lines.map((line) => Number(line.split(' ')[2] ?? 0))) };
    },
  };
}

const failures = (pool) => pool.servers.filter((server) => server.error).map((server) => server.address);
const tested = (pool) => pool.servers.filter((server) => server.checkedAt).length;

test('as many servers are tested at once as chosen, and every result is kept', async (t) => {
  const { test: testServers, calls, pool, connections } = await setUp(t, { allowed: 4 });
  const output = await testServers(3);
  const { lines, most } = calls();
  assert.equal(most, 4);
  assert.equal(lines.includes('stop'), false);
  assert.match(output, /6 servers ticked/);
  assert.equal(tested(pool()), 6);
  assert.deepEqual(failures(pool()), []);
  assert.equal(pool().testsAtOnce.limit, undefined);
  assert.equal(connections().length, 1);

  await testServers(1);
  assert.equal(calls().most, 2);
});

for (const beyond of ['login', 'silence']) {
  test(`a plan that refuses a third connection (${beyond}) gets one test at a time, and no server is blamed`, async (t) => {
    const { test: testServers, calls, pool, run, profile } = await setUp(t, { allowed: 2, beyond });
    const output = await testServers(2);
    const { lines } = calls();
    // The VPN isn't paused for it: a server that fails is tested again next to the tunnel.
    assert.equal(lines.includes('stop'), false);
    assert.doesNotMatch(output, /failed/);
    assert.deepEqual(failures(pool()), []);
    assert.equal(tested(pool()), 6);
    assert.equal(pool().testsAtOnce.limit, 1);

    // The next test knows it.
    await testServers(2);
    assert.equal(calls().most, 2);

    // Another login or profile may allow more.
    await run(['--import-profile', profile, 'Alpha']);
    assert.equal(pool().testsAtOnce, undefined);
  });
}

test('a provider that drops the VPN for a third connection gets one test at a time', async (t) => {
  const { test: testServers, calls, pool } = await setUp(t, { allowed: 2, beyond: 'drop' });
  await testServers(2);
  // Only the first two ran at once.
  assert.deepEqual(calls().lines.filter((line) => line.endsWith(' 3')).filter((line) => !/10\.0\.0\.[12] /.test(line)), []);
  assert.deepEqual(failures(pool()), []);
  assert.equal(tested(pool()), 6);
  assert.equal(pool().testsAtOnce.limit, 1);
});

test('dead servers are blamed and do not slow the others down', async (t) => {
  const dead = ['10.0.0.1', '10.0.0.4'];
  const { test: testServers, calls, pool } = await setUp(t, { allowed: 3, beyond: 'silence', dead });
  await testServers(2);
  assert.equal(calls().most, 3);
  assert.deepEqual(failures(pool()), dead);
  assert.equal(pool().testsAtOnce.works, 2);
  assert.equal(pool().testsAtOnce.limit, undefined);

  // Two at once are known to work now, so a dead server is tested only once.
  await testServers(2);
  assert.deepEqual(calls().lines.filter((line) => line.startsWith('dead')), dead.map((address) => `dead ${address}`));
});

test('stopping removes the container of every test and leaves the VPN alone', async (t) => {
  const { start, calls, pool, block, connections, folder } = await setUp(t, { allowed: 4 });
  write(block, '');
  const child = start(['--test-servers', 'Alpha', '-ServersTestedAtOnce', '3']);
  const deadline = Date.now() + 15_000;
  while (connections().length < 4) {
    assert.ok(Date.now() < deadline, 'Timed out waiting for the tests');
    await sleep(50);
  }
  child.kill('SIGINT');
  const [code] = await once(child, 'close');
  assert.equal(code, 130, child.errors);
  assert.equal(connections().length, 1);
  assert.equal(calls().lines.includes('stop'), false);
  assert.equal(tested(pool()), 0);
  assert.deepEqual(fs.readdirSync(path.join(folder, 'openvpn')).filter((name) => name.includes('test')), []);
});

test('a change waits for another SiteHop process that is storing results', async (t) => {
  const { run, folder, pool } = await setUp(t, { allowed: 4 });
  const file = path.join(folder, 'servers.json');
  // The other process: it has read the file, and writes it back a second later.
  const other = spawn('/usr/bin/lockf', ['-k', path.join(folder, '.servers.lock'), process.execPath, '-e', `
    const fs = require('node:fs');
    const pool = JSON.parse(fs.readFileSync(${JSON.stringify(file)}, 'utf8'));
    pool.testsAtOnce = { works: 3 };
    console.log('read');
    setTimeout(() => fs.writeFileSync(${JSON.stringify(file)}, JSON.stringify(pool)), 1000);
  `]);
  await once(other.stdout, 'data');
  await run(['--tick-servers', 'Alpha', '10.0.0.2']);
  assert.equal(pool().testsAtOnce.works, 3);
  assert.deepEqual(pool().servers.filter((server) => server.enabled).map((server) => server.address), ['10.0.0.2']);
});
