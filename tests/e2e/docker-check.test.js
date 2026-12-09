// The command-line tools report a missing docker command or Compose plugin up front, with the wording the window's banner
// uses, and exit non-zero. SITEHOP_DOCKER names the docker tool to use, so no Docker is needed here.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import test from 'node:test';
import { executable, workspace, write } from './helpers.js';

const needs = 'SiteHop needs a Docker engine with its command line tool to run tunnels.';
const commands = [['--check-backend'], ['--test-servers'], ['--stop-backend']];

/** A fake docker script in the workspace; `body` is the shell script after the shebang. */
function fakeDocker(work, body) {
  const file = path.join(work, 'docker');
  write(file, `#!/bin/sh\n${body}\n`);
  fs.chmodSync(file, 0o755);
  return file;
}

function runWith(w, docker, args) {
  const env = { ...process.env, SITEHOP_DATA_DIR: w.data, SITEHOP_DOCKER: docker };
  return spawnSync(executable, args, { encoding: 'utf8', env });
}

for (const args of commands) {
  test(`${args[0]} says when the docker command can't be found`, (t) => {
    const w = workspace(t);
    const result = runWith(w, path.join(w.work, 'no-such-docker'), args);
    assert.notEqual(result.status, 0);
    assert.ok(result.stderr.includes(needs), result.stderr);
    assert.match(result.stderr, /The docker command can’t be found/);
    assert.doesNotMatch(result.stderr, /Docker Desktop|OrbStack|Colima|Rancher/);
  });
}

test('an empty SITEHOP_DOCKER counts as no docker command', (t) => {
  const w = workspace(t);
  const result = runWith(w, '', ['--check-backend']);
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /The docker command can’t be found/);
});

test('says when the docker command has no Compose plugin', (t) => {
  const w = workspace(t);
  const result = runWith(w, fakeDocker(w.work, 'echo "docker: unknown command: docker compose" >&2; exit 1'), ['--check-backend']);
  assert.notEqual(result.status, 0);
  assert.ok(result.stderr.includes(needs), result.stderr);
  assert.match(result.stderr, /has no Compose plugin/);
});

test('says when Compose is too old to know --wait-timeout', (t) => {
  const w = workspace(t);
  const docker = fakeDocker(w.work, '[ "$2" = version ] && echo "Docker Compose version v2.0.0" && exit 0\necho "Usage: docker compose up [OPTIONS]  --wait"');
  const result = runWith(w, docker, ['--check-backend']);
  assert.notEqual(result.status, 0);
  assert.ok(result.stderr.includes(needs), result.stderr);
  assert.match(result.stderr, /too old.*--wait-timeout/);
});

test('goes on when docker and Compose are fine', (t) => {
  const w = workspace(t);
  const docker = fakeDocker(w.work, '[ "$2" = version ] && echo "Docker Compose version v2.30.0" && exit 0\necho "Usage: docker compose up [OPTIONS]  --wait-timeout int"');
  const result = runWith(w, docker, ['--check-backend']);
  // The check passes, so the next problem is that no profile is imported.
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /Import an OpenVPN profile first/);
  assert.ok(!result.stderr.includes(needs), result.stderr);
});
