// --which: the VPN that a host or link goes through, which must be the PAC's own answer.
import assert from 'node:assert/strict';
import path from 'node:path';
import test from 'node:test';
import { blockSites, pacRouter, workspace, write } from './helpers.js';

function withProfiles(t, lists) {
  const context = workspace(t);
  write(path.join(context.work, 'local.ovpn'), 'client\nremote 10.1.2.3 1194\n');
  for (const [name, domains] of Object.entries(lists)) {
    assert.equal(context.run(['--import-profile', path.join(context.work, 'local.ovpn'), name], '').status, 0);
    const set = context.run(['--set-domains', name], domains);
    assert.equal(set.status, 0, set.stderr);
  }
  return context;
}

test('--which gives the same answer as the PAC', (t) => {
  const { run } = withProfiles(t, {
    Alpha: 'example.org\n*.com\nvideo.example\n',
    Beta: 'shop.example.org\nx.com\nvideo.example\n',
    Off: '',
  });
  const route = pacRouter(run(['--print-profiles-pac', ...blockSites]).stdout);
  const ports = { 'PROXY 127.0.0.1:8888': 'Alpha', 'PROXY 127.0.0.1:8889': 'Beta', DIRECT: null };
  const expected = {
    'example.org': 'Alpha', 'www.example.org': 'Alpha', 'notexample.org': null, 'example.org.au': null,
    'shop.example.org': 'Beta', 'a.shop.example.org': 'Beta', 'myshop.example.org': 'Alpha',
    'any.com': 'Alpha', 'x.com': 'Beta', 'www.x.com': 'Beta', 'com.example': null, 'video.telecom': null,
    'video.example': 'Alpha', 'www.video.example': 'Alpha', 'other.example': null,
  };
  for (const [host, vpn] of Object.entries(expected)) {
    assert.equal(ports[route(host)], vpn, `the PAC for ${host}`);
    const line = run(['--which', host]).stdout.split('\n')[0];
    if (vpn) assert.ok(line.startsWith(`${host} goes through “${vpn}”`), line);
    else assert.equal(line, `Not routed: ${host} uses your normal connection.`);
  }
});

test('--which names the rule, reads a link, and says which other VPNs list the site', (t) => {
  const { run } = withProfiles(t, { Alpha: 'example.org\n*.com\n', Beta: 'example.org\n' });
  assert.equal(run(['--which', 'https://WWW.example.org/watch?v=1']).stdout,
    'www.example.org goes through “Alpha”, because of example.org.\nexample.org is also in Beta; Alpha comes first\n');
  assert.equal(run(['--which', 'any.com']).stdout, 'any.com goes through “Alpha”, because of *.com.\n');
});

test('--which needs a host', (t) => {
  const { run } = withProfiles(t, { Alpha: 'example.org\n' });
  for (const args of [['--which'], ['--which', 'not a site'], ['--which', 'exam']]) assert.equal(run(args).status, 1, args.join(' '));
  assert.match(run(['--which', '*.com']).stderr, /whole zone/);
});
