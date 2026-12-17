// --diagnose: what the report says, and above all what it leaves out. Uses the fake docker.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import test from 'node:test';
import { executable, mode, workspace, write } from './helpers.js';

/** Everything the report must never hold. The fake docker answers with some of them too. */
const secrets = ['Secret Country', 'secret-country', '203.0.113', 'vpn.example', 'secret-user', 'secret-password', 'secret-host', 'PRIVATE-KEY'];
const sites = ['video.example', 'music.example', 'shop.example', 'new.example'];

const day = '2026-12-01T10:00:00Z';
const result = (ok, more = {}) => ({ ok, at: day, ...more });

/** A workspace with one VPN, stored results, and a fake docker. `up` is what `docker compose up` does. */
function setup(t, { up = 'exit 0', engine = true } = {}) {
  const w = workspace(t);
  const docker = path.join(w.work, 'docker');
  write(docker, `#!/bin/bash
case "$*" in
  "info --format {{.ServerVersion}}") ${engine ? 'echo 28.1.0' : 'exit 1'};;
  info*) ${engine ? `printf '28.1.0\\tSome Linux\\tsecret-host\\n'` : 'echo "cannot reach secret-host" >&2; exit 1'};;
  "compose version --short") echo 2.30.1;;
  "compose version") echo "Docker Compose version v2.30.1";;
  "compose up --help") echo "--wait-timeout int";;
  image*) echo sha256:abc;;
  ps*) printf 'sitehop-other-000000\\trunning\\tUp 2 hours (unhealthy)\\n'; printf '%s\\trunning\\tUp 2 hours (healthy)\\n' "$(cat '${w.work}/project' 2>/dev/null)";;
  *" up "*) echo "$3" > '${w.work}/project'; ${up};;
  *" port "*) echo 127.0.0.1:8888;;
esac
`);
  fs.chmodSync(docker, 0o755);
  const env = { ...process.env, SITEHOP_DATA_DIR: w.data, SITEHOP_DOCKER: docker };
  const run = (args, input = '') => spawnSync(executable, args, { input, encoding: 'utf8', env });
  write(path.join(w.work, 'vpn.ovpn'), [
    'client', 'proto tcp', 'auth-user-pass', 'remote 203.0.113.5 443', 'remote 203.0.113.6 443', '<key>', 'PRIVATE-KEY', 'proto udp', '</key>', '',
  ].join('\n'));
  const name = 'Secret Country';
  assert.equal(run(['--import-profile', path.join(w.work, 'vpn.ovpn'), name], 'secret-user\nsecret-password\n').status, 0);
  assert.equal(run(['--set-domains', name], sites.join('\n')).status, 0);
  write(path.join(w.data, 'profiles', name, 'servers.json'), JSON.stringify({
    version: 1,
    current: '203.0.113.6',
    servers: [
      { host: '203.0.113.5', address: '203.0.113.5', enabled: false, checkedAt: day, error: 'no route to 203.0.113.5' },
      { host: '203.0.113.6', address: '203.0.113.6', checkedAt: day,
        results: { 'video.example': result(true), 'music.example': result(false), 'shop.example': result(false, { refused: 403, unclear: true }) } },
    ],
  }));
  return { ...w, run, name, log: path.join(w.data, 'events.log') };
}

function report(space, ...more) {
  const { status, stdout, stderr } = space.run(['--diagnose', ...more]);
  assert.equal(status, 0, stderr);
  for (const secret of [...secrets, space.work]) assert.ok(!stdout.includes(secret), `the report holds ${secret}:\n${stdout}`);
  return stdout;
}

test('--diagnose describes Docker, the VPN and its sites without names or addresses', (t) => {
  const space = setup(t);
  assert.equal(space.run(['--check-backend', space.name]).status, 0);
  const text = report(space);
  for (const site of sites) assert.ok(!text.includes(site), site);
  assert.match(text, /^SiteHop: \d+\.\d+\.\d+ \(build \d+\), (Apple silicon|Intel) build$/m);
  assert.match(text, /^macOS: \d+\.\d+\.\d+$/m);
  assert.match(text, /^ {2}Command: in another folder$/m);
  assert.match(text, /^ {2}Engine: another engine, 28\.1\.0, running$/m);
  assert.match(text, /^ {2}Compose: 2\.30\.1$/m);
  assert.match(text, /^ {2}Tunnel software: qmcgaw\/gluetun@sha256:[0-9a-f]{64}, downloaded$/m);
  assert.match(text, /^VPN 1$/m);
  assert.match(text, /^ {2}Container: running, healthy$/m);
  assert.match(text, /^ {2}Protocol: TCP$/m);
  assert.match(text, /^ {2}Servers: 2, 1 ticked, 0 passed the last check; using server 2$/m);
  assert.match(text, /^ {2}Last connected: \d{4}-\d\d-\d\d \d\d:\d\d$/m);
  assert.match(text, /^ {2}Sites: 4 \(✓ 1, ✗ 1, \? 1, not checked 1\)$/m);
  assert.match(text, /^ {2}Sites last checked: 2026-12-01 10:00$/m);
  assert.match(text, /VPN 1 connected to server 2$/m);
});

test('--include-sites adds the site names and nothing else', (t) => {
  const space = setup(t);
  const lines = (text) => text.split('\n').filter((line) => !/^(Created|Passwords|It includes)/.test(line));
  const plain = lines(report(space));
  const full = lines(report(space, '--include-sites'));
  assert.deepEqual(full.filter((line) => !plain.includes(line)),
    ['    ✓ video.example', '    ✗ music.example', '    ? shop.example (HTTP 403)', '    … new.example']);
  assert.deepEqual(full.filter((line) => plain.includes(line)), plain);
});

test('a failed start is logged by its kind, without what docker said', (t) => {
  const space = setup(t, { up: 'echo "203.0.113.6 for Secret Country is unhealthy"; exit 1' });
  for (let time = 0; time < 2; time++) assert.equal(space.run(['--check-backend', space.name]).status, 1);
  assert.equal(mode(space.log), '600');
  const log = fs.readFileSync(space.log, 'utf8');
  for (const secret of [...secrets, ...sites]) assert.ok(!log.includes(secret), log);
  assert.match(report(space), /VPN 1 couldn’t connect to server 2: the tunnel didn’t become healthy \(2 times, last /);
});

test('--diagnose works without docker and with the engine stopped', (t) => {
  const stopped = setup(t, { engine: false });
  const text = report(stopped);
  assert.match(text, /^ {2}Engine: not running, or it doesn’t answer$/m);
  assert.match(text, /^ {2}Container: unknown, the engine doesn’t answer$/m);
  // workspace() points SITEHOP_DOCKER at nothing.
  const { run } = workspace(t);
  const bare = run(['--diagnose']);
  assert.equal(bare.status, 0, bare.stderr);
  assert.match(bare.stdout, /^ {2}Command: not found$/m);
  assert.match(bare.stdout, /^No VPNs$/m);
  assert.match(bare.stdout, /^ {2}none recorded$/m);
});

test('the report tells a crash from a quit, names switches by number and skips lines it can’t read', (t) => {
  const space = setup(t);
  const at = (minute) => `2026-12-02T08:0${minute}:00Z`;
  const events = [
    { at: at(0), kind: 'started', pid: 999999 },
    { at: at(1), kind: 'connected', port: 8888, server: 1 },
    { at: at(2), kind: 'vpnRemoved', port: 8888 },
    { at: at(3), kind: 'switched', port: 8888, from: 1, server: 2, code: 'sitesFailed', count: 1 },
    { at: at(4), kind: 'invented', text: '203.0.113.9' },
    { at: at(5), kind: 'started', pid: 999999 },
  ];
  write(space.log, `${events.map((event) => JSON.stringify(event)).join('\n')}\nnot json 203.0.113.9\n`);
  const text = report(space);
  assert.match(text, /^App: not running, and it didn’t quit normally$/m);
  assert.match(text, /^ {2}2026-12-02 08:01 {2}A removed VPN connected to server 1$/m);
  assert.match(text, /^ {2}2026-12-02 08:03 {2}VPN 1 switched from server 1 to server 2: 1 site failed$/m);
  assert.match(text, /SiteHop started; it didn’t quit normally before$/m);
  assert.match(text, /^ {2}Last connected: not recorded$/m, 'the removed VPN’s connection isn’t this one’s');
  fs.appendFileSync(space.log, `${JSON.stringify({ at: at(6), kind: 'quit' })}\n`);
  assert.match(report(space), /^App: not running$/m);
});

test('the event log stays small and keeps the newest events', (t) => {
  const space = setup(t);
  const old = JSON.stringify({ at: day, kind: 'connected', port: 8888, server: 1 });
  write(space.log, `${old}\n`.repeat(Math.ceil(64 * 1024 / (old.length + 1))));
  assert.equal(space.run(['--check-backend', space.name]).status, 0);
  const log = fs.readFileSync(space.log, 'utf8');
  assert.ok(log.length < 40 * 1024, String(log.length));
  const lines = log.trimEnd().split('\n').map((line) => JSON.parse(line));
  assert.equal(lines.at(-1).server, 2);
});

test('deleting a VPN is logged, so its history isn’t given to the next one', (t) => {
  const space = setup(t);
  assert.equal(space.run(['--check-backend', space.name]).status, 0);
  assert.equal(space.run(['--delete-profile', space.name]).status, 0);
  assert.match(report(space), /A removed VPN connected to server 2\n.*A VPN was removed$/m);
});

test('--diagnose rejects other options', (t) => {
  assert.equal(setup(t).run(['--diagnose', '--everything']).status, 1);
});
