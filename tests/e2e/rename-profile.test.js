// --rename-profile moves a profile's folder to the new name and keeps its domains and port. No Docker needed.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import test from 'node:test';
import { workspace, write } from './helpers.js';

function importProfile({ work, run }, name) {
  write(path.join(work, `${name}.ovpn`), 'client\nremote 10.0.0.1 1194\n');
  assert.equal(run(['--import-profile', path.join(work, `${name}.ovpn`), name], '').status, 0);
}

test('renaming a profile keeps its domains and port', (t) => {
  const space = workspace(t);
  const { data, run } = space;
  importProfile(space, 'Alpha');
  importProfile(space, 'Beta');
  assert.equal(run(['--set-domains', 'Alpha'], 'alpha.example\n').status, 0);
  const pacBefore = run(['--print-profiles-pac']).stdout;

  const result = run(['--rename-profile', 'Alpha', 'Work']);
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /Renamed Alpha to Work/);
  assert.equal(fs.existsSync(path.join(data, 'profiles', 'Alpha')), false);
  const settings = JSON.parse(fs.readFileSync(path.join(data, 'profiles', 'Work', 'settings.json'), 'utf8'));
  assert.deepEqual(settings.domains, ['alpha.example']);
  assert.equal(settings.port, 8888);
  // The same domains go to the same port, so a running browser needs no restart.
  assert.equal(run(['--print-profiles-pac']).stdout, pacBefore);
});

test('renaming to a name in use or an unknown profile fails and changes nothing', (t) => {
  const space = workspace(t);
  importProfile(space, 'Alpha');
  importProfile(space, 'Beta');
  let result = space.run(['--rename-profile', 'Alpha', 'beta']);
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /A VPN named “beta” exists already/);
  result = space.run(['--rename-profile', 'Nope', 'Gamma']);
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /There is no VPN “Nope”/);
  assert.match(space.run(['--list-profiles']).stdout, /Alpha/);
});

test('a new name never hides the VPN', (t) => {
  const space = workspace(t);
  importProfile(space, 'Alpha');
  const result = space.run(['--rename-profile', 'Alpha', '. . .hidden']);
  assert.equal(result.status, 0, result.stderr);
  assert.match(space.run(['--list-profiles']).stdout, /^\W*hidden/m);
});

test('a typed domain or a pasted link becomes the site', (t) => {
  const { run } = workspace(t);
  const cases = {
    'example.com': 'example.com',
    'Example.COM.': 'example.com',
    'https://www.example.com/path?q=1#top': 'www.example.com',
    'http://user:pass@video.example.org:8443/x': 'video.example.org',
    'example.com/watch': 'example.com',
    '  https://example.net  ': 'example.net',
    'example.com/login?next=https://other.example/x': 'example.com',
    'example.com?u=http://other.example': 'example.com',
    'example.com#https://other.example': 'example.com',
    'https://example.com/?next=https://other.example/x': 'example.com',
  };
  for (const [input, expected] of Object.entries(cases)) {
    const result = run(['--site-host', input]);
    assert.equal(result.status, 0, `${input}: ${result.stderr}`);
    assert.equal(result.stdout.trim(), expected, input);
  }
  for (const input of ['not a site', 'https://', 'localhost', '1.2.3']) {
    const result = run(['--site-host', input]);
    assert.notEqual(result.status, 0, input);
    assert.match(result.stderr, /isn’t a site/);
  }
});
