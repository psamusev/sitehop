// Server tests run in temporary containers and leave the profile's own tunnel alone until one server is chosen.
// A fake docker notes every call; the profiles have only a zone, so a server passes once its tunnel starts, without a network.
import assert from 'node:assert/strict';
import { spawn, spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { once } from 'node:events';
import fs from 'node:fs';
import path from 'node:path';
import test from 'node:test';
import { setTimeout as sleep } from 'node:timers/promises';
import { executable, workspace, write } from './helpers.js';

const project = `sitehop-alpha-${createHash('sha256').update('Alpha').digest('hex').slice(0, 6)}`;
const testProject = `${project}-test-1`;

/** A profile Alpha with three servers and a fake docker, on which the servers in `dead` never connect, at first 10.0.0.1.
 * `block` makes `up` wait. The engine is gone while the file `down` exists; `up` on the server in `last` makes it go. */
function setUp(t) {
  const { work, data } = workspace(t);
  const docker = path.join(work, 'docker');
  const log = path.join(work, 'docker.log');
  const block = path.join(work, 'block');
  const [dead, down, last, refused] = ['dead', 'down', 'last', 'refused'].map((name) => path.join(work, name));
  write(dead, '10.0.0.1\n');
  write(docker, `#!/bin/sh
if [ -e '${down}' ]; then echo "Cannot connect to the Docker daemon"; exit 1; fi
case "$*" in
  *"up --help"*) echo "--wait-timeout" ;;
  *" logs "*) if [ -e '${refused}' ]; then echo "AUTH: Received control message: AUTH_FAILED"; fi ;;
  *" up -d "*)
    config="$SITEHOP_PROFILE_DIR/\${SITEHOP_CONFIG_NAME:-profile.conf}"
    echo "up $3 $SITEHOP_PORT \${SITEHOP_CONFIG_NAME:-profile.conf} $(stat -f %Lp "$config") $(sed -n 's/^remote //p' "$config")" >> '${log}'
    while [ -e '${block}' ]; do sleep 0.1; done
    server=$(sed -n 's/^remote \\([^ ]*\\).*/\\1/p' "$config")
    if [ -e '${last}' ] && [ "$(cat '${last}')" = "$server" ]; then touch '${down}'; echo "error during connect: EOF"; exit 1; fi
    if grep -qx "$server" '${dead}'; then echo unhealthy; exit 1; fi ;;
  *" down "*) echo "down $3" >> '${log}' ;;
  *" port gluetun "*) echo "127.0.0.1:$SITEHOP_PORT" ;;
  "compose ls"*) echo '[{"Name":"${project}"},{"Name":"${testProject}"}]' ;;
esac
`);
  fs.chmodSync(docker, 0o755);
  const env = { ...process.env, SITEHOP_DATA_DIR: data, SITEHOP_DOCKER: docker };
  const run = (args, input = '') => {
    const result = spawnSync(executable, args, { input, encoding: 'utf8', env });
    assert.equal(result.status, 0, result.stderr);
    return result.stdout;
  };
  const start = (args) => {
    const child = spawn(executable, args, { env, stdio: ['ignore', 'ignore', 'pipe'] });
    child.errors = '';
    child.stderr.on('data', (text) => { child.errors += text; });
    t.after(() => { fs.rmSync(block, { force: true }); child.kill('SIGKILL'); });
    return child;
  };
  write(path.join(work, 'alpha.ovpn'), 'client\nremote 10.0.0.1 1194\nremote 10.0.0.2 1194\nremote 10.0.0.3 1194\n');
  run(['--import-profile', path.join(work, 'alpha.ovpn'), 'Alpha']);
  run(['--set-domains', 'Alpha'], '*.com\n');
  const calls = () => (fs.existsSync(log) ? fs.readFileSync(log, 'utf8').split('\n').filter(Boolean) : []);
  return {
    run, start, calls, block, dead, down, last, refused,
    attempt: (args) => spawnSync(executable, args, { input: '', encoding: 'utf8', env }),
    forget: () => fs.rmSync(log, { force: true }),
    config: path.join(data, 'profiles', 'Alpha', 'openvpn'),
    current: () => run(['--servers', 'Alpha']).split('\n').find((line) => line.startsWith('*')),
  };
}

async function until(condition, what) {
  const deadline = Date.now() + 15_000;
  while (!condition()) {
    assert.ok(Date.now() < deadline, `Timed out waiting for ${what}`);
    await sleep(50);
  }
}

test('each server is tested in a container of its own, and the tunnel moves once at the end', (t) => {
  const { run, calls, config, current, forget } = setUp(t);
  // The tunnel runs on the server that then fails its test.
  run(['--print-runtime-config', 'Alpha', '10.0.0.1']);
  forget();
  const output = run(['--test-servers', 'Alpha']);
  assert.match(output, /1\/3 10\.0\.0\.1  tunnel failed/);
  assert.match(output, /2 servers ticked; using 10\.0\.0\.2/);

  const all = calls().map((line) => line.split(' '));
  const tests = all.filter((call) => call[0] === 'up' && call[1] === testProject);
  assert.deepEqual(tests.map((call) => call[5]), ['10.0.0.1', '10.0.0.2', '10.0.0.3']);
  for (const [, , port, name, mode] of tests) {
    assert.notEqual(port, '8888');
    assert.notEqual(name, 'profile.conf');
    assert.equal(mode, '600');
  }
  // Every test's container is removed before the next starts, also the one that failed.
  assert.deepEqual(all.map((call) => `${call[0]} ${call[1]}`), [
    ...Array(3).fill([`up ${testProject}`, `down ${testProject}`]).flat(),
    `up ${project}`,
  ]);
  assert.deepEqual(all.at(-1).slice(2, 6), ['8888', 'profile.conf', '600', '10.0.0.2']);
  assert.match(current(), /10\.0\.0\.2/);
  assert.deepEqual(fs.readdirSync(config).filter((name) => name.includes('test')), []);
});

test('the tunnel stays on its server when that one passes', (t) => {
  const { run, calls, forget } = setUp(t);
  run(['--print-runtime-config', 'Alpha', '10.0.0.3']);
  forget();
  assert.match(run(['--test-servers', 'Alpha']), /2 servers ticked; using 10\.0\.0\.3/);
  assert.match(calls().at(-1), new RegExp(`^up ${project} 8888 profile\\.conf 600 10\\.0\\.0\\.3 `));
});

test('stopping a test removes its container and leaves the tunnel and the results alone', async (t) => {
  const { run, start, calls, block, config, current, forget } = setUp(t);
  run(['--print-runtime-config', 'Alpha', '10.0.0.3']);
  const before = run(['--servers', 'Alpha']);
  forget();
  fs.writeFileSync(block, '');
  const child = start(['--test-servers', 'Alpha']);
  await until(() => calls().length > 0, 'the first test');
  child.kill('SIGINT');
  const [code] = await once(child, 'exit');
  assert.equal(code, 130, child.errors);
  assert.match(child.errors, /Stopped/);
  assert.deepEqual(calls().map((line) => line.split(' ').slice(0, 2).join(' ')), [`up ${testProject}`, `down ${testProject}`]);
  assert.equal(run(['--servers', 'Alpha']), before);
  assert.match(current(), /10\.0\.0\.3/);
  assert.deepEqual(fs.readdirSync(config).filter((name) => name.includes('test')), []);
});

test('a cleanup leaves a running test alone and removes what a crashed one left', async (t) => {
  const { run, start, calls, block, config, forget } = setUp(t);
  fs.writeFileSync(block, '');
  const child = start(['--test-servers', 'Alpha']);
  await until(() => calls().length > 0, 'the first test');
  assert.match(run(['--clean-up-tunnels']), /No leftover tunnels/);
  assert.equal(calls().some((line) => line.startsWith('down')), false);

  // A second test meanwhile takes another container.
  const second = start(['--test-servers', 'Alpha']);
  await until(() => calls().length > 1, 'the second test');
  assert.match(calls()[1], new RegExp(`^up ${project}-test-2 `));

  for (const process of [child, second]) {
    process.kill('SIGKILL');
    await once(process, 'exit');
  }
  forget();
  assert.match(run(['--clean-up-tunnels']), new RegExp(`Removed ${testProject}`));
  assert.deepEqual(calls(), [`down ${testProject}`]);
  assert.equal(fs.existsSync(path.join(config, '.sitehop-test-1.conf')), false);
});

/** The servers `up` was called for, in order. */
const tried = (calls) => calls().map((line) => line.split(' ')).filter((call) => call[0] === 'up').map((call) => call[5]);

test('a tunnel whose server no longer connects moves to the next one', (t) => {
  const { run, calls, current, forget } = setUp(t);
  run(['--print-runtime-config', 'Alpha', '10.0.0.1']);
  forget();
  run(['--check-backend', 'Alpha']);
  assert.deepEqual(tried(calls), ['10.0.0.1', '10.0.0.2']);
  assert.match(current(), /10\.0\.0\.2/);
  assert.match(run(['--servers', 'Alpha']), /10\.0\.0\.1 .*(tunnel|start|healthy)/);
  // The failed one isn't tried again.
  forget();
  run(['--check-backend', 'Alpha']);
  assert.deepEqual(tried(calls), ['10.0.0.2']);
});

test('no server is blamed when none connects', (t) => {
  const { run, attempt, calls, dead, forget } = setUp(t);
  run(['--print-runtime-config', 'Alpha', '10.0.0.2']);
  const before = run(['--servers', 'Alpha']);
  write(dead, '10.0.0.1\n10.0.0.2\n10.0.0.3\n');
  forget();
  const result = attempt(['--check-backend', 'Alpha']);
  assert.equal(result.status, 1);
  assert.match(result.stderr, /None of the 3 servers tried connects/);
  assert.deepEqual(tried(calls), ['10.0.0.2', '10.0.0.1', '10.0.0.3']);
  assert.equal(run(['--servers', 'Alpha']), before);
});

test('a refused login is not tried on other servers', (t) => {
  const { run, attempt, calls, refused, forget } = setUp(t);
  run(['--print-runtime-config', 'Alpha', '10.0.0.1']);
  const before = run(['--servers', 'Alpha']);
  write(refused, '');
  forget();
  assert.equal(attempt(['--check-backend', 'Alpha']).status, 1);
  assert.deepEqual(tried(calls), ['10.0.0.1']);
  assert.equal(run(['--servers', 'Alpha']), before);
});

for (const atOnce of ['1', '2']) {
  test(`an engine that stops during a test blames no server and changes no tick (${atOnce} at once)`, (t) => {
    const { run, attempt, calls, dead, down, last, forget } = setUp(t);
    run(['--print-runtime-config', 'Alpha', '10.0.0.1']);
    const before = run(['--servers', 'Alpha']).split('\n').filter((line) => !line.includes('10.0.0.1'));
    write(dead, '');
    write(last, '10.0.0.2');
    forget();
    const result = attempt(['--test-servers', 'Alpha', '-ServersTestedAtOnce', atOnce]);
    assert.equal(result.status, 1);
    assert.match(result.stderr, /ended early.*Docker engine/);
    assert.doesNotMatch(result.stdout, /failed/);
    if (atOnce === '1') assert.deepEqual(tried(calls), ['10.0.0.1', '10.0.0.2']);
    fs.rmSync(down);
    const after = run(['--servers', 'Alpha']).split('\n');
    assert.equal(after.filter((line) => line.includes('[x]')).length, 3, after.join('\n'));
    assert.ok(after.includes(before.find((line) => line.includes('10.0.0.2'))), after.join('\n'));
  });
}
