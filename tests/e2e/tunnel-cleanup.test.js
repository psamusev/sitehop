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
