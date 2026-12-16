// The arguments the browser is launched with: the rules travel inside them, so they outlive SiteHop.
import assert from 'node:assert/strict';
import path from 'node:path';
import test from 'node:test';
import { workspace, write, pacRouter } from './helpers.js';

const prefix = '--proxy-pac-url=data:application/x-ns-proxy-autoconfig;base64,';

test('the launch argument holds the same rules as --print-profiles-pac', (t) => {
  const { work, data, run } = workspace(t);
  write(path.join(work, 'vpn.ovpn'), 'client\nremote 10.1.2.3 1194\n');
  for (const [name, domains] of [['First', 'video.example\n'], ['Second', 'shop.video.example\nmusic.example\n']]) {
    assert.equal(run(['--import-profile', path.join(work, 'vpn.ovpn'), name]).status, 0);
    assert.equal(run(['--set-domains', name], domains).status, 0);
  }
  for (const mode of ['usual', 'separate']) {
    const result = run(['--print-browser-arguments', mode]);
    assert.equal(result.status, 0, result.stderr);
    const lines = result.stdout.trimEnd().split('\n');
    const rules = lines.filter((line) => line.startsWith('--proxy-pac-url='));
    assert.equal(rules.length, 1, result.stdout);
    assert.ok(rules[0].startsWith(prefix), rules[0]);
    const pac = Buffer.from(rules[0].slice(prefix.length), 'base64').toString('utf8');
    assert.equal(pac, run(['--print-profiles-pac']).stdout.replace(/\n$/, ''));
    const route = pacRouter(pac);
    assert.equal(route('www.video.example'), 'PROXY 127.0.0.1:8888');
    assert.equal(route('shop.video.example'), 'PROXY 127.0.0.1:8889');
    assert.equal(route('other.example'), 'DIRECT');
    assert.equal(lines.some((line) => line === '--restore-last-session'), mode === 'usual');
    assert.equal(lines.some((line) => line.startsWith(`--user-data-dir=${data}`)), mode === 'separate');
  }
});
