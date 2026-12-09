// Quitting asks about the browser only for the user's quit: --quit-plan reads "<reason> <browser|none>" and prints what happens.
import assert from 'node:assert/strict';
import test from 'node:test';
import { workspace } from './helpers.js';

const cases = [
  ['user browser', 'ask'],
  ['user none', 'stop-tunnels'],
  ['logout browser', 'stop-tunnels-quickly'],
  ['logout none', 'stop-tunnels-quickly'],
  ['restart browser', 'stop-tunnels-quickly'],
  ['shutdown browser', 'stop-tunnels-quickly'],
  ['rlgo browser', 'stop-tunnels-quickly'],
  ['rrst browser', 'stop-tunnels-quickly'],
  ['rsdn browser', 'stop-tunnels-quickly'],
  ['quit browser', 'ask'],
];

for (const [input, expected] of cases) {
  test(`--quit-plan of "${input}" is ${expected}`, (t) => {
    const result = workspace(t).run(['--quit-plan'], `${input}\n`);
    assert.equal(result.status, 0, result.stderr);
    assert.equal(result.stdout.trim(), expected);
  });
}

test('--quit-plan rejects a malformed line', (t) => {
  const result = workspace(t).run(['--quit-plan'], 'logout\n');
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /Expected/);
});
