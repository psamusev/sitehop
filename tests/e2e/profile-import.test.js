// OpenVPN profile conversion and import: files, credentials, permissions, zips and rejected profiles.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { execFileSync, spawnSync } from 'node:child_process';
import { workspace, write, zip, mode, sampleProfile, sampleFiles } from './helpers.js';

const unpacked = () => fs.readdirSync(os.tmpdir()).filter((n) => n.startsWith('SiteHop-import-'));

test('a plain .ovpn converts and imports with private files', (t) => {
  const { work, data, run } = workspace(t);
  const plain = path.join(work, 'plain');
  write(path.join(plain, 'Frankfurt TCP.ovpn'), sampleProfile);
  for (const name of sampleFiles) write(path.join(plain, name), `data ${name}\n`);

  let result = run(['--convert-profile', path.join(plain, 'Frankfurt TCP.ovpn')]);
  assert.equal(result.status, 0, result.stderr);
  const lines = result.stdout.split('\n');
  for (const expected of ['auth-user-pass', 'ca /gluetun/profile/ca.crt', 'cert /gluetun/profile/client_one.crt',
    'key /gluetun/profile/client.key', 'tls-auth /gluetun/profile/ta.key 1', '<tls-crypt>', 'inline-secret']) {
    assert.ok(lines.includes(expected), `missing line: ${expected}\n${result.stdout}`);
  }
  assert.match(result.stderr, /needs credentials/);

  result = run(['--import-profile', path.join(plain, 'Frankfurt TCP.ovpn'), 'Frankfurt TCP'], 'user1\npass1\n');
  assert.equal(result.status, 0, result.stderr);
  const stored = path.join(data, 'profiles', 'Frankfurt TCP');
  assert.equal(fs.readFileSync(path.join(stored, 'openvpn_user'), 'utf8'), 'user1\n');
  assert.equal(fs.readFileSync(path.join(stored, 'openvpn_password'), 'utf8'), 'pass1\n');
  assert.equal(fs.readFileSync(path.join(stored, 'openvpn', 'client_one.crt'), 'utf8'), 'data certs/client one.crt\n');
  for (const dir of [data, path.join(data, 'profiles'), stored, path.join(stored, 'openvpn')]) assert.equal(mode(dir), '700', dir);
  for (const file of ['openvpn_user', 'openvpn_password', 'openvpn/profile.source.conf', 'openvpn/client.key']) {
    assert.equal(mode(path.join(stored, file)), '600', file);
  }
  assert.match(run(['--list-profiles']).stdout, /Frankfurt TCP/);

  // Importing again under the same name replaces it.
  result = run(['--import-profile', path.join(plain, 'Frankfurt TCP.ovpn'), 'Frankfurt TCP'], 'user2\npass2\n');
  assert.equal(result.status, 0, result.stderr);
  assert.equal(fs.readFileSync(path.join(stored, 'openvpn_user'), 'utf8'), 'user2\n');

  // Files Storage moved aside, and the server list, survive a re-import.
  write(path.join(stored, 'settings.json.unreadable-20240101-000000'), 'damaged');
  write(path.join(stored, 'servers.json'), '{"version":1,"servers":[]}');
  assert.equal(run(['--import-profile', path.join(plain, 'Frankfurt TCP.ovpn'), 'Frankfurt TCP'], 'user3\npass3\n').status, 0);
  assert.equal(fs.readFileSync(path.join(stored, 'settings.json.unreadable-20240101-000000'), 'utf8'), 'damaged');
  assert.equal(fs.readFileSync(path.join(stored, 'servers.json'), 'utf8'), '{"version":1,"servers":[]}');
  assert.equal(fs.readFileSync(path.join(stored, 'openvpn_user'), 'utf8'), 'user3\n');

  // Credentials are required when the profile asks for them.
  assert.equal(run(['--import-profile', path.join(plain, 'Frankfurt TCP.ovpn'), 'Other'], '').status, 1);

  // Changing the credentials rewrites the same files, so a Docker engine sharing the folder sees the change.
  const inode = (file) => fs.statSync(path.join(stored, file)).ino;
  const before = [inode('openvpn_user'), inode('openvpn_password')];
  result = run(['--set-credentials', 'Frankfurt TCP'], 'user4\npass4\n');
  assert.equal(result.status, 0, result.stderr);
  assert.equal(fs.readFileSync(path.join(stored, 'openvpn_user'), 'utf8'), 'user4\n');
  assert.equal(fs.readFileSync(path.join(stored, 'openvpn_password'), 'utf8'), 'pass4\n');
  assert.deepEqual([inode('openvpn_user'), inode('openvpn_password')], before);
  for (const file of ['openvpn_user', 'openvpn_password']) assert.equal(mode(path.join(stored, file)), '600', file);
  assert.equal(fs.readFileSync(path.join(stored, 'servers.json'), 'utf8'), '{"version":1,"servers":[]}');
  // A profile that asks for credentials can't lose them, and an unknown profile is refused.
  assert.equal(run(['--set-credentials', 'Frankfurt TCP'], '').status, 1);
  assert.equal(fs.readFileSync(path.join(stored, 'openvpn_user'), 'utf8'), 'user4\n');
  assert.equal(run(['--set-credentials', 'Nowhere'], 'u\np\n').status, 1);
});

test('zips: profile in a subfolder, a choice between profiles, no escape from the archive', (t) => {
  const { work, data, run } = workspace(t);
  const before = unpacked();

  const packed = path.join(work, 'packed');
  write(path.join(packed, 'Provider', 'openvpn.ovpn'), sampleProfile);
  for (const name of sampleFiles) write(path.join(packed, 'Provider', name), `zip ${name}\n`);
  write(path.join(packed, '__MACOSX', 'Provider', '._openvpn.ovpn'), 'junk');
  zip(packed, path.join(work, 'Germany.zip'));
  let result = run(['--import-profile', path.join(work, 'Germany.zip'), 'Germany'], 'u\np\n');
  assert.equal(result.status, 0, result.stderr);
  assert.equal(fs.readFileSync(path.join(data, 'profiles', 'Germany', 'openvpn', 'ca.crt'), 'utf8'), 'zip ca.crt\n');

  const multi = path.join(work, 'multi');
  for (const name of ['a/one.ovpn', 'b/two.ovpn']) write(path.join(multi, name), 'client\nremote x 1194\n');
  zip(multi, path.join(work, 'multi.zip'));
  result = run(['--convert-profile', path.join(work, 'multi.zip')]);
  assert.equal(result.status, 1);
  assert.match(result.stderr, /a\/one\.ovpn, b\/two\.ovpn/);
  assert.equal(run(['--convert-profile', path.join(work, 'multi.zip'), 'b/two.ovpn']).status, 0);

  const escape = path.join(work, 'escape');
  write(path.join(escape, 'p.ovpn'), 'client\nremote x 1194\nca ../plain/ca.crt\n');
  zip(escape, path.join(work, 'escape.zip'));
  result = run(['--convert-profile', path.join(work, 'escape.zip')]);
  assert.equal(result.status, 1);
  assert.match(result.stderr, /isn’t next to it|outside the archive/);
  write(path.join(work, 'outside.crt'), 'outside\n');
  write(path.join(escape, 'p.ovpn'), `client\nremote x 1194\nca ${path.join(work, 'outside.crt')}\n`);
  zip(escape, path.join(work, 'escape2.zip'));
  assert.match(run(['--convert-profile', path.join(work, 'escape2.zip')]).stderr, /outside the archive/);

  assert.deepEqual(unpacked().filter((n) => !before.includes(n)), [], 'an unpacked archive was not removed');
});

test('profiles that run programs or are broken are rejected', (t) => {
  const { work, run } = workspace(t);
  const bad = path.join(work, 'bad');
  const cases = {
    'script.ovpn': ['client\nremote x 1194\nup /bin/sh\n', /runs a program/],
    'missing.ovpn': ['client\nremote x 1194\nca nope.crt\n', /nope\.crt/],
    'noremote.ovpn': ['client\nca [inline]\n', /no remote/],
    'open.ovpn': ['client\nremote x 1194\n<ca>\nabc\n', /never closed/],
  };
  for (const [name, [text, message]] of Object.entries(cases)) {
    write(path.join(bad, name), text);
    const result = run(['--convert-profile', path.join(bad, name)]);
    assert.equal(result.status, 1, name);
    assert.match(result.stderr, message, name);
  }
  write(path.join(bad, 'empty.zip'), 'not a zip');
  assert.equal(run(['--convert-profile', path.join(bad, 'empty.zip')]).status, 1);
});

test('credential files are excluded from backups, settings are not', (t) => {
  const { work, data, run } = workspace(t);
  const plain = path.join(work, 'plain');
  write(path.join(plain, 'a.ovpn'), sampleProfile);
  for (const name of sampleFiles) write(path.join(plain, name), `data ${name}\n`);
  const stored = path.join(data, 'profiles', 'Backup');
  // tmutil can't be used: it reports everything under the temp folder as excluded already.
  const attribute = 'com.apple.metadata:com_apple_backup_excludeItem';
  const excluded = (file) => spawnSync('xattr', ['-p', attribute, file]).status === 0;
  const credentials = ['openvpn_user', 'openvpn_password', 'openvpn'];
  const check = (label) => {
    for (const file of credentials) assert.ok(excluded(path.join(stored, file)), `${label}: ${file}`);
    assert.ok(!excluded(path.join(stored, 'settings.json')), `${label}: settings.json`);
  };

  assert.equal(run(['--import-profile', path.join(plain, 'a.ovpn'), 'Backup'], 'u\np\n').status, 0);
  fs.writeFileSync(path.join(stored, 'settings.json'), '{}\n');
  check('import');

  // Re-importing keeps the settings and excludes the new credentials.
  assert.equal(run(['--import-profile', path.join(plain, 'a.ovpn'), 'Backup'], 'u2\np2\n').status, 0);
  check('re-import');

  // A profile imported by an earlier version is covered when profiles load.
  for (const file of ['openvpn_user', 'openvpn_password', 'openvpn']) {
    execFileSync('xattr', ['-d', attribute, path.join(stored, file)]);
  }
  assert.ok(!excluded(path.join(stored, 'openvpn_user')));
  assert.equal(run(['--list-profiles']).status, 0);
  check('existing profile');
});
