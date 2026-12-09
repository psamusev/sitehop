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
  assert.match(added.stdout, /relaunch it/, added.stdout);
  assert.match(run(['--list-profiles']).stdout, /not checked yet: new\.example/);

  // A removal needs no check, only a relaunch.
  const removed = run(['--set-domains', 'Local'], 'video.example\n');
  assert.match(removed.stdout, /1 domain removed\./, removed.stdout);
  assert.doesNotMatch(removed.stdout, /Not checked yet/, removed.stdout);
  assert.match(removed.stdout, /relaunch it/, removed.stdout);
  assert.doesNotMatch(run(['--list-profiles']).stdout, /not checked yet/);

  // No change, no reminder.
  assert.doesNotMatch(run(['--set-domains', 'Local'], 'video.example\n').stdout, /relaunch/);
});
