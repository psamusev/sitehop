// The menu bar icon's colour comes from every profile's health: --overall-state reads one health per line and prints the state.
import assert from 'node:assert/strict';
import test from 'node:test';
import { workspace } from './helpers.js';

const cases = [
  [[], 'none'],
  [['off', 'off'], 'none'],
  [['stopped'], 'none'],
  [['ok'], 'ok'],
  [['ok', 'ok', 'off'], 'ok'],
  [['ok', 'working'], 'working'],
  [['failing', 'working'], 'working'],
  [['ok', 'failing'], 'failing'],
  [['failing', 'stopped'], 'failing'],
];

for (const [healths, expected] of cases) {
  test(`--overall-state of [${healths.join(', ')}] is ${expected}`, (t) => {
    const result = workspace(t).run(['--overall-state'], healths.map((h) => `${h}\n`).join(''));
    assert.equal(result.status, 0, result.stderr);
    assert.equal(result.stdout.trim(), expected);
  });
}

test('--overall-state rejects an unknown health', (t) => {
  const result = workspace(t).run(['--overall-state'], 'sleepy\n');
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /Unknown health/);
});
