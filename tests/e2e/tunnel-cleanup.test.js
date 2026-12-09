// Which leftover tunnels a cleanup would remove: those no profile with domains owns. Needs no Docker.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import path from 'node:path';
import test from 'node:test';
import { workspace, write } from './helpers.js';

/** The Compose project of a simple profile name, as the app derives it. */
const project = (name) => `sitehop-${name.toLowerCase()}-${createHash('sha256').update(name).digest('hex').slice(0, 6)}`;

test('cleanup removes tunnels that no profile with domains owns', (t) => {
  const { work, run } = workspace(t);
  for (const name of ['Alpha', 'Beta']) {
    write(path.join(work, `${name}.ovpn`), 'client\nremote 10.0.0.1 1194\n');
    assert.equal(run(['--import-profile', path.join(work, `${name}.ovpn`), name], '').status, 0);
  }
  assert.equal(run(['--set-domains', 'Alpha'], 'example.com\n').status, 0);

  const listed = [project('Alpha'), project('Beta'), 'sitehop-deleted-123abc', 'other-project', 'my-sitehop-thing', ''].join('\n');
  const result = run(['--print-leftover-tunnels'], listed);
  assert.equal(result.status, 0, result.stderr);
  // Alpha has domains and stays; Beta has none and a deleted profile's project is left over; foreign projects are never touched.
  assert.deepEqual(result.stdout.split('\n').filter(Boolean), [project('Beta'), 'sitehop-deleted-123abc'].sort());
});

test('a profile whose settings are from a newer version keeps its tunnel', (t) => {
  const { work, data, run } = workspace(t);
  write(path.join(work, 'Gamma.ovpn'), 'client\nremote 10.0.0.1 1194\n');
  assert.equal(run(['--import-profile', path.join(work, 'Gamma.ovpn'), 'Gamma'], '').status, 0);
  write(path.join(data, 'profiles', 'Gamma', 'settings.json'), JSON.stringify({ version: 2, domains: ['example.com'], port: 8890 }));
  const result = run(['--print-leftover-tunnels'], `${project('Gamma')}\n`);
  assert.equal(result.status, 0, result.stderr);
  assert.deepEqual(result.stdout.split('\n').filter(Boolean), []);
});

test('pull failures are told apart by their text, not by digits in image digests', (t) => {
  const { run } = workspace(t);
  const digest = 'qmcgaw/gluetun@sha256:6f4361a65e23af59efa7830684f121cecd09e40346dc1de38a05ebf36b7be10e';
  const message = (text) => run(['--describe-pull-failure'], text).stdout;
  assert.match(message(`Error pulling ${digest}: dial tcp: lookup registry-1.docker.io: no such host`), /no internet connection/);
  assert.match(message(`pulling ${digest}\nlayer 403abc429def12 failed: unexpected EOF`), /no internet connection/);
  assert.match(message(`Error response from daemon: error from registry: 429 Too Many Requests`), /registry refused/);
  assert.match(message(`unexpected status code 403 Forbidden`), /registry refused/);
  assert.match(message(`pulling ${digest}: something odd`), /couldn’t be downloaded\. pulling/);
  assert.doesNotMatch(message(`pulling ${digest}: something odd`), /registry refused/);
});
