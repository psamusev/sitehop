// Update checks: --compare-versions and --check-release decide from a tag and GitHub's release JSON, without the network.
import assert from 'node:assert/strict';
import test from 'node:test';
import { workspace } from './helpers.js';

const compare = (t, tag, current) => {
  const result = workspace(t).run(['--compare-versions', tag, current]);
  assert.equal(result.status, 0, result.stderr);
  return result.stdout.trim();
};

const release = (fields) => JSON.stringify({
  tag_name: 'v1.1.0', html_url: 'https://github.com/psamusev/sitehop/releases/tag/v1.1.0',
  body: '## What is new\n\nFaster checks.\nBetter menu.\nThird.\nFourth.', draft: false, prerelease: false, ...fields,
});

const cases = [
  ['1.0.1', '1.0.0', 'newer'],
  ['1.1.0', '1.0.9', 'newer'],
  ['2.0.0', '1.99.99', 'newer'],
  ['1.10.0', '1.9.0', 'newer'],
  ['1.0.0', '1.0.0', 'not newer'],
  ['0.9.0', '1.0.0', 'not newer'],
  ['1.0.0', '1.0.1', 'not newer'],
  ['v1.0.1', '1.0.0', 'newer'],
  ['v1.0.0', '1.0.0', 'not newer'],
  ['1.1.0-beta.1', '1.0.0', 'not newer'],
  ['latest', '1.0.0', 'not newer'],
  ['1.1', '1.0.0', 'not newer'],
  ['1.1.0.0', '1.0.0', 'not newer'],
  ['1.x.0', '1.0.0', 'not newer'],
  ['', '1.0.0', 'not newer'],
  ['1.1.0', 'unknown', 'not newer'],
];
for (const [tag, current, expected] of cases) {
  test(`tag “${tag}” against ${current} is ${expected}`, (t) => assert.equal(compare(t, tag, current), expected));
}

test('a newer release prints its version, page and the first note lines', (t) => {
  const result = workspace(t).run(['--check-release', '1.0.0'], release());
  assert.equal(result.status, 0, result.stderr);
  assert.deepEqual(result.stdout.trim().split('\n'), [
    'newer 1.1.0 https://github.com/psamusev/sitehop/releases/tag/v1.1.0',
    'note What is new', 'note Faster checks.', 'note Better menu.',
  ]);
});

test('a tag without the v works', (t) => {
  const result = workspace(t).run(['--check-release', '1.0.0'], release({ tag_name: '1.0.1' }));
  assert.match(result.stdout, /^newer 1\.0\.1 /);
});

test('the same or an older release is not newer', (t) => {
  assert.equal(workspace(t).run(['--check-release', '1.1.0'], release()).stdout.trim(), 'not newer');
  assert.equal(workspace(t).run(['--check-release', '2.0.0'], release()).stdout.trim(), 'not newer');
});

test('a release with a tag that is not a version is not newer', (t) => {
  assert.equal(workspace(t).run(['--check-release', '1.0.0'], release({ tag_name: 'nightly' })).stdout.trim(), 'not newer');
});

test('a draft or a pre-release is ignored', (t) => {
  assert.equal(workspace(t).run(['--check-release', '1.0.0'], release({ draft: true })).stdout.trim(), 'ignored');
  assert.equal(workspace(t).run(['--check-release', '1.0.0'], release({ prerelease: true })).stdout.trim(), 'ignored');
});

test('missing notes give a newer release without note lines', (t) => {
  const result = workspace(t).run(['--check-release', '1.0.0'], release({ body: null }));
  assert.equal(result.stdout.trim().split('\n').length, 1);
});

for (const [name, input] of [
  ['malformed JSON', '{"tag_name": "v1.1.0",'],
  ['empty input', ''],
  ['a JSON list', '[]'],
  ['no tag', JSON.stringify({ html_url: 'https://github.com/psamusev/sitehop/releases/tag/v1.1.0' })],
  ['no page', JSON.stringify({ tag_name: 'v1.1.0' })],
  ['a page that is not on GitHub', release({ html_url: 'https://example.com/download' })],
  ['a page that is not https', release({ html_url: 'http://github.com/psamusev/sitehop' })],
]) {
  test(`--check-release rejects ${name}`, (t) => {
    const result = workspace(t).run(['--check-release', '1.0.0'], input);
    assert.notEqual(result.status, 0);
    assert.match(result.stderr, /isn’t a release/);
  });
}
