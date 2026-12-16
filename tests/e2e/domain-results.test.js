// Per-domain results in servers.json, and the reminders the command line prints when a change needs a check or a relaunch.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import test from 'node:test';
import { workspace, write } from './helpers.js';

/** A workspace with one imported profile, "Local", with domains set and the server list built. */
function withProfile(t, domains = 'video.example\nother.example\n') {
  const context = workspace(t);
  write(path.join(context.work, 'local.ovpn'), 'client\nremote 10.1.2.3 1194\n');
  assert.equal(context.run(['--import-profile', path.join(context.work, 'local.ovpn'), 'Local'], '').status, 0);
  assert.equal(context.run(['--set-domains', 'Local'], domains).status, 0);
  assert.equal(context.run(['--servers', 'Local']).status, 0);
  const servers = path.join(context.data, 'profiles', 'Local', 'servers.json');
  return { ...context, servers, read: () => JSON.parse(fs.readFileSync(servers, 'utf8')) };
}

const stamp = (hoursAgo = 0) => new Date(Date.now() - hoursAgo * 36e5).toISOString().replace(/\.\d+Z$/, 'Z');

test('per-domain results survive a save and show which domains are not tested', (t) => {
  const { run, servers, read } = withProfile(t);
  const pool = read();
  pool.current = pool.servers[0].address;
  pool.servers[0].results = {
    'video.example': { ok: true, at: stamp() },
    'other.example': { ok: false, at: stamp() },
  };
  pool.servers[0].checkedAt = stamp();
  write(servers, JSON.stringify(pool));
  assert.match(run(['--servers', 'Local']).stdout, /10\.1\.2\.3 {2}failed: other\.example/);

  // Another domain with no result yet: the server still shows the failure, and a passing list shows what is missing.
  assert.equal(run(['--set-domains', 'Local'], 'video.example\nnew.example\n').status, 0);
  let output = run(['--servers', 'Local']);
  assert.match(output.stdout, /10\.1\.2\.3 {2}not tested yet: new\.example/, output.stdout);
  // The removed domain's result is dropped; the kept one stays, with its time.
  const saved = read().servers[0];
  assert.deepEqual(Object.keys(saved.results), ['video.example']);
  assert.equal(saved.results['video.example'].ok, true);
  assert.equal(read().version, 1);
  assert.equal('checkedDomains' in saved || 'failedDomains' in saved, false);
});

test('a servers.json from before per-domain results still loads, with its result on each domain', (t) => {
  const { run, servers } = withProfile(t);
  write(servers, JSON.stringify({
    version: 1,
    current: '10.1.2.3',
    servers: [{
      host: '10.1.2.3', address: '10.1.2.3', enabled: true, inDNS: true,
      checkedAt: stamp(), checkedDomains: ['video.example', 'other.example'], failedDomains: ['other.example'],
    }],
  }));
  let output = run(['--servers', 'Local']);
  assert.equal(output.status, 0, output.stderr);
  assert.equal(output.stderr, '');
  assert.match(output.stdout, /\* \[x\] 10\.1\.2\.3 {2}failed: other\.example/, output.stdout);

  // After a change the old result is kept per domain, and the file is written in the new form.
  assert.equal(run(['--set-domains', 'Local'], 'video.example\n').status, 0);
  output = run(['--servers', 'Local']);
  assert.match(output.stdout, /10\.1\.2\.3 {2}ok/, output.stdout);
  const saved = JSON.parse(fs.readFileSync(servers, 'utf8'));
  assert.equal(saved.version, 1);
  assert.deepEqual(Object.keys(saved.servers[0].results), ['video.example']);
  assert.equal(saved.servers[0].results['video.example'].ok, true);
});

test('a servers.json with no results at all reads as not tested', (t) => {
  const { run, servers } = withProfile(t);
  write(servers, JSON.stringify({ servers: [{ host: '10.1.2.3', address: '10.1.2.3' }], current: '10.1.2.3' }));
  assert.match(run(['--servers', 'Local']).stdout, /10\.1\.2\.3 {2}not tested\n/);
});

test('--set-domains and --list-profiles say what still needs a check or a relaunch', (t) => {
  const { run, servers, read } = withProfile(t, 'video.example\n');
  const pool = read();
  pool.current = pool.servers[0].address;
  pool.servers[0].results = { 'video.example': { ok: true, at: stamp() } };
  write(servers, JSON.stringify(pool));
  assert.doesNotMatch(run(['--list-profiles']).stdout, /not checked yet/);

  const added = run(['--set-domains', 'Local'], 'video.example\nnew.example\n');
  assert.equal(added.status, 0, added.stderr);
  assert.match(added.stdout, /1 domain added\./, added.stdout);
  assert.match(added.stdout, /Not checked yet: run --check-domains Local/, added.stdout);
  assert.match(added.stdout, /relaunch it from SiteHop/, added.stdout);
  assert.match(run(['--list-profiles']).stdout, /not checked yet: new\.example/);

  // A removal needs no check, only a relaunch.
  const removed = run(['--set-domains', 'Local'], 'video.example\n');
  assert.match(removed.stdout, /1 domain removed\./, removed.stdout);
  assert.doesNotMatch(removed.stdout, /Not checked yet/, removed.stdout);
  assert.match(removed.stdout, /relaunch it from SiteHop/, removed.stdout);
  assert.doesNotMatch(run(['--list-profiles']).stdout, /not checked yet/);

  // No change, no reminder.
  assert.doesNotMatch(run(['--set-domains', 'Local'], 'video.example\n').stdout, /relaunch/);
});

test('an old result of a server whose tunnel did not start is not migrated, and results outside the list are dropped', (t) => {
  const { run, servers } = withProfile(t, 'video.example\n');
  write(servers, JSON.stringify({
    version: 1,
    current: '10.1.2.3',
    servers: [
      { host: '10.1.2.3', address: '10.1.2.3', checkedAt: stamp(), error: 'no start',
        checkedDomains: ['video.example'], failedDomains: [] },
      { host: 'a', address: '10.1.2.4', checkedAt: stamp(),
        checkedDomains: ['video.example', 'gone.example'], failedDomains: ['gone.example'] },
    ],
  }));
  const listed = run(['--servers', 'Local']).stdout;
  assert.match(listed, /10\.1\.2\.3 {2}tunnel failed: no start/, listed);
  assert.match(listed, /10\.1\.2\.4 {2}ok/, listed);
  assert.equal(run(['--tick-servers', 'Local', '10.1.2.3', '10.1.2.4']).status, 0);
  const saved = JSON.parse(fs.readFileSync(servers, 'utf8')).servers;
  const byAddress = Object.fromEntries(saved.map((server) => [server.address, server]));
  assert.equal(byAddress['10.1.2.3'].results, undefined);
  assert.deepEqual(Object.keys(byAddress['10.1.2.4'].results), ['video.example']);
});

test('--check-domains does not store results when the tunnel does not answer', (t) => {
  const { run, servers, read, data } = withProfile(t, 'video.example\n');
  // A port nothing listens on, so no Docker or network is involved.
  write(path.join(data, 'profiles', 'Local', 'settings.json'), JSON.stringify({ version: 1, domains: ['video.example'], port: 59871 }));
  const pool = read();
  pool.current = pool.servers[0].address;
  write(servers, JSON.stringify(pool));
  const checked = run(['--check-domains', 'Local']);
  assert.equal(checked.status, 1);
  assert.match(checked.stderr, /doesn’t answer, so the results weren’t saved/, checked.stderr);
  assert.equal(read().servers[0].results, undefined);
});

test('a site that refuses every ticked server counts against none of them', (t) => {
  const { run, servers, read } = withProfile(t);
  const pool = read();
  const refused = { 'video.example': { ok: true, at: stamp() }, 'other.example': { ok: false, at: stamp(), refused: 403 } };
  pool.servers[0].results = refused;
  pool.servers[0].checkedAt = stamp();
  pool.servers.push({ ...pool.servers[0], address: '10.1.2.4', results: undefined, checkedAt: undefined });
  write(servers, JSON.stringify(pool));
  // The other ticked server hasn't been tried, so the refusal still counts.
  assert.match(run(['--servers', 'Local']).stdout, /10\.1\.2\.3 {2}failed: other\.example/);

  pool.servers[1].results = refused;
  write(servers, JSON.stringify(pool));
  assert.equal(run(['--tick-servers', 'Local', '10.1.2.3', '10.1.2.4']).status, 0);
  const listed = run(['--servers', 'Local']).stdout;
  assert.match(listed, /10\.1\.2\.3 {2}ok/, listed);
  assert.match(listed, /10\.1\.2\.4 {2}ok/, listed);
  assert.deepEqual(read().servers.map((server) => server.results['other.example'].unclear), [true, true]);
  assert.equal(read().version, 1);
});
