// Several profiles: each has its own domain list and port, and the browser's PAC sends each domain to its tunnel.
import assert from 'node:assert/strict';
import path from 'node:path';
import test from 'node:test';
import { blockSites, workspace, write, mode, pacRouter } from './helpers.js';

test('profiles get their own ports, domain lists and PAC routes', (t) => {
  const { work, data, run } = workspace(t);
  for (const [name, address] of [['Alpha', '10.0.0.1'], ['Beta', '10.0.0.2'], ['Gamma', '10.0.0.3']]) {
    write(path.join(work, `${name}.ovpn`), `client\nremote ${address} 1194\n`);
    const result = run(['--import-profile', path.join(work, `${name}.ovpn`), name], '');
    assert.equal(result.status, 0, result.stderr);
  }
  let list = run(['--list-profiles']).stdout;
  // Profiles start with no domains, which is off, and take the lowest free ports.
  assert.match(list, /Alpha  port 8888  off, no domains/, list);
  assert.match(list, /Beta  port 8889  off, no domains/, list);
  assert.match(list, /Gamma  port 8890  off, no domains/, list);

  assert.equal(run(['--set-domains', 'Alpha'], 'example.com\nshared.org\n').status, 0);
  assert.equal(run(['--set-domains', 'Beta'], 'video.example.com\nShared.org.\n').status, 0);
  assert.equal(run(['--set-domains', 'Gamma'], 'not a domain\n').status, 1);
  assert.equal(mode(path.join(data, 'profiles', 'Beta', 'settings.json')), '600');
  list = run(['--list-profiles']).stdout;
  assert.match(list, /Beta  port 8889  2 domains/, list);
  assert.match(list, /warning: shared\.org is in Alpha, Beta; Alpha carries it/, list);

  const pac = run(['--print-profiles-pac', ...blockSites]);
  assert.equal(pac.status, 0, pac.stderr);
  const route = pacRouter(pac.stdout);
  assert.equal(route('example.com'), 'PROXY 127.0.0.1:8888');
  assert.equal(route('www.example.com'), 'PROXY 127.0.0.1:8888');
  assert.equal(route('cdn.video.example.com'), 'PROXY 127.0.0.1:8889', 'the longer domain wins');
  assert.equal(route('shared.org'), 'PROXY 127.0.0.1:8888', 'the first profile carries a shared domain');
  assert.equal(route('other.net'), 'DIRECT');

  // Importing again under the same name keeps the domains and port; an empty list turns the profile off.
  assert.equal(run(['--import-profile', path.join(work, 'Beta.ovpn'), 'Beta'], '').status, 0);
  assert.match(run(['--list-profiles']).stdout, /Beta  port 8889  2 domains/);
  assert.equal(run(['--set-domains', 'Beta'], '').status, 0);
  assert.match(run(['--list-profiles']).stdout, /Beta  port 8889  off, no domains/);
  assert.equal(run(['--print-profiles-pac']).stdout.includes('8889'), false);
});
