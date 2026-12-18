// Whole zones such as *.com: how they are typed and stored, where they route, and that nothing waits for a check of them.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { spawn } from 'node:child_process';
import test from 'node:test';
import { blockSites, executable, pacRouter, workspace, write } from './helpers.js';

function withProfiles(t, lists) {
  const context = workspace(t);
  write(path.join(context.work, 'local.ovpn'), 'client\nremote 10.1.2.3 1194\n');
  for (const [name, domains] of Object.entries(lists)) {
    assert.equal(context.run(['--import-profile', path.join(context.work, 'local.ovpn'), name], '').status, 0);
    const set = context.run(['--set-domains', name], domains);
    assert.equal(set.status, 0, set.stderr);
  }
  const file = (name, kind) => path.join(context.data, 'profiles', name, kind);
  return { ...context, file, read: (name, kind) => JSON.parse(fs.readFileSync(file(name, kind), 'utf8')) };
}

test('*.com and .com are the whole zone, and a mask over a domain is the domain', (t) => {
  const { run, read } = withProfiles(t, { Local: '*.com\n.COM\n.org.\n*.xn--ses554g\n*.video.example\n.other.example\n' });
  assert.deepEqual(read('Local', 'settings.json').domains, ['*.com', '*.org', '*.xn--ses554g', 'video.example', 'other.example']);
  for (const [typed, site] of [['*.com', '*.com'], [' .com ', '*.com'], ['*.video.example', 'video.example']]) {
    assert.equal(run(['--site-host', typed]).stdout.trim(), site, typed);
  }
});

test('a bare zone and other patterns are errors', (t) => {
  const { run } = withProfiles(t, { Local: '*.com\n' });
  for (const invalid of ['com', '*', '*.', '*com', '**.com', '*.*.com', '..com', 'com.*', '*google*', '*.1', '*.127.0.0.1']) {
    assert.equal(run(['--set-domains', 'Local'], invalid).status, 1, invalid);
    assert.equal(run(['--site-host', invalid]).status, 1, invalid);
  }
});

test('a zone takes every site in it, except one that another VPN lists', (t) => {
  // "x.com" is as long as "*.com", so this also shows that the mask doesn't count as length.
  const { run } = withProfiles(t, { Zone: '*.com\n*.xn--ses554g\n', Site: 'x.com\nmail.com\n' });
  const route = pacRouter(run(['--print-profiles-pac', ...blockSites]).stdout);
  for (const host of ['video.com', 'www.video.com', 'notmail.com', 'video.xn--ses554g']) assert.equal(route(host), 'PROXY 127.0.0.1:8888', host);
  for (const host of ['x.com', 'www.x.com', 'mail.com', 'a.mail.com']) assert.equal(route(host), 'PROXY 127.0.0.1:8889', host);
  for (const host of ['video.example', 'com.example', 'video.com.example', 'telecom', 'video.telecom']) assert.equal(route(host), 'DIRECT', host);
});

test('a zone never counts as unchecked, and a VPN with only zones is on', (t) => {
  const { run, file, read } = withProfiles(t, { Local: 'video.example\n' });
  assert.equal(run(['--servers', 'Local']).status, 0);
  const pool = read('Local', 'servers.json');
  pool.current = pool.servers[0].address;
  pool.servers[0].results = { 'video.example': { ok: true, at: new Date().toISOString().replace(/\.\d+Z$/, 'Z') } };
  write(file('Local', 'servers.json'), JSON.stringify(pool));

  const added = run(['--set-domains', 'Local'], 'video.example\n*.com\n');
  assert.match(added.stdout, /1 domain added\./);
  assert.doesNotMatch(added.stdout, /Not checked yet/);
  assert.match(added.stdout, /relaunch it from SiteHop/);
  assert.match(run(['--servers', 'Local']).stdout, /10\.1\.2\.3 {2}ok/);

  assert.equal(run(['--set-domains', 'Local'], '*.com\n').status, 0);
  const listed = run(['--list-profiles']).stdout;
  assert.match(listed, /Local {2}port 8888 {2}1 domain\n/);
  assert.doesNotMatch(listed, /not checked yet|off/);
  assert.match(run(['--servers', 'Local']).stdout, /10\.1\.2\.3 {2}not tested\n/);
});

/** Runs --check-domains against a stand-in proxy on the tunnel's port that refuses every host and notes which were asked for. */
async function checkThrough(t, context) {
  const asked = [];
  const proxy = http.createServer();
  proxy.on('connect', (request, socket) => {
    asked.push(request.url);
    socket.on('error', () => {});
    socket.end('HTTP/1.1 502 Bad Gateway\r\n\r\n');
  });
  await new Promise((resolve) => proxy.listen(0, '127.0.0.1', resolve));
  t.after(() => proxy.close());
  const settings = context.read('Local', 'settings.json');
  write(context.file('Local', 'settings.json'), JSON.stringify({ ...settings, port: proxy.address().port }));
  const child = spawn(executable, ['--check-domains', 'Local'],
    { env: { ...process.env, SITEHOP_DATA_DIR: context.data, SITEHOP_DOCKER: path.join(context.work, 'no-docker') } });
  let output = '';
  child.stdout.on('data', (data) => { output += data; });
  child.stderr.on('data', (data) => { output += data; });
  const status = await new Promise((resolve) => child.on('close', resolve));
  return { status, output, asked };
}

test('--check-domains on a VPN with only zones asks for the exit address and never for the zone', async (t) => {
  const context = withProfiles(t, { Local: '*.com\n' });
  const { status, output, asked } = await checkThrough(t, context);
  assert.equal(status, 1);
  assert.match(output, /– \*\.com: not checked, because it is every \.com site/);
  assert.match(output, /doesn’t answer, so the results weren’t saved/);
  assert.ok(asked.length > 0 && asked.every((host) => /^(ipinfo\.io|api\.ipify\.org):443$/.test(host)), asked.join());
});

test('the diagnostics report counts zones apart and names them only with --include-sites', (t) => {
  const { run } = withProfiles(t, { Local: '*.com\nvideo.example\n' });
  const report = run(['--diagnose']).stdout;
  assert.match(report, /Sites: 1 \(✓ 0, ✗ 0, \? 0, not checked 1\), and 1 whole zone, never checked/);
  assert.doesNotMatch(report, /\*\.com/);
  assert.match(run(['--diagnose', '--include-sites']).stdout, /– \*\.com/);
});
