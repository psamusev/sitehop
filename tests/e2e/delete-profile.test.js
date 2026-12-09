// --delete-profile removes a profile's folder and drops it from the list. No Docker needed: the tunnel is only removed when an engine answers.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import test from 'node:test';
import { workspace, write } from './helpers.js';

function importProfile({ work, run }, name) {
  write(path.join(work, `${name}.ovpn`), 'client\nremote 10.0.0.1 1194\n');
  assert.equal(run(['--import-profile', path.join(work, `${name}.ovpn`), name], '').status, 0);
}

test('deleting a profile removes its folder and updates the list and the PAC', (t) => {
  const space = workspace(t);
  const { data, run } = space;
  importProfile(space, 'Alpha');
  importProfile(space, 'Beta');
  assert.equal(run(['--set-domains', 'Alpha'], 'alpha.example\n').status, 0);
  assert.equal(run(['--set-domains', 'Beta'], 'beta.example\n').status, 0);

  const result = run(['--delete-profile', 'Alpha']);
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /Deleted Alpha/);
  assert.equal(fs.existsSync(path.join(data, 'profiles', 'Alpha')), false);
  assert.equal(fs.existsSync(path.join(data, 'profiles', 'Beta')), true);

  const list = run(['--list-profiles']).stdout;
  assert.doesNotMatch(list, /Alpha/);
  assert.match(list, /Beta/);
  const pac = run(['--print-profiles-pac']).stdout;
  assert.doesNotMatch(pac, /alpha\.example/);
  assert.match(pac, /beta\.example/);
});

test('deleting an unknown profile fails and changes nothing', (t) => {
  const space = workspace(t);
  importProfile(space, 'Alpha');
  const result = space.run(['--delete-profile', 'Nope']);
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /There is no profile “Nope”/);
  assert.equal(space.run(['--delete-profile']).status, 1);
  assert.match(space.run(['--list-profiles']).stdout, /Alpha/);
});

test('a deleted profile can be imported again as a new one', (t) => {
  const space = workspace(t);
  importProfile(space, 'Alpha');
  assert.equal(space.run(['--set-domains', 'Alpha'], 'alpha.example\n').status, 0);
  assert.equal(space.run(['--delete-profile', 'Alpha']).status, 0);
  importProfile(space, 'Alpha');
  assert.match(space.run(['--list-profiles']).stdout, /Alpha .*off, no domains/);
});
