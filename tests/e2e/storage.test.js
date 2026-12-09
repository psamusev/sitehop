// Saved files: missing and unknown keys, damaged files, newer versions and atomic writes for settings.json and servers.json.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import test from 'node:test';
import { workspace, write, mode } from './helpers.js';

/** A workspace with one imported profile, "Local", and the paths of its two saved files. */
function withProfile(t) {
  const context = workspace(t);
  write(path.join(context.work, 'local.ovpn'), 'client\nremote 10.1.2.3 1194\n');
  assert.equal(context.run(['--import-profile', path.join(context.work, 'local.ovpn'), 'Local'], '').status, 0);
  const folder = path.join(context.data, 'profiles', 'Local');
  return { ...context, folder, settings: path.join(folder, 'settings.json'), servers: path.join(folder, 'servers.json') };
}

const asideFiles = (folder, name) => fs.readdirSync(folder).filter((file) => file.startsWith(`${name}.unreadable-`));

test('saved files carry a format version, 0600 permissions and no leftover temporary file', (t) => {
  const { run, folder, settings, servers } = withProfile(t);
  assert.equal(run(['--set-domains', 'Local'], 'video.example\n').status, 0);
  assert.equal(run(['--print-runtime-config', 'Local']).status, 0);
  for (const file of [settings, servers]) {
    assert.equal(JSON.parse(fs.readFileSync(file, 'utf8')).version, 1);
    assert.equal(mode(file), '600');
  }
  assert.deepEqual(fs.readdirSync(folder).filter((file) => file.endsWith('.tmp')), []);
});

test('a file from an older version, without some keys, gets defaults; unknown keys are ignored', (t) => {
  const { run, settings, servers } = withProfile(t);
  // No version, no port, and a key a later version might add.
  write(settings, JSON.stringify({ domains: ['video.example'], colour: 'blue' }));
  let listed = run(['--list-profiles']);
  assert.equal(listed.status, 0, listed.stderr);
  assert.match(listed.stdout, /Local {2}port 8888 {2}1 domain/, listed.stdout);
  assert.equal(listed.stderr, '');

  assert.equal(run(['--print-runtime-config', 'Local']).status, 0);
  // Servers without most keys, inside a pool with an unknown key.
  write(servers, JSON.stringify({ servers: [{ host: '10.1.2.3', address: '10.1.2.3', fromTheFuture: 1 }], current: '10.1.2.3', note: 'x' }));
  const output = run(['--servers', 'Local']);
  assert.equal(output.status, 0, output.stderr);
  assert.match(output.stdout, /\* \[x\] 10\.1\.2\.3/, output.stdout);

  // Saving keeps the domains and adds the version.
  assert.equal(run(['--set-domains', 'Local'], 'video.example\nother.example\n').status, 0);
  const saved = JSON.parse(fs.readFileSync(settings, 'utf8'));
  assert.deepEqual(saved, { version: 1, domains: ['video.example', 'other.example'], port: 8888 });
});

test('a damaged file is moved aside, reported and replaced, never written over', (t) => {
  const { run, folder, settings, servers } = withProfile(t);
  write(settings, '{"domains": ["video.exam');
  const listed = run(['--list-profiles']);
  assert.equal(listed.status, 0, listed.stderr);
  assert.match(listed.stderr, /settings\.json of “Local” couldn’t be read.*settings\.json\.unreadable-/, listed.stderr);
  assert.match(listed.stdout, /Local {2}port 8888 {2}off, no domains/, listed.stdout);
  const aside = asideFiles(folder, 'settings.json');
  assert.equal(aside.length, 1);
  assert.equal(fs.readFileSync(path.join(folder, aside[0]), 'utf8'), '{"domains": ["video.exam');
  assert.equal(JSON.parse(fs.readFileSync(settings, 'utf8')).version, 1);

  // A value of the wrong type is damage too.
  write(settings, JSON.stringify({ version: 1, domains: 'video.example' }));
  assert.match(run(['--list-profiles']).stderr, /settings\.json of “Local” couldn’t be read/);
  assert.equal(asideFiles(folder, 'settings.json').length, 2);

  // The same for the server list, which is then built again from the profile.
  assert.equal(run(['--servers', 'Local']).status, 0);
  write(servers, 'not json');
  const output = run(['--servers', 'Local']);
  assert.match(output.stderr, /servers\.json of “Local” couldn’t be read/, output.stderr);
  assert.match(output.stdout, /10\.1\.2\.3/, output.stdout);
  assert.equal(asideFiles(folder, 'servers.json').length, 1);
});

test('a file from a newer version is refused and left untouched', (t) => {
  const { run, settings, servers } = withProfile(t);
  const newer = JSON.stringify({ version: 2, domains: ['video.example'], port: 8890, layout: { groups: [] } });
  write(settings, newer);
  const listed = run(['--list-profiles']);
  assert.equal(listed.status, 0, listed.stderr);
  assert.match(listed.stderr, /settings\.json of “Local” was saved by a newer SiteHop \(format 2/, listed.stderr);
  // Its real port is kept, but its domains are not used.
  assert.match(listed.stdout, /port 8890 {2}off, no domains/, listed.stdout);
  const set = run(['--set-domains', 'Local'], 'other.example\n');
  assert.equal(set.status, 1);
  assert.match(set.stderr, /newer SiteHop/, set.stderr);
  assert.equal(fs.readFileSync(settings, 'utf8'), newer);

  const newerPool = JSON.stringify({ version: 2, servers: [] });
  write(servers, newerPool);
  const output = run(['--print-runtime-config', 'Local']);
  assert.notEqual(output.status, 0);
  assert.match(output.stderr, /servers\.json of “Local” was saved by a newer SiteHop/, output.stderr);
  assert.equal(fs.readFileSync(servers, 'utf8'), newerPool);
});

test('a settings file without a port gets the lowest free port, not 8888 for every profile', (t) => {
  const { work, data, run, settings } = withProfile(t);
  write(path.join(work, 'other.ovpn'), 'client\nremote 10.1.2.4 1194\n');
  assert.equal(run(['--import-profile', path.join(work, 'other.ovpn'), 'Other'], '').status, 0);
  assert.equal(run(['--list-profiles']).status, 0);
  const otherSettings = path.join(data, 'profiles', 'Other', 'settings.json');
  write(settings, JSON.stringify({ version: 1, domains: ['video.example'], port: 8888 }));
  write(otherSettings, JSON.stringify({ domains: ['other.example'] }));
  const listed = run(['--list-profiles']).stdout;
  assert.match(listed, /Local {2}port 8888/, listed);
  assert.match(listed, /Other {2}port 8889/, listed);
  assert.equal(JSON.parse(fs.readFileSync(otherSettings, 'utf8')).port, 8889);
});

test('a newer settings file reserves its port', (t) => {
  const { work, data, run, settings } = withProfile(t);
  write(path.join(work, 'other.ovpn'), 'client\nremote 10.1.2.4 1194\n');
  assert.equal(run(['--import-profile', path.join(work, 'other.ovpn'), 'Other'], '').status, 0);
  write(settings, JSON.stringify({ version: 2, domains: ['video.example'], port: 8888 }));
  fs.rmSync(path.join(data, 'profiles', 'Other', 'settings.json'), { force: true });
  assert.match(run(['--list-profiles']).stdout, /Other {2}port 8889/);
});
