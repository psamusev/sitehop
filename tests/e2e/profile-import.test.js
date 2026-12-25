// OpenVPN profile conversion and import: files, credentials, permissions, zips and rejected profiles.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { execFileSync, spawnSync } from 'node:child_process';
import { workspace, write, zip, mode, sampleProfile, sampleFiles, sampleFile } from './helpers.js';

const unpacked = () => fs.readdirSync(os.tmpdir()).filter((n) => n.startsWith('SiteHop-import-'));

test('a plain .ovpn converts and imports with private files', (t) => {
  const { work, data, run } = workspace(t);
  const plain = path.join(work, 'plain');
  write(path.join(plain, 'Frankfurt TCP.ovpn'), sampleProfile);
  for (const name of sampleFiles) write(path.join(plain, name), sampleFile(name));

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
  assert.equal(fs.readFileSync(path.join(stored, 'openvpn', 'client_one.crt'), 'utf8'), sampleFile('certs/client one.crt'));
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
  for (const name of sampleFiles) write(path.join(packed, 'Provider', name), sampleFile(name, 'zip'));
  write(path.join(packed, '__MACOSX', 'Provider', '._openvpn.ovpn'), 'junk');
  zip(packed, path.join(work, 'Germany.zip'));
  let result = run(['--import-profile', path.join(work, 'Germany.zip'), 'Germany'], 'u\np\n');
  assert.equal(result.status, 0, result.stderr);
  assert.equal(fs.readFileSync(path.join(data, 'profiles', 'Germany', 'openvpn', 'ca.crt'), 'utf8'), sampleFile('ca.crt', 'zip'));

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
  write(path.join(work, 'outside.crt'), sampleFile('outside.crt'));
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

/** Converts a profile made of these lines, next to these files. */
function converter(t) {
  const { work, run } = workspace(t);
  let count = 0;
  return (text, files = {}) => {
    const folder = path.join(work, `p${(count += 1)}`);
    for (const [name, content] of Object.entries(files)) write(path.join(folder, name), content);
    write(path.join(folder, 'p.ovpn'), text);
    return { folder, ...run(['--convert-profile', path.join(folder, 'p.ovpn')]) };
  };
}

test('a setting that runs a program is refused however it is written', (t) => {
  const convert = converter(t);
  const lines = {
    '--up /bin/sh': /runs a program/,
    '"up" /bin/sh': /runs a program/,
    "'up' /bin/sh": /runs a program/,
    '\\"up" /bin/sh': /doesn’t support/,
    '\rup /bin/sh': /runs a program/,
    '\v\f up /bin/sh': /runs a program/,
    'UP /bin/sh': /runs a program/,
    'setenv opt up /bin/sh': /runs a program/,
    '<ca>\nabc\n</ca> x\nup /bin/sh\n<ca>\n</ca>': /runs a program/,
    [`<ca>\n${'A'.repeat(255)}</ca>\nup /bin/sh\n</ca>`]: /doesn’t end on a line of its own/,
    '<connection>\nremote y 1\nup /bin/sh\n</connection>': /runs a program/,
    '<up>\n/bin/sh\n</up>': /runs a program/,
    'tls-crypt-v2-verify /bin/sh': /runs a program/,
    'plugin x.so': /runs a program/,
    'engine x.so': /runs a program/,
    'providers x': /runs a program/,
    'pkcs11-providers x.so': /runs a program/,
    'iproute /bin/sh': /runs a program/,
    'config extra.txt': /“config”, which SiteHop doesn’t support/,
    'made-up-setting 1': /“made-up-setting”, which SiteHop doesn’t support/,
    'http-proxy 203.0.113.9 80 /gluetun/profile/client.key basic': /proxy with a login/,
    'socks-proxy 203.0.113.9 80 /gluetun/profile/client.key': /proxy with a login/,
    'tls-cipher "open': /unmatched quote/,
    'tls-cipher C:\\x': /backslash/,
    [`tls-cipher ${'A'.repeat(300)}`]: /too long/,
    'cipher a\0b': /text file/,
  };
  for (const [line, message] of Object.entries(lines)) {
    const result = convert(`client\nremote x 1194\n${line}\n`);
    assert.equal(result.status, 1, `${JSON.stringify(line)} was accepted:\n${result.stdout}`);
    assert.match(result.stderr, message, JSON.stringify(line));
  }
  // The byte-order mark some editors add doesn't hide the first line.
  assert.match(convert('\ufeffup /bin/sh\nremote x 1194\n').stderr, /runs a program/);
});

test('ordinary provider settings survive, and those for the computer itself are left out', (t) => {
  const convert = converter(t);
  const kept = [
    'client', 'dev tun', 'proto udp', 'remote vpn.example.net 1194', 'remote vpn2.example.net 443 tcp', 'remote-random',
    'resolv-retry infinite', 'nobind', 'persist-key', 'persist-tun', 'remote-cert-tls server', 'data-ciphers AES-256-GCM:AES-128-GCM',
    'data-ciphers-fallback AES-256-CBC', 'auth SHA512', 'tls-version-min 1.2', 'reneg-sec 0', 'comp-lzo no', 'verb 3', 'mute 20',
    'verify-x509-name "CN=a server" subject', 'pull-filter ignore auth-token', 'redirect-gateway def1', 'dhcp-option DNS 203.0.113.53',
    'route 203.0.113.0 255.255.255.0 net_gateway', 'setenv UV_ID abc', 'key-direction 1', '<connection>', 'remote y 1', '</connection>',
    '<tls-auth>', '# a comment inside a block stays', '-----BEGIN OpenVPN Static key V1-----', '</tls-auth>',
  ];
  const left = ['# a comment', '; another', 'script-security 2', 'user nobody', 'group nogroup', 'log /tmp/x', 'status /tmp/y',
    'management 127.0.0.1 7505', 'block-outside-dns', 'setenv LD_PRELOAD /x.so', 'setenv opt not-known 1',
    'ignore-unknown-option new-thing', 'new-thing 1'];
  const result = convert([...left, ...kept].join('\r\n'));
  assert.equal(result.status, 0, result.stderr);
  assert.deepEqual(result.stdout.trim().split('\n'), kept);
  assert.equal(convert('remote x 1 # why\n--dev  "tun"\n').stdout.trim(), 'remote x 1\ndev tun');
});

test('a profile can only bring certificates and keys from its own folder', (t) => {
  const convert = converter(t);
  const cert = sampleFile('ca.crt');
  const profile = (line) => `client\nremote x 1194\n${line}\n`;
  const secret = convert('client\nremote x 1194\n', { 'ca.crt': cert });
  assert.equal(secret.status, 0, secret.stderr);
  const outside = path.join(secret.folder, 'ca.crt');

  assert.match(convert(profile(`ca ${outside}`)).stderr, /outside its own folder/);
  assert.match(convert(profile(`ca ../${path.basename(secret.folder)}/ca.crt`)).stderr, /outside its own folder/);
  assert.match(convert(profile('ca notes.txt'), { 'notes.txt': 'private notes\n' }).stderr, /isn’t a certificate or key/);
  assert.match(convert(profile('ca id.key'), { 'id.key': sampleFile('id.key') }).stderr, /isn’t a certificate or key/);
  assert.match(convert(profile('key .ssh/id'), { '.ssh/id': sampleFile('id.key') }).stderr, /hidden file/);
  assert.match(convert(profile('ca big.crt'), { 'big.crt': cert + 'x'.repeat(1_000_001) }).stderr, /larger than 1 MB/);

  // A link in the folder doesn't reach out of it.
  const linked = convert(profile('ca link.crt'), { 'ca.crt': cert });
  fs.symlinkSync(outside, path.join(linked.folder, 'link.crt'));
  const { run } = workspace(t);
  assert.match(run(['--convert-profile', path.join(linked.folder, 'p.ovpn')]).stderr, /outside its own folder/);

  const pkcs12 = Buffer.from([0x30, 0x82, 0x01, 0x00, 0x02, 0x01, 0x03, 0x30]);
  assert.equal(convert(profile('pkcs12 a.p12'), { 'a.p12': pkcs12 }).status, 0);
  // Names that differ only in case, or that SiteHop uses itself, get a number.
  const clash = convert(profile('ca a/X.crt\ncert b/x.crt\nextra-certs Profile.Source.conf'),
    { 'a/X.crt': cert, 'b/x.crt': cert, 'Profile.Source.conf': cert });
  assert.match(clash.stdout, /ca .*\/X\.crt\ncert .*\/2-x\.crt\nextra-certs .*\/2-Profile\.Source\.conf/, clash.stderr);
});

test('a profile imported by an earlier version is checked before it is used', (t) => {
  const { work, data, run } = workspace(t);
  write(path.join(work, 'p.ovpn'), 'client\nremote 203.0.113.5 1194\n');
  assert.equal(run(['--import-profile', path.join(work, 'p.ovpn'), 'Old'], '').status, 0);
  const source = path.join(data, 'profiles', 'Old', 'openvpn', 'profile.source.conf');
  // As 1.0.0 stored it: comments, a dropped setting and a copied file.
  fs.writeFileSync(source, 'client\n# note\nscript-security 2\nremote 203.0.113.5 1194\nca /gluetun/profile/ca.crt\n');
  const good = run(['--print-runtime-config', 'Old']);
  assert.equal(good.stdout.trim(), 'client\nremote 203.0.113.5 1194\nca /gluetun/profile/ca.crt', good.stderr);

  for (const [line, message] of [['--up /bin/sh', /runs a program/], ['ca /etc/passwd', /didn’t import/],
    ['ca /gluetun/profile/../x', /didn’t import/]]) {
    fs.writeFileSync(source, `client\nremote 203.0.113.5 1194\n${line}\n`);
    const result = run(['--print-runtime-config', 'Old']);
    assert.equal(result.status, 1, line);
    assert.match(result.stderr, message, line);
  }
});

test('a zip that claims to be small is still measured', (t) => {
  const { work, run } = workspace(t);
  const before = unpacked();
  const folder = path.join(work, 'big');
  write(path.join(folder, 'p.ovpn'), 'client\nremote x 1194\n');
  const size = 60_000_000;
  fs.writeFileSync(path.join(folder, 'big.bin'), Buffer.alloc(size));
  const file = path.join(work, 'big.zip');
  execFileSync('/usr/bin/zip', ['-qrX', file, '.'], { cwd: folder });
  assert.match(run(['--convert-profile', file]).stderr, /too large/);

  const real = Buffer.alloc(4);
  real.writeUInt32LE(size);
  const bytes = fs.readFileSync(file);
  let at = bytes.indexOf(real);
  assert.notEqual(at, -1);
  for (; at !== -1; at = bytes.indexOf(real, at)) bytes.writeUInt32LE(10, at);
  fs.writeFileSync(file, bytes);
  const result = run(['--convert-profile', file]);
  assert.equal(result.status, 1);
  assert.match(result.stderr, /too large|can’t be unpacked/);
  assert.deepEqual(unpacked().filter((n) => !before.includes(n)), [], 'an unpacked archive was not removed');
});

test('credential files are excluded from backups, settings are not', (t) => {
  const { work, data, run } = workspace(t);
  const plain = path.join(work, 'plain');
  write(path.join(plain, 'a.ovpn'), sampleProfile);
  for (const name of sampleFiles) write(path.join(plain, name), sampleFile(name));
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
