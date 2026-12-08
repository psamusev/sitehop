// Server lists: host names become servers, profile.conf gets the chosen one, ticks and unlisted servers.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import test from 'node:test';
import { workspace, write, mode } from './helpers.js';

test('each host name becomes servers, and only ticked ones are used', (t) => {
  const { work, data, run } = workspace(t);
  // Gluetun needs one IP address: each host name becomes a list of servers, and profile.conf gets the chosen one.
  write(path.join(work, 'local.ovpn'), 'client\nremote localhost 443 tcp\nremote 10.1.2.3 1194\n<ca>\nremote inside.block 1\n</ca>\n');
  assert.equal(run(['--import-profile', path.join(work, 'local.ovpn'), 'Local'], '').status, 0);
  const remotes = (args) => {
    const output = run(['--print-runtime-config', ...args]);
    assert.equal(output.status, 0, output.stderr);
    return output.stdout.split('\n').filter((l) => l.startsWith('remote'));
  };
  assert.deepEqual(remotes(['Local']), ['remote 127.0.0.1 443 tcp', 'remote inside.block 1']);
  assert.deepEqual(remotes(['Local', '10.1.2.3']), ['remote 10.1.2.3 1194', 'remote inside.block 1']);
  const local = path.join(data, 'profiles', 'Local');
  assert.equal(mode(path.join(local, 'openvpn', 'profile.conf')), '600');
  assert.equal(mode(path.join(local, 'servers.json')), '600');
  assert.match(fs.readFileSync(path.join(local, 'openvpn', 'profile.source.conf'), 'utf8'), /remote localhost 443/);
  let servers = run(['--servers', 'Local']).stdout;
  assert.match(servers, /\* \[x\] 10\.1\.2\.3/, servers);
  assert.match(servers, /  \[x\] 127\.0\.0\.1/, servers);

  // Servers DNS doesn't list stay for 14 days, then are dropped.
  const poolFile = path.join(local, 'servers.json');
  const poolData = JSON.parse(fs.readFileSync(poolFile, 'utf8'));
  const iso = (days) => new Date(Date.now() - days * 864e5).toISOString().replace(/\.\d+Z$/, 'Z');
  const unlisted = (address, days) => ({ ...poolData.servers[0], address, inDNS: false, lastSeen: iso(days) });
  poolData.servers.push(unlisted('127.0.0.8', 1), unlisted('127.0.0.9', 20));
  fs.writeFileSync(poolFile, JSON.stringify(poolData));
  servers = run(['--servers', 'Local']).stdout;
  assert.match(servers, /127\.0\.0\.8 .*not currently listed/, servers);
  assert.doesNotMatch(servers, /127\.0\.0\.9/, servers);

  // Only ticked servers are used; an unticked current server is replaced.
  assert.equal(run(['--tick-servers', 'Local', '127.0.0.1']).status, 0);
  assert.deepEqual(remotes(['Local']), ['remote 127.0.0.1 443 tcp', 'remote inside.block 1']);
  servers = run(['--servers', 'Local']).stdout;
  assert.match(servers, /  \[ \] 10\.1\.2\.3/, servers);
  assert.equal(run(['--tick-servers', 'Local', 'none']).status, 0);
  assert.match(run(['--print-runtime-config', 'Local']).stderr, /No server is ticked/);
});

test('a host name that does not resolve is reported', (t) => {
  const { work, run } = workspace(t);
  write(path.join(work, 'nowhere.ovpn'), 'client\nremote no-such-host.invalid 443\n');
  assert.equal(run(['--import-profile', path.join(work, 'nowhere.ovpn'), 'Nowhere'], '').status, 0);
  assert.match(run(['--print-runtime-config', 'Nowhere']).stderr, /can’t be found/);
});
